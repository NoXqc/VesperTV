// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:convert';
import 'dart:io' show Directory, File;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../l10n/l10n.dart';
import '../models/archive_models.dart';
import 'catalog_database.dart';
import 'hub_digital_releases.dart';
import 'on_demand_match.dart';
import 'tracker_api.dart';

/// A well-known film or show the viewer's playlists have.
class OnDemandTitle {
  const OnDemandTitle(this.meta, this.copies);
  final ArchiveMeta meta;

  /// Its copies in the playlists, the one to open first.
  final List<OnDemandCopy> copies;
}

/// The rows of Movies / TV Shows in the Slices and Full picture looks
/// (owner, 2026-12-27: On Demand "to look like media hub with Newest.
/// Popular trending etc and skipper the groups"): Trending now, Popular, New
/// releases and one row per genre, holding only what the viewer's playlists
/// have.
///
/// The lists are Trakt's public ones, read with the app's own client id like
/// the Media Hub's What's New: no key from the viewer, none in the app. Once
/// a day they are read and looked for in the catalog, in the background
/// ([refresh]); the result is kept in a file and shown at once the next
/// time. It covers every playlist of the household: what the profile in use
/// may see is decided when a row is drawn ([list]).
class OnDemandLists extends ChangeNotifier {
  OnDemandLists(this._catalog,
      {http.Client? client,
      HubDigitalReleases? digital,
      Future<Directory> Function()? folder})
      : _client = client ?? http.Client(),
        _digital = digital ??
            (client == null
                ? HubDigitalReleases.shared
                : HubDigitalReleases(client: client)),
        _folder = folder ?? getApplicationSupportDirectory;

  final CatalogDatabase _catalog;
  final http.Client _client;
  final HubDigitalReleases _digital;
  final Future<Directory> Function() _folder;

  static const trending = 'trending';
  static const popular = 'popular';
  static const newReleases = 'new';

  /// Trakt's genre and the Media Hub's name for it (`genre.` texts).
  static const genres = [
    ('action', 'Action'),
    ('comedy', 'Comedy'),
    ('drama', 'Drama'),
    ('thriller', 'Thriller'),
    ('horror', 'Horror'),
    ('science-fiction', 'Sci-Fi'),
    ('crime', 'Crime'),
    ('adventure', 'Adventure'),
    ('animation', 'Animation'),
    ('family', 'Family'),
    ('fantasy', 'Fantasy'),
    ('romance', 'Romance'),
    ('mystery', 'Mystery'),
    ('documentary', 'Documentary'),
  ];

  /// Every row's id, in the order they show.
  static List<String> get ids => [
        trending,
        popular,
        newReleases,
        for (final (slug, _) in genres) slug,
      ];

  /// A row with fewer titles isn't shown.
  static const minTitles = 4;

  /// A list that matched fewer reads two more pages.
  static const enoughTitles = 15;

  /// Titles a row holds at most.
  static const maxTitles = 60;

  static const _pageSize = 100;

  /// After a content update: matched again at most this often.
  static const rematchAfter = Duration(hours: 3);

  /// After a failure (no internet, Trakt busy).
  static const retryAfter = Duration(minutes: 10);

  static bool get available => TrackerApi.isConfigured(TrackerKind.trakt);

  final _kept = <ArchiveType, _Kept>{};
  final _read = <ArchiveType, Future<void>>{};
  final _running = <ArchiveType, Future<void>>{};
  final _failedAt = <ArchiveType, DateTime>{};

  /// The rows of [type] are being made.
  bool working(ArchiveType type) => _running[type] != null;

  /// There is something to show for [type].
  bool ready(ArchiveType type) => _kept[type] != null;

  /// Row [id]'s titles the viewer sees: at least one copy [sees] allows.
  List<OnDemandTitle> list(
      ArchiveType type, String id, bool Function(OnDemandCopy copy) sees,
      {int most = maxTitles}) {
    final kept = _kept[type];
    if (kept == null) return const [];
    final out = <OnDemandTitle>[];
    for (final i in kept.lists[id] ?? const <int>[]) {
      final copies = [
        for (final copy in kept.copies[i] ?? const <OnDemandCopy>[])
          if (sees(copy)) copy
      ];
      if (copies.isEmpty) continue;
      final meta = kept.metaAt(i, type);
      if (meta == null) continue;
      out.add(OnDemandTitle(meta, copies));
      if (out.length >= most) break;
    }
    return out;
  }

