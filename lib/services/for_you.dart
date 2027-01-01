// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:convert';
import 'dart:io' show Directory, File;
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../l10n/l10n.dart';
import '../models/archive_models.dart';
import '../utils/title_search.dart';
import 'catalog_database.dart';
import 'hub_digital_releases.dart';
import 'on_demand_lists.dart';
import 'on_demand_match.dart';
import 'search_title_groups.dart';
import 'tracker_api.dart';

/// What a viewer did with a title.
enum ForYouSignal { played, tracker, favourite, watchList, done }

/// One thing the viewer did with one title: the taste [ForYou] reads.
class ForYouAct {
  const ForYouAct(
    this.signal, {
    required this.ref,
    required this.name,
    this.year,
    this.tmdb,
    this.imdb,
    this.at,
    this.fraction,
    this.episodes = 1,
  });

  final ForYouSignal signal;

  /// What it is here: a movie's or show's id in the playlists (never offered
  /// again then), or a made-up one for the Media Hub and Trakt / Simkl.
  final String ref;

  /// As the playlist writes it ("4K-EN - Dune: Part Two (2024)").
  final String name;
  final int? year;
  final String? tmdb, imdb;

  /// When; null = not known.
  final DateTime? at;

  /// How much of it was watched; null = not known.
  final double? fraction;

  /// Shows: how many of its episodes the history holds.
  final int episodes;
}

/// A title the suggestions start from.
class ForYouSeed {
  ForYouSeed(this.key, this.title, this.year);

  /// The folded title: the same film in two playlists is one seed.
  final String key;
  final String title;
  int? year;
  String? tmdb, imdb;
  final refs = <String>{};
  DateTime? at;

  /// How much it says about the viewer; below zero = given up early.
  double weight = 0;

  /// Watched past the middle: it can name a "Because you watched" row.
  bool watched = false;
}

/// A type's rows for one viewer.
class ForYouTitles {
  const ForYouTitles(
      {this.picks = const [],
      this.becauseOf,
      this.becauseAt,
      this.because = const []});

  /// "Recommended for you", the best first.
  final List<OnDemandTitle> picks;

  /// "Because you watched [becauseOf]", and when that was.
  final String? becauseOf;
  final DateTime? becauseAt;
  final List<OnDemandTitle> because;
}

/// The same in the Media Hub: titles for its own sources, no copy needed.
class ForYouHubTitles {
  const ForYouHubTitles(
      {this.picks = const [], this.becauseOf, this.because = const []});

  final List<ArchiveMeta> picks;
  final String? becauseOf;
  final List<ArchiveMeta> because;
}

/// "Recommended for you" and "Because you watched X" on Movies, TV Shows and
/// Home, and in the Media Hub (Kal-el23 and the owner, 2026-12-14; asked again
/// 2027-01-01: "AI recommendations on the IPTV side ... learn your viewing
/// habits"): films and shows of the viewer's own playlists (the Media Hub: any
/// film or show that is out), picked from what this profile watched, starred
/// and put on its watch list.
///
/// No AI and no key. Trakt's public "related" list of each title the viewer
/// liked (read with the app's own client id, like On Demand's lists) says what
/// people who liked it like too; a title several of them name comes first. The
/// history never leaves the device: Trakt is asked about single titles, with
/// nothing that says who asks.
///
/// Made in the background at most a few times a day ([refresh]) and kept in a
/// file per profile, so the rows are there at once. Nothing is decided for the
/// viewer there: what they may see (hidden and locked groups, a kids profile)
/// and what they watched since is checked when a row is drawn ([rowsOf]).
class ForYou extends ChangeNotifier {
  ForYou(this._catalog,
      {http.Client? client, Future<Directory> Function()? folder})
      : _client = client ?? http.Client(),
        _folder = folder ?? getApplicationSupportDirectory;

  final CatalogDatabase _catalog;
  final http.Client _client;
  final Future<Directory> Function() _folder;

  static bool get available => TrackerApi.isConfigured(TrackerKind.trakt);

  /// Titles asked about, and titles given up early that count against.
  static const maxSeeds = 14, maxAgainst = 4;

  /// A row with fewer titles isn't shown.
  static const minTitles = 4;
  static const maxRow = 40, maxBecause = 20;

  /// "Recommended for you" keeps its best before "Because you watched" picks.
  static const firstPicks = 10;

  /// Titles kept, so that hiding a group or watching some leaves enough.
  static const _keep = 120, _keepBecause = 30, _becauseSeeds = 4;

