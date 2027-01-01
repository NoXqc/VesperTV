// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../models/archive_models.dart';
import '../models/channel.dart';
import '../models/xtream_series.dart';
import '../utils/adult_groups.dart';
import '../utils/constants.dart';
import '../utils/title_search.dart';
import 'archive_service.dart';
import 'browse_history.dart';
import 'for_you.dart';
import 'gone_series.dart';
import 'on_demand_lists.dart';
import 'playback_service.dart';
import 'playlist_manager.dart';
import 'storage_service.dart';
import 'tracker_api.dart';
import 'tracker_sync.dart';
import 'vesper_ai/watch_list.dart';

/// A suggested title, with the playlist's own copy to open.
class ForYouCard {
  const ForYouCard(this.meta, {this.movie, this.show});
  final ArchiveMeta meta;
  final Channel? movie;
  final XtreamSeries? show;

  String get id => movie?.id ?? show!.id;
}

/// The suggestions a screen draws.
class ForYouCards {
  const ForYouCards(
      {this.picks = const [],
      this.becauseOf,
      this.becauseAt,
      this.because = const []});

  /// "Recommended for you".
  final List<ForYouCard> picks;

  /// "Because you watched [becauseOf]".
  final String? becauseOf;
  final DateTime? becauseAt;
  final List<ForYouCard> because;

  bool get isEmpty => picks.isEmpty && because.isEmpty;
}

/// The profile in use and its suggestions ([ForYou]): what it watched,
/// starred and listed, here, in the Media Hub and on its Trakt / Simkl; and
/// its rows, ready to draw.
class ForYouViewer implements HubSuggestions {
  ForYouViewer({
    required this.playlist,
    required this.storage,
    required this.playback,
    this.archive,
    @visibleForTesting this.debugPlaylistIds,
  });

  final PlaylistManager playlist;
  final StorageService storage;
  final PlaybackService playback;
  final ArchiveService? archive;
  final List<String>? debugPlaylistIds;

  ForYou get _lists => playlist.forYou;

  /// The switch is on, and there is something to ask.
  static bool on(StorageService storage) =>
      ForYou.available && storage.getForYou();

  static String _kind(ArchiveType type) =>
      type == ArchiveType.movie ? 'vod' : 'series';

  /// The playlists the profile sees whose titles are in the catalog database.
  List<String> get _playlistIds {
    final shown = {for (final p in playlist.shownProfiles) p.id};
    return [
      for (final id in debugPlaylistIds ?? playlist.catalogPlaylistIds)
        if (shown.contains(id)) id
    ];
  }

  // ---- The rows ------------------------------------------------------------

  /// [type]'s rows as they are kept, for the profile in use.
  ForYouTitles titles(ArchiveType type) {
    if (!on(storage)) return const ForYouTitles();
    final sees = playlist.onDemandSees(_kind(type));
    final played = _played();
    Set<String>? others;
    return _lists.rowsOf(
      storage.getActiveViewerId(),
      type,
      sees: (copy) => sees(copy.playlistId, copy.group),
      seen: (copy) =>
          played.contains(copy.id) || storage.isFullyWatched(copy.id),
      known: (ref) =>
          // An account's history is not here to look at.
          ref.startsWith(_trackerRef) ||
          played.contains(ref) ||
          (others ??= _otherRefs()).contains(ref),
      refused: storage.getForYouNot().toSet(),
    );
  }

  /// The Media Hub's history, the watch list and the favourites.
  Set<String> _otherRefs() => {
        for (final t in _hubHistory()) '$_hubRef${t.meta.id}',
        for (final i in WatchList.instance.load(storage))
          i.hub != null
              ? '$_hubRef${i.hub!.meta.id}'
              : (i.channel?.id ?? i.series!.id),
        for (final c in playlist.favoriteMovies) c.id,
        for (final s in playlist.favoriteSeries) s.id,
      };

