import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart'
    show InputFileStream, OutputFileStream, XZDecoder;
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:xml/xml_events.dart';

import '../models/epg_program.dart';
import 'channel_name_events.dart';
import 'perf_diagnostics.dart';
import '../utils/constants.dart';
import 'epg_database.dart';
import 'epg_channel_info.dart';
import 'storage_service.dart';
import '../l10n/l10n.dart';

/// One playlist's EPG URL plus the channel ids it's allowed to populate
/// programmes for — see [EpgService.refresh]'s doc comment.
typedef EpgSource = ({String url, Set<String> knownChannelIds});

/// Every EPG channel id this service touches — a feed's own `<channel id>`,
/// a provider's `epg_channel_id`, a manual override, an M3U `tvg-id` — is
/// normalized through this before it's ever used as a map key or compared.
/// Two real providers were confirmed to disagree on casing for the exact
/// same channel (`espn.us` vs `ESPN.us`) despite XMLTV ids conventionally
/// being case-insensitive identifiers in practice; a plain exact-string
/// map lookup silently failed on that alone, with no error to show for
/// it — indistinguishable from "the feed just doesn't have this channel".
String normalizeEpgId(String id) => id.trim().toLowerCase();

EpgProgram _toProgram(EpgRow r) => EpgProgram(
      channelId: r.channelId,
      title: r.title,
      description: r.description,
      start: DateTime.fromMillisecondsSinceEpoch(r.startMs),
      stop: DateTime.fromMillisecondsSinceEpoch(r.stopMs),
    );

/// One channel's rows as a clean timeline. Some providers' XMLTV lists two
/// programmes for the same time slot (owner, 2026-10-16: RDS showed two
/// titles drawn on top of each other in the Timeline guide). By start
/// time, the earlier programme keeps its slot; a later one that starts
/// inside it is trimmed to begin when it ends, or dropped if it ends
/// inside it too.
List<EpgProgram> _untangle(List<EpgRow> rows) {
  final sorted = [...rows]..sort((a, b) => a.startMs.compareTo(b.startMs));
  final out = <EpgProgram>[];
  var lastStop = -1;
  for (final r in sorted) {
    if (r.stopMs <= lastStop) continue;
    final p = _toProgram(r);
    out.add(r.startMs < lastStop
        ? EpgProgram(
            channelId: p.channelId,
            title: p.title,
            description: p.description,
            start: DateTime.fromMillisecondsSinceEpoch(lastStop),
            stop: p.stop,
          )
        : p);
    lastStop = r.stopMs;
  }
  return out;
}

/// Fetches and parses XMLTV EPG data into [EpgDatabase], and serves it.
///
/// Programmes live on disk in [EpgDatabase] and are only ever *queried* —
/// the old design decoded one big JSON cache of every programme into memory
/// on each cold start (measured on a Formuler: 24.8 s for 167k programmes,
/// after the splash) and rewrote the whole file after every refresh (20 s,
/// and the step that ran Fire Sticks out of memory).
///
/// The getters stay synchronous so no caller had to change:
/// - [getCurrentProgram]/[getNextProgram] read [_soonRows] — every channel's
///   programmes for the next few hours, preloaded at startup in one query.
/// - [getPrograms] (the Timeline guide) returns a cached full window for a
///   channel, or queues a batched load for the channels being built and
///   returns the [_soonRows] slice meanwhile; [guideRowsLoaded] ticks when the
///   rows arrive.
/// - [hasPrograms] reads [_withData].
class EpgService extends ChangeNotifier {
  EpgService(this._storage, {@visibleForTesting EpgDatabase? database})
      : _db = database ?? EpgDatabase();

  final StorageService _storage;
  final EpgDatabase _db;

  /// The guide database's queue wait ([PerfDiagnostics]).
  Future<void> pingDatabase() => _db.ping();

  /// How far ahead [_soonRows] reaches — comfortably past "next" for any
  /// channel, and reloaded every [_soonReloadEvery] so it never runs dry.
  static const _soonAhead = Duration(hours: 4);
  static const _soonReloadEvery = Duration(minutes: 15);

  /// Cap on [_full] — the Timeline only ever shows a screenful of rows, so
  /// this is just a bound on memory while scrolling a big channel list.
  static const _fullCacheLimit = 400;

  static const _minFirstRefreshDelay = Duration(seconds: 30);

  /// Normalized EPG id -> days of past programmes to keep, for channels
  /// with catch-up (`PlaylistManager.catchupDaysByEpgId`). Every other
  /// channel keeps [AppConstants.epgPastRetention]. Read again on every
  /// refresh and cache reload, so a playlist update is picked up.
  Map<String, int> Function()? catchupDaysProvider;
  Map<String, int> _catchupDays = const {};
  DateTime? _catchupDaysReadAt;

  /// Awaited before a refresh parses anything: the live channel lists
  /// (PlaylistManager.ensureLiveChannelsLoaded). At launch they load after
  /// this service, so the catch-up list read too early was empty: rows kept
  /// only 2 h of past, and a refresh then dropped the catch-up past
  /// (owner, +460: only Update EPG brought it back).
  Future<void> Function()? beforeRefresh;

  /// Checked before each batch of parsed programmes is written: true ends
  /// the refresh like a failed download (the source keeps its old rows).
  /// Content updates with the app closed (ContentUpdates) stop when the
  /// app opens or their time is up.
  bool Function()? shouldStop;

  /// Re-reads the catch-up list; true when it changed.
  bool _readCatchupDays() {
    try {
      final next = catchupDaysProvider?.call() ?? const <String, int>{};
      _catchupDaysReadAt = DateTime.now();
      if (mapEquals(next, _catchupDays)) return false;
      _catchupDays = next;
      return true;
    } catch (e) {
      debugPrint('EpgService: catch-up channels unavailable: $e');
      return false;
    }
  }

  @visibleForTesting
  static Duration catchupRecheckEvery = const Duration(seconds: 20);

  /// [_readCatchupDays] at most every 20 s, for row loads: channels that
  /// load after launch then get their catch-up past without a refresh.
  bool _readCatchupDaysIfStale() {
    final at = _catchupDaysReadAt;
    if (at != null && DateTime.now().difference(at) < catchupRecheckEvery) {
      return false;
    }
    return _readCatchupDays();
  }