  /// A title's related list is asked again after this.
  static const relatedFor = Duration(days: 14);

  /// Something else was watched: made again at most this often (the whole
  /// catalog is read each time).
  static const againAfter = Duration(hours: 6);

  /// The same, while there is nothing to show yet.
  static const againWhenEmpty = Duration(minutes: 5);
  static const retryAfter = Duration(minutes: 10);

  /// The Media Hub: a film this fresh in theatres has nothing to play yet.
  static const inTheatres = Duration(days: 45);

  final _kept = <String, _Kept>{};
  final _read = <String, Future<void>>{};
  final _running = <String, Future<void>>{};
  final _failedAt = <String, DateTime>{};

  static String _slot(String viewer, ArchiveType type) =>
      '${viewer.replaceAll(RegExp('[^A-Za-z0-9_-]'), '')}_${type.wire}';

  Future<File> _file(String slot) async =>
      File('${(await _folder()).path}/for_you_$slot.json');

  /// The rows kept from the last time.
  Future<void> load(String viewer, ArchiveType type) {
    final slot = _slot(viewer, type);
    return _read[slot] ??= () async {
      try {
        final file = await _file(slot);
        if (!await file.exists()) return;
        final kept = await compute(_decode, await file.readAsString());
        if (kept == null || _kept[slot] != null) return;
        _kept[slot] = kept;
        notifyListeners();
      } catch (e) {
        debugPrint('ForYou: $slot not read ($e)');
      }
    }();
  }

  /// The rows of [viewer]: titles with a copy [sees] allows, none [seen]
  /// (watched since) nor [refused] (Not interested, by IMDb id). [known]: a
  /// [ForYouAct.ref] the history still holds; one that was cleared names
  /// nothing any more.
  ForYouTitles rowsOf(
    String viewer,
    ArchiveType type, {
    required bool Function(OnDemandCopy copy) sees,
    required bool Function(OnDemandCopy copy) seen,
    required bool Function(String ref) known,
    Set<String> refused = const {},
  }) {
    final kept = _kept[_slot(viewer, type)];
    if (kept == null || !kept.refs.any(known)) return const ForYouTitles();
    final cards = <int, OnDemandTitle?>{};
    OnDemandTitle? card(int i) => cards.putIfAbsent(i, () {
          final t = kept.titles[i];
          final copies = kept.copies[i] ?? const <OnDemandCopy>[];
          if (refused.contains('${t['i']}') || copies.any(seen)) return null;
          final shown = [
            for (final c in copies)
              if (sees(c)) c
          ];
          return shown.isEmpty
              ? null
              : OnDemandTitle(metaOfListed(t, type), shown);
        });
    final (:picks, :of, :because) = _choose(
        kept, kept.order, (b) => b.order, (i) => card(i) != null, known);
    return ForYouTitles(
      picks: [for (final i in picks) card(i)!],
      becauseOf: of?.title,
      becauseAt: of?.at,
      because: [for (final i in because) card(i)!],
    );
  }

  /// The Media Hub's rows of [viewer]: any title, in a playlist or not (its
  /// sources play it). [seen]: an IMDb id watched in the Media Hub since;
  /// [seenCopy]: the same in a playlist. The rest as [rowsOf].
  ForYouHubTitles hubRowsOf(
    String viewer,
    ArchiveType type, {
    required bool Function(String imdb) seen,
    required bool Function(OnDemandCopy copy) seenCopy,
    required bool Function(String ref) known,
    Set<String> refused = const {},
  }) {
    final kept = _kept[_slot(viewer, type)];
    if (kept == null || !kept.refs.any(known)) return const ForYouHubTitles();
    final shown = <int, bool>{};
    bool shows(int i) => shown.putIfAbsent(i, () {
          final imdb = '${kept.titles[i]['i']}';
          return !refused.contains(imdb) &&
              !seen(imdb) &&
              !(kept.copies[i] ?? const <OnDemandCopy>[]).any(seenCopy);
        });
    final (:picks, :of, :because) =
        _choose(kept, kept.hub, (b) => b.hub, shows, known);
    return ForYouHubTitles(
      picks: [for (final i in picks) metaOfListed(kept.titles[i], type)],
      becauseOf: of?.title,
      because: [for (final i in because) metaOfListed(kept.titles[i], type)],
    );
  }