  /// The copies of the title playlist copy [id] is, the one to open first
  /// first; empty when no list has it.
  List<OnDemandCopy> copiesOf(ArchiveType type, String id) {
    final kept = _kept[type];
    return kept?.copies[kept.titleOf[id]] ?? const [];
  }

  /// The list's title that playlist copy [id] is, if any: a title of Newest or
  /// Continue watching gets its pictures, logo and story from it.
  ArchiveMeta? metaOf(ArchiveType type, String id) {
    final kept = _kept[type];
    final i = kept?.titleOf[id];
    return i == null ? null : kept!.metaAt(i, type);
  }

  Future<File> _file(ArchiveType type) async =>
      File('${(await _folder()).path}/on_demand_${type.wire}.json');

  /// The rows kept from the last time.
  Future<void> load(ArchiveType type) => _read[type] ??= () async {
        try {
          final file = await _file(type);
          if (!await file.exists()) return;
          final kept = await compute(_decode, await file.readAsString());
          if (kept == null || _kept[type] != null) return;
          _kept[type] = kept;
          notifyListeners();
        } catch (e) {
          debugPrint('OnDemand: ${type.wire} rows not read ($e)');
        }
      }();

  /// Makes [type]'s rows for [playlistIds] when they are due: a new day, a
  /// playlist added or taken away, another language, or a content update
  /// since ([rematchAfter]). Never throws; one at a time.
  Future<void> refresh(ArchiveType type, List<String> playlistIds,
      {DateTime? now}) {
    final running = _running[type];
    if (running != null) return running;
    if (!available || playlistIds.isEmpty) return Future.value();
    late final Future<void> job;
    job = _refresh(type, [...playlistIds]..sort(), now ?? DateTime.now())
        .catchError((Object e) {
      _failedAt[type] = DateTime.now();
      debugPrint('OnDemand: ${type.wire} rows failed ($e)');
    }).whenComplete(() {
      if (identical(_running[type], job)) _running.remove(type);
      notifyListeners();
    });
    return _running[type] = job;
  }