  /// Normalized EPG id -> the event a live channel's name announces
  /// (`PlaylistManager.channelNameEventsByEpgId`). Added to that channel's
  /// listings where the provider has nothing real ([mergeChannelNameEvent]):
  /// event channels often have no guide at all (USA | NBA, 2026-11-07).
  /// Read at most every [catchupRecheckEvery]; [hasPrograms] still means
  /// the provider's own guide (EPG matching, the editor's no-guide cleanup).
  Map<String, ChannelNameEvent> Function()? nameEventsProvider;
  Map<String, ChannelNameEvent> _nameEvents = const {};
  DateTime? _nameEventsReadAt;

  /// Normalized EPG ids of idle event slots (`TSN+ 07: NO EVENT`,
  /// `PlaylistManager.idleEventChannelEpgIds`): without any provider
  /// listing their row says "No game at this time" ([noGameRow]).
  Set<String> Function()? idleEventIdsProvider;
  Set<String> _idleEventIds = const {};

  /// id -> (listings it was merged into, merged result), so a guide row gets
  /// the same list back on every build.
  final Map<String, (List<EpgProgram>, List<EpgProgram>)> _merged = {};

  void _readNameEventsIfStale() {
    final provider = nameEventsProvider;
    if (provider == null && idleEventIdsProvider == null) return;
    final now = DateTime.now();
    final at = _nameEventsReadAt;
    if (at != null && now.difference(at) < catchupRecheckEvery) return;
    _nameEventsReadAt = now;
    try {
      final next = provider?.call() ?? const <String, ChannelNameEvent>{};
      final idle = idleEventIdsProvider?.call() ?? const <String>{};
      if (!identical(next, _nameEvents) || !identical(idle, _idleEventIds)) {
        _nameEvents = next;
        _idleEventIds = idle;
        _merged.clear();
      }
    } catch (e) {
      debugPrint('EpgService: channel name events unavailable: $e');
    }
  }

  /// [programs] for [id] plus the event its channel name announces, or a
  /// "No game at this time" row for an idle event slot without a guide.
  List<EpgProgram> _withNameEvent(String id, List<EpgProgram> programs) {
    _readNameEventsIfStale();
    final event = _nameEvents[id];
    if (event == null && (programs.isNotEmpty || !_idleEventIds.contains(id))) {
      return programs;
    }
    final memo = _merged[id];
    if (memo != null && identical(memo.$1, programs)) return memo.$2;
    // Memoized until the name events are re-read: the filled window's
    // "now" moves on with them.
    final merged = event == null
        ? noGameRow(id, DateTime.now())
        : mergeChannelNameEvent(programs, event, id,
            fillAround: DateTime.now());
    if (_merged.length >= _fullCacheLimit) _merged.clear();
    _merged[id] = (programs, merged);
    return merged;
  }

  /// Oldest programme end kept for [normalizedId] (ms since epoch).
  int _minStopMsFor(String normalizedId, DateTime now) {
    final days = _catchupDays[normalizedId];
    return now
        .subtract(
            days == null ? AppConstants.epgPastRetention : Duration(days: days))
        .millisecondsSinceEpoch;
  }

  /// The preloaded next-hours slice, as read: each channel's rows become
  /// programmes when first asked for ([_soonOf]). Converting all ~8000 at
  /// once held the main thread ~1 s at launch (Homatics, 2026-11-19).
  Map<String, List<EpgRow>> _soonRows = {};
  final Map<String, List<EpgProgram>> _soonDone = {};

  /// The launch's slice is in ([getPrograms] trusts [_withData] then).
  bool _sliceReady = false;

  List<EpgProgram>? _soonOf(String id) {
    final done = _soonDone[id];
    if (done != null) return done;
    final rows = _soonRows[id];
    if (rows == null) return null;
    return _soonDone[id] = _untangle(rows);
  }

  final Map<String, List<EpgProgram>> _full = {};
  Set<String> _withData = {};

  /// Tests: the channels [hasPrograms] reports guide data for.
  @visibleForTesting
  void debugSetChannelsWithData(Set<String> ids) =>
      _withData = {for (final id in ids) normalizeEpgId(id)};

  /// Tests: a guide source's channel directory ([channelsFromSource]) and
  /// what its channels air now ([currentProgramInCatalog]).
  @visibleForTesting
  void debugSetSourceChannels(String url, List<EpgChannelInfo> channels,
      {Map<String, EpgProgram> now = const {}}) {
    _sourceChannels[url] = List.unmodifiable(channels);
    for (final e in now.entries) {
      _nowPlayingCatalog[normalizeEpgId(e.key)] = e.value;
    }
  }

  final Set<String> _pendingLoads = {};
  final Set<String> _inFlightLoads = {};
  bool _loadScheduled = false;

  /// Bumped whenever the database changes under the caches, so a load that
  /// was in flight across a refresh doesn't put old rows back into [_full].
  int _cacheEpoch = 0;

  Timer? _soonTimer;
  Future<void>? _initFuture;

  /// Ticks when [getPrograms] rows finish loading — see [_loadPending].
  final ValueNotifier<int> guideRowsLoaded = ValueNotifier(0);

  /// Every `<channel id>` -> its first `<display-name>` this session has
  /// seen, across every source refreshed so far — *not* scoped to any one
  /// playlist's [EpgSource.knownChannelIds] the way stored programmes are
  /// (see [refresh]'s doc comment): the whole point is letting "Assign
  /// EPG channel" browse the *feed's* full channel directory to search
  /// for a match, independent of which ids a given playlist happens to
  /// already own. Small either way (a few thousand short strings, not
  /// full programme data) so keeping every source's entries around at
  /// once costs nothing worth guarding. Rebuilt fresh each app launch
  /// (not stored in [EpgDatabase]) — "Update EPG Now" is right there in
  /// the same settings screen that would use this.
  final Map<String, String> _channelCatalog = {};
  Map<String, String> get channelCatalog => Map.unmodifiable(_channelCatalog);

  // Keep source identity for editor branding choices. Publish after a complete
  // parse only; failed refreshes retain the last successful source directory.
  final Map<String, List<EpgChannelInfo>> _sourceChannels = {};
  List<EpgChannelInfo> channelsFromSource(String url) =>
      _sourceChannels[url] ?? const [];

