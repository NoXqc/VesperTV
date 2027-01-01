import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nox_iptv/l10n/l10n.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/playlist_profile.dart';
import 'package:nox_iptv/models/series_details.dart';
import 'package:nox_iptv/models/title_info.dart';
import 'package:nox_iptv/models/vod_details.dart';
import 'package:nox_iptv/models/xtream_series.dart';
import 'package:nox_iptv/screens/movie_detail_screen.dart';
import 'package:nox_iptv/screens/series_detail_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/archive_discovery_service.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/title_info.dart';
import 'package:nox_iptv/services/trailer_service.dart';
import 'package:nox_iptv/utils/text_direction.dart';
import 'package:nox_iptv/widgets/trailer_button.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _key = 'fixture-key';

/// A small TMDB: movie 603 (1999), show 1399 with one season of three.
class _Tmdb {
  final requests = <Uri>[];
  Duration delay = Duration.zero;
  int status = 200;
  bool german = true;

  late final service = TitleInfoService(client: MockClient(_answer));

  List<String> get paths => [for (final r in requests) r.path.substring(3)];

  Future<http.Response> _answer(http.Request r) async {
    requests.add(r.url);
    if (delay > Duration.zero) await Future<void>.delayed(delay);
    if (status != 200) return http.Response('{}', status);
    final q = r.url.queryParameters;
    final de = q['language'] == 'de-DE';
    final en = q['language'] == 'en-US';
    // Without a text in the language TMDB sends an empty one.
    final own = en || (de && german);
    Map video(String lang, String id, [String type = 'Trailer']) => {
          'iso_639_1': lang,
          'site': 'YouTube',
          'type': type,
          'official': true,
          'key': id
        };
    final languages =
        (q['include_video_language'] ?? q['language']!.split('-').first)
            .split(',');
    final videos = {
      'results': [
        for (final v in [
          video('en', 'enTeaser001', 'Teaser'),
          video('en', 'enTrailer01'),
          if (german) video('de', 'deTrailer01'),
        ])
          if (languages.contains(v['iso_639_1'])) v
      ]
    };
    final body = switch (r.url.path) {
      '/3/movie/603' => {
          'id': 603,
          'title': 'Matrix',
          'release_date': '1999-03-30',
          'overview': own ? (de ? 'Ein Hacker.' : 'A hacker.') : '',
          'genres': [
            {'name': de ? 'Aktion' : 'Action'}
          ],
          'poster_path': '/p.jpg',
          'backdrop_path': '/b.jpg',
          'runtime': 136,
          'vote_average': 8.24,
          'videos': videos,
        },
      '/3/search/movie' => {
          'results': [
            if (q['query'] == 'Matrix' && q['year'] == '1999')
              {'id': 603, 'title': 'Matrix', 'release_date': '1999-03-30'},
            if (q['query'] == 'Spirited Away')
              {
                'id': 129,
                'title': de ? 'Chihiros Reise' : 'Spirited Away',
                'original_title': '千と千尋の神隠し',
                'release_date': '2001-07-20'
              },
          ]
        },
      '/3/movie/129' => {'id': 129, 'release_date': '2001-07-20'},
      '/3/tv/1399' => {
          'id': 1399,
          'name': 'Thrones',
          'first_air_date': '2011-04-17',
          'overview': own ? (de ? 'Sieben Reiche.' : 'Seven kingdoms.') : '',
          'genres': [],
          'backdrop_path': '/tb.jpg',
          'last_episode_to_air': {'runtime': 55},
          'videos': videos,
        },
      '/3/tv/1399/season/1' => {
          'episodes': [
            for (var i = 1; i <= 3; i++)
              {
                'episode_number': i,
                'name': de
                    ? (german && i == 1 ? 'Der Winter naht' : 'Folge $i')
                    : 'English name $i',
                'overview': de ? (german && i == 1 ? 'Ned.' : '') : 'Plot $i',
                'still_path': '/s$i.jpg',
                'air_date': '2011-04-${16 + i}',
                'runtime': 58,
              }
          ]
        },
      _ => null,
    };
    return body == null
        ? http.Response('{"status_code":34}', 404)
        : http.Response.bytes(utf8.encode(jsonEncode(body)), 200);
  }
}

class _Storage extends StorageService {
  @override
  Future<void> writeCacheFile(String name, String content) async {}
}

class _NoCast extends ArchiveDiscoveryService {
  _NoCast() : super(client: MockClient((_) async => http.Response('{}', 200)));
}