  Future<void> _refresh(
      ArchiveType type, List<String> playlistIds, DateTime now) async {
    await load(type);
    if (_failedAt[type] case final at?
        when DateTime.now().difference(at) < retryAfter) {
      return;
    }
    // A content update is writing: its titles come with the next look.
    if (_catalog.bulkWriting) return;
    final old = _kept[type];
    final day = HubDigitalReleases.dayOf(now);
    final from = '${L10n.code}|${playlistIds.join(',')}';
    final mark = await _catalog.titlesMark(playlistIds,
        series: type == ArchiveType.series);
    if (mark.startsWith('0:')) return;
    final same = old != null && old.from == from;
    if (same && old.day == day) {
      if (old.mark == mark) return;
      if (now.difference(old.at) < rematchAfter) return;
    }
    // The first rows of all: the page says it is looking.
    notifyListeners();
    final watch = Stopwatch()..start();
    final titles = <String, Map<String, dynamic>>{};
    final lists = <String, List<String>>{};
    // New releases asks Trakt about each film: it comes in while the others
    // are looked for.
    Future<void>? releases;
    if (old != null && old.day == day) {
      // Today's lists are already here: only the catalog changed.
      titles.addAll({for (final t in old.titles) '${t['i']}': t});
      lists.addAll({
        for (final MapEntry(:key, :value) in old.lists.entries)
          key: [for (final i in value) '${old.titles[i]['i']}'],
      });
    } else {
      releases = _digital.fetch(type).then((found) {
        lists[newReleases] = [for (final m in found) m.id];
        for (final m in found) {
          // The day it came out goes with the title: its NEW tag.
          titles[m.id] = {..._ofMeta(m), ...?titles[m.id], 'x': m.released};
        }
      }).catchError((Object e) {
        debugPrint('OnDemand: ${type.wire} $newReleases failed ($e)');
      });
      await _readPages(type, [1], ids.where((id) => id != newReleases).toList(),
          titles, lists);
    }
    if (titles.isEmpty) throw StateError('no list came');
    final fetched = watch.elapsedMilliseconds;
    final copies = <String, List<OnDemandCopy>>{};
    Future<void> match() async {
      final wanted = [
        for (final MapEntry(:key, :value) in titles.entries)
          if (!copies.containsKey(key)) value
      ];
      if (wanted.isEmpty) return;
      final found = await _match(type, playlistIds, wanted);
      for (final (i, t) in wanted.indexed) {
        copies['${t['i']}'] = found[i];
      }
    }

    _Kept made() {
      final order = titles.keys.toList();
      final place = {for (final (i, id) in order.indexed) id: i};
      return _Kept(
        day: day,
        from: from,
        mark: mark,
        at: now,
        titles: [for (final id in order) titles[id]!],
        lists: {
          for (final MapEntry(:key, :value) in lists.entries)
            key: [for (final id in value) place[id]!],
        },
        copies: {
          for (final MapEntry(:key, :value) in copies.entries)
            if (value.isNotEmpty) place[key]!: value,
        },
      );
    }

    int hits(String list) => (lists[list] ?? const [])
        .where((id) => copies[id]?.isNotEmpty ?? false)
        .length;
    await match();
    if (!same) {
      // Nothing (or another playlist's rows) on screen: these at once.
      _kept[type] = made();
      notifyListeners();
    }
    // A small playlist: look further down the lists that found little.
    final short = [
      for (final id in ids)
        if (id != newReleases &&
            hits(id) < enoughTitles &&
            (lists[id]?.length ?? 0) >= _pageSize * 0.8 &&
            (lists[id]?.length ?? 0) <= _pageSize)
          id
    ];
    if (short.isNotEmpty) {
      try {
        await _readPages(type, [2, 3], short, titles, lists);
      } catch (e) {
        debugPrint('OnDemand: ${type.wire} more pages failed ($e)');
      }
    }
    await releases;
    await match();
    final kept = _kept[type] = made();
    debugPrint('OnDemand: ${type.wire} lists read in $fetched ms, '
        '${titles.length} title(s), ${kept.copies.length} in the playlists, '
        '${watch.elapsedMilliseconds} ms in all: '
        '${[for (final id in ids) '$id ${hits(id)}'].join(', ')}');
    try {
      final file = await _file(type);
      final part = File('${file.path}.part');
      await part.writeAsString(await compute(_encode, kept), flush: true);
      await part.rename(file.path);
    } catch (e) {
      debugPrint('OnDemand: ${type.wire} rows not saved ($e)');
    }
  }

  // ---- The public lists ----------------------------------------------------

  static String _path(ArchiveType type, String id, int page) {
    final what = type == ArchiveType.movie ? 'movies' : 'shows';
    final tail = 'extended=full&limit=$_pageSize&page=$page';
    return switch (id) {
      trending => '$what/trending?$tail',
      popular => '$what/popular?$tail',
      // What people watch in that genre this month: new titles among the
      // ones everybody knows.
      _ => '$what/watched/monthly?genres=$id&$tail',
    };
  }

  Future<void> _readPages(
      ArchiveType type,
      List<int> pages,
      List<String> which,
      Map<String, Map<String, dynamic>> titles,
      Map<String, List<String>> lists) async {
    final got = <(String, int), List<Map<String, dynamic>>>{};
    final work = [
      for (final id in which)
        for (final page in pages) (id, page)
    ];
    var next = 0;
    var failed = 0;
    Future<void> worker() async {
      while (next < work.length) {
        final (id, page) = work[next++];
        try {
          got[(id, page)] = await _trakt(_path(type, id, page));
        } catch (e) {
          failed++;
          debugPrint('OnDemand: ${type.wire} $id page $page failed ($e)');
        }
      }
    }

    await Future.wait([for (var i = 0; i < 3; i++) worker()]);
    if (failed == work.length) throw StateError('no list came');
    for (final (id, page) in work) {
      final list = lists.putIfAbsent(id, () => []);
      for (final t in got[(id, page)] ?? const <Map<String, dynamic>>[]) {
        final key = '${t['i']}';
        titles.putIfAbsent(key, () => t);
        if (!list.contains(key)) list.add(key);
      }
    }
  }