  /// Every `<channel id>`'s own currently-airing programme, as of
  /// whenever it was last refreshed — lets "Assign EPG channel" show what
  /// a *candidate* id is airing right now (e.g. telling `espn.us` apart
  /// from `espn2.us`/`espnu.us` by matching it against what the real
  /// channel is actually showing), not just its display name. Reported
  /// directly: several plausible-looking candidates for the same channel,
  /// no way to tell which one is actually right without trial and error.
  /// Same unfiltered-by-[EpgSource.knownChannelIds] reasoning as
  /// [_channelCatalog] — see [_parseXmltvStream]'s doc comment.
  final Map<String, EpgProgram> _nowPlayingCatalog = {};
  EpgProgram? currentProgramInCatalog(String id) =>
      _nowPlayingCatalog[normalizeEpgId(id)];

  DateTime? lastUpdated;
  bool isLoading = false;
  String? error;

  /// The refresh running now ([_runRefresh]): [refreshOnce] waits for it.
  Future<void>? _running;

  Timer? _refreshTimer;

  /// Evaluated fresh on every auto-refresh tick (not a frozen snapshot
  /// taken once at `startAutoRefresh` time) — playlists can be
  /// added/removed/enabled/disabled while the timer is running, and the
  /// next tick should reflect whichever playlists are enabled *then*, not
  /// whatever was true when the timer was first started.
  List<EpgSource> Function()? _sourcesProvider;

  /// Opens the database and preloads the small always-in-memory slices.
  /// Idempotent: `main.dart` starts it during the splash (cheap — a few
  /// thousand rows, and SQLite does the work on its own thread) and awaits
  /// the same future after the splash.
  Future<void> init() => _initFuture ??= _init();

  Future<void> _init() async {
    lastUpdated = _storage.getEpgLastUpdated();
    // Leftover from the pre-database JSON cache — tens of MB on a big feed.
    unawaited(_storage
        .deleteCacheFile(AppConstants.cacheFileEpgPrograms)
        .catchError((_) {}));
    try {
      await _db.open();
      await _reloadCaches(launch: true);
      unawaited(
          Future<void>.delayed(const Duration(seconds: 25), _db.logStats));
    } catch (e) {
      debugPrint('EpgService.init: $e');
    }
    _soonTimer = Timer.periodic(_soonReloadEvery, (_) async {
      await _reloadCaches();
      notifyListeners();
    });
    notifyListeners();
  }

  /// Reloads [_soonRows]/[_withData] from the database and drops [_full],
  /// so every guide row re-queries on its next build.
  ///
  /// [launch]: the guide rows wait for [_withData] before loading, and the
  /// exact set is a scan of every future programme; until it's in (15 s
  /// after, off the launch's busy seconds), the channels in the slice
  /// count as having guide data (they do). Every row stayed empty for
  /// 13+ s after a cold launch (owner, 2026-11-19).
  Future<void> _reloadCaches({bool launch = false}) async {
    _readCatchupDays();
    final now = DateTime.now();
    final soon = await PerfDiagnostics.timed(
        'epg soon',
        () => _db.programmesBetween(now.millisecondsSinceEpoch,
            now.add(_soonAhead).millisecondsSinceEpoch));
    _soonRows = soon;
    _soonDone.clear();
    // The launch's rows loaded meanwhile are as fresh as the slice: kept
    // (dropping them emptied the guide again for a moment).
    if (!launch) {
      _full.clear();
      _cacheEpoch++;
    }
    _sliceReady = true;
    if (launch) {
      debugPrint('EpgService: ${soon.length} channels on in the next hours '
          '(${DateTime.now().difference(now).inMilliseconds} ms)');
      _withData = {..._withData, ...soon.keys};
      unawaited(Future<void>.delayed(const Duration(seconds: 15), () async {
        final epoch = _cacheEpoch;
        final withData = await PerfDiagnostics.timed(
            'epg withData',
            () =>
                _db.channelIdsWithData(DateTime.now().millisecondsSinceEpoch));
        if (epoch != _cacheEpoch) return;
        _withData = withData;
        notifyListeners();
      }).catchError((Object e) => debugPrint('EpgService: withData: $e')));
      return;
    }
    _withData = await _db.channelIdsWithData(now.millisecondsSinceEpoch);
  }

  /// (Re)starts auto-refresh every [minutes], refreshing every source
  /// [sourcesProvider] returns (one per enabled playlist with a non-empty
  /// EPG URL — see [EpgSource]). The first tick is due when the stored data
  /// reaches [minutes] old — immediately if it already is, or if the
  /// database is empty (first launch after upgrading from the JSON cache) —
  /// so a box that was off for a day refreshes at launch instead of waiting
  /// a full interval. Call again whenever the interval changes.
  ///
  /// Never sooner than [_minFirstRefreshDelay]: a refresh parses on the UI
  /// isolate for ~30 s on a Formuler, and the first seconds after the
  /// splash are when weak boxes used to crash under load (see main.dart's
  /// splash comments). The stored guide is already on screen meanwhile.
  void startAutoRefresh(
      int minutes, List<EpgSource> Function() sourcesProvider) {
    _refreshTimer?.cancel();
    _sourcesProvider = sourcesProvider;
    final interval = Duration(minutes: minutes);
    final age = lastUpdated == null
        ? interval
        : DateTime.now().difference(lastUpdated!);
    var firstDelay = _withData.isEmpty ? Duration.zero : interval - age;
    if (firstDelay < _minFirstRefreshDelay) {
      firstDelay = _minFirstRefreshDelay;
    }
    _refreshTimer = Timer(firstDelay, () {
      refreshAll();
      _refreshTimer = Timer.periodic(interval, (_) => refreshAll());
    });
  }

  void stopAutoRefresh() {
    _refreshTimer?.cancel();
    _refreshTimer = null;
    _retryTimer?.cancel();
    _retryTimer = null;
  }

  /// A failed refresh used to wait for the next interval tick (12 h by
  /// default), so the guide stayed a day old: an onn 4K Pro went to standby
  /// mid-refresh and the 10-minute limit failed it (LOG-RJQ6N6). Retried
  /// after 15 min, then 30, 60, 120; a success resets it.
  ///
  /// Per guide since 2026-11-26: a refresh counted as done when ANY guide
  /// loaded, so a guide that failed beside one that worked waited the whole
  /// interval while its listings ran out (owner's Homatics: the 4K channels'
  /// rows empty, the other guide's channels fine; Update EPG fixed it). Now
  /// the failed guides alone are downloaded again on that schedule.
  Timer? _retryTimer;
  int _failedRefreshes = 0;