  /// [titles] with the playlists' own movies and shows read for them; one
  /// that is gone since stays out.
  Future<ForYouCards> cards(ArchiveType type) async {
    await _lists.load(storage.getActiveViewerId(), type);
    final rows = titles(type);
    final ids = [
      for (final t in [...rows.picks, ...rows.because])
        // The first ones: a title can be in a playlist ten times.
        ...t.copies.take(4).map((c) => c.id)
    ];
    if (ids.isEmpty) return const ForYouCards();
    final found = <String, Object>{};
    // Older boxes' SQLite takes 999 ids in one question.
    for (var i = 0; i < ids.length; i += 400) {
      final some = ids.sublist(i, math.min(i + 400, ids.length));
      if (type == ArchiveType.movie) {
        for (final c in await playlist.visibleVodByIds(some)) {
          found[c.id] = c;
        }
      } else {
        for (final s in (await playlist.seriesByIds(some)).values) {
          if (!GoneSeries.has(s.id) && playlist.canSeeShow(s)) found[s.id] = s;
        }
      }
    }
    List<ForYouCard> read(List<OnDemandTitle> titles) => [
          for (final t in titles)
            if (t.copies.take(4).map((c) => found[c.id]).nonNulls.firstOrNull
                case final o?)
              ForYouCard(t.meta,
                  movie: o is Channel ? o : null,
                  show: o is XtreamSeries ? o : null)
        ];
    return ForYouCards(
        picks: read(rows.picks),
        becauseOf: rows.becauseOf,
        becauseAt: rows.becauseAt,
        because: read(rows.because));
  }

  /// Hold OK > Not interested: [imdb] never comes back.
  Future<void> refuse(String imdb) => storage.addForYouNot(imdb);

  // ---- In the Media Hub ----------------------------------------------------

  /// The Media Hub shows the rows too ([ArchiveService.suggests]).
  bool get _hub => archive?.suggests ?? false;

  final _hubKept = <ArchiveType, (Object, ForYouHubTitles)>{};

  /// Asked for at every build of the Media Hub: worked out again only when
  /// something it comes from changed.
  @override
  ForYouHubTitles hubTitles(ArchiveType type) {
    if (!on(storage) || !_hub) return const ForYouHubTitles();
    final recent = playback.recentlyPlayed;
    final from = (
      storage.viewerGeneration,
      _lists.version,
      storage.getArchiveHistoryJson(),
      storage.getForYouNot().length,
      recent.length,
      recent.firstOrNull?.id,
    );
    if (_hubKept[type] case (final had, final titles) when had == from) {
      return titles;
    }
    final inHub = {
      for (final t in _hubHistory())
        if (t.meta.imdb case final imdb?) imdb,
    };
    final played = _played();
    Set<String>? others;
    final titles = _lists.hubRowsOf(
      storage.getActiveViewerId(),
      type,
      seen: (imdb) =>
          inHub.contains(imdb) ||
          storage.isFullyWatched(ArchiveService.channelId(
              ArchiveService.suggestedSource, imdb,
              episode: false)),
      seenCopy: (copy) =>
          played.contains(copy.id) || storage.isFullyWatched(copy.id),
      known: (ref) =>
          ref.startsWith(_trackerRef) ||
          played.contains(ref) ||
          (others ??= _otherRefs()).contains(ref),
      refused: storage.getForYouNot().toSet(),
    );
    _hubKept[type] = (from, titles);
    return titles;
  }

  @override
  void hubMarked() => _lists.redraw();

  @override
  Future<void> hubRefuse(String imdb) async {
    await refuse(imdb);
    hubMarked();
  }

  @override
  Future<void> hubOpened() async {
    for (final type in [ArchiveType.movie, ArchiveType.series]) {
      await _lists.load(storage.getActiveViewerId(), type);
    }
    await refresh();
  }

  /// The playlists' movies, episodes and shows in the history.
  Set<String> _played() => {
        for (final c in playback.recentlyPlayed)
          if (!c.isLive) ...[c.id, if (_showId(c) case final id?) id]
      };

  /// The switch: off, what was worked out from the history goes at once.
  Future<void> setOn(bool on) async {
    if (on) return refresh(force: true);
    await _lists.forget(storage.getActiveViewerId());
  }

  /// The refused titles changed elsewhere (Settings): the rows are drawn again.
  void changed() => _lists.redraw();

  // ---- Made in the background ----------------------------------------------