  Future<List<Map<String, dynamic>>> _trakt(String path) async {
    final response =
        await _client.get(Uri.parse('https://api.trakt.tv/$path'), headers: {
      'Content-Type': 'application/json',
      'trakt-api-version': '2',
      'trakt-api-key': kTraktClientId,
    }).timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) {
      throw StateError('HTTP ${response.statusCode}');
    }
    return compute(titlesOf, response.bodyBytes);
  }

  /// A page of a Trakt list, each title as it is kept: `i` IMDb id, `t`
  /// TMDB id, `n` title, `o` original title, `y` year, `d` story, `g`
  /// genres, `m` minutes, `s` score, `v` votes, `r` the day it came out (in
  /// theatres, or a show's first episode); `x` the day a New release came out.
  static List<Map<String, dynamic>> titlesOf(Uint8List body) {
    final decoded = jsonDecode(utf8.decode(body));
    final out = <Map<String, dynamic>>[];
    for (final e in decoded is List ? decoded : const []) {
      if (e is! Map) continue;
      final t = e['movie'] ?? e['show'] ?? e;
      final ids = t is Map ? t['ids'] : null;
      final imdb = ids is Map ? '${ids['imdb'] ?? ''}' : '';
      final name = t is Map ? '${t['title'] ?? ''}'.trim() : '';
      if (!RegExp(r'^tt\d+$').hasMatch(imdb) || name.isEmpty) continue;
      t as Map;
      final original = '${t['original_title'] ?? ''}'.trim();
      final genres = t['genres'];
      final rating = t['rating'];
      final minutes = t['runtime'];
      final day = '${t['released'] ?? t['first_aired'] ?? ''}'.split('T').first;
      out.add({
        'i': imdb,
        if ((ids as Map)['tmdb'] != null) 't': '${ids['tmdb']}',
        'n': name,
        if (original.isNotEmpty && original != name) 'o': original,
        if (t['year'] is num) 'y': (t['year'] as num).toInt(),
        if (t['overview'] is String) 'd': t['overview'],
        'g': [
          for (final g in (genres is List ? genres : const []).take(3))
            if (g is String && g.isNotEmpty) HubDigitalReleases.genreName(g),
        ],
        if (minutes is num && minutes > 0) 'm': minutes.toInt(),
        if (rating is num && rating > 0) 's': rating.toStringAsFixed(1),
        if (t['votes'] is num) 'v': (t['votes'] as num).toInt(),
        if (day.length == 10) 'r': day,
      });
    }
    return out;
  }

  static Map<String, dynamic> _ofMeta(ArchiveMeta m) => {
        'i': m.id,
        'n': m.name,
        if (int.tryParse(m.year ?? '') case final y?) 'y': y,
        if (m.description != null) 'd': m.description,
        'g': m.genres.take(3).toList(),
        if (int.tryParse((m.runtime ?? '').split(' ').first) case final n?)
          'm': n,
        if (m.rating != null) 's': m.rating,
      };

  // ---- In the playlists ----------------------------------------------------

  Future<List<List<OnDemandCopy>>> _match(ArchiveType type,
          List<String> playlistIds, List<Map<String, dynamic>> titles) =>
      copiesInCatalog(_catalog, type, playlistIds, titles);

  static String _encode(_Kept kept) => jsonEncode(kept.toJson());
  static _Kept? _decode(String text) => _Kept.fromJson(jsonDecode(text));
}