  /// The guides (URLs) the pending retry downloads again.
  Set<String> _retryUrls = const {};

  void _scheduleRetry(Set<String> failedUrls, {required int of}) {
    _retryTimer?.cancel();
    _retryTimer = null;
    _retryUrls = const {};
    if (failedUrls.isEmpty) {
      _failedRefreshes = 0;
      return;
    }
    if (_sourcesProvider == null) return;
    final minutes = 15 << _failedRefreshes.clamp(0, 3);
    _failedRefreshes++;
    _retryUrls = failedUrls;
    // Hosts only: a guide link carries the account's user and password.
    final hosts = {for (final u in failedUrls) Uri.tryParse(u)?.host ?? '?'};
    debugPrint('EpgService: ${failedUrls.length} of $of guide(s) failed '
        '(${hosts.join(', ')}), retry in $minutes min');
    _retryTimer =
        Timer(Duration(minutes: minutes), () => unawaited(_retryFailed()));
  }

  /// Downloads the guides that failed again ([_scheduleRetry]); the ones
  /// that loaded keep their rows and their channels.
  Future<void> _retryFailed() async {
    final urls = _retryUrls;
    final provider = _sourcesProvider;
    // A refresh running now schedules its own retry.
    if (isLoading || urls.isEmpty || provider == null) return;
    final sources = provider();
    if (!sources.any((s) => urls.contains(s.url))) {
      _scheduleRetry(const {}, of: 0);
      return;
    }
    await _runRefresh(sources, only: urls);
  }

  /// Tests: the guides the pending retry downloads again.
  @visibleForTesting
  Set<String> get debugRetryUrls => _retryUrls;

  /// Tests: the pending retry, now.
  @visibleForTesting
  Future<void> debugRunRetry() {
    _retryTimer?.cancel();
    return _retryFailed();
  }

  /// Refreshes every source [_sourcesProvider] currently returns, one at a
  /// time — each source only ever replaces its own rows (see
  /// [EpgDatabase.deleteStaleFromSource]), and running them sequentially
  /// keeps `isLoading`/`error` meaningful for whichever one is in flight.
  /// Skipped while another refresh is already running.
  Future<void> refreshAll() async {
    if (isLoading) return;
    // No sources wired (tests): nothing to refresh, keep what's loaded.
    if (_sourcesProvider == null) return;
    final sources = _sourcesProvider?.call() ?? const [];
    _sourceChannels.removeWhere((url, _) => !sources.any((s) => s.url == url));
    if (sources.isEmpty) return;
    await _runRefresh(sources);
  }

  /// Refreshes one EPG source — the entry point for every *single*-playlist
  /// caller (adding a playlist).
  Future<void> refresh(String url,
      {required Set<String> knownChannelIds}) async {
    await _runRefresh([(url: url, knownChannelIds: knownChannelIds)]);
  }

  /// One refresh of [sources], no timer: content updates with the app
  /// closed (ContentUpdates). True when the guide was updated, by this call
  /// or by the refresh already running when it came. The app's own refresh
  /// timer and the hourly job wake together when Android lets a hidden app
  /// run again: this used to give up at once ("guide=failed took=0s" every
  /// hour in Send logs), the job ended and Android 14 froze the app again
  /// mid-download, so neither finished.
  Future<bool> refreshOnce(List<EpgSource> sources) async {
    final before = lastUpdated;
    while (_running != null) {
      try {
        await _running;
      } catch (_) {}
    }
    if (lastUpdated != before) return true;
    if (sources.isEmpty) return false;
    await _runRefresh(sources);
    return lastUpdated != before;
  }

  /// Guides that just became a playlist's own (its M3U names them:
  /// `PlaylistManager.onGuidesFound`), loaded now or right after the update
  /// already running. Not a guide update: [lastUpdated] and the retry timer
  /// stay as they are, so the other guides still update when they're due.
  Future<void> loadAdded(List<EpgSource> sources) async {
    while (isLoading) {
      await Future<void>.delayed(const Duration(seconds: 2));
    }
    await _runRefresh(sources, countsAsUpdate: false);
  }

  /// [only]: a retry ([_retryFailed]) downloads just these guides; the
  /// others keep the channels they filled (the guides' order is still the
  /// priority) and [lastUpdated] stays (their next update stays due).
  Future<void> _runRefresh(List<EpgSource> sources,
      {bool countsAsUpdate = true, Set<String>? only}) {
    final run =
        _refreshSources(sources, countsAsUpdate: countsAsUpdate, only: only);
    _running = run;
    return run.whenComplete(() {
      if (identical(_running, run)) _running = null;
    });
  }

  Future<void> _refreshSources(List<EpgSource> sources,
      {required bool countsAsUpdate, Set<String>? only}) async {
    isLoading = true;
    notifyListeners();
    try {
      await init();
      var anySucceeded = false;
      try {
        await beforeRefresh?.call();
      } catch (e) {
        debugPrint('EpgService: channels not ready for refresh: $e');
      }
      _readCatchupDays();
      // One pass per URL, its playlists' channel ids together (an empty set
      // = no filter): two playlists sharing a guide downloaded it twice,
      // and the second pass dropped the first one's rows as stale.
      final merged = <String, Set<String>?>{};
      for (final source in sources) {
        if (source.url.isEmpty) continue;
        final unfiltered = source.knownChannelIds.isEmpty;
        if (!merged.containsKey(source.url)) {
          merged[source.url] = unfiltered ? null : {...source.knownChannelIds};
        } else if (unfiltered) {
          merged[source.url] = null;
        } else {
          merged[source.url]?.addAll(source.knownChannelIds);
        }
      }
      // In order = priority: a channel an earlier guide filled is left out
      // of the later ones (a playlist's own guide first, then its extra
      // guides), so a second guide only fills the gaps instead of mixing
      // two schedules into one row.
      final covered = <String>{};
      final failed = <String>{};
      for (final entry in merged.entries) {
        if (only != null && !only.contains(entry.key)) {
          covered.addAll(_filledBySource[entry.key] ?? const <String>{});
          continue;
        }
        final count = await _refreshOne(entry.key,
            knownChannelIds: entry.value ?? const <String>{}, covered: covered);
        if (count != null) {
          anySucceeded = true;
        } else {
          failed.add(entry.key);
        }
      }
      if (countsAsUpdate) _scheduleRetry(failed, of: merged.length);
      if (anySucceeded) {
        final now = DateTime.now();
        await _db.deleteEndedBefore(
            now.subtract(AppConstants.epgPastRetention).millisecondsSinceEpoch,
            keep: {
              for (final id in _catchupDays.keys) id: _minStopMsFor(id, now)
            });
        if (countsAsUpdate && only == null) {
          lastUpdated = DateTime.now();
          await _storage.setEpgLastUpdated(lastUpdated!);
        }
      }
      await _reloadCaches();
    } finally {
      isLoading = false;
      notifyListeners();
    }
  }

