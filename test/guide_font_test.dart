import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/epg_program.dart';
import 'package:nox_iptv/models/m3u_group.dart';
import 'package:nox_iptv/models/profile_copy.dart';
import 'package:nox_iptv/screens/settings/guide_font_screen.dart';
import 'package:nox_iptv/screens/tv_home_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/profile_keys.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/viewer_profile_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:nox_iptv/utils/group_colors.dart';
import 'package:nox_iptv/utils/guide_font.dart';
import 'package:nox_iptv/utils/route_observer.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

/// Settings > Appearance > Live TV > Guide text (Discord, 2026-12-26: "change the
/// guide font size ... like a slider how the poster art is ... still like to
/// keep the normal view"; owner: "also add font style while at it").
Channel _ch(int i, String name) => Channel(
    id: 'p::$i.ca',
    rawId: '$i.ca',
    playlistId: 'p',
    name: name,
    group: 'Sports',
    url: 'http://host:80/live/u/pw/$i.ts');
final _channels = [
  _ch(1, 'TSN 1 HD'),
  _ch(2, 'Sportsnet Ontario HD'),
  _ch(3, 'RDS'),
  _ch(4, 'The Weather Network Ottawa'),
];
const _titles = [
  'NHL Hockey: Montreal Canadiens at Toronto Maple Leafs, from Scotiabank Arena',
  'Sportsnet Central',
  'Hockey 360 : le grand debat du samedi soir avec les analystes',
  'Local Forecast',
];

class _Playlist extends PlaylistManager {
  _Playlist(StorageService storage) : super(storage, CatalogDatabase());
  @override
  List<Channel> get channels => _channels;
  @override
  List<M3uGroup> get tvGroups =>
      [M3uGroup(title: 'Sports', playlistId: 'p', channels: _channels)];
  @override
  List<Channel> visibleChannels(
          {String? playlistId, String? groupTitle, required String category}) =>
      _channels;
  @override
  bool isPlaylistEnabled(String playlistId) => true;
  @override
  List<Channel> catchupLiveChannels() => const [];
}

class _Epg extends EpgService {
  _Epg(super.storage);
  final _lists = <String, List<EpgProgram>>{};
  @override
  List<EpgProgram> getPrograms(String channelId) => _lists[channelId] ??= () {
        final now = DateTime.now();
        final row = _channels.indexWhere((c) => c.epgId == channelId);
        final from = DateTime(now.year, now.month, now.day, now.hour);
        return [
          for (var i = 0; i < 6; i++)
            EpgProgram(
                channelId: channelId,
                title: _titles[(row + i) % _titles.length],
                start: from.add(Duration(minutes: 60 * i)),
                stop: from.add(Duration(minutes: 60 * (i + 1)))),
        ];
      }();
  @override
  EpgProgram? getCurrentProgram(String channelId) => getPrograms(channelId)
      .where((p) => p.isNowPlaying(DateTime.now()))
      .firstOrNull;
  @override
  EpgProgram? getNextProgram(String channelId) => getPrograms(channelId)
      .where((p) => p.start.isAfter(DateTime.now()))
      .firstOrNull;
}

class _Platform extends VideoPlayerPlatform {
  @override
  Future<void> init() async {}
  @override
  Widget buildView(int id) => const SizedBox();
  @override
  Future<void> dispose(int id) async {}
}