  /// What the two rows show of [order] and of the titles [like] each seed.
  static ({List<int> picks, _Because? of, List<int> because}) _choose(
      _Kept kept,
      List<int> order,
      List<int> Function(_Because) like,
      bool Function(int) shows,
      bool Function(String ref) known) {
    final best = [
      if (kept.seeds > 1)
        for (final i in order)
          if (shows(i)) i
    ];
    final first = best.take(firstPicks).toSet();
    _Because? of;
    var because = const <int>[];
    for (final b in kept.because) {
      if (!b.refs.any(known)) continue;
      final left = [
        for (final i in like(b))
          if (!first.contains(i) && shows(i)) i
      ];
      if (left.length < minTitles) continue;
      of = b;
      because = left.take(maxBecause).toList();
      break;
    }
    final taken = because.toSet();
    final picks = [
      for (final i in best)
        if (!taken.contains(i)) i
    ];
    return (
      picks: picks.length < minTitles ? const [] : picks.take(maxRow).toList(),
      of: of,
      because: because,
    );
  }

  /// Makes [viewer]'s rows again when they are due: a new day, another
  /// playlist or language, a content update, or something else watched
  /// ([againAfter]). [watched]: IMDb / TMDB keys ([TrackerHistory.keys]) the
  /// viewer's Trakt / Simkl says were watched. [hub]: the Media Hub shows them
  /// too: made without a playlist as well. Never throws.
  Future<void> refresh(String viewer, ArchiveType type,
      List<String> playlistIds, List<ForYouAct> acts,
      {Set<String> watched = const {},
      bool hub = false,
      bool force = false,
      DateTime? at}) {
    final slot = _slot(viewer, type);
    if (_running[slot] case final running?) return running;
    if (!available || (playlistIds.isEmpty && !hub)) return Future.value();
    late final Future<void> job;
    job = _refresh(slot, type, [...playlistIds]..sort(), acts, watched,
            hub: hub, force: force, now: at ?? DateTime.now())
        .catchError((Object e) {
      _failedAt[slot] = DateTime.now();
      debugPrint('ForYou: $slot failed ($e)');
    }).whenComplete(() {
      if (identical(_running[slot], job)) _running.remove(slot);
    });
    return _running[slot] = job;
  }