  /// Wipes every stored programme ("Clear Cache" in EPG settings).
  Future<void> clearAll() async {
    _sourceChannels.clear();
    await _db.clearAll();
    lastUpdated = null;
    _soonRows = {};
    _soonDone.clear();
    _withData = {};
    _full.clear();
    _cacheEpoch++;
    notifyListeners();
  }

  /// Downloads and parses one EPG source, writing its programmes into
  /// [EpgDatabase] in small batches *while* parsing — the full feed is
  /// never held in memory. Returns how many programmes were stored, or null
  /// on failure. A failed/aborted refresh leaves that source's previous
  /// rows alone (stale-removal only runs after a complete parse), so a
  /// network error never empties the guide.
  ///
  /// [knownChannelIds] scopes the stored programmes — a shared
  /// multi-provider EPG source can cover vastly more channels than one
  /// playlist actually has. Empty [knownChannelIds] disables filtering
  /// entirely rather than risking an empty guide if this ever races ahead
  /// of the playlist's own channels finishing their load.
  ///
  /// [covered]: channels an earlier guide of the same refresh filled. They
  /// are skipped here, and this guide's own channels are added to it (on a
  /// failed download, the ones it filled last time: its old rows stay).
  Future<int?> _refreshOne(String url,
      {required Set<String> knownChannelIds, Set<String>? covered}) async {
    if (url.isEmpty || (shouldStop?.call() ?? false)) return null;
    error = null;
    notifyListeners();

    final client = http.Client();
    try {
      final request = http.Request('GET', Uri.parse(url));
      final streamedResponse =
          await client.send(request).timeout(const Duration(seconds: 30));
      if (streamedResponse.statusCode != 200) {
        throw Exception(tr('Failed to load EPG (HTTP {code})',
            {'code': streamedResponse.statusCode}));
      }

      // Normalized the same way the parser normalizes the feed's own ids
      // (see [normalizeEpgId]) — these are Channel.epgId values (rawId or
      // a manual override), compared against the feed's <channel>/
      // <programme channel="..."> ids below, and a caller's casing
      // convention won't generally match the feed's own.
      final effectiveFilter = knownChannelIds.isEmpty
          ? null
          : knownChannelIds.map(normalizeEpgId).toSet();
      // Unique per refresh across app restarts — see
      // [EpgDatabase.deleteStaleFromSource].
      final gen = DateTime.now().millisecondsSinceEpoch;
      final result = await _parseXmltvStream(
        await _autoDecompress(streamedResponse.stream),
        knownChannelIds: effectiveFilter,
        skipChannelIds: covered == null || covered.isEmpty ? null : covered,
        onRows: (rows) {
          if (shouldStop?.call() ?? false) {
            throw StateError('EPG refresh stopped');
          }
          return _db.insertBatch(rows, url, gen);
        },
        sourceUrl: url,
      ).timeout(const Duration(minutes: 10));
      _filledBySource[url] = result.filled;
      covered?.addAll(result.filled);
      _sourceChannels[url] = List.unmodifiable(result.channels.values);
      // First-seen wins on a duplicate id across sources — an arbitrary
      // but harmless tie-break; these are just display labels for a
      // picker, not something correctness depends on.
      for (final entry in result.channelNames.entries) {
        _channelCatalog.putIfAbsent(entry.key, () => entry.value);
      }
      // Overwrite (not putIfAbsent) — unlike a channel's name, "what's on
      // right now" for a given id goes stale, so a fresh refresh's answer
      // should replace whatever an earlier one found.
      _nowPlayingCatalog.addAll(result.nowPlaying);

      // Only this URL's own rows from earlier refreshes that it didn't
      // re-send (channel dropped, programme rescheduled) — never another
      // source's, which used to wrongly wipe a manual override pointing at
      // a different playlist's feed.
      await _db.deleteStaleFromSource(url, gen);
      return result.stored;
    } catch (e) {
      error = e.toString();
      debugPrint('EpgService error: $e');
      covered?.addAll(_filledBySource[url] ?? const <String>{});
      return null;
    } finally {
      client.close();
    }
  }

  /// The channels each guide stored programmes for in its last refresh
  /// this run ([_refreshOne]'s `covered`).
  final Map<String, Set<String>> _filledBySource = {};

  /// How many channels guide [url] filled in its last refresh this run
  /// (null = not refreshed yet). A later guide only fills the channels the
  /// guides before it left empty.
  int? filledCount(String url) => _filledBySource[url]?.length;

  /// Transparently decompresses gzip — plenty of third-party XMLTV sources
  /// (large ones especially) are served as `.xml.gz` to save bandwidth,
  /// and a plain file host (unlike a real web server) commonly serves that
  /// as its literal bytes with no `Content-Encoding: gzip` header, so
  /// there's nothing for the HTTP client to auto-decompress — confirmed
  /// directly against a real feed advertised for this app. Detected by
  /// sniffing the gzip magic number on the stream's first chunk rather
  /// than trusting the URL's extension (a redirect, or a server not
  /// bothering to name it `.gz`, would defeat that). Still fully
  /// streaming either way — `gzip.decoder` decompresses incrementally, so
  /// this never buffers the whole (routinely much larger, decompressed)
  /// file in memory, matching [_parseXmltvStream]'s own reason for
  /// avoiding a full DOM parse.
  ///
  /// XZ too (`.xml.xz`, magic `FD 37 7A 58 5A 00`): M3UPT's playlist names
  /// only .xz guides and VesperTV showed none (2026-11-22). See [_unxz].
  Future<Stream<List<int>>> _autoDecompress(Stream<List<int>> input) async {
    final it = StreamIterator(input);
    if (!await it.moveNext()) return const Stream.empty();
    final first = it.current;
    Stream<List<int>> rebuilt() async* {
      yield first;
      while (await it.moveNext()) {
        yield it.current;
      }
    }

    final isGzip = first.length >= 2 && first[0] == 0x1F && first[1] == 0x8B;
    if (isGzip) return rebuilt().transform(gzip.decoder);
    if (isXz(first)) return _unxz(rebuilt());
    return rebuilt();
  }