  /// Makes both tabs' rows again when they are due ([ForYou.refresh]).
  Future<void> refresh({bool force = false}) async {
    if (!on(storage)) return;
    final viewer = storage.getActiveViewerId();
    final ids = _playlistIds;
    final hub = _hub;
    if (ids.isEmpty && !hub) return;
    // Home asks at every load of its rows: what was watched is only read
    // again after a while (the rows themselves far less often).
    final now = DateTime.now();
    if (!force &&
        _lookedAt[viewer] != null &&
        now.difference(_lookedAt[viewer]!) < ForYou.againWhenEmpty) {
      return;
    }
    _lookedAt[viewer] = now;
    for (final type in [ArchiveType.movie, ArchiveType.series]) {
      await _lists.load(viewer, type);
    }
    if (!_tidied) {
      _tidied = true;
      await _lists.keepOnly([
        AppConstants.mainViewerId,
        for (final p in storage.getViewerProfiles()) p.id
      ]);
    }
    final trackers = await _trackers();
    for (final type in [ArchiveType.movie, ArchiveType.series]) {
      final acts = await actsOf(type, trackers);
      // Another profile came up meanwhile: what was read isn't all its own.
      if (storage.getActiveViewerId() != viewer) return;
      await _lists.refresh(viewer, type, ids, acts,
          hub: hub,
          force: force,
          watched: trackers == null
              ? const {}
              : type == ArchiveType.movie
                  ? trackers.movies
                  : trackers.episodes.keys.toSet());
    }
  }

  static bool _tidied = false;
  static final _lookedAt = <String, DateTime>{};

  @visibleForTesting
  static void debugForget() => _lookedAt.clear();

  Future<TrackerHistory?> _trackers() async {
    try {
      return await TrackerSync.instance
          .history()
          .timeout(const Duration(seconds: 15));
    } catch (e) {
      debugPrint('ForYou: no Trakt / Simkl history ($e)');
      return null;
    }
  }

  static const _hubRef = 'hub:', _trackerRef = 'tracker:';

  /// The show an episode of the history belongs to, as the catalog has it.
  static String? _showId(Channel c) => c.seriesId == null
      ? null
      : XtreamSeries(
              seriesId: c.seriesId!,
              playlistId: c.playlistId,
              name: '',
              categoryId: '')
          .id;

  List<({ArchiveSource source, ArchiveMeta meta})> _hubHistory() {
    try {
      return archive?.recentlyWatched() ?? const [];
    } catch (_) {
      return const [];
    }
  }

  static final _episode = RegExp(r'[\s\-|:.]*S\d{1,3}\s*[. ]?E\d{1,4}.*$',
      caseSensitive: false);

