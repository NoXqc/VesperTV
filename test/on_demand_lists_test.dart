// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nox_iptv/models/archive_models.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/xtream_series.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/on_demand_lists.dart';
import 'package:nox_iptv/services/on_demand_match.dart';
import 'package:nox_iptv/utils/title_search.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const WantedTitle _dune = (
  title: 'Dune: Part Two',
  original: null,
  year: 2024,
  tmdb: '693134',
);
const WantedTitle _it =
    (title: 'It', original: null, year: 2017, tmdb: '346364');
const WantedTitle _amelie = (
  title: 'Amélie',
  original: "Le Fabuleux Destin d'Amélie Poulain",
  year: 2001,
  tmdb: '194',
);
const WantedTitle _war = (title: 'War', original: null, year: 2026, tmdb: '1');
const WantedTitle _runner =
    (title: 'Blade Runner 2049', original: null, year: 2017, tmdb: '335984');

CatalogTitle _row(String id, String name,
        {String playlist = 'p',
        String group = 'Movies',
        String? tmdb,
        int? year}) =>
    (
      id: id,
      playlistId: playlist,
      group: group,
      name: name,
      tmdb: tmdb,
      year: year,
    );

List<String> _found(WantedTitle title, List<CatalogTitle> rows,
        {String language = 'en'}) =>
    [
      for (final c in exactMatches(([title], rows, language)).single) c.id,
    ];

