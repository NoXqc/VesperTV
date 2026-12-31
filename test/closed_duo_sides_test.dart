import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/series_details.dart';
import 'package:nox_iptv/models/vod_details.dart';
import 'package:nox_iptv/models/xtream_series.dart';
import 'package:nox_iptv/screens/group_catalog_screen.dart';
import 'package:nox_iptv/screens/movie_detail_screen.dart';
import 'package:nox_iptv/screens/search_screen.dart';
import 'package:nox_iptv/screens/series_detail_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A closed iPhone Duo (466 x 678) keeps its clock, Wi-Fi and camera in a strip
/// of 84 points down its right side, not along the top (Apple's simulator,
/// 2026-12-31): no page may put a word or a button there. The same goes for a
/// phone on its side with a notch.
const _strip = 84.0;

const _long = 'The Very Long Adventures of the Brave Little Lighthouse Keeper';

class _Playlist extends PlaylistManager {
  _Playlist(StorageService storage) : super(storage, CatalogDatabase());

  @override
  VodDetails? peekVodDetails(String id) => null;
  @override
  Future<VodDetails> getVodDetails(Channel channel) async => const VodDetails(
      releaseDate: '2024-03-01',
      plot: 'A long story about a lighthouse, a storm and a small boat, told '
          'over many years and with a good number of words in it.');
  @override
  Future<List<Channel>> searchVisibleVod(String query, List<String> playlistIds,
          {int limit = 200, bool? hiddenGroups}) async =>
      const [];
  @override
  Future<List<XtreamSeries>> searchVisibleSeries(
          String query, List<String> playlistIds,
          {int limit = 200, bool? hiddenGroups}) async =>
      const [];
  @override
  Future<SeriesEpisodesResult> loadSeriesEpisodes(XtreamSeries series,
          {bool plotOnly = false}) async =>
      (
        episodes: {
          1: [
            for (var i = 1; i < 5; i++)
              Channel(
                  id: 'p::xt_ep_$i',
                  rawId: 'xt_ep_$i',
                  playlistId: 'p',
                  name: '$_long E0$i',
                  group: 'Drama',
                  url: 'http://x/series/u/p/$i.mkv',
                  onDemand: true)
          ]
        },
        plot: 'Plot of $_long',
        details: const SeriesDetails(releaseDate: '2024-01-01')
      );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
            'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
            (_) async => const StandardMessageCodec().encodeMessage([null]));
  });

  // Opened like a book it is wide (951 x 669), the strip still on the right.
  Size screen = const Size(466, 678);

  Future<void> open(WidgetTester tester, Widget page) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = screen;
    tester.view.padding = const FakeViewPadding(right: _strip, bottom: 34);
    tester.view.viewPadding = const FakeViewPadding(right: _strip, bottom: 34);
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService();
    await storage.init();
    final prefs = AppPreferences(storage);
    await prefs.init();
    prefs.isTelevision = false;
    final playlist = _Playlist(storage);
    final playback = PlaybackService(storage, playlist);
    addTearDown(playback.dispose);
    await tester.pumpWidget(MultiProvider(providers: [
      Provider<StorageService>.value(value: storage),
      Provider<CatalogDatabase>.value(value: CatalogDatabase()),
      ChangeNotifierProvider.value(value: prefs),
      ChangeNotifierProvider<PlaylistManager>.value(value: playlist),
      ChangeNotifierProvider.value(value: playback),
      ChangeNotifierProvider(create: (_) => EpgService(storage)),
      ChangeNotifierProvider(create: (_) => ArchiveService(storage)),
    ], child: MaterialApp(theme: ThemeData.dark(), home: page)));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  void clear(WidgetTester tester) {
    for (final kind in [Text, Icon, LinearProgressIndicator, TextField]) {
      for (final e in find.byType(kind).hitTestable().evaluate()) {
        final box = e.renderObject! as RenderBox;
        final right = box.localToGlobal(Offset(box.size.width, 0)).dx;
        expect(right, lessThanOrEqualTo(screen.width - _strip + .5),
            reason: '${e.widget} reaches $right');
      }
    }
    expect(tester.takeException(), isNull);
  }

  for (final (name, size) in const [
    ('closed', Size(466, 678)),
    ('open', Size(951, 669)),
  ]) {
    group(name, () {
      setUp(() => screen = size);

      testWidgets('$name: a movie page', (tester) async {
        await open(
            tester,
            MovieDetailScreen(
                channel: Channel(
                    id: 'p::xt_vod_1',
                    rawId: 'xt_vod_1',
                    playlistId: 'p',
                    name: _long,
                    group: 'Action',
                    url: 'http://x/movie/u/p/1.mkv',
                    onDemand: true)));
        expect(find.textContaining('Lighthouse'), findsWidgets);
        clear(tester);
      });

      testWidgets('$name: a show page, its episodes too', (tester) async {
        await open(
            tester,
            SeriesDetailScreen(
                series: XtreamSeries(
                    seriesId: 1,
                    playlistId: 'p',
                    name: _long,
                    categoryId: 'Drama')));
        expect(find.textContaining('Lighthouse'), findsWidgets);
        clear(tester);
        await tester.drag(find.byType(Scrollable).first, const Offset(0, -260));
        await tester.pump();
        clear(tester);
      });

      testWidgets('$name: Search and Expand catalog', (tester) async {
        await open(tester, const SearchScreen(initialScope: 'all'));
        clear(tester);
        await open(
            tester,
            const GroupCatalogScreen(
                category: 'vod', playlistId: 'p', title: 'Crime'));
        clear(tester);
      });
    });
  }
}