class _Playlist extends PlaylistManager {
  _Playlist(StorageService storage) : super(storage, CatalogDatabase());
  VodDetails details = VodDetails.empty;
  SeriesDetails? seriesDetails;
  String? plot;
  List<Channel> episodes = [
    for (var i = 1; i <= 2; i++) _episode(i),
  ];
  @override
  List<PlaylistProfile> get profiles => [];
  @override
  VodDetails? peekVodDetails(String id) => null;
  @override
  String? peekCachedDescription(String id) => null;
  @override
  Future<VodDetails> getVodDetails(Channel channel) async => details;
  @override
  Future<SeriesEpisodesResult> loadSeriesEpisodes(XtreamSeries series,
          {bool plotOnly = false}) async =>
      (episodes: {1: episodes}, plot: plot, details: seriesDetails);
  @override
  Future<List<Channel>> searchVisibleVod(String query, List<String> playlistIds,
          {int limit = 200, bool? hiddenGroups}) async =>
      [];
  @override
  Future<List<XtreamSeries>> searchVisibleSeries(
          String query, List<String> playlistIds,
          {int limit = 200, bool? hiddenGroups}) async =>
      [];
}

Channel _episode(int n, {String? still}) => Channel(
    id: 'p::xt_ep_$n',
    rawId: 'xt_ep_$n',
    playlistId: 'p',
    name: 'S1E$n — Thrones S01E0$n',
    group: 'Shows',
    url: 'https://fixture.test/$n',
    logoUrl: still,
    onDemand: true);

