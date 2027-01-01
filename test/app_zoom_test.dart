import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show TransformLayer;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/screens/movie_detail_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:nox_iptv/utils/page_scale.dart';
import 'package:nox_iptv/widgets/app_zoom.dart';
import 'package:nox_iptv/widgets/desktop_row_scroller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Counts how often it starts: the whole app stands here.
class _App extends StatefulWidget {
  const _App(this.seen);
  final void Function(MediaQueryData) seen;
  static int starts = 0;
  @override
  State<_App> createState() => _AppState();
}

class _AppState extends State<_App> {
  @override
  void initState() {
    super.initState();
    _App.starts++;
  }

  @override
  Widget build(BuildContext context) {
    widget.seen(MediaQuery.of(context));
    return const Directionality(
      textDirection: TextDirection.ltr,
      child: Align(
        alignment: Alignment.bottomRight,
        child: SizedBox(key: Key('corner'), width: 100, height: 50),
      ),
    );
  }
}

/// Settings > Zoom on computers (GitHub #93) and the title pages' size on a
/// computer (GitHub #88).
void main() {
  void screen(WidgetTester tester, Size size, {double dpr = 1}) {
    tester.view.physicalSize = size * dpr;
    tester.view.devicePixelRatio = dpr;
    addTearDown(tester.view.reset);
  }

  setUp(() {
    AppZoom.choice.value = AppZoom.none;
    _App.starts = 0;
  });
  tearDown(() => AppZoom.choice.value = AppZoom.none);

  group('the zoom', () {
    test('never past a TV box, whatever the screen', () {
      const hd = Size(1920, 1080);
      const uhd = Size(3840, 2160);
      expect(AppZoom.scaleFor(hd, '100'), 1);
      expect(AppZoom.scaleFor(hd, '150'), 1.5);
      expect(AppZoom.scaleFor(hd, '250'), 2);
      expect(AppZoom.scaleFor(hd, 'tv'), 2);
      expect(AppZoom.scaleFor(uhd, '250'), 2.5);
      expect(AppZoom.scaleFor(uhd, 'tv'), 4);
      // An ultra-wide goes by its height, an upright window by its width.
      expect(AppZoom.scaleFor(const Size(3440, 1440), 'tv'),
          closeTo(2.667, 0.001));
      expect(AppZoom.scaleFor(const Size(700, 1200), 'tv'), 1);
      // A small window, and one not shown yet.
      expect(AppZoom.scaleFor(const Size(900, 500), '200'), 1);
      expect(AppZoom.scaleFor(Size.zero, 'tv'), 1);
    });

    test('a saved value it does not know is 100 %', () {
      expect(AppZoom.valid(null), '100');
      expect(AppZoom.valid('900'), '100');
      expect(AppZoom.valid('tv'), 'tv');
    });

    testWidgets('100 % changes nothing: same sizes, no scaling layer',
        (tester) async {
      screen(tester, const Size(1707, 960), dpr: 1.5);
      late MediaQueryData bare;
      await tester.pumpWidget(_App((mq) => bare = mq));
      final plain = tester.getRect(find.byKey(const Key('corner')));
      final layers = tester.layers.whereType<TransformLayer>().length;

      late MediaQueryData seen;
      await tester.pumpWidget(AppZoom(child: _App((mq) => seen = mq)));
      expect(seen, bare);
      expect(tester.getRect(find.byKey(const Key('corner'))), plain);
      expect(tester.layers.whereType<TransformLayer>().length, layers);
    });

    testWidgets('150 %: laid out smaller, drawn bigger, pictures stay sharp',
        (tester) async {
      screen(tester, const Size(1920, 1080));
      AppZoom.choice.value = '150';
      late MediaQueryData seen;
      await tester.pumpWidget(AppZoom(child: _App((mq) => seen = mq)));
      expect(seen.size, const Size(1280, 720));
      expect(seen.devicePixelRatio, 1.5);
      // For the rules about the screen itself (a phone's size).
      expect(AppZoom.drawn, 1.5);
      expect(tester.getRect(find.byKey(const Key('corner'))),
          const Rect.fromLTRB(1770, 1005, 1920, 1080));
    });

    testWidgets('a change, or a small window, never starts the app again',
        (tester) async {
      screen(tester, const Size(1920, 1080));
      late MediaQueryData seen;
      await tester.pumpWidget(AppZoom(child: _App((mq) => seen = mq)));
      for (final zoom in ['tv', '100', '125']) {
        AppZoom.choice.value = zoom;
        await tester.pump();
      }
      expect(seen.size, const Size(1536, 864));
      tester.view.physicalSize = const Size(800, 500);
      await tester.pump();
      expect(seen.size, const Size(800, 500));
      tester.view.physicalSize = const Size(1920, 1080);
      await tester.pump();
      expect(seen.size, const Size(1536, 864));
      expect(_App.starts, 1);
    });

    testWidgets('a click lands on what is under the mouse', (tester) async {
      screen(tester, const Size(1920, 1080));
      AppZoom.choice.value = 'tv';
      var clicks = 0;
      await tester.pumpWidget(AppZoom(
        child: MaterialApp(
          home: Stack(children: [
            Positioned(
              left: 700,
              top: 400,
              width: 50,
              height: 20,
              child: GestureDetector(
                  behavior: HitTestBehavior.opaque, onTap: () => clicks++),
            ),
          ]),
        ),
      ));
      await tester.tapAt(const Offset(1450, 820));
      expect(clicks, 1);
      await tester.tapAt(const Offset(725, 410));
      expect(clicks, 1);
    });

    testWidgets('a row dragged with the mouse keeps up with it',
        (tester) async {
      Future<double> dragged(String zoom) async {
        AppZoom.choice.value = zoom;
        final row = ScrollController();
        addTearDown(row.dispose);
        await tester.pumpWidget(AppZoom(
          child: MaterialApp(
            home: DesktopRowScroller(
              controller: row,
              child: ListView.builder(
                controller: row,
                scrollDirection: Axis.horizontal,
                itemExtent: 150,
                itemCount: 200,
                itemBuilder: (_, i) => Text('$i'),
              ),
            ),
          ),
        ));
        final mouse = await tester.startGesture(const Offset(1000, 500),
            kind: PointerDeviceKind.mouse);
        await mouse.moveBy(const Offset(-30, 0));
        await mouse.moveBy(const Offset(-400, 0));
        final moved = row.offset;
        await mouse.cancel();
        await tester.pumpWidget(const SizedBox());
        return moved;
      }

      screen(tester, const Size(1920, 1080));
      // 400 screen pixels = 200 of the app's at twice the size.
      final plain = await dragged('100');
      expect(plain, greaterThan(300));
      expect(await dragged('tv'), closeTo(plain / 2, 20));
    });
  });

  group('kept', () {
    Future<(StorageService, AppPreferences)> start(
        [Map<String, Object> saved = const {}]) async {
      SharedPreferences.setMockInitialValues(saved);
      final storage = StorageService();
      await storage.init();
      return (storage, AppPreferences(storage));
    }

    test('saved, used at once, and not for other devices', () async {
      final (storage, prefs) = await start();
      expect(prefs.appZoom, '100');
      prefs.setAppZoom('175');
      expect(AppZoom.choice.value, '175');
      expect(AppPreferences(storage).appZoom, '175');
      expect(storage.exportForTransfer().toString(),
          isNot(contains(AppConstants.keyAppZoom)));
    });
  });

  group('title pages', () {
    double most(String size, [String layout = 'auto']) =>
        PageScale.most(uiSize: size, layoutMode: layout);

    test('a TV, a tablet and a phone keep what they have', () {
      for (final size in ['compact', 'normal', 'large']) {
        expect(most(size), 2.2);
      }
    });

    test('a computer follows Interface size', () {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      expect(most('compact'), 1);
      expect(most('normal'), PageScale.computerMost);
      expect(most('large'), 2.2);
      // A computer on a TV that says so.
      expect(most('normal', 'tv'), 2.2);
      const monitor = Size(2560, 1440);
      expect(PageScale.of(monitor, most('normal')), PageScale.computerMost);
      expect(PageScale.of(monitor, most('large')), 2.2);
      // A small window is as before.
      expect(PageScale.of(const Size(1100, 620), most('normal')),
          closeTo(1.146, 0.001));
      expect(PageScale.of(const Size(800, 500), most('normal')), 1);
    });

    testWidgets('the movie page on a 2560x1440 screen', (tester) async {
      Future<double> titleSize(String uiSize, {bool computer = true}) async {
        debugDefaultTargetPlatformOverride =
            computer ? TargetPlatform.windows : TargetPlatform.android;
        SharedPreferences.setMockInitialValues(
            {AppConstants.keyUiSize: uiSize});
        final storage = StorageService();
        await storage.init();
        final prefs = AppPreferences(storage);
        await prefs.init();
        final playlist = PlaylistManager(storage, CatalogDatabase());
        final playback = PlaybackService(storage, playlist);
        await tester.pumpWidget(MultiProvider(
            providers: [
              Provider<StorageService>.value(value: storage),
              ChangeNotifierProvider.value(value: prefs),
              ChangeNotifierProvider.value(value: playlist),
              ChangeNotifierProvider.value(value: playback),
            ],
            child: MaterialApp(
                home: MovieDetailScreen(
                    channel: Channel(
                        id: 'p::xt_vod_1',
                        rawId: 'xt_vod_1',
                        playlistId: 'p',
                        name: 'The Desert Road',
                        group: 'Action',
                        url: 'http://x/movie/u/p/1.mkv',
                        onDemand: true)))));
        await tester.pump(const Duration(milliseconds: 100));
        final size =
            tester.widget<Text>(find.text('The Desert Road')).style!.fontSize!;
        // Interface size changed with the page open.
        if (computer && uiSize == 'normal') {
          prefs.setUiSize('large');
          await tester.pump();
          expect(
              tester
                  .widget<Text>(find.text('The Desert Road'))
                  .style!
                  .fontSize!,
              closeTo(34 * 2.2, 0.01));
        }
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 5));
        playback.dispose();
        playlist.dispose();
        prefs.dispose();
        debugDefaultTargetPlatformOverride = null;
        return size;
      }

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMessageHandler(
              'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
              (_) async => const StandardMessageCodec().encodeMessage([null]));
      screen(tester, const Size(2560, 1440));
      expect(await titleSize('compact'), 34);
      expect(await titleSize('normal'), closeTo(34 * 1.35, 0.01));
      expect(
          await titleSize('normal', computer: false), closeTo(34 * 2.2, 0.01));
    });
  });
}