  Future<void> _refresh(String slot, ArchiveType type, List<String> playlistIds,
      List<ForYouAct> acts, Set<String> watched,
      {required bool hub, required bool force, required DateTime now}) async {
    await (_read[slot] ?? _loadSlot(slot));
    if (_failedAt[slot] case final at?
        when !force && DateTime.now().difference(at) < retryAfter) {
      return;
    }
    // A content update is writing: its titles come with the next look.
    if (_catalog.bulkWriting) return;
    final all = seedsOf(acts, now);
    final liked = all.where((s) => s.weight > 0).take(maxSeeds).toList();
    final against = all.reversed
        .where((s) => s.weight < 0)
        .take(maxAgainst)
        .toList();
    final old = _kept[slot];
    final day = HubDigitalReleases.dayOf(now);
    final from = '${L10n.code}|${playlistIds.join(',')}${hub ? '|hub' : ''}';
    final sig = [for (final s in liked) s.key].join(',');
    final mark = playlistIds.isEmpty
        ? '0:'
        : await _catalog.titlesMark(playlistIds,
            series: type == ArchiveType.series);
    final noTitles = mark.startsWith('0:');
    if (noTitles && !hub) return;
    if (!force && old != null && old.from == from && old.day == day) {
      if (old.mark == mark && old.sig == sig) return;
      // The first titles say the most: no half day before the second one
      // counts.
      final wait = old.order.isEmpty || (old.seeds < 5 && old.sig != sig)
          ? againWhenEmpty
          : againAfter;
      if (now.difference(old.at) < wait) return;
    }
    final watch = Stopwatch()..start();

    // What each of them is like: from the last time, else from Trakt.
    final titles = <String, Map<String, dynamic>>{};
    final related = <String, _Related>{};
    final asked = [...liked, ...against];
    final missing = <ForYouSeed>[];
    for (final s in asked) {
      final had = old?.related[s.key];
      if (had == null || now.difference(had.at) > relatedFor) {
        missing.add(s);
        continue;
      }
      related[s.key] = had;
      for (final id in had.ids) {
        if (old!.byId[id] case final i?) titles[id] = old.titles[i];
      }
    }
    var next = 0, failed = 0;
    Future<void> worker() async {
      while (next < missing.length) {
        final s = missing[next++];
        try {
          final found = await _relatedTo(type, s);
          for (final t in found.titles) {
            titles['${t['i']}'] = t;
          }
          related[s.key] = _Related(
              found.imdb, now, [for (final t in found.titles) '${t['i']}']);
        } catch (e) {
          failed++;
          // The last answer, however old, is better than none.
          if (old?.related[s.key] case final had?) {
            related[s.key] = had;
            for (final id in had.ids) {
              if (old!.byId[id] case final i?) {
                titles.putIfAbsent(id, () => old.titles[i]);
              }
            }
          }
          debugPrint('ForYou: $slot a title failed ($e)');
        }
      }
    }

    await Future.wait([for (var i = 0; i < 3; i++) worker()]);
    if (missing.isNotEmpty && failed == missing.length && related.isEmpty) {
      throw StateError('no answer');
    }
    final fetched = watch.elapsedMilliseconds;

    // What they already know stays out: the titles themselves, and what
    // their Trakt / Simkl says.
    final keys = {for (final s in all) s.key: s.year};
    final known = {
      for (final s in all) ...[
        if (s.imdb != null) 'imdb:${s.imdb}',
        if (s.tmdb != null) 'tmdb:${s.tmdb}',
      ],
      for (final r in related.values)
        if (r.imdb.isNotEmpty) 'imdb:${r.imdb}',
      ...watched,
    };
    bool isKnown(Map<String, dynamic> t) {
      if (TrackerHistory.keys(imdb: '${t['i']}', tmdb: t['t'] as String?)
          .any(known.contains)) {
        return true;
      }
      for (final name in [t['n'], t['o']]) {
        final key = TitleSearch.key('${name ?? ''}');
        if (key.isEmpty || !keys.containsKey(key)) continue;
        final year = keys[key], own = t['y'] as int?;
        if (year == null || own == null || (year - own).abs() <= 1) return true;
      }
      return false;
    }

    final wanted = [
      for (final t in titles.values)
        if (!isKnown(t)) t
    ];
    final copies = wanted.isEmpty || noTitles
        ? [for (final _ in wanted) const <OnDemandCopy>[]]
        : await copiesInCatalog(_catalog, type, playlistIds, wanted);
    final refs = {for (final s in all) ...s.refs};
    final here = <String, List<OnDemandCopy>>{};
    // The Media Hub: whatever is out, in a playlist or not.
    final anywhere = <String, Map<String, dynamic>>{};
    for (final (i, t) in wanted.indexed) {
      if (copies[i].any((c) => refs.contains(c.id))) continue;
      final id = '${t['i']}';
      if (copies[i].isNotEmpty) here[id] = copies[i];
      if (hub && _isOut(t, type, now)) anywhere[id] = t;
    }
    final byLiked = [
      for (final s in liked)
        if (related[s.key] case final r?) (s, r.ids)
    ];
    final byAgainst = [
      for (final s in against)
        if (related[s.key] case final r?) (s, r.ids)
    ];
    List<String> best(Map<String, Map<String, dynamic>> of) => rank(
            liked: byLiked, against: byAgainst, titles: of, year: now.year)
        .take(_keep)
        .toList();
    final ranked = best({for (final id in here.keys) id: titles[id]!});
    final rankedHub = best(anywhere);

    final order = titles.keys.toList();
    final place = {for (final (i, id) in order.indexed) id: i};
    final becauseSeeds = liked.where((s) => s.watched).toList()
      ..sort((a, b) => (b.at ?? DateTime(0)).compareTo(a.at ?? DateTime(0)));
    final because = <_Because>[];
    var inPlaylists = 0, inHub = 0;
    for (final s in becauseSeeds) {
      final ids = related[s.key]?.ids;
      if (ids == null) continue;
      List<int> like(bool Function(String id) has) => [
            for (final id in rank(
              liked: [(s, ids)],
              titles: {
                for (final id in ids)
                  if (has(id)) id: titles[id]!
              },
              year: now.year,
            ).take(_keepBecause))
              place[id]!
          ];
      final own = like(here.containsKey), any = like(anywhere.containsKey);
      // The last ones watched, as many for each.
      final a = own.length >= minTitles && inPlaylists < _becauseSeeds;
      final b = any.length >= minTitles && inHub < _becauseSeeds;
      if (a) inPlaylists++;
      if (b) inHub++;
      if (a || b) because.add(_Because(s.title, s.refs, s.at, own, any));
    }
    final cards = {
      for (final id in [...ranked, ...rankedHub]) place[id]!,
      for (final b in because) ...[...b.order, ...b.hub],
    };
    final kept = _kept[slot] = _Kept(
      day: day,
      from: from,
      mark: mark,
      sig: sig,
      at: now,
      seeds: liked.length,
      refs: {for (final s in liked) ...s.refs},
      titles: [
        for (final (i, id) in order.indexed)
          // Its story is only shown with a card.
          here.containsKey(id) || cards.contains(i)
              ? titles[id]!
              : ({...titles[id]!}..remove('d')),
      ],
      order: [for (final id in ranked) place[id]!],
      hub: [for (final id in rankedHub) place[id]!],
      because: because,
      related: related,
      copies: {
        for (final MapEntry(:key, :value) in here.entries) place[key]!: value,
      },
    );
    debugPrint('ForYou: $slot ${liked.length} liked, ${against.length} given '
        'up, ${missing.length} asked ($failed failed) in $fetched ms, '
        '${titles.length} title(s), ${here.length} in the playlists, '
        '${hub ? '${anywhere.length} for the Media Hub, ' : ''}'
        '${kept.because.length} because, ${watch.elapsedMilliseconds} ms');
    notifyListeners();
    try {
      final file = await _file(slot);
      final part = File('${file.path}.part');
      await part.writeAsString(await compute(_encode, kept), flush: true);
      await part.rename(file.path);
    } catch (e) {
      debugPrint('ForYou: $slot not saved ($e)');
    }
  }

