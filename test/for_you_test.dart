// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nox_iptv/models/archive_models.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/for_you.dart';
import 'package:nox_iptv/services/on_demand_lists.dart';
import 'package:nox_iptv/services/on_demand_match.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// "Recommended for you" (Kal-el23 and the owner, 2027-01-01).
final _now = DateTime(2027, 1, 1, 12);
DateTime _ago(int days) => _now.subtract(Duration(days: days));

ForYouAct _played(String name,
        {String? ref,
        double? fraction = 1,
        int days = 1,
        int episodes = 1,
        int? year,
        String? imdb,
        String? tmdb}) =>
    ForYouAct(ForYouSignal.played,
        ref: ref ?? 'p::$name',
        name: name,
        fraction: fraction,
        at: _ago(days),
        episodes: episodes,
        year: year,
        imdb: imdb,
        tmdb: tmdb);

void main() {
  group('what the viewer likes', () {
    List<String> order(List<ForYouAct> acts) => [
          for (final s in ForYou.seedsOf(acts, _now))
            if (s.weight > 0) s.title
        ];

    test('watched to the end says more than started, lately more than long ago',
        () {
      expect(
          order([
            _played('Started', fraction: 0.3),
            _played('Long ago', days: 300),
            _played('Yesterday'),
            _played('A whole series', episodes: 8),
          ]),
          ['A whole series', 'Yesterday', 'Started', 'Long ago']);
    });

    test('left in its first minutes counts against, unless it was just now',
        () {
      final seeds = {
        for (final s in ForYou.seedsOf([
          _played('Left', fraction: 0.05, days: 9),
          _played('Just started', fraction: 0.05, days: 0),
          _played('Starred', fraction: 0.05, days: 9),
          const ForYouAct(ForYouSignal.favourite,
              ref: 'p::Starred', name: 'Starred'),
        ], _now))
          s.title: s.weight
      };
      expect(seeds['Left'], lessThan(0));
      expect(seeds['Just started'], 0);
      expect(seeds['Starred'], greaterThan(0));
    });

    test('one film in two playlists and on Trakt is one title', () {
      final seeds = ForYou.seedsOf([
        _played('4K-EN - Dune: Part Two (2024)', ref: 'a::1'),
        _played('FR - Dune Part Two - 2024', ref: 'b::2', tmdb: '693134'),
        ForYouAct(ForYouSignal.tracker,
            ref: 'tracker:x', name: 'Dune: Part Two', year: 2024, at: _ago(2), fraction: 1),
      ], _now);
      expect(seeds, hasLength(1));
      expect(seeds.single.title, 'Dune: Part Two');
      expect(seeds.single.year, 2024);
      expect(seeds.single.tmdb, '693134');
      expect(seeds.single.refs, {'a::1', 'b::2', 'tracker:x'});
    });
  });

  group('the order', () {
    Map<String, dynamic> t(String id,
            {List<String> g = const ['Drama'], int votes = 5000, double s = 7.5}) =>
        {'i': id, 'n': id, 'y': 2010, 'g': g, 'v': votes, 's': '$s'};
    ForYouSeed seed(String n, double w) =>
        ForYouSeed(n, n, null)..weight = w;

    test('a title several of them name comes first', () {
      final titles = {for (final id in ['a', 'b', 'both']) id: t(id)};
      expect(
          ForYou.rank(liked: [
            (seed('one', 3), ['a', 'both']),
            (seed('two', 3), ['b', 'both']),
          ], titles: titles, year: 2027)
              .first,
          'both');
    });

    test('not one title\'s whole list in a row', () {
      final ids1 = [for (var i = 0; i < 8; i++) 'x$i'];
      final ids2 = [for (var i = 0; i < 8; i++) 'y$i'];
      final out = ForYou.rank(liked: [
        (seed('loud', 3), ids1),
        (seed('quiet', 2.4), ids2),
      ], titles: {for (final id in [...ids1, ...ids2]) id: t(id)}, year: 2027);
      expect(out.take(6).where((i) => i.startsWith('y')), isNotEmpty);
      expect(out.toSet(), hasLength(16));
    });

    test('a badly rated or unknown one waits; one like a film given up too',
        () {
      final titles = {
        'bad': t('bad', s: 4.1),
        'nobody': t('nobody', votes: 3, s: 10),
        'good': t('good'),
        'left': t('left'),
      };
      final out = ForYou.rank(liked: [
        (seed('one', 3), ['bad', 'nobody', 'left', 'good']),
      ], against: [
        (seed('given up', -1.5), ['left']),
      ], titles: titles, year: 2027);
      expect(out.first, 'good');
      expect(out.indexOf('left'), greaterThan(0));
    });
  });

  group('the rows', () {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    late Directory temp;
    late CatalogDatabase catalog;
    final asked = <String>[];
    var refuse = false;

    Map<String, Object?> item(int n, {String? title, int? year}) => {
          'title': title ?? 'Like $n',
          'year': year ?? 2015,
          'ids': {'imdb': 'tt${1000 + n}', 'tmdb': 5000 + n},
          'overview': 'Story $n',
          'genres': ['action'],
          'runtime': 100,
          'rating': 7.5,
          'votes': 900,
        };

    // Heat (tt1) is like 0-19, Ronin (tt2) like 10-29.
    http.Client client() => MockClient((request) async {
          final path = request.url.path;
          asked.add('$path ${request.url.queryParameters['query'] ?? ''}'.trim());
          expect('${request.url}${request.headers}'.toLowerCase(),
              isNot(contains('main')),
              reason: 'nothing says who asks');
          if (refuse) return http.Response('busy', 429);
          Object answer = const [];
          if (path == '/search/movie') {
            final q = request.url.queryParameters['query'];
            answer = [
              if (q == 'Heat')
                {'type': 'movie', 'score': 1, 'movie': {...item(-999, title: 'Heat', year: 1995)}},
              if (q == 'Ronin')
                {'type': 'movie', 'score': 1, 'movie': {...item(-998, title: 'Ronin', year: 1998)}},
            ];
          } else if (path == '/movies/tt1/related') {
            answer = [for (var i = 0; i < 20; i++) item(i)];
          } else if (path == '/movies/tt2/related') {
            answer = [for (var i = 10; i < 30; i++) item(i)];
          } else if (path == '/movies/tt3/related') {
            answer = [
              for (var i = 40; i < 46; i++) item(i),
              // In theatres next spring, in theatres now, no date at all.
              {...item(46), 'year': 2027, 'released': '2027-04-02'},
              {...item(47), 'year': 2026, 'released': '2026-12-18'},
              {...item(48), 'year': 2027},
              {...item(49), 'year': 2026, 'released': '2026-06-12'},
            ];
          }
          return http.Response(jsonEncode(answer), 200);
        });

    Channel movie(String id, String name, [String group = 'Movies']) => Channel(
        id: 'p::$id',
        rawId: id,
        playlistId: 'p',
        name: name,
        group: group,
        url: 'https://example.test/film',
        onDemand: true);

    ForYou lists() =>
        ForYou(catalog, client: client(), folder: () async => temp);

    final heat = _played('EN - Heat (1995)', ref: 'p::heat', days: 1);
    final ronin = _played('EN - Ronin (1998)', ref: 'p::ronin', days: 3);

    ForYouTitles rows(ForYou l,
            {Set<String> known = const {'p::heat', 'p::ronin'},
            Set<String> seen = const {},
            Set<String> refused = const {},
            bool Function(OnDemandCopy)? sees}) =>
        l.rowsOf('main', ArchiveType.movie,
            sees: sees ?? (_) => true,
            seen: (c) => seen.contains(c.id),
            known: known.contains,
            refused: refused);
    List<String> names(List<OnDemandTitle> titles) =>
        [for (final t in titles) t.meta.name];

    setUp(() async {
      asked.clear();
      refuse = false;
      temp = await Directory.systemTemp.createTemp('vesper-foryou-');
      catalog = CatalogDatabase(databasePath: '${temp.path}/catalog.db');
      await catalog.upsertVodCategory('p', 'Movies', [
        movie('heat', 'EN - Heat (1995)'),
        movie('ronin', 'EN - Ronin (1998)'),
        for (var i = 0; i < 30; i++)
          if (i != 4) movie('l$i', 'EN - Like $i (2015)'),
        for (var i = 0; i < 50; i++) movie('n$i', 'EN - Nobody Knows $i'),
      ]);
    });
    tearDown(() async {
      await catalog.close();
      await temp.delete(recursive: true);
    });

    test('only what the playlists have, from what was watched', () async {
      final l = lists();
      await l.refresh('main', ArchiveType.movie, ['p'], [heat, ronin],
          at: _now);
      final r = rows(l);
      // Named by both: ahead of the rest.
      expect(names(r.picks).first, startsWith('Like 1'));
      expect(r.becauseOf, 'Heat');
      expect(r.because.length, greaterThanOrEqualTo(ForYou.minTitles));
      final all = {...names(r.picks), ...names(r.because)};
      expect(all, hasLength(r.picks.length + r.because.length),
          reason: 'no title in both rows');
      expect(all, isNot(contains('Like 4')), reason: 'not in the playlist');
      expect(all, isNot(contains('Heat')));
      expect(r.picks.first.copies.single.id, startsWith('p::l'));
      expect(r.picks.first.meta.imdb, startsWith('tt'));
      expect(asked, contains('/search/movie Heat'));
      expect(asked, hasLength(4));
    });

    group('in the Media Hub', () {
      ForYouHubTitles hub(ForYou l,
              {Set<String> known = const {'p::heat', 'p::ronin', 'hub:tt3'},
              Set<String> seen = const {},
              Set<String> seenCopies = const {},
              Set<String> refused = const {}}) =>
          l.hubRowsOf('main', ArchiveType.movie,
              seen: seen.contains,
              seenCopy: (c) => seenCopies.contains(c.id),
              known: known.contains,
              refused: refused);
      List<String> all(ForYouHubTitles r) =>
          [for (final m in [...r.picks, ...r.because]) m.name];

      test('titles no playlist has too, each in one row', () async {
        final l = lists();
        await l.refresh('main', ArchiveType.movie, ['p'], [heat, ronin],
            hub: true, at: _now);
        final r = hub(l);
        expect(r.becauseOf, 'Heat');
        expect(all(r), contains('Like 4'));
        expect(all(r).toSet(), hasLength(all(r).length));
        expect(r.picks.first.id, startsWith('tt'));
        expect(r.picks.first.description, startsWith('Story'));
        // The playlists' rows are what they were.
        expect(names(rows(l).picks), isNot(contains('Like 4')));
        expect(asked, hasLength(4), reason: 'asked once for both');
      });

      test('no playlist at all: the Media Hub has them', () async {
        final l = lists();
        final seen = _played('The Thief',
            ref: 'hub:tt3', imdb: 'tt3', days: 1);
        await l.refresh('main', ArchiveType.movie, const [], [seen],
            at: _now);
        expect(asked, isEmpty, reason: 'nothing would show them');
        await l.refresh('main', ArchiveType.movie, const [], [seen],
            hub: true, at: _now);
        final r = hub(l);
        expect(r.becauseOf, 'The Thief');
        expect(r.picks, isEmpty, reason: 'one title says too little');
        // Out on a film's own date: not next spring's, not the one that is
        // in theatres for two weeks, not one nothing is known about.
        expect(all(r), containsAll(['Like 40', 'Like 45', 'Like 49']));
        for (final not in ['Like 46', 'Like 47', 'Like 48']) {
          expect(all(r), isNot(contains(not)));
        }
        expect(rows(l, known: {'hub:tt3'}).because, isEmpty);
        // Kept for the next start.
        final again = lists();
        await again.load('main', ArchiveType.movie);
        expect(all(hub(again)), all(r));
      });

      test('watched there or in a playlist, Not interested, history cleared',
          () async {
        final l = lists();
        await l.refresh('main', ArchiveType.movie, ['p'], [heat, ronin],
            hub: true, at: _now);
        final first = hub(l).picks.first;
        final copy = first.name.replaceFirst('Like ', 'p::l');
        expect(all(hub(l, seen: {first.id})), isNot(contains(first.name)));
        expect(all(hub(l, refused: {first.id})), isNot(contains(first.name)));
        expect(all(hub(l, seenCopies: {copy})), isNot(contains(first.name)));
        expect(all(hub(l, known: {})), isEmpty);
      });

      test('the Media Hub switched on later: made again, nothing asked twice',
          () async {
        final l = lists();
        await l.refresh('main', ArchiveType.movie, ['p'], [heat, ronin],
            at: _now);
        expect(all(hub(l)), isEmpty);
        await l.refresh('main', ArchiveType.movie, ['p'], [heat, ronin],
            hub: true, at: _now.add(const Duration(minutes: 1)));
        expect(all(hub(l)), isNotEmpty);
        expect(asked, hasLength(4));
      });
    });

    test('watched since, Not interested or hidden: gone at once', () async {
      final l = lists();
      await l.refresh('main', ArchiveType.movie, ['p'], [heat, ronin],
          at: _now);
      final first = rows(l).picks.first;
      List<String> left(ForYouTitles r) =>
          [...names(r.picks), ...names(r.because)];
      expect(left(rows(l, seen: {first.copies.single.id})),
          isNot(contains(first.meta.name)));
      expect(left(rows(l, refused: {first.meta.imdb!})),
          isNot(contains(first.meta.name)));
      expect(left(rows(l, sees: (_) => false)), isEmpty);
      // A cleared history names nothing any more.
      expect(left(rows(l, known: const {})), isEmpty);
      expect(rows(l, known: {'p::ronin'}).becauseOf, 'Ronin');
    });

    test('one title liked: only its own row', () async {
      final l = lists();
      await l.refresh('main', ArchiveType.movie, ['p'], [heat], at: _now);
      final r = rows(l);
      expect(r.picks, isEmpty);
      expect(r.becauseOf, 'Heat');
      expect(r.because, hasLength(19));
    });

    test('watched on Trakt already stays out', () async {
      final l = lists();
      await l.refresh('main', ArchiveType.movie, ['p'], [heat, ronin],
          watched: {'imdb:tt1012', 'tmdb:5013'}, at: _now);
      final r = rows(l);
      final all = [...names(r.picks), ...names(r.because)];
      expect(all, isNot(contains('Like 12')));
      expect(all, isNot(contains('Like 13')));
      expect(all, contains('Like 14'));
    });

    test('kept for the next start; each title is asked about once', () async {
      await lists().refresh('main', ArchiveType.movie, ['p'], [heat, ronin],
          at: _now);
      final count = asked.length;
      final again = lists();
      await again.load('main', ArchiveType.movie);
      expect(rows(again).picks, isNotEmpty);
      expect(rows(again).becauseAt, _ago(1));
      // The next day: made again, nothing asked again.
      await again.refresh('main', ArchiveType.movie, ['p'], [heat, ronin],
          at: _now.add(const Duration(days: 1)));
      expect(asked, hasLength(count));
      expect(rows(again).picks, isNotEmpty);
      // Two weeks later they are.
      await again.refresh('main', ArchiveType.movie, ['p'], [heat, ronin],
          at: _now.add(const Duration(days: 20)));
      expect(asked.length, greaterThan(count));
    });

    test('something else watched: soon at first, later not at every film',
        () async {
      final l = lists();
      await l.refresh('main', ArchiveType.movie, ['p'], [heat], at: _now);
      var count = asked.length;
      await l.refresh('main', ArchiveType.movie, ['p'], [heat, ronin],
          at: _now.add(const Duration(minutes: 2)));
      expect(asked, hasLength(count));
      await l.refresh('main', ArchiveType.movie, ['p'], [heat, ronin],
          at: _now.add(const Duration(minutes: 20)));
      expect(rows(l).picks, isNotEmpty);
      expect(asked, hasLength(count + 2), reason: 'only Ronin');
      final more = [
        heat,
        ronin,
        for (var i = 0; i < 4; i++) _played('Nobody Knows $i', days: 4)
      ];
      await l.refresh('main', ArchiveType.movie, ['p'], more,
          at: _now.add(const Duration(minutes: 40)));
      count = asked.length;
      // Six are known now: once in six hours is enough.
      more.add(_played('Nobody Knows 9', days: 0));
      await l.refresh('main', ArchiveType.movie, ['p'], more,
          at: _now.add(const Duration(hours: 2)));
      expect(asked, hasLength(count));
      await l.refresh('main', ArchiveType.movie, ['p'], more,
          at: _now.add(const Duration(hours: 7)));
      expect(asked, hasLength(count + 1));
    });

    test('no internet: the last rows stay', () async {
      final l = lists();
      await l.refresh('main', ArchiveType.movie, ['p'], [heat, ronin],
          at: _now);
      refuse = true;
      await l.refresh('main', ArchiveType.movie, ['p'], [heat, ronin],
          at: _now.add(const Duration(days: 20)));
      expect(rows(l).picks, isNotEmpty);
    });

    test('each profile its own; switched off or deleted, its file goes',
        () async {
      final l = lists();
      await l.refresh('main', ArchiveType.movie, ['p'], [heat], at: _now);
      await l.refresh('emma', ArchiveType.movie, ['p'], [ronin], at: _now);
      expect(rows(l).becauseOf, 'Heat');
      List<String> files() => [
            for (final f in temp.listSync())
              if (f.path.contains('for_you_')) f.uri.pathSegments.last
          ]..sort();
      expect(files(), ['for_you_emma_movie.json', 'for_you_main_movie.json']);
      await l.keepOnly(['main']);
      expect(files(), ['for_you_main_movie.json']);
      await l.forget('main');
      expect(files(), isEmpty);
      expect(rows(l).because, isEmpty);
    });
  });
}