  /// The XZ stream header's magic bytes.
  @visibleForTesting
  static bool isXz(List<int> head) =>
      head.length >= 6 &&
      head[0] == 0xFD &&
      head[1] == 0x37 &&
      head[2] == 0x7A &&
      head[3] == 0x58 &&
      head[4] == 0x5A &&
      head[5] == 0x00;

  /// Its own function so the isolate's closure only captures the two paths
  /// (one made inside [_unxz] would carry its stream along: not sendable).
  static Future<bool> _unxzInBackground(String from, String to) =>
      Isolate.run(() => _unxzFile(from, to));

  /// An `.xz` guide, unpacked. There is no streaming XZ decoder in Dart:
  /// the download goes to a temporary file, `package:archive` unpacks it
  /// file to file on a background isolate (M3UPT's 1.7 MB file is 39 MB of
  /// XML; never all in memory, never on the UI isolate), and the XML is
  /// read back as a stream like any other guide. Both files are deleted
  /// when the read ends, fails or is cancelled.
  Stream<List<int>> _unxz(Stream<List<int>> compressed) async* {
    final dir = await Directory.systemTemp.createTemp('vesper_epg_');
    try {
      final packed = '${dir.path}${Platform.pathSeparator}guide.xz';
      final xml = '${dir.path}${Platform.pathSeparator}guide.xml';
      final sink = File(packed).openWrite();
      try {
        await sink.addStream(compressed);
      } finally {
        await sink.close();
      }
      if (!await _unxzInBackground(packed, xml)) {
        throw const FormatException('Damaged .xz guide');
      }
      yield* File(xml).openRead();
    } finally {
      try {
        await dir.delete(recursive: true);
      } catch (_) {}
    }
  }

  /// Parses XMLTV as a stream of events rather than building a full DOM —
  /// full program guides (many channels x many days) are routinely well
  /// over 100MB of XML, and loading that into one String plus a full
  /// [XmlDocument] tree is exactly the kind of allocation that triggers an
  /// OutOfMemoryError on a phone's capped per-app heap.
  ///
  /// Programmes are handed to [onRows] in batches as they're parsed, never
  /// accumulated — only those inside the stored window
  /// ([AppConstants.epgPastRetention]/[AppConstants.epgFutureWindow]) and,
  /// when [knownChannelIds] is non-null, only for channels in it (a shared
  /// multi-provider source routinely covers far more channels than any
  /// one playlist actually has).
  Future<
      ({
        int stored,
        Map<String, String> channelNames,
        Map<String, EpgChannelInfo> channels,
        Map<String, EpgProgram> nowPlaying,
        Set<String> filled
      })> _parseXmltvStream(
    Stream<List<int>> byteStream, {
    Set<String>? knownChannelIds,
    Set<String>? skipChannelIds,
    required Future<void> Function(List<EpgRow> rows) onRows,
    required String sourceUrl,
  }) async {
    const batchSize = 1000;
    var pending = <EpgRow>[];
    var stored = 0;
    // Every <channel id>'s first <display-name> — never filtered by
    // [knownChannelIds]: see [EpgService._channelCatalog]'s doc comment for
    // why the *whole* feed's directory matters here, not just whatever one
    // playlist already owns.
    final channelNames = <String, String>{};
    final channels = <String, EpgChannelInfo>{};
    // Every <channel id>'s own currently-airing programme, same
    // unfiltered-by-design reasoning as [channelNames] — "Assign EPG
    // channel" needs to show what's actually on right now for each
    // *candidate* id, most of which aren't in [knownChannelIds] at all
    // (that's the whole point of searching for one). Bounded the same
    // way [channelNames] is (one entry per channel, not per programme),
    // so keeping it unfiltered costs nothing worth guarding against.
    final nowPlaying = <String, EpgProgram>{};
    // Channels this guide stored a programme for ([skipChannelIds]).
    final filled = <String>{};
    final now = DateTime.now();
    final minStopMs =
        now.subtract(AppConstants.epgPastRetention).millisecondsSinceEpoch;
    final catchupDays = _catchupDays;
    final maxStartMs =
        now.add(AppConstants.epgFutureWindow).millisecondsSinceEpoch;

    String? channelId;
    String? startRaw;
    String? stopRaw;
    // 'title'/'desc' while inside a <programme>, or 'display-name' while
    // inside a <channel> — safe to share one flag either way since XMLTV
    // never nests one inside the other.
    String? currentTextTag;
    String? title;
    String? desc;
    String? catalogChannelId;
    String? catalogDisplayName;
    String? catalogLogo;
    final parents = <String>[];

    void finalizeProgramme() {
      if (channelId == null || startRaw == null || stopRaw == null) return;
      try {
        final start = _parseXmltvTime(startRaw);
        final stop = _parseXmltvTime(stopRaw);
        final cleanTitle =
            title?.trim().isNotEmpty == true ? title!.trim() : tr('No Title');
        final cleanDesc =
            (desc?.trim().isNotEmpty ?? false) ? desc!.trim() : null;
        if (!now.isBefore(start) && now.isBefore(stop)) {
          nowPlaying[channelId] = EpgProgram(
            channelId: channelId,
            title: cleanTitle,
            description: cleanDesc,
            start: start,
            stop: stop,
          );
        }
        if (knownChannelIds != null && !knownChannelIds.contains(channelId)) {
          return;
        }
        // An earlier (higher-priority) guide already fills this channel.
        if (skipChannelIds != null && skipChannelIds.contains(channelId)) {
          return;
        }
        final startMs = start.millisecondsSinceEpoch;
        final stopMs = stop.millisecondsSinceEpoch;
        if (startMs >= maxStartMs) return;
        if (stopMs <= minStopMs &&
            (catchupDays[channelId] == null ||
                stopMs <= _minStopMsFor(channelId, now))) {
          return;
        }
        filled.add(channelId);
        pending.add((
          channelId: channelId,
          startMs: startMs,
          stopMs: stopMs,
          title: cleanTitle,
          description: cleanDesc,
        ));
      } catch (_) {
        // Unparseable timestamp — skip this one programme, keep going.
      }
    }

    Future<void> flush() async {
      if (pending.isEmpty) return;
      final rows = pending;
      pending = <EpgRow>[];
      stored += rows.length;
      await onRows(rows);
    }

    final events = byteStream
        .transform(const Utf8Decoder(allowMalformed: true))
        .toXmlEvents()
        .normalizeEvents()
        .flatten();

    // A full-catalog EPG can be hundreds of thousands of XML events. Stream
    // delivery yields between them at the microtask level, but that's not
    // the same as yielding to the Flutter engine's frame scheduler — on
    // weak hardware, long enough runs of back-to-back microtask work can
    // still stall UI responsiveness badly enough to look frozen. Force a
    // real yield periodically so a frame always gets a chance to run.
    var eventsSinceYield = 0;
    await for (final event in events) {
      if (++eventsSinceYield >= 500) {
        eventsSinceYield = 0;
        await Future<void>.delayed(Duration.zero);
      }
      if (event is XmlStartElementEvent) {
        final parent = parents.lastOrNull;
        if (!event.isSelfClosing) parents.add(event.name);
        if (event.name == 'programme') {
          channelId = null;
          startRaw = null;
          stopRaw = null;
          title = null;
          desc = null;
          currentTextTag = null;
          for (final attr in event.attributes) {
            switch (attr.name) {
              case 'channel':
                channelId = normalizeEpgId(attr.value);
              case 'start':
                startRaw = attr.value;
              case 'stop':
                stopRaw = attr.value;
            }
          }
          // A self-closing <programme/> has no title/desc children and no
          // matching end event, so it must be recorded right here.
          if (event.isSelfClosing) finalizeProgramme();
        } else if (event.name == 'channel') {
          catalogChannelId = null;
          catalogDisplayName = null;
          catalogLogo = null;
          currentTextTag = null;
          for (final attr in event.attributes) {
            if (attr.name == 'id') {
              catalogChannelId = normalizeEpgId(attr.value);
            }
          }
        } else if (event.name == 'icon' && parent == 'channel') {
          for (final attr in event.attributes) {
            if (attr.name == 'src' && catalogLogo == null) {
              catalogLogo = epgLogoUrl(attr.value, sourceUrl: sourceUrl);
            }
          }
        } else if ((event.name == 'title' ||
                event.name == 'desc' ||
                event.name == 'display-name') &&
            !event.isSelfClosing) {
          // Self-closing versions of these carry no text — leave
          // currentTextTag unset so we don't wait on an end event that
          // will never arrive for them.
          currentTextTag = event.name;
        }
      } else if (event is XmlTextEvent) {
        if (currentTextTag == 'title') {
          title = (title ?? '') + event.value;
        } else if (currentTextTag == 'desc') {
          desc = (desc ?? '') + event.value;
        } else if (currentTextTag == 'display-name' &&
            catalogDisplayName == null) {
          // First <display-name> only — a channel can list several
          // (language variants, abbreviations); the first is XMLTV's own
          // convention for "the" name.
          catalogDisplayName = event.value;
        }
      } else if (event is XmlEndElementEvent) {
        if (event.name == 'title' || event.name == 'desc') {
          currentTextTag = null;
        } else if (event.name == 'display-name') {
          currentTextTag = null;
        } else if (event.name == 'programme') {
          finalizeProgramme();
        } else if (event.name == 'channel') {
          final id = catalogChannelId;
          if (id != null) {
            channels.putIfAbsent(
                id,
                () => EpgChannelInfo(
                    id,
                    catalogDisplayName?.trim().isNotEmpty == true
                        ? catalogDisplayName!.trim()
                        : id,
                    catalogLogo));
          }
          if (id != null && catalogDisplayName != null) {
            channelNames.putIfAbsent(id, () => catalogDisplayName!.trim());
          }
        }
        if (parents.isNotEmpty) parents.removeLast();
      }
      if (pending.length >= batchSize) await flush();
    }
    await flush();

    return (
      stored: stored,
      channelNames: channelNames,
      channels: channels,
      nowPlaying: nowPlaying,
      filled: filled
    );
  }

