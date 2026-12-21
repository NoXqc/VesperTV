import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/series_details.dart';
import 'package:nox_iptv/models/vod_details.dart';
import 'package:nox_iptv/models/xtream_series.dart';
import 'package:nox_iptv/screens/movie_detail_screen.dart';
import 'package:nox_iptv/screens/series_detail_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/title_versions.dart';
import 'package:nox_iptv/widgets/detail_header.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'vod_groups_fixture.dart';

Channel _movie(int n, String name,
        {String? tmdb, String group = 'Action', String playlist = 'p'}) =>
    Channel(
        id: '$playlist::xt_vod_$n',
        rawId: 'xt_vod_$n',
        playlistId: playlist,
        name: name,
        group: group,
        url: 'http://x/movie/u/p/$n.mkv',
        onDemand: true,
        tmdbId: tmdb);

XtreamSeries _show(int n, String name) =>
    XtreamSeries(seriesId: n, playlistId: 'p', name: name, categoryId: 'Drama');

class _Playlist extends PlaylistManager {
  _Playlist(StorageService storage) : super(storage, CatalogDatabase());
  List<Channel> vod = [];
  List<XtreamSeries> shows = [];

  @override
  VodDetails? peekVodDetails(String id) => null;
  @override
  Future<VodDetails> getVodDetails(Channel channel) async =>
      const VodDetails(releaseDate: '2024-03-01');
  @override
  Future<List<Channel>> searchVisibleVod(String query, List<String> playlistIds,
          {int limit = 200, bool? hiddenGroups}) async =>
      vod;
  @override
  Future<List<XtreamSeries>> searchVisibleSeries(
          String query, List<String> playlistIds,
          {int limit = 200, bool? hiddenGroups}) async =>
      shows;
  @override
  Future<SeriesEpisodesResult> loadSeriesEpisodes(XtreamSeries series,
          {bool plotOnly = false}) async =>
      (
        episodes: {
          1: [
            Channel(
                id: 'p::xt_ep_${series.seriesId}',
                rawId: 'xt_ep_${series.seriesId}',
                playlistId: 'p',
                name: 'Episode 1',
                group: 'Drama',
                url: 'http://x/${series.seriesId}',
                onDemand: true)
          ]
        },
        plot: 'Plot of ${series.name}',
        details: const SeriesDetails(releaseDate: '2024-01-01')
      );
}