void main() {
  setUp(() {
    final previousPlatform = VideoPlayerPlatform.instance;
    VideoPlayerPlatform.instance = _Platform();
    addTearDown(() => VideoPlayerPlatform.instance = previousPlatform);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMessageHandler(
        'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
        (_) async => const StandardMessageCodec().encodeMessage([null]));
    messenger.setMockMethodCallHandler(
        const MethodChannel('vespertv/stats'), (_) async => null);
  });

  Future<AppPreferences> pump(WidgetTester tester, Widget home,
      {GuideFont font = GuideFont.standard,
      String mode = 'timeline',
      String uiSize = 'normal',
      bool larger = false,
      bool twoLineNames = false,
      String look = '',
      Size size = const Size(960, 540),
      ThemeData? theme}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({
      AppConstants.keyShowClock: false,
    });
    final storage = StorageService();
    await storage.init();
    final prefs = AppPreferences(storage);
    await prefs.init();
    prefs.isTelevision = true;
    prefs.guideViewMode = mode;
    prefs.guideFullVideo = false;
    prefs.setUiSize(uiSize);
    if (larger) prefs.setGuideLarger(true);
    prefs.setGuideTwoLineNames(twoLineNames);
    if (look == 'dunes') prefs.setDunes('night_tan');
    if (look == 'filament') prefs.setFilament('black');
    prefs.setGuideFont(font);
    final playlist = _Playlist(storage);
    final playback = PlaybackService(storage, playlist);
    final epg = _Epg(storage);
    final viewers = ViewerProfileService(storage, playlist, playback);
    await tester.pumpWidget(MultiProvider(
        providers: [
          Provider.value(value: storage),
          ChangeNotifierProvider.value(value: prefs),
          ChangeNotifierProvider<PlaylistManager>.value(value: playlist),
          ChangeNotifierProvider.value(value: playback),
          ChangeNotifierProvider<EpgService>.value(value: epg),
          ChangeNotifierProvider.value(value: viewers),
          ChangeNotifierProvider(create: (_) => ArchiveService(storage)),
        ],
        child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: theme,
            navigatorObservers: [appRouteObserver],
            home: home)));
    await tester.pumpAndSettle();
    addTearDown(() async {
      await playback.stop();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 20));
      playback.dispose();
      viewers.dispose();
      playlist.dispose();
      prefs.dispose();
      epg.dispose();
      await tester.pump();
    });
    return prefs;
  }

  Future<void> openGroup(WidgetTester tester) async {
    // Filament writes the groups in capitals.
    await tester
        .tap(find.textContaining(RegExp(r'^sports$', caseSensitive: false)));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 20));
    await tester.pumpAndSettle();
  }

  /// The programme titles drawn in the guide's rows.
  List<Text> titles(WidgetTester tester) => [
        for (final t in tester.widgetList<Text>(find.byType(Text)))
          if (_titles.contains(t.data) &&
              t.style?.fontWeight != FontWeight.w600)
            t
      ];
  List<GuideChannelName> names(WidgetTester tester) => tester
      .widgetList<GuideChannelName>(find.byType(GuideChannelName))
      .toList();

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key,
      [int times = 1]) async {
    for (var i = 0; i < times; i++) {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
    }
  }

  group('GuideFont', () {
    test('the usual one leaves every style alone', () {
      const own = TextStyle(fontSize: 12, fontFamily: 'Jost');
      expect(identical(GuideFont.standard.wear(own), own), isTrue);
      expect(GuideFont.decode(null), GuideFont.standard);
      expect(GuideFont.decode('not json'), GuideFont.standard);
      expect(GuideFont.decode('[1]'), GuideFont.standard);
    });

    test('saved and read back; a size from elsewhere lands on a stop', () {
      const font = GuideFont(percent: 130, font: 'condensed', bold: true);
      expect(GuideFont.decode(font.encode()), font);
      expect(GuideFont.decode('{"size":133}').percent, 135);
      expect(GuideFont.decode('{"size":900}').percent, 160);
      expect(GuideFont.decode('{"size":10}').percent, 80);
      expect(GuideFont.sizes, hasLength(17));
      // A font a newer app saved: the usual one here, and kept.
      final newer = GuideFont.decode('{"size":100,"font":"comic"}');
      expect(newer.fontIndex, 0);
      expect(newer.fontName, 'Default');
      expect(newer.family, isNull);
      expect(newer.copyWith(percent: 120).font, 'comic');
    });

    test('size, typeface and weight', () {
      const own = TextStyle(fontSize: 12);
      final big = const GuideFont(percent: 150).wear(own);
      expect(big.fontSize, 18);
      expect(big.fontFamily, isNull, reason: "the look's own typeface stays");
      expect(big.fontVariations, isNull);
      expect(
          const GuideFont(percent: 150).wear(own, maxScale: 1.25).fontSize, 15);
      final condensed = const GuideFont(font: 'condensed').wear(own);
      expect(condensed.fontFamily, 'RobotoCondensed');
      expect(condensed.fontSize, 12);
      expect(condensed.fontVariations, const [FontVariation('wght', 400)]);
      final bold = const GuideFont(font: 'jost', bold: true).wear(own);
      expect(bold.fontWeight, FontWeight.w700);
      expect(bold.fontVariations, const [FontVariation('wght', 700)]);
      // A look's own weight (Filament's names) goes with it.
      final own620 = const GuideFont(font: 'archivo').wear(const TextStyle(
          fontSize: 12, fontVariations: [FontVariation('wght', 620)]));
      expect(own620.fontVariations, const [FontVariation('wght', 620)]);
    });

    test('two lines while they fit, tighter first, then one', () {
      // A normal row has 48 px for a title.
      expect(GuideFont.fit(12, 48), (lines: 2, height: null));
      final at160 = GuideFont.fit(12 * 1.6, 48);
      expect(at160.lines, 2);
      expect(at160.height, closeTo(1.25, 0.001));
      // Compact guide: 32 px.
      expect(GuideFont.fit(12 * 1.1, 32).lines, 2);
      expect(GuideFont.fit(12 * 1.3, 32), (lines: 1, height: null));
      // Compact UI: one line, 24 px.
      final compact = GuideFont.fit(12 * 1.6, 24, maxLines: 1);
      expect(compact.lines, 1);
      expect(compact.height, closeTo(1.25, 0.001));
      for (final size in GuideFont.sizes) {
        for (final room in [24.0, 32.0, 40.0, 48.0, 68.0]) {
          final drawn = 12.0 * size / 100;
          final fit = GuideFont.fit(drawn, room);
          expect(fit.lines * drawn * (fit.height ?? 1.43),
              lessThanOrEqualTo(room + 0.001),
              reason: '$size % in $room px');
        }
      }
    });

    test('the channel column grows with the names, never shrinks', () {
      expect(guideColumnWidth(264, 'normal', 960, textScale: 0.8), 264);
      expect(guideColumnWidth(264, 'normal', 960, textScale: 1.3), 308);
      expect(guideColumnWidth(264, 'normal', 960, textScale: 1.6), 351);
      // Never past 45 % of the screen.
      expect(guideColumnWidth(264, 'wider', 960, textScale: 1.6), 432);
      // The font alone stops at the room given; a chosen width doesn't.
      expect(
          guideColumnWidth(332, 'normal', 960, textScale: 1.6, textRoom: 360),
          360);
      expect(guideColumnWidth(332, 'wide', 960, textScale: 1.6, textRoom: 360),
          432);
    });

    test('per profile: in a copy of Main, and known as a profile setting', () {
      expect(
          copyMainKey(AppConstants.keyGuideFont, {ProfileCopy.home}), isTrue);
      expect(isProfileKeyBase(AppConstants.keyGuideFont), isTrue);
    });
  });

  group('the Timeline guide', () {
    testWidgets('the usual size until changed', (tester) async {
      final prefs = await pump(tester, const TvHomeScreen());
      await openGroup(tester);
      expect(prefs.guideFont, GuideFont.standard);
      expect(titles(tester), isNotEmpty);
      for (final t in titles(tester)) {
        // Two lines in a 40 px row, a little closer together.
        expect((t.style!.fontSize, t.style!.height, t.maxLines), (12, 1.25, 2));
        expect(t.style!.fontFamily, isNull);
      }
      expect({for (final n in names(tester)) n.style.fontSize}, {12.0});
      expect(tester.getSize(find.byKey(const ValueKey('guide-channel-column'))),
          const Size(264, 32));
    });

    testWidgets('changed while it shows: bigger writing, the same rows',
        (tester) async {
      final prefs = await pump(tester, const TvHomeScreen());
      await openGroup(tester);
      final name = find.text('Sportsnet Ontario HD');
      final below = find.text('The Weather Network Ottawa');
      final step = tester.getCenter(below).dy - tester.getCenter(name).dy;
      prefs.setGuideFont(
          const GuideFont(percent: 150, font: 'condensed', bold: true));
      await tester.pumpAndSettle();
      expect(titles(tester), isNotEmpty);
      for (final t in titles(tester)) {
        expect(t.style!.fontSize, 18);
        expect(t.style!.fontFamily, 'RobotoCondensed');
        expect(t.style!.fontWeight, FontWeight.w700);
        expect(t.maxLines, 1, reason: 'a 40 px row');
      }
      expect({for (final n in names(tester)) n.style.fontSize}, {18.0});
      expect(tester.getCenter(below).dy - tester.getCenter(name).dy, step,
          reason: 'the rows keep their height');
      expect(
          tester
              .getSize(find.byKey(const ValueKey('guide-channel-column')))
              .width,
          337);
      expect(tester.takeException(), isNull);
    });

    testWidgets('one line once two no longer fit', (tester) async {
      await pump(tester, const TvHomeScreen(),
          twoLineNames: true, font: const GuideFont(percent: 160));
      await openGroup(tester);
      expect({for (final t in titles(tester)) t.maxLines}, {1});
      // Nor do 40 px hold a name's two lines at the biggest size.
      expect({for (final n in names(tester)) n.twoLines}, {false});
      expect(tester.takeException(), isNull);
    });

    testWidgets('Larger guide: a quarter bigger, on top of Guide text',
        (tester) async {
      final prefs = await pump(tester, const TvHomeScreen(), larger: true);
      await openGroup(tester);
      expect(titles(tester), isNotEmpty);
      for (final t in titles(tester)) {
        expect((t.style!.fontSize, t.maxLines), (15, 2));
        expect(t.style!.fontFamily, isNull);
      }
      expect({for (final n in names(tester)) n.style.fontSize}, {15.0});
      prefs.setGuideFont(const GuideFont(percent: 120));
      await tester.pumpAndSettle();
      expect({for (final t in titles(tester)) t.style!.fontSize}, {18.0});
      expect(prefs.guideFont.percent, 120, reason: 'the slider as chosen');
      prefs.setGuideLarger(false);
      await tester.pumpAndSettle();
      expect({for (final t in titles(tester)) t.style!.fontSize},
          {closeTo(14.4, 0.001)});
      expect(tester.takeException(), isNull);
    });

    for (final (uiSize, look) in [
      ('compact', ''),
      ('large', ''),
      ('normal', ''),
      ('normal', 'larger'),
      ('compact', 'larger'),
      ('large', 'larger'),
      ('normal', 'dunes'),
      ('normal', 'filament'),
    ]) {
      testWidgets('160 % fits: Interface size $uiSize $look', (tester) async {
        await pump(tester, const TvHomeScreen(),
            uiSize: uiSize,
            look: look,
            larger: look == 'larger',
            twoLineNames: true,
            font: const GuideFont(percent: 160, font: 'serif', bold: true));
        await openGroup(tester);
        expect(titles(tester), isNotEmpty);
        // No title or name taller than its room.
        final row = look == 'larger' && uiSize != 'large'
            ? 58.0
            : {'compact': 34.0, 'normal': 40.0, 'large': 78.0}[uiSize]!;
        // Dunes has 2 px around a block, Filament none, the others 1.
        final gaps = switch (look) { 'dunes' => 4, 'filament' => 0, _ => 2 };
        for (final t in titles(tester)) {
          expect(tester.getSize(find.byWidget(t)).height,
              lessThanOrEqualTo(row - gaps - 8 + 0.01));
        }
        for (final n in find.byType(GuideChannelName).evaluate()) {
          expect(n.size!.height, lessThanOrEqualTo(row));
        }
        expect(tester.takeException(), isNull);
      });
    }
  });

  testWidgets('programme details under a row grow with it', (tester) async {
    final prefs = await pump(tester, const TvHomeScreen(),
        font: const GuideFont(percent: 160));
    prefs.setGuideFullVideo(true);
    await tester.pumpAndSettle();
    await openGroup(tester);
    // Tabs, Favourites ... Sports, the guide, its second channel.
    await press(tester, LogicalKeyboardKey.arrowRight);
    await press(tester, LogicalKeyboardKey.arrowDown, 4);
    await press(tester, LogicalKeyboardKey.arrowRight);
    await press(tester, LogicalKeyboardKey.arrowDown);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    final left = tester.widget<Text>(find.textContaining('min left'));
    expect(left.style!.fontSize, closeTo(12 * 1.6, 0.001));
    expect(tester.takeException(), isNull);
  });

  testWidgets('the Live guide: names and programmes follow', (tester) async {
    final prefs = await pump(tester, const TvHomeScreen(), mode: 'live');
    await openGroup(tester);
    double? nameSize() => tester
        .widget<Text>(find
            .descendant(of: find.byType(ListView), matching: find.text('RDS'))
            .first)
        .style
        ?.fontSize;
    expect(nameSize(), isNull, reason: 'the page text size, as before');
    prefs.setGuideFont(const GuideFont(percent: 150, font: 'mono'));
    await tester.pumpAndSettle();
    expect(nameSize(), 21);
    expect(
        titles(tester).any((t) =>
            t.style?.fontSize == 18 && t.style?.fontFamily == 'VesperMono'),
        isTrue);
    expect(tester.takeException(), isNull);
  });

  group('Settings > Guide text', () {
    testWidgets('the remote: a step changes the preview and the guide at once',
        (tester) async {
      final prefs = await pump(tester, const GuideFontScreen());
      expect(find.byType(GuideFontPreview), findsOneWidget);
      expect(find.text('TSN 1 HD'), findsOneWidget,
          reason: "the viewer's own channels");
      expect({for (final t in titles(tester)) t.style!.fontSize}, {12.0});
      // Text size has the remote first.
      await press(tester, LogicalKeyboardKey.arrowRight, 6);
      expect(prefs.guideFont.percent, 130);
      expect(find.text('130%'), findsOneWidget);
      expect({for (final t in titles(tester)) t.style!.fontSize},
          {closeTo(15.6, 0.001)});
      await press(tester, LogicalKeyboardKey.arrowLeft);
      expect(prefs.guideFont.percent, 125);
      // Font, then Bold.
      await press(tester, LogicalKeyboardKey.arrowDown);
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(prefs.guideFont.font, 'condensed');
      expect(find.text('Condensed'), findsOneWidget);
      await press(tester, LogicalKeyboardKey.arrowDown);
      await press(tester, LogicalKeyboardKey.select);
      expect(prefs.guideFont.bold, isTrue);
      expect(GuideFont.decode(prefs.storage.getGuideFont()), prefs.guideFont);
      // The colour, on the same page (owner, 2026-12-26).
      Set<Color?> colors() => {for (final t in titles(tester)) t.style!.color};
      expect(colors(), {Colors.white});
      await press(tester, LogicalKeyboardKey.arrowDown);
      await press(tester, LogicalKeyboardKey.arrowRight, 2);
      expect(prefs.guideTextColor, 'red');
      expect(find.text('Red'), findsOneWidget);
      expect(colors(), {GroupColor.of('red')});
      expect(GuideFontScreen.summary(prefs), '125% · Condensed · Bold · Red');
      // Reset: all of it.
      await press(tester, LogicalKeyboardKey.arrowDown);
      await press(tester, LogicalKeyboardKey.select);
      expect(prefs.guideFont, GuideFont.standard);
      expect(prefs.storage.getGuideFont(), isNull);
      expect(prefs.guideTextColor, '');
      expect(colors(), {Colors.white});
      expect(GuideFontScreen.summary(prefs), isNull);
      // Up leaves every row.
      await press(tester, LogicalKeyboardKey.arrowUp, 4);
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(prefs.guideFont.percent, 105);
      expect(tester.takeException(), isNull);
    });

    for (final (size, uiSize) in [
      (const Size(960, 540), 'large'),
      (const Size(390, 844), 'normal'),
      (const Size(844, 390), 'normal'),
    ]) {
      testWidgets('fits $size, Interface size $uiSize', (tester) async {
        final prefs = await pump(tester, const GuideFontScreen(),
            size: size, uiSize: uiSize);
        for (final font in GuideFont.fonts) {
          prefs.setGuideFont(GuideFont(percent: 160, font: font.$1));
          await tester.pumpAndSettle();
        }
        expect(tester.takeException(), isNull);
      });
    }
  });
}