  Future<void> _loadSlot(String slot) {
    final at = slot.lastIndexOf('_');
    return load(slot.substring(0, at),
        ArchiveType.values.firstWhere((t) => t.wire == slot.substring(at + 1)));
  }

  /// The profile's rows are forgotten (it was deleted, or the switch is off).
  Future<void> forget(String viewer) async {
    for (final type in [ArchiveType.movie, ArchiveType.series]) {
      final slot = _slot(viewer, type);
      _kept.remove(slot);
      _read.remove(slot);
      _failedAt.remove(slot);
      try {
        final file = await _file(slot);
        if (await file.exists()) await file.delete();
      } catch (e) {
        debugPrint('ForYou: $slot not deleted ($e)');
      }
    }
    notifyListeners();
  }

  /// What may be shown changed (Settings > Not interested).
  void redraw() => notifyListeners();

  /// Changes with every change told to the listeners.
  int get version => _version;
  int _version = 0;

  @override
  void notifyListeners() {
    _version++;
    super.notifyListeners();
  }

  /// Deletes the rows of profiles that are gone: only [viewers] stay.
  Future<void> keepOnly(Iterable<String> viewers) async {
    final keep = {
      for (final v in viewers)
        for (final t in [ArchiveType.movie, ArchiveType.series])
          'for_you_${_slot(v, t)}.json'
    };
    try {
      await for (final f in (await _folder()).list()) {
        final name = f.path.split(RegExp(r'[/\\]')).last;
        if (f is File &&
            name.startsWith('for_you_') &&
            name.endsWith('.json') &&
            !keep.contains(name)) {
          await f.delete();
        }
      }
    } catch (e) {
      debugPrint('ForYou: old rows not deleted ($e)');
    }
  }

  /// A title that can be played somewhere by [now]: related lists have next
  /// year's films too, and no playlist's copy says otherwise here. A film
  /// stays in theatres a while first.
  static bool _isOut(Map<String, dynamic> t, ArchiveType type, DateTime now) {
    if (DateTime.tryParse('${t['r'] ?? ''}') case final out?) {
      final wait = type == ArchiveType.movie ? inTheatres : Duration.zero;
      return !out.add(wait).isAfter(now);
    }
    final y = t['y'] as int?;
    return y != null && y < now.year;
  }

  // ---- What they like ------------------------------------------------------