void main() {
  group('rough look at the folded names', () {
    final wanted = WantedNames([_dune, _it, _amelie, _war, _runner]);
    bool may(String name) => mayBeWanted(TitleSearch.key(name), wanted);

    test('finds a title behind a provider\'s tags', () {
      for (final name in [
        'Dune: Part Two',
        'EN - Dune: Part Two (2024)',
        '4K-EN - Dune Part Two (2024) [MULTI-SUB]',
        '|FR| Dune Part Two 2024 VOSTFR',
        'Dune: Part Two (2024) 4K HDR',
        'EN| It (2017)',
        'It',
        'DE - Amélie (2001)',
        "FR - Le Fabuleux Destin d'Amélie Poulain (2001)",
        'EN - Blade Runner 2049 (2017)',
        'Blade Runner 2049',
      ]) {
        expect(may(name), isTrue, reason: name);
      }
    });

    test('leaves the rest of the catalog out', () {
      for (final name in [
        'EN - The Artist (2011)',
        'The Bandits (2021)',
        'EN - Dune (2021)',
        'EN - Software (1999)',
        'Prospect',
        '',
      ]) {
        expect(may(name), isFalse, reason: name);
      }
    });

    test('a TMDB id is enough, whatever the name', () {
      expect(
          roughMatches((
            '7 693134 dunezweiterteil\n8  theartist2011\n9 0 it2017\n12  itx',
            wanted
          )),
          [7, 9]);
    });
  });

  group('the copies of a title', () {
    test('by TMDB id or by title and year, never another film', () {
      final rows = [
        _row('a', 'EN - Dune: Part Two (2024)'),
        _row('b', 'FR - Dune : Deuxième partie (2024)', tmdb: '693134'),
        _row('c', 'EN - Dune: Part Two (1984)'),
        _row('d', 'EN - Dune: Part Two (2024)', tmdb: '999'),
        _row('e', 'EN - Dune (2021)'),
        _row('l', 'EN - Legit (2017)'),
        _row('f', 'Dune: Part Two 2024', year: 2024),
        _row('x', 'EN - Dune: Part Two (2024)', group: 'XXX | Films'),
      ];
      expect(_found(_dune, rows), ['a', 'f', 'b']);
      expect(_found(_dune, rows, language: 'fr'), ['b', 'f', 'a']);
    });

    test('a plain copy first, then 4K, then HDR and Dolby Vision', () {
      expect(
          _found(_dune, [
            _row('dv', '4KDV-EN - Dune: Part Two (2024)'),
            _row('4k', '4K-EN - Dune: Part Two (2024)'),
            _row('hd', 'EN - Dune: Part Two (2024)'),
            _row('ar', 'AR - Dune: Part Two (2024)'),
            _row('group', 'Dune: Part Two (2024)', group: 'AR | Films'),
          ]),
          ['hd', '4k', 'dv', 'ar', 'group']);
    });

    test('a name without a year only counts when no other film has it', () {
      final undated = _row('u', 'EN - War');
      expect(_found(_war, [undated]), ['u']);
      expect(_found(_war, [undated, _row('old', 'EN - War (1983)')]), isEmpty);
      expect(_found(_war, [undated, _row('new', 'EN - War (2026)')]),
          ['new', 'u']);
    });

    test('a number that is the title stays in it', () {
      expect(
          _found(_runner, [_row('r', 'EN - Blade Runner 2049 (2017)')]), ['r']);
      expect(_found(_runner, [_row('r', 'Blade Runner 2049')]), ['r']);
    });
  });

  group('Newest', () {
    List<String> newest(List<(String, int?)> files, {String language = 'en'}) =>
        newestOncePerTitle([
          for (final (name, year) in files)
            (item: name, name: name, group: 'Movies', year: year)
        ], language: language, since: 2025, limit: 40);

    test('one card per film: the viewer\'s language, then the plain copy', () {
      const files = [
        ('ES - Hope - 2026 [4K]', null),
        ('4K-EN - Hope (2026)', null),
        ('EN - Hope (2026)', null),
        ('FR - Hope (2026)', null),
        ('EN - Another (2026)', null),
      ];
      expect(newest(files), ['EN - Hope (2026)', 'EN - Another (2026)']);
      expect(newest(files, language: 'es').first, 'ES - Hope - 2026 [4K]');
      expect(newest(files, language: 'fr').first, 'FR - Hope (2026)');
    });

    test('older films only when few are new', () {
      expect(newest([('EN - Old (1999)', null), ('EN - New', 2026)]),
          ['EN - New', 'EN - Old (1999)']);
      expect(
          newest([
            ('EN - Old (1999)', null),
            for (var i = 0; i < 12; i++) ('EN - New $i', 2026)
          ]).length,
          12);
    });
  });

  group('the rows', () {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    late Directory temp;
    late CatalogDatabase catalog;
    final asked = <String>[];
    var refuse = false;

    Map<String, Object?> item(int n, {String? title}) => {
          'title': title ?? 'Known Film $n',
          'year': 2020,
          'ids': {'imdb': 'tt${1000 + n}', 'tmdb': 5000 + n},
          'overview': 'Story $n',
          'genres': ['science-fiction', 'action'],
          'runtime': 100,
          'rating': 7.35,
        };

    http.Client client() => MockClient((request) async {
          final path = request.url.path;
          final genre = request.url.queryParameters['genres'];
          final page = int.parse(request.url.queryParameters['page'] ?? '1');
          asked.add('$path ${genre ?? ''} $page'.replaceAll('  ', ' '));
          if (refuse) return http.Response('busy', 429);
          if (path.startsWith('/calendars')) return http.Response('[]', 200);
          final start = switch ((path, genre)) {
            ('/movies/trending', _) => 0,
            ('/movies/popular', _) => 1000,
            (_, 'horror') => 2000,
            _ => 9000,
          };
          final wrap = !path.endsWith('/popular');
          return http.Response(
              jsonEncode([
                for (var i = 0; i < 100; i++)
                  if (item(start + (page - 1) * 100 + i) case final t)
                    wrap ? {'watchers': 1, 'movie': t} : t
              ]),
              200);
        });

    Channel movie(String id, String name,
            {String group = 'Movies', String playlist = 'p'}) =>
        Channel(
            id: '$playlist::$id',
            rawId: id,
            playlistId: playlist,
            name: name,
            group: group,
            url: 'https://example.test/film',
            onDemand: true);

    OnDemandLists lists() =>
        OnDemandLists(catalog, client: client(), folder: () async => temp);

    List<String> names(OnDemandLists l, String id,
            {bool Function(OnDemandCopy)? sees}) =>
        [
          for (final t in l.list(ArchiveType.movie, id, sees ?? (_) => true))
            t.meta.name
        ];

    setUp(() async {
      asked.clear();
      refuse = false;
      temp = await Directory.systemTemp.createTemp('vesper-ondemand-');
      catalog = CatalogDatabase(databasePath: '${temp.path}/catalog.db');
      await catalog.upsertVodCategory('p', 'Movies', [
        // Trending: 20 of them, in another order than the list.
        for (var i = 40; i > 0; i -= 2)
          movie('t$i', 'EN - Known Film $i (2020)'),
        // Popular: 3 on the first page, 5 more on the second.
        for (final i in [1003, 1050, 1099, 1101, 1102, 1103, 1104, 1105])
          movie('p$i', 'Known Film $i (2020)'),
        for (var i = 0; i < 50; i++) movie('n$i', 'EN - Nobody Knows $i'),
      ]);
      await catalog.upsertVodCategory(
          'p', 'Hidden', [movie('h', 'Known Film 2004 (2020)')]);
    });
    tearDown(() async {
      await catalog.close();
      await temp.delete(recursive: true);
    });

    test('hold what the playlists have, in the list\'s order', () async {
      final l = lists();
      expect(l.ready(ArchiveType.movie), isFalse);
      final job = l.refresh(ArchiveType.movie, ['p']);
      expect(l.working(ArchiveType.movie), isTrue);
      await job;
      expect(l.working(ArchiveType.movie), isFalse);
      expect(names(l, OnDemandLists.trending),
          [for (var i = 2; i <= 40; i += 2) 'Known Film $i']);
      final first = l.list(ArchiveType.movie, 'trending', (_) => true).first;
      expect(first.copies.single.id, 'p::t2');
      expect(first.copies.single.group, 'Movies');
      expect(first.meta.imdb, 'tt1002');
      expect(first.meta.year, '2020');
      expect(first.meta.rating, '7.3');
      expect(first.meta.runtime, '100 min');
      expect(first.meta.genres.first, 'Science Fiction');
      expect(first.meta.description, 'Story 2');
      // Three on the first page: two more pages were read for that list.
      expect(names(l, OnDemandLists.popular).length, 8);
      expect(asked, contains('/movies/popular 3'));
      expect(asked, isNot(contains('/movies/trending 2')));
    });

    test('a new file\'s title knows its copies, the best one first', () async {
      await catalog.upsertVodCategory('p', 'Foreign',
          [movie('es', 'ES - Known Film 2 - 2020 [4K]', group: 'Foreign')]);
      final l = lists();
      await l.refresh(ArchiveType.movie, ['p']);
      expect([for (final c in l.copiesOf(ArchiveType.movie, 'p::es')) c.id],
          ['p::t2', 'p::es']);
      expect(l.copiesOf(ArchiveType.movie, 'p::n1'), isEmpty);
    });

    test('a hidden category\'s titles stay out', () async {
      final l = lists();
      await l.refresh(ArchiveType.movie, ['p']);
      expect(names(l, 'horror'), ['Known Film 2004']);
      expect(names(l, 'horror', sees: (c) => c.group != 'Hidden'), isEmpty);
    });

    test('are kept for the next start and made again the next day', () async {
      final day = DateTime(2026, 12, 27, 20);
      await lists().refresh(ArchiveType.movie, ['p'], now: day);
      final count = asked.length;
      final again = lists();
      await again.load(ArchiveType.movie);
      expect(names(again, OnDemandLists.trending).length, 20);
      await again.refresh(ArchiveType.movie, ['p'], now: day);
      expect(asked.length, count, reason: 'nothing read twice the same day');
      await again.refresh(ArchiveType.movie, ['p'],
          now: day.add(const Duration(hours: 6)));
      expect(asked.length, greaterThan(count));
    });

    test('a content update is matched again without the lists', () async {
      final day = DateTime(2026, 12, 27, 8);
      final l = lists();
      await l.refresh(ArchiveType.movie, ['p'], now: day);
      final count = asked.length;
      await catalog.upsertVodCategory(
          'p', 'New', [movie('new', 'Known Film 1 (2020)', group: 'New')]);
      await l.refresh(ArchiveType.movie, ['p'],
          now: day.add(const Duration(hours: 1)));
      expect(names(l, OnDemandLists.trending).length, 20,
          reason: 'not at every update');
      await l.refresh(ArchiveType.movie, ['p'],
          now: day.add(const Duration(hours: 4)));
      expect(names(l, OnDemandLists.trending).first, 'Known Film 1');
      expect(asked.length, count);
    });

    test('no internet: yesterday\'s rows stay', () async {
      final day = DateTime(2026, 12, 27, 8);
      final l = lists();
      await l.refresh(ArchiveType.movie, ['p'], now: day);
      refuse = true;
      await l.refresh(ArchiveType.movie, ['p'],
          now: day.add(const Duration(days: 1)));
      expect(names(l, OnDemandLists.trending).length, 20);
      expect(l.working(ArchiveType.movie), isFalse);
    });

    test('shows too', () async {
      await catalog.upsertSeriesCategory('p', 'Shows', [
        for (var i = 0; i < 6; i++)
          XtreamSeries(
              seriesId: i,
              playlistId: 'p',
              name: 'EN - Known Film ${9000 + i} (2020)',
              categoryId: 'Shows')
      ]);
      final l = lists();
      await l.refresh(ArchiveType.series, ['p']);
      expect(l.list(ArchiveType.series, 'comedy', (_) => true).length, 6);
      expect(asked, contains('/shows/watched/monthly comedy 1'));
    });
  });
}