/// A movie / show page's Other versions (owner, 2026-12-20).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
            'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
            (_) async => const StandardMessageCodec().encodeMessage([null]));
  });

  List<String> same(Channel current, List<Channel> rows, {int? year}) => [
        for (final c in TitleVersions.same(current, rows,
            idOf: (c) => c.id,
            nameOf: (c) => c.name,
            tmdbOf: (c) => c.tmdbId,
            yearOf: (c) => c.knownYear,
            year: year))
          c.name
      ];

  group('the same title', () {
    test('every quality, best picture first, the one shown included', () {
      final hd = _movie(1, 'Dune: Part Two (2024)');
      expect(
          same(hd, [
            hd,
            _movie(2, 'EN - Dune Part Two (2024) FHD'),
            _movie(3, '4K: Dune: Part Two (2024)'),
            _movie(4, '4KDV: Dune: Part Two (2024)'),
            _movie(5, 'Dune (2021)'),
            _movie(6, '4K: Dune: Part Two - Making of (2024)'),
          ]),
          [
            '4KDV: Dune: Part Two (2024)',
            '4K: Dune: Part Two (2024)',
            'EN - Dune Part Two (2024) FHD',
            'Dune: Part Two (2024)',
          ]);
    });

    test('another year is another film, a number in a title stays', () {
      expect(same(_movie(1, 'War (1983)'), [_movie(2, '4K: War (2026)')]),
          ['War (1983)']);
      expect(
          same(_movie(1, 'Blade Runner (1982)'),
              [_movie(2, 'Blade Runner 2049 (2017)')]),
          ['Blade Runner (1982)']);
      expect(
          same(_movie(1, 'The Odyssey 2026'),
              [_movie(2, '4K: The Odyssey (2026)')],
              year: 2026),
          ['4K: The Odyssey (2026)', 'The Odyssey 2026'],
          reason: 'a bare year the provider confirms');
    });

    test('no year: only while the dated ones are one film', () {
      final plain = _movie(1, 'War');
      expect(same(plain, [_movie(2, '4K: War (2026)')]), hasLength(2));
      expect(
          same(plain, [_movie(2, '4K: War (2026)'), _movie(3, 'War (1983)')]),
          ['War']);
      expect(
          same(plain, [_movie(2, '4K: War (2026)'), _movie(3, 'War (1983)')],
              year: 2026),
          ['4K: War (2026)', 'War'],
          reason: 'the page knows its year');
    });

    test('two TMDB ids decide by themselves', () {
      final m = _movie(1, 'Leon (1994)', tmdb: '101');
      expect(
          same(m, [
            _movie(2, '4K: Leon The Professional (1994)', tmdb: '101'),
            _movie(3, '4K: Leon (1994)', tmdb: '102'),
            _movie(4, 'Leon (1994) FHD', tmdb: '0'),
          ]),
          [
            '4K: Leon The Professional (1994)',
            'Leon (1994) FHD',
            'Leon (1994)'
          ]);
    });

    test('at most twenty, the one on the page always listed', () {
      final sd = _movie(0, 'Film SD (2024)');
      final many = same(
          sd, [for (var i = 1; i <= 40; i++) _movie(i, '4K: Film (2024)')]);
      expect(many, hasLength(TitleVersions.maxVersions));
      expect(many.last, 'Film SD (2024)');
    });
  });

  test('from the real catalog; a hidden category stays out', () async {
    final f = await VodFixture.create();
    addTearDown(f.dispose);
    final hd = _movie(50, 'Heat (1995)');
    await f.catalog.upsertVodCategory('p', 'Action', [hd]);
    await f.catalog.upsertVodCategory('p', 'Kids', [
      _movie(51, '4KDV: Heat (1995)', group: 'Kids'),
      _movie(52, 'Heatwave (1995)', group: 'Kids'),
    ]);
    // A category the provider no longer lists: a leftover, not offered.
    await f.catalog.upsertVodCategory(
        'p', 'Gone', [_movie(53, '4K: Heat (1995)', group: 'Gone')]);
    final found = await TitleVersions.ofMovie(f.manager, hd);
    expect(
        [for (final c in found) c.name], ['4KDV: Heat (1995)', 'Heat (1995)']);
  });

  group('the page', () {
    late _Playlist playlist;

    Future<void> open(WidgetTester tester, Widget page,
        {List<Channel> vod = const [],
        List<XtreamSeries> shows = const []}) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      final storage = StorageService();
      await storage.init();
      final prefs = AppPreferences(storage);
      await prefs.init();
      playlist = _Playlist(storage)
        ..vod = vod
        ..shows = shows;
      final playback = PlaybackService(storage, playlist);
      addTearDown(() {
        playback.dispose();
        playlist.dispose();
        prefs.dispose();
      });
      await tester.pumpWidget(MultiProvider(
          providers: [
            Provider<StorageService>.value(value: storage),
            ChangeNotifierProvider.value(value: prefs),
            ChangeNotifierProvider<PlaylistManager>.value(value: playlist),
            ChangeNotifierProvider.value(value: playback),
          ],
          child: MaterialApp(
              theme: ThemeData.dark(),
              home: Builder(
                  builder: (context) => TextButton(
                      autofocus: true,
                      onPressed: () => Navigator.of(context)
                          .push(MaterialPageRoute(builder: (_) => page)),
                      child: const Text('the list'))))));
      await tester.pumpAndSettle();
      await tester.tap(find.text('the list'));
      await tester.pumpAndSettle();
    }

    final button = find.widgetWithIcon(DetailPillButton, Icons.layers_outlined);

    testWidgets('a movie: the remote picks 4K DV, Back is the list again',
        (tester) async {
      final hd = _movie(1, 'Dune (2024)');
      await open(tester, MovieDetailScreen(channel: hd), vod: [
        hd,
        _movie(2, '4KDV: Dune (2024)', group: '4K Movies'),
        _movie(3, '4K: Dune (2024)', group: '4K Movies'),
      ]);
      expect(find.text('Other versions  ·  2'), findsOneWidget);
      // Play has the remote; Right walks to the button.
      for (var i = 0;
          i < 6 && !tester.widget<DetailPillButton>(button).focusNode.hasFocus;
          i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump();
      }
      expect(
          tester.widget<DetailPillButton>(button).focusNode.hasFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('Choose a source · 3 available'), findsOneWidget);
      expect(find.text('4K Movies'), findsNWidgets(2));
      expect(find.byIcon(Icons.check), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('Choose a source · 3 available'), findsNothing);
      expect(find.widgetWithText(DetailMetaChip, '4K DV'), findsOneWidget);
      expect(find.text('Other versions  ·  2'), findsOneWidget);
      expect(FocusManager.instance.primaryFocus!.debugLabel, 'movie-play');
      final nav = tester.state<NavigatorState>(find.byType(Navigator));
      nav.pop();
      await tester.pumpAndSettle();
      expect(find.text('the list'), findsOneWidget);
      expect(find.byType(MovieDetailScreen), findsNothing);
    });

    testWidgets('no other version: no button', (tester) async {
      final only = _movie(1, 'Dune (2024)');
      await open(tester, MovieDetailScreen(channel: only), vod: [
        only,
        _movie(2, 'Dune (1984)'),
      ]);
      expect(button, findsNothing);
      expect(find.widgetWithText(DetailPillButton, 'Play'), findsOneWidget);
    });

    testWidgets('a show swaps its episodes too', (tester) async {
      final hd = _show(1, 'Silo (2024)');
      await open(tester, SeriesDetailScreen(series: hd),
          shows: [hd, _show(2, '4K: Silo (2024)')]);
      expect(find.text('Other versions  ·  1'), findsOneWidget);
      expect(find.textContaining('Plot of Silo'), findsWidgets);
      await tester.tap(button);
      await tester.pumpAndSettle();
      await tester.tap(find.text('4K: Silo (2024)'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Plot of 4K: Silo'), findsWidgets);
      expect(find.widgetWithText(DetailMetaChip, '4K'), findsOneWidget);
    });
  });
}