  /// Parses XMLTV timestamps such as `20240101120000 +0000`.
  DateTime _parseXmltvTime(String raw) {
    final cleaned = raw.trim();
    final datePart = cleaned.substring(0, 14);
    final year = int.parse(datePart.substring(0, 4));
    final month = int.parse(datePart.substring(4, 6));
    final day = int.parse(datePart.substring(6, 8));
    final hour = int.parse(datePart.substring(8, 10));
    final minute = int.parse(datePart.substring(10, 12));
    final second = int.parse(datePart.substring(12, 14));

    var offsetHours = 0;
    var offsetMinutes = 0;
    if (cleaned.length > 15) {
      final offsetPart = cleaned.substring(15).trim();
      final sign = offsetPart.startsWith('-') ? -1 : 1;
      final digits = offsetPart.replaceAll(RegExp(r'[^0-9]'), '');
      if (digits.length >= 4) {
        offsetHours = sign * int.parse(digits.substring(0, 2));
        offsetMinutes = sign * int.parse(digits.substring(2, 4));
      }
    }

    return DateTime.utc(year, month, day, hour, minute, second)
        .subtract(Duration(hours: offsetHours, minutes: offsetMinutes))
        .toLocal();
  }

  List<EpgProgram> _cached(String id) =>
      _withNameEvent(id, _full[id] ?? _soonOf(id) ?? const []);

  EpgProgram? getCurrentProgram(String channelId) {
    final list = _cached(normalizeEpgId(channelId));
    final now = DateTime.now();
    for (final p in list) {
      if (p.isNowPlaying(now)) return p;
    }
    return null;
  }

  EpgProgram? getNextProgram(String channelId) {
    final list = _cached(normalizeEpgId(channelId));
    final now = DateTime.now();
    for (final p in list) {
      if (p.start.isAfter(now)) return p;
    }
    return null;
  }

  /// Programmes starting between [from] and [to] whose title contains any
  /// of [terms] — see [EpgDatabase.programmesStartingWithTitle]. Channel ids
  /// come back normalized (see [normalizeEpgId]).
  Future<List<EpgProgram>> findProgrammesByTitle(
      DateTime from, DateTime to, List<String> terms) async {
    try {
      final rows = await _db.programmesStartingWithTitle(
          from.millisecondsSinceEpoch, to.millisecondsSinceEpoch, terms);
      return rows.map(_toProgram).toList();
    } catch (e) {
      debugPrint('EpgService: title search failed: $e');
      return const [];
    }
  }