Channel _movie({String name = 'Matrix (1999)', String? tmdbId = '603'}) =>
    Channel(
        id: 'p::xt_vod_1',
        rawId: 'xt_vod_1',
        playlistId: 'p',
        name: name,
        group: 'Movies',
        url: 'https://fixture.test/1',
        onDemand: true,
        tmdbId: tmdbId);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Storage storage;
  late _Tmdb tmdb;
  late _Playlist playlist;
  setUp(() async {
    L10n.code = 'en';
    SharedPreferences.setMockInitialValues({});
    storage = _Storage();
    await storage.init();
    await storage.setTmdbApiKey(_key);
    tmdb = _Tmdb();
    playlist = _Playlist(storage);
  });
  tearDown(() => L10n.code = 'en');

  group('the lookup', () {
    Future<TitleInfo?> ask(
            {String title = 'Matrix (1999)',
            String? id = '603',
            int? year = 1999,
            String language = 'de-DE'}) =>
        tmdb.service.title(
            title: title,
            series: false,
            key: _key,
            language: language,
            tmdbId: id,
            year: year);

    test('one request when the language has everything', () async {
      final info = (await ask())!;
      expect(info.overview, 'Ein Hacker.');
      expect(info.englishOverview, isNull);
      expect(info.genre, 'Aktion');
      expect(info.posterUrl, 'https://image.tmdb.org/t/p/w500/p.jpg');
      expect(info.backdropUrl, 'https://image.tmdb.org/t/p/w1280/b.jpg');
      expect(info.runtimeMinutes, 136);
      expect(info.rating, '8.2');
      expect(info.trailers, ['deTrailer01']);
      expect(info.englishTrailers, ['enTrailer01', 'enTeaser001'],
          reason: 'trailers before teasers');
      expect(tmdb.paths, ['movie/603']);
      await ask();
      expect(tmdb.paths, hasLength(1), reason: 'kept for the next opening');
    });

    test('nothing in the language: English, said to be English', () async {
      tmdb.german = false;
      final info = (await ask())!;
      expect(info.overview, isNull);
      expect(info.englishOverview, 'A hacker.');
      expect(info.trailers, isEmpty);
      expect(info.englishTrailers.first, 'enTrailer01');
      expect(tmdb.requests.map((r) => r.queryParameters['language']),
          ['de-DE', 'en-US']);
    });

    test("the provider's number of another film: found by name instead",
        () async {
      final info = await ask(id: '604');
      expect(info?.tmdbId, '603');
      expect(tmdb.paths, ['movie/604', 'search/movie', 'movie/603']);
      // The right number, but the name says 2010: not that film.
      expect(await ask(title: 'Matrix (2010)', year: 2010), isNull);
      // A year off is the same film.
      expect((await ask(title: 'Matrix (2000)', year: 2000))?.tmdbId, '603');
    });

    test('no number: exact name and year, else nothing', () async {
      expect((await ask(title: 'DE - Matrix (1999)', id: null))?.tmdbId, '603');
      expect(await ask(title: 'Matrix Revolutions (1999)', id: null), isNull);
    });

    test("a provider's English name of a film from elsewhere", () async {
      expect(
          (await ask(title: 'Spirited Away (2001)', id: null, year: 2001))
              ?.tmdbId,
          '129');
      expect(
          tmdb.requests
              .where((r) => r.path.endsWith('/search/movie'))
              .map((r) => r.queryParameters['language']),
          ['de-DE', 'en-US']);
    });

    test('a failure is not kept, and never prints the key', () async {
      final printed = <String>[];
      tmdb.status = 500;
      await runZoned(() async {
        expect(await ask(), isNull);
      },
          zoneSpecification: ZoneSpecification(
              print: (_, __, ___, line) => printed.add(line)));
      expect(printed.join(), isNot(contains(_key)));
      tmdb.status = 200;
      expect((await ask())?.tmdbId, '603');
    });

    test('the language: the choice, else the app\'s', () {
      expect(TitleInfoService.languageOf('ar-SA'), 'ar-SA');
      for (final (code, tag) in const [
        ('en', 'en-US'),
        ('fr', 'fr-FR'),
        ('es', 'es-ES'),
        ('it', 'it-IT'),
        ('el', 'el-GR'),
        ('de', 'de-DE'),
        ('pl', 'pl-PL'),
        ('uk', 'uk-UA'),
        ('pt', 'pt-PT'),
      ]) {
        L10n.code = code;
        expect(TitleInfoService.languageOf(''), tag);
      }
    });
  });

  group('episodes', () {
    Future<Map<int, EpisodeTitleInfo>> ask(Map<int, String?> provider) =>
        tmdb.service.season(
            tmdbId: '1399',
            season: 1,
            key: _key,
            language: 'de-DE',
            provider: provider);

    test('own language, English for what it lacks, no "Folge 2"', () async {
      final found = await ask({1: null, 2: null});
      expect(found[1]!.name, 'Der Winter naht');
      expect(found[1]!.overview, 'Ned.');
      expect(found[2]!.name, isNull);
      expect(found[2]!.englishName, 'English name 2');
      expect(found[2]!.englishOverview, 'Plot 2');
      expect(found[2]!.stillUrl, 'https://image.tmdb.org/t/p/w300/s2.jpg');
    });

    test('a provider that counts another way gets none', () async {
      expect(await ask({1: null, 14: null}), isEmpty,
          reason: 'more episodes than TMDB has');
      expect(await ask({1: '2019-01-01', 2: '2019-01-08'}), isEmpty,
          reason: 'aired years apart');
      expect(await ask({1: '2011-04-18', 2: '2011-04-19'}), isNotEmpty,
          reason: 'a day off is the same episode');
      expect(await ask({}), isEmpty);
    });

    test('a number is no name', () {
      for (final (name, n) in const [
        ('Episode 3', 3),
        ('Folge 3', 3),
        ('3. Bölüm', 3),
        ('الحلقة 3', 3),
        ('第 3 集', 3),
        ('Épisode 12', 12),
      ]) {
        expect(TitleInfoService.isPlaceholderName(name, n), isTrue,
            reason: name);
      }
      for (final (name, n) in const [
        ('Pilot', 1),
        ('Room 104', 3),
        ('The One With 3 Friends', 3),
        ('Chapter Three: Holly, Jolly', 3),
      ]) {
        expect(TitleInfoService.isPlaceholderName(name, n), isFalse,
            reason: name);
      }
    });
  });

  test('which text shows', () {
    expect(TitleInfoMode.fill.pick<String>('p', 't', 'e'), 'p');
    expect(TitleInfoMode.fill.pick<String>(null, 't', 'e'), 't');
    expect(TitleInfoMode.fill.pick<String>(null, null, 'e'), 'e');
    expect(TitleInfoMode.first.pick<String>('p', 't', 'e'), 't');
    expect(TitleInfoMode.first.pick<String>('p', null, 'e'), 'p',
        reason: "the provider's before English");
    expect(TitleInfoMode.off.pick<String>(null, 't', 'e'), isNull);
  });

  test('the trailer: order, and a last resort behind the add-ons', () async {
    final trailers = TrailerService(
        client: MockClient((_) async => http.Response('{}', 200)));
    TrailerRequest request(List<String> supplied, List<String> last) =>
        TrailerRequest(
            title: 'x', series: false, supplied: supplied, last: last);
    expect(
        '${await trailers.resolve(request(['provider001'], ['tmdbLast001']))}',
        endsWith('provider001'));
    expect('${await trailers.resolve(request([], ['tmdbLast001']))}',
        endsWith('tmdbLast001'));

    Future<TitleInfoLoader> loader(TitleInfoMode mode, String language) async {
      await storage.setTitleInfo(mode);
      await storage.setTitleInfoLanguage(language);
      final l =
          TitleInfoLoader(storage, onChanged: () {}, service: tmdb.service);
      await l.load(
          title: 'Matrix (1999)', series: false, tmdbId: '603', year: 1999);
      l.dispose();
      return l;
    }

    final first = await loader(TitleInfoMode.first, 'de-DE');
    expect(first.trailers(['provider001']), ['deTrailer01', 'provider001']);
    final fill = await loader(TitleInfoMode.fill, 'de-DE');
    final waiting =
        TitleInfoLoader(storage, onChanged: () {}, service: tmdb.service);
    expect(waiting.holdTrailer([]), isTrue);
    expect(waiting.holdTrailer(['provider001']), isFalse,
        reason: 'it plays at once, as before');
    waiting.dispose();
    expect(fill.trailers(['provider001']), ['provider001', 'deTrailer01']);
    // In English the viewer's own add-ons keep their place before TMDB.
    final english = await loader(TitleInfoMode.fill, 'en-US');
    expect(english.trailers([]), isEmpty);
    expect(english.lastTrailers, isNotEmpty);
  });

  test('Arabic and Hebrew run from the right', () {
    expect(directionOf('فيلم عن مخترق'), TextDirection.rtl);
    expect(directionOf('סרט על האקר'), TextDirection.rtl);
    expect(directionOf('A hacker'), isNull);
  });

  Future<void> open(WidgetTester tester, Widget page) async {
    tester.view.physicalSize = const Size(960, 540);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final prefs = AppPreferences(storage);
    await prefs.init();
    prefs.isTelevision = true;
    await tester.pumpWidget(MultiProvider(providers: [
      ChangeNotifierProvider<PlaylistManager>.value(value: playlist),
      Provider<StorageService>.value(value: storage),
      ChangeNotifierProvider<AppPreferences>.value(value: prefs),
      ChangeNotifierProvider(create: (_) => PlaybackService(storage, playlist)),
    ], child: MaterialApp(theme: ThemeData.dark(), home: page)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 50));
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  }

  Widget moviePage([Channel? movie]) => MovieDetailScreen(
      channel: movie ?? _movie(),
      castDiscovery: _NoCast(),
      titleInfo: tmdb.service);

  group('the movie page', () {
    testWidgets('empty provider: filled in', (tester) async {
      await open(tester, moviePage());
      expect(find.text('A hacker.'), findsOneWidget);
      expect(find.textContaining('Action'), findsOneWidget);
      expect(find.textContaining('8.2'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await close(tester);
    });

    testWidgets("Fill in what's missing keeps the provider's", (tester) async {
      playlist.details = const VodDetails(plot: 'Provider plot', genre: 'War');
      await open(tester, moviePage());
      expect(find.text('Provider plot'), findsOneWidget);
      expect(find.text('A hacker.'), findsNothing);
      expect(find.textContaining('War'), findsOneWidget);
      await close(tester);
    });

    testWidgets('TMDB first, in the chosen language', (tester) async {
      await storage.setTitleInfo(TitleInfoMode.first);
      await storage.setTitleInfoLanguage('de-DE');
      playlist.details = const VodDetails(plot: 'Provider plot', genre: 'War');
      await open(tester, moviePage());
      expect(find.text('Ein Hacker.'), findsOneWidget);
      expect(find.text('Provider plot'), findsNothing);
      expect(find.textContaining('Aktion'), findsOneWidget);
      await close(tester);
      // Nothing in German: the provider's, not English.
      tmdb = _Tmdb()..german = false;
      await open(tester, moviePage());
      expect(find.text('Provider plot'), findsOneWidget);
      await close(tester);
    });

    testWidgets("a slow TMDB: the provider's text after 1.5 s, never both",
        (tester) async {
      await storage.setTitleInfo(TitleInfoMode.first);
      tmdb.delay = const Duration(seconds: 4);
      playlist.details = const VodDetails(plot: 'Provider plot');
      await open(tester, moviePage());
      expect(find.text('Provider plot'), findsNothing, reason: 'held back');
      expect(tester.widget<TrailerButton>(find.byType(TrailerButton)).hold,
          isTrue);
      await tester.pump(const Duration(milliseconds: 1500));
      expect(find.text('Provider plot'), findsOneWidget);
      expect(tester.widget<TrailerButton>(find.byType(TrailerButton)).hold,
          isFalse);
      await tester.pump(const Duration(seconds: 3));
      await tester.pump();
      expect(find.text('A hacker.'), findsOneWidget);
      expect(
          tester
              .widget<TrailerButton>(find.byType(TrailerButton))
              .request
              .supplied,
          isEmpty,
          reason: 'too late to replace a trailer that may be playing');
      await close(tester);
    });

    testWidgets('Your provider only, or no key: TMDB is never asked',
        (tester) async {
      playlist.details = const VodDetails(plot: 'Provider plot');
      await storage.setTitleInfo(TitleInfoMode.off);
      await open(tester, moviePage());
      expect(find.text('Provider plot'), findsOneWidget);
      await close(tester);
      await storage.setTitleInfo(TitleInfoMode.first);
      await storage.setTmdbApiKey('');
      await open(tester, moviePage());
      expect(find.text('Provider plot'), findsOneWidget);
      await close(tester);
      expect(tmdb.requests, isEmpty);
    });

    testWidgets("an Arabic description reads from the right", (tester) async {
      playlist.details = const VodDetails(plot: 'فيلم عن مخترق');
      await open(tester, moviePage());
      expect(tester.widget<Text>(find.text('فيلم عن مخترق')).textDirection,
          TextDirection.rtl);
      await close(tester);
    });
  });

  group('the show page', () {
    Widget page([List<Channel>? episodes]) {
      playlist.episodes = episodes ?? playlist.episodes;
      playlist.seriesDetails ??= SeriesDetails(episodes: {
        for (final (i, e) in playlist.episodes.indexed)
          e.id: EpisodeDetails(season: 1, episodeNumber: i + 1, title: e.name)
      });
      return SeriesDetailScreen(
          series: XtreamSeries(
              seriesId: 1,
              playlistId: 'p',
              name: 'Thrones (2011)',
              categoryId: 's',
              coverUrl: 'https://fixture.test/cover.jpg',
              tmdbId: '1399'),
          castDiscovery: _NoCast(),
          titleInfo: tmdb.service);
    }

    testWidgets('description, episode names and plots', (tester) async {
      await open(tester, page());
      expect(find.text('Seven kingdoms.'), findsOneWidget);
      expect(find.textContaining('English name 1'), findsWidgets);
      expect(find.text('Plot 1'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await close(tester);
    });

    testWidgets("the provider's own episode text stays", (tester) async {
      playlist.seriesDetails = const SeriesDetails(episodes: {
        'p::xt_ep_1': EpisodeDetails(
            season: 1,
            episodeNumber: 1,
            title: 'Thrones - S01E01 - Winter',
            plot: 'Provider episode plot'),
        'p::xt_ep_2': EpisodeDetails(season: 1, episodeNumber: 2),
      });
      await open(tester, page());
      expect(find.text('Provider episode plot'), findsOneWidget);
      expect(find.textContaining('Winter'), findsWidgets);
      expect(find.textContaining('English name 1'), findsNothing);
      await close(tester);
      await storage.setTitleInfo(TitleInfoMode.first);
      await open(tester, page());
      expect(find.text('Provider episode plot'), findsNothing);
      expect(find.text('Plot 1'), findsOneWidget);
      await close(tester);
    });

    testWidgets('more episodes than TMDB: none of its names', (tester) async {
      await open(tester, page([for (var i = 1; i <= 5; i++) _episode(i)]));
      expect(find.text('Seven kingdoms.'), findsOneWidget,
          reason: 'the show itself is right');
      expect(find.textContaining('English name'), findsNothing);
      await close(tester);
    });

    testWidgets('a Media Hub show keeps its add-on\'s', (tester) async {
      await open(
          tester,
          SeriesDetailScreen(
              series: XtreamSeries(
                  seriesId: 1,
                  playlistId: 'p',
                  name: 'Thrones (2011)',
                  categoryId: 's',
                  tmdbId: '1399'),
              showFavorite: false,
              titleInfo: tmdb.service,
              loadEpisodes: () async => (
                    episodes: {1: playlist.episodes},
                    plot: null,
                    details: null
                  )));
      expect(tmdb.requests, isEmpty);
      await close(tester);
    });
  });
}