  /// Everything the profile did with its movies, or its shows. Titles of
  /// adult groups are never looked at, nor asked about.
  @visibleForTesting
  Future<List<ForYouAct>> actsOf(
      ArchiveType type, TrackerHistory? trackers) async {
    final movies = type == ArchiveType.movie;
    final playedAt = storage.getPlayedAt();
    DateTime? when(String id) => playedAt[id] == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(playedAt[id]!);
    final acts = <ForYouAct>[];

    // Played from the playlists.
    final recent = playback.recentlyPlayed;
    final history = await loadBrowseHistory(playlist, recent,
        movies ? BrowseHistoryKind.movies : BrowseHistoryKind.shows);
    final catalog = <String, Channel>{
      if (movies)
        for (final c in await playlist
            .visibleVodByIds([for (final e in history) e.channel.id]))
          c.id: c,
    };
    for (final e in history) {
      final c = e.channel;
      if (movies) {
        final known = catalog[c.id] ?? c;
        if (isAdultGroupName(c.group) || isAdultGroupName(known.group)) {
          continue;
        }
        acts.add(ForYouAct(ForYouSignal.played,
            ref: c.id,
            name: known.name,
            year: known.knownYear,
            tmdb: known.tmdbId,
            imdb: known.imdbId,
            at: when(c.id),
            fraction: storage.getWatchedFraction(c.id)));
        continue;
      }
      final show = e.show;
      if (isAdultGroupName(c.group) ||
          isAdultGroupName(show?.categoryId ?? '')) {
        continue;
      }
      final episodes = show == null
          ? [c]
          : [
              for (final r in recent)
                if (!r.isLive &&
                    r.seriesId == c.seriesId &&
                    r.playlistId == c.playlistId)
                  r
            ];
      double? most;
      var watched = 0;
      for (final x in episodes) {
        final f = storage.getWatchedFraction(x.id);
        if (f == null) continue;
        most = math.max(most ?? 0, f);
        if (f >= 0.5) watched++;
      }
      acts.add(ForYouAct(ForYouSignal.played,
          ref: show?.id ?? c.id,
          name: show?.name ??
              c.seriesName ??
              c.name.replaceFirst(_episode, '').trim(),
          year: show?.knownYear,
          tmdb: show?.tmdbId,
          at: when(c.id),
          fraction: most,
          episodes: math.max(1, watched)));
    }

    // Played in the Media Hub.
    for (final t in _hubHistory()) {
      final meta = t.meta;
      if (meta.type != type) continue;
      var ids = [ArchiveService.channelId(t.source, meta.id, episode: false)];
      if (!movies) {
        ids = [
          for (final v in meta.videos)
            ArchiveService.channelId(t.source, v.id, episode: true)
        ];
      }
      double? most;
      var watched = 0;
      DateTime? last;
      for (final id in ids) {
        final f = storage.getWatchedFraction(id);
        if (f != null) {
          most = math.max(most ?? 0, f);
          if (f >= 0.5) watched++;
        }
        final at = when(id);
        if (at != null && (last == null || at.isAfter(last))) last = at;
      }
      acts.add(ForYouAct(ForYouSignal.played,
          ref: '$_hubRef${meta.id}',
          name: meta.name,
          year: int.tryParse((meta.year ?? '').split(RegExp('[-–]')).first),
          imdb: meta.imdb,
          at: last,
          fraction: most,
          episodes: math.max(1, watched)));
    }

    // Watched anywhere, says the profile's Trakt / Simkl.
    final log = <String, ForYouAct>{};
    final since = DateTime.now().subtract(const Duration(days: 180));
    for (final w in trackers?.watchedLog ?? const <TrackerWatched>[]) {
      if (w.at.isBefore(since)) break;
      if (w.isEpisode == movies) continue;
      final key = TitleSearch.key(w.title);
      final had = log[key];
      if (had == null && log.length >= 40) continue;
      log[key] = ForYouAct(ForYouSignal.tracker,
          ref: '$_trackerRef$key',
          name: w.title,
          year: int.tryParse(w.year ?? ''),
          // Newest first: the first one seen is the last one watched.
          at: had?.at ?? w.at,
          fraction: 1,
          episodes: (had?.episodes ?? 0) + 1);
    }
    acts.addAll(log.values);

    // Starred.
    await playlist.ensureFavoriteCatalogLoaded();
    if (movies) {
      for (final c in playlist.favoriteMovies) {
        if (isAdultGroupName(c.group)) continue;
        acts.add(ForYouAct(ForYouSignal.favourite,
            ref: c.id,
            name: c.name,
            year: c.knownYear,
            tmdb: c.tmdbId,
            imdb: c.imdbId));
      }
    } else {
      for (final s in playlist.favoriteSeries) {
        if (isAdultGroupName(s.categoryId)) continue;
        acts.add(ForYouAct(ForYouSignal.favourite,
            ref: s.id, name: s.name, year: s.knownYear, tmdb: s.tmdbId));
      }
    }

    // On the watch list.
    for (final i in WatchList.instance.load(storage)) {
      if (i.isShow == movies || (i.channel?.isLive ?? false)) continue;
      final c = i.channel, s = i.series, h = i.hub;
      if (isAdultGroupName(c?.group ?? s?.categoryId ?? '')) continue;
      acts.add(ForYouAct(
          i.isDone ? ForYouSignal.done : ForYouSignal.watchList,
          ref: h != null ? '$_hubRef${h.meta.id}' : (c?.id ?? s!.id),
          name: i.title,
          year: c?.knownYear ??
              s?.knownYear ??
              int.tryParse((h?.meta.year ?? '').split(RegExp('[-–]')).first),
          tmdb: c?.tmdbId ?? s?.tmdbId,
          imdb: c?.imdbId ?? h?.meta.imdb,
          at: i.done ?? i.added));
    }
    return acts;
  }
}