  /// [channelId]'s programmes that haven't started yet, read from the
  /// database (not the Timeline's lazy cache, which may not hold this row):
  /// series recording looks for the next airings here. Same clean
  /// timeline as the guide ([_untangle]), so the start times match.
  Future<List<EpgProgram>> upcomingPrograms(String channelId) async {
    final id = normalizeEpgId(channelId);
    try {
      final now = DateTime.now().millisecondsSinceEpoch;
      final rows = await _db.programmesFor([id], now);
      return [
        for (final p in _untangle(rows[id] ?? const []))
          if (p.start.millisecondsSinceEpoch > now) p
      ];
    } catch (e) {
      debugPrint('EpgService: upcoming programmes failed: $e');
      return const [];
    }
  }

  DateTime? _coverageStamp;
  final Map<int, Future<int>> _airingCounts = {};

  /// How much of the guide reaches [at]: channels with a programme on then,
  /// over channels with one on now (0 = none, about 1 = as well covered as
  /// today), or null without a guide. Sports Trak uses it to tell "your
  /// guide doesn't reach this game yet" apart from "nothing names this
  /// game". Not the guide's latest end: a few channels listed a week ahead
  /// made a provider's 2-day guide look like it reached Friday (owner,
  /// 2026-10-21). Counts are per hour and kept until the next refresh.
  Future<double?> guideCoverageAt(DateTime at) async {
    if (_coverageStamp != lastUpdated) {
      _coverageStamp = lastUpdated;
      _airingCounts.clear();
    }
    Future<int> airing(DateTime t) {
      final hour = t.millisecondsSinceEpoch ~/ Duration.millisecondsPerHour;
      return _airingCounts[hour] ??=
          _db.countAiringAt(hour * Duration.millisecondsPerHour);
    }

    try {
      final now = await airing(DateTime.now());
      if (now == 0) return null;
      return await airing(at) / now;
    } catch (e) {
      debugPrint('EpgService: guide coverage failed: $e');
      _airingCounts.clear();
      return null;
    }
  }

  /// [getPrograms] limited to programmes overlapping [from]..[to] — the
  /// catch-up guide's view of the past. Same lazy loading.
  List<EpgProgram> programsBetween(
          String channelId, DateTime from, DateTime to) =>
      [
        for (final p in getPrograms(channelId))
          if (p.stop.isAfter(from) && p.start.isBefore(to)) p
      ];

  /// Whether [channelId] has any programme that hasn't ended — without
  /// loading its rows.
  bool hasPrograms(String channelId) =>
      _withData.contains(normalizeEpgId(channelId));

  /// Every stored programme for [channelId], ordered by start. Served from
  /// memory when loaded; otherwise queues a batched database load (every
  /// channel requested in the same frame shares one query) and returns the
  /// preloaded next-few-hours slice meanwhile — [guideRowsLoaded] ticks when
  /// the full rows arrive. Safe to call from `build`: the load and its
  /// notification always happen after the current frame.
  List<EpgProgram> getPrograms(String channelId) {
    // Catch-up channels known now (live lists load after launch): rows in
    // memory were cut at 2 h of past, so they all load again.
    if (_readCatchupDaysIfStale()) {
      _full.clear();
      debugPrint('EpgService: catch-up channels: ${_catchupDays.length}');
    }
    final id = normalizeEpgId(channelId);
    final full = _full[id];
    if (full != null) return _withNameEvent(id, full);
    // Before the launch slice is in, [_withData] knows nothing: every row
    // asks (its own query is quick; the slice took 13+ s on the Homatics).
    if (_sliceReady &&
        !_withData.contains(id) &&
        !_catchupDays.containsKey(id)) {
      return _withNameEvent(id, _soonOf(id) ?? const []);
    }
    if (!_inFlightLoads.contains(id)) {
      _pendingLoads.add(id);
      if (!_loadScheduled) {
        _loadScheduled = true;
        Timer.run(_loadPending);
      }
    }
    return _withNameEvent(id, _soonOf(id) ?? const []);
  }

  Future<void> _loadPending() async {
    _loadScheduled = false;
    if (_pendingLoads.isEmpty) return;
    final ids = _pendingLoads.toList();
    _pendingLoads.clear();
    _inFlightLoads.addAll(ids);
    final epoch = _cacheEpoch;
    try {
      final now = DateTime.now();
      var since = now.subtract(AppConstants.epgPastRetention);
      for (final id in ids) {
        final days = _catchupDays[id];
        if (days == null) continue;
        final own = now.subtract(Duration(days: days));
        if (own.isBefore(since)) since = own;
      }
      final rows = await _db.programmesFor(ids, since.millisecondsSinceEpoch);
      if (epoch != _cacheEpoch) return;
      if (_full.length + ids.length > _fullCacheLimit) _full.clear();
      for (final id in ids) {
        // One query for the batch reaches the oldest catch-up horizon;
        // channels without catch-up still only show their usual past.
        final minStop = _minStopMsFor(id, now);
        _full[id] = _untangle([
          for (final r in rows[id] ?? const <EpgRow>[])
            if (r.stopMs > minStop) r
        ]);
      }
      // Not notifyListeners(): TvHomeScreen watches this whole service, and
      // rebuilding all of it for every guide row scrolled into view would
      // jank a weak box. Only the Timeline listens to this.
      guideRowsLoaded.value++;
    } catch (e) {
      debugPrint('EpgService: guide load failed: $e');
    } finally {
      _inFlightLoads.removeAll(ids);
    }
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    _retryTimer?.cancel();
    _soonTimer?.cancel();
    guideRowsLoaded.dispose();
    super.dispose();
  }
}

/// [EpgService._unxz]'s unpacking, file to file (runs on a background
/// isolate). False when the file isn't a whole XZ stream: the decoder says
/// so, or (a cut download) reads past the end and throws a RangeError.
bool _unxzFile(String from, String to) {
  final input = InputFileStream(from);
  final output = OutputFileStream(to);
  try {
    return XZDecoder().decodeStream(input, output);
  } catch (_) {
    return false;
  } finally {
    output.closeSync();
    input.closeSync();
  }
}