  /// The titles [acts] are about, the ones that say most first and the ones
  /// given up early last.
  static List<ForYouSeed> seedsOf(List<ForYouAct> acts, DateTime now) {
    final seeds = <String, ForYouSeed>{};
    // A film watched here and on Trakt counts once; a star adds to it.
    final played = <String, double>{};
    final extra = <String, double>{};
    for (final a in acts) {
      final parts = searchTitleParts(a.name);
      final key = TitleSearch.key(parts.title);
      if (key.isEmpty) continue;
      final year = parts.year ?? a.year;
      final seed = seeds.putIfAbsent(
          key, () => ForYouSeed(key, parts.title.trim(), year));
      seed
        ..year ??= year
        ..tmdb ??= _id(a.tmdb)
        ..imdb ??= _id(a.imdb)
        ..refs.add(a.ref);
      if (a.at != null && (seed.at == null || a.at!.isAfter(seed.at!))) {
        seed.at = a.at;
      }
      switch (a.signal) {
        case ForYouSignal.played || ForYouSignal.tracker:
          final f = a.fraction;
          final more = math.min(a.episodes, 5) * 0.4;
          final double w;
          if (f == null) {
            // Played, how far isn't known: known, but says nothing.
            w = 0;
          } else if (f >= 0.5) {
            w = 2.6 + more;
            seed.watched = true;
          } else if (f >= 0.2) {
            w = 1.2;
          } else if (a.at == null ||
              now.difference(a.at!) > const Duration(days: 2)) {
            // Left in its first minutes, and not gone back to.
            w = -1.5;
          } else {
            w = 0;
          }
          final had = played[key];
          if (had == null || w > had) played[key] = w;
        case ForYouSignal.favourite:
          extra[key] = math.max(extra[key] ?? 0, 2);
        case ForYouSignal.done:
          extra[key] = math.max(extra[key] ?? 0, 2.5);
        case ForYouSignal.watchList:
          extra[key] = math.max(extra[key] ?? 0, 1.5);
      }
    }
    for (final MapEntry(:key, value: seed) in seeds.entries) {
      final plus = extra[key] ?? 0;
      var w = played[key] ?? 0;
      // Starred or listed: not given up, whatever the minutes say.
      if (plus > 0 && w < 0) w = 0;
      final days = seed.at == null
          ? 40.0
          : math.max(0, now.difference(seed.at!).inHours) / 24;
      seed.weight = (w + plus) * math.max(0.3, 1 / (1 + days / 60));
    }
    final out = seeds.values.toList();
    // Stable: the history's own order between equals.
    final at = {for (final (i, s) in out.indexed) s: i};
    return out
      ..sort((a, b) {
        final by = b.weight.compareTo(a.weight);
        return by != 0 ? by : at[a]!.compareTo(at[b]!);
      });
  }

  static String? _id(String? id) {
    final v = id?.trim() ?? '';
    return v.isEmpty || v == '0' ? null : v;
  }

  /// [titles] (by IMDb id), the best for this viewer first. [liked] and
  /// [against]: each seed with its related titles, nearest first.
  static List<String> rank({
    required List<(ForYouSeed, List<String>)> liked,
    List<(ForYouSeed, List<String>)> against = const [],
    required Map<String, Map<String, dynamic>> titles,
    required int year,
  }) {
    final score = <String, double>{};
    // The seed that names each title loudest: the row mixes them.
    final by = <String, (ForYouSeed, double)>{};
    final genres = <String, double>{};
    for (final (seed, ids) in liked) {
      for (final (i, id) in ids.indexed) {
        final t = titles[id];
        if (t == null) continue;
        final points = seed.weight / (1 + i * 0.06);
        score[id] = (score[id] ?? 0) + points;
        if (points > (by[id]?.$2 ?? 0)) by[id] = (seed, points);
        for (final g in _genresOf(t)) {
          genres[g] = (genres[g] ?? 0) + points;
        }
      }
    }
    for (final (seed, ids) in against) {
      for (final (i, id) in ids.indexed) {
        if (score[id] case final s?) {
          score[id] = s + seed.weight / (1 + i * 0.06);
        }
      }
    }
    final most = genres.values.fold(0.0, math.max);
    score.updateAll((id, s) {
      if (s <= 0) return 0;
      final t = titles[id]!;
      final own = _genresOf(t);
      // The kinds they watch most: up to a fifth more, or less.
      final taste = own.isEmpty || most <= 0
          ? 0.5
          : own.map((g) => (genres[g] ?? 0) / most).reduce((a, b) => a + b) /
              own.length;
      final votes = (t['v'] as num?)?.toDouble() ?? 0;
      final rating = double.tryParse('${t['s'] ?? ''}') ?? 6.5;
      // A few votes prove little: nearer the average.
      final good = (rating * votes + 6.5 * 150) / (votes + 150);
      final quality = math.pow((good / 7).clamp(0.5, 1.3), 2).toDouble();
      final unknown = votes < 50 ? 0.5 : 1.0;
      final recent = ((t['y'] as int?) ?? 0) >= year - 2 ? 1.15 : 1.0;
      return s * (0.8 + 0.4 * taste) * quality * unknown * recent;
    });
    final left = [
      for (final id in titles.keys)
        if ((score[id] ?? 0) > 0) id
    ]..sort((a, b) {
        final c = score[b]!.compareTo(score[a]!);
        return c != 0 ? c : a.compareTo(b);
      });
    if (liked.length < 2) return left;
    // Each title taken from a seed makes its next one wait a little: not ten
    // gangster films in a row for one evening with The Godfather.
    final out = <String>[];
    final used = <ForYouSeed, int>{};
    while (left.isNotEmpty) {
      var best = 0;
      var bestScore = -1.0;
      // Only the top can win: the discount is never below a fifth.
      final top = score[left.first]!;
      for (var i = 0; i < left.length; i++) {
        final s = score[left[i]]!;
        if (s < bestScore || (i > 0 && s < top * 0.2)) break;
        final n = used[by[left[i]]?.$1] ?? 0;
        final now = s * math.max(0.2, math.pow(0.85, n).toDouble());
        if (now > bestScore) {
          bestScore = now;
          best = i;
        }
      }
      final id = left.removeAt(best);
      out.add(id);
      if (by[id]?.$1 case final seed?) used[seed] = (used[seed] ?? 0) + 1;
    }
    return out;
  }