/// The copies in [playlistIds] of each of [titles] ([OnDemandLists.titlesOf]),
/// same order, the one to open first first. The whole catalog is read once, a
/// page at a time, and looked through off the UI isolate.
Future<List<List<OnDemandCopy>>> copiesInCatalog(
    CatalogDatabase catalog,
    ArchiveType type,
    List<String> playlistIds,
    List<Map<String, dynamic>> titles) async {
  final series = type == ArchiveType.series;
  final wanted = <WantedTitle>[
    for (final t in titles)
      (
        title: '${t['n']}',
        original: t['o'] as String?,
        year: t['y'] as int?,
        tmdb: t['t'] as String?,
      )
  ];
  final names = WantedNames(wanted);
  final rowIds = <int>[];
  final text = StringBuffer();
  Future<void> look() async {
    if (text.isEmpty) return;
    final lines = text.toString();
    text.clear();
    rowIds.addAll(await compute(roughMatches, (lines, names)));
  }

  var after = 0;
  while (true) {
    final page =
        await catalog.titleLines(playlistIds, series: series, after: after);
    if (page == null) break;
    after = page.last;
    if (page.lines.isNotEmpty) {
      text
        ..write(page.lines)
        ..write('\n');
    }
    if (text.length > 1000000) await look();
    // The screen's own reads get in between.
    await Future<void>.delayed(const Duration(milliseconds: 4));
  }
  await look();
  final rows = await catalog.titlesAt(rowIds, series: series);
  return compute(exactMatches, (wanted, rows, L10n.code));
}

/// A public list's title ([OnDemandLists.titlesOf]) as the cards show it.
ArchiveMeta metaOfListed(Map<String, dynamic> t, ArchiveType type) {
  final imdb = '${t['i']}';
  return ArchiveMeta(
    id: imdb,
    imdbId: imdb,
    type: type,
    name: '${t['n']}',
    // Keyless pictures by IMDb id, like the Media Hub's own rows.
    posterUrl: 'https://images.metahub.space/poster/medium/$imdb/img',
    backgroundUrl: 'https://images.metahub.space/background/medium/$imdb/img',
    logoUrl: 'https://images.metahub.space/logo/medium/$imdb/img',
    year: t['y']?.toString(),
    description: t['d'] as String?,
    genres: [for (final g in t['g'] as List? ?? const []) '$g'],
    runtime: t['m'] == null ? null : '${t['m']} min',
    rating: t['s'] as String?,
    released: t['x'] as String?,
  );
}

/// One type's rows as they are kept.
class _Kept {
  _Kept({
    required this.day,
    required this.from,
    required this.mark,
    required this.at,
    required this.titles,
    required this.lists,
    required this.copies,
  });

  static const version = 1;

  /// The day the lists are of, the language and playlists they were matched
  /// for, what the catalog was then ([CatalogDatabase.titlesMark]) and when.
  final String day, from, mark;
  final DateTime at;
  final List<Map<String, dynamic>> titles;
  final Map<String, List<int>> lists;
  final Map<int, List<OnDemandCopy>> copies;

  final _metas = <int, ArchiveMeta?>{};

  /// Copy id -> its title.
  late final Map<String, int> titleOf = {
    for (final MapEntry(:key, :value) in copies.entries)
      for (final copy in value) copy.id: key,
  };

  ArchiveMeta? metaAt(int i, ArchiveType type) =>
      _metas.putIfAbsent(i, () => metaOfListed(titles[i], type));

  Map<String, dynamic> toJson() => {
        'v': version,
        'day': day,
        'from': from,
        'mark': mark,
        'at': at.millisecondsSinceEpoch,
        'titles': titles,
        'lists': lists,
        'copies': {
          for (final MapEntry(:key, :value) in copies.entries)
            '$key': [for (final c in value) c.toJson()],
        },
      };

  static _Kept? fromJson(Object? j) {
    if (j is! Map || j['v'] != version) return null;
    return _Kept(
      day: '${j['day']}',
      from: '${j['from']}',
      mark: '${j['mark']}',
      at: DateTime.fromMillisecondsSinceEpoch(j['at'] as int),
      titles: [
        for (final t in j['titles'] as List)
          Map<String, dynamic>.from(t as Map),
      ],
      lists: {
        for (final MapEntry(:key, :value) in (j['lists'] as Map).entries)
          '$key': [for (final i in value as List) i as int],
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