  static List<String> _genresOf(Map<String, dynamic> t) =>
      [for (final g in t['g'] as List? ?? const []) '$g'];

  // ---- Trakt ---------------------------------------------------------------

  Future<List<Map<String, dynamic>>> _trakt(String path) async {
    final response =
        await _client.get(Uri.parse('https://api.trakt.tv/$path'), headers: {
      'Content-Type': 'application/json',
      'trakt-api-version': '2',
      'trakt-api-key': kTraktClientId,
    }).timeout(const Duration(seconds: 20));
    if (response.statusCode == 404) return const [];
    if (response.statusCode != 200) {
      throw StateError('HTTP ${response.statusCode}');
    }
    return compute(OnDemandLists.titlesOf, response.bodyBytes);
  }

  /// [seed]'s IMDb id ('' = Trakt doesn't know it) and its related titles.
  Future<({String imdb, List<Map<String, dynamic>> titles})> _relatedTo(
      ArchiveType type, ForYouSeed seed) async {
    final movie = type == ArchiveType.movie;
    final what = movie ? 'movie' : 'show';
    var imdb = RegExp(r'^tt\d+$').hasMatch(seed.imdb ?? '') ? seed.imdb : null;
    if (imdb == null && seed.tmdb != null) {
      final found = await _trakt(
          'search/tmdb/${Uri.encodeComponent(seed.tmdb!)}?type=$what'
          '&extended=full');
      // A playlist's id can be another title's.
      imdb = found
          .where((t) => _same(t, seed) || _near(t['y'] as int?, seed.year))
          .firstOrNull?['i'] as String?;
    }
    imdb ??= await _search(what, seed);
    if (imdb == null) return (imdb: '', titles: const <Map<String, dynamic>>[]);
    final titles = await _trakt(
        '${movie ? 'movies' : 'shows'}/$imdb/related?extended=full&limit=40');
    return (imdb: imdb, titles: titles);
  }

  Future<String?> _search(String what, ForYouSeed seed) async {
    final year = seed.year;
    final found = await _trakt(Uri(path: 'search/$what', queryParameters: {
      'query': seed.title,
      'fields': 'title,translations,aliases',
      if (year != null) 'years': '${year - 1}-${year + 1}',
      'limit': '8',
      'extended': 'full',
    }).toString());
    // The same name (and year): the best known one.
    final same = [
      for (final t in found)
        if (_same(t, seed) &&
            (year == null || _near(t['y'] as int?, year)))
          t
    ]..sort((a, b) =>
        ((b['v'] as int?) ?? 0).compareTo((a['v'] as int?) ?? 0));
    if (same.isNotEmpty) return '${same.first['i']}';
    // A name in the viewer's language ("Le Parrain"): Trakt's own first
    // answer, when its year agrees.
    final first = found.firstOrNull;
    return first != null &&
            year != null &&
            _near(first['y'] as int?, year) &&
            ((first['v'] as int?) ?? 0) >= 20
        ? '${first['i']}'
        : null;
  }

  static bool _same(Map<String, dynamic> t, ForYouSeed seed) =>
      TitleSearch.key('${t['n']}') == seed.key ||
      TitleSearch.key('${t['o'] ?? ''}') == seed.key;

  static bool _near(int? a, int? b) =>
      a != null && b != null && (a - b).abs() <= 1;

  static String _encode(_Kept kept) => jsonEncode(kept.toJson());
  static _Kept? _decode(String text) => _Kept.fromJson(jsonDecode(text));
}

/// A seed's answer from Trakt.
class _Related {
  _Related(this.imdb, this.at, this.ids);
  final String imdb;
  final DateTime at;
  final List<String> ids;
}

/// The titles like one the viewer watched.
class _Because {
  _Because(this.title, this.refs, this.at, this.order, this.hub);
  final String title;
  final Set<String> refs;
  final DateTime? at;

  /// The ones a playlist has; all of them ([_Kept.hub]).
  final List<int> order, hub;
}

/// One profile's movies or shows as they are kept.
class _Kept {
  _Kept({
    required this.day,
    required this.from,
    required this.mark,
    required this.sig,
    required this.at,
    required this.seeds,
    required this.refs,
    required this.titles,
    required this.order,
    required this.hub,
    required this.because,
    required this.related,
    required this.copies,
  });

  /// 2: with the Media Hub's.
  static const version = 2;

  /// The day, the language and playlists, the catalog and the liked titles
  /// they were made from ([ForYou.refresh]), and when.
  final String day, from, mark, sig;
  final DateTime at;

  /// How many titles the viewer liked, and what those are in the history.
  final int seeds;
  final Set<String> refs;

  final List<Map<String, dynamic>> titles;

  /// The best first: of the titles the playlists have, and (the Media Hub)
  /// of all.
  final List<int> order, hub;
  final List<_Because> because;
  final Map<String, _Related> related;
  final Map<int, List<OnDemandCopy>> copies;

  late final Map<String, int> byId = {
    for (final (i, t) in titles.indexed) '${t['i']}': i
  };

  Map<String, dynamic> toJson() => {
        'v': version,
        'day': day,
        'from': from,
        'mark': mark,
        'sig': sig,
        'at': at.millisecondsSinceEpoch,
        'seeds': seeds,
        'refs': refs.toList(),
        'titles': titles,
        'order': order,
        'hub': hub,
        'because': [
          for (final b in because)
            {
              't': b.title,
              'r': b.refs.toList(),
              if (b.at != null) 'at': b.at!.millisecondsSinceEpoch,
              'o': b.order,
              'h': b.hub,
            }
        ],
        'related': {
          for (final MapEntry(:key, :value) in related.entries)
            key: {
              'i': value.imdb,
              'at': value.at.millisecondsSinceEpoch,
              'ids': value.ids,
            },
        },
        'copies': {
          for (final MapEntry(:key, :value) in copies.entries)
            '$key': [for (final c in value) c.toJson()],
        },
      };

  static _Kept? fromJson(Object? j) {
    if (j is! Map || j['v'] != version) return null;
    DateTime time(Object? ms) =>
        DateTime.fromMillisecondsSinceEpoch((ms as num).toInt());
    List<int> ints(Object? l) => [for (final i in l as List) i as int];
    Set<String> texts(Object? l) => {for (final s in l as List) '$s'};
    return _Kept(
      day: '${j['day']}',
      from: '${j['from']}',
      mark: '${j['mark']}',
      sig: '${j['sig']}',
      at: time(j['at']),
      seeds: j['seeds'] as int,
      refs: texts(j['refs']),
      titles: [
        for (final t in j['titles'] as List)
          Map<String, dynamic>.from(t as Map),
      ],
      order: ints(j['order']),
      hub: ints(j['hub']),
      because: [
        for (final b in j['because'] as List)
          _Because('${(b as Map)['t']}', texts(b['r']),
              b['at'] == null ? null : time(b['at']), ints(b['o']), ints(b['h'])),
      ],
      related: {
        for (final MapEntry(:key, :value) in (j['related'] as Map).entries)
          '$key': _Related('${(value as Map)['i']}', time(value['at']),
              texts(value['ids']).toList()),
      },
      copies: {
        for (final MapEntry(:key, :value) in (j['copies'] as Map).entries)
          int.parse('$key'): [
            for (final c in value as List)
              if (OnDemandCopy.fromJson(c) case final copy?) copy,
          ],
      },
    );
  }
}
