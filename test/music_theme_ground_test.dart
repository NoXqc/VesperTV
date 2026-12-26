import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/screens/music/music_glass_screen.dart';
import 'package:nox_iptv/screens/music/music_ground.dart';
import 'package:nox_iptv/screens/music/music_now_playing.dart';
import 'package:nox_iptv/screens/music/music_screen.dart';
import 'package:nox_iptv/screens/music/music_settings_parts.dart';
import 'package:nox_iptv/screens/music/music_widgets.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/music/music_library.dart';
import 'package:nox_iptv/services/music/music_look.dart';
import 'package:nox_iptv/services/music/music_models.dart';
import 'package:nox_iptv/services/music/music_player.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/utils/looks.dart';
import 'package:nox_iptv/widgets/dunes_sand.dart';
import 'package:nox_iptv/widgets/filament_light.dart';
import 'package:nox_iptv/widgets/frost_glass.dart';
import 'package:nox_iptv/widgets/settings_scaffold.dart';
import 'package:nox_iptv/widgets/vesper_backdrop.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// V-Musik on the viewer's own look (owner, 2026-12-25, with a photo of its
/// Home on their phone: "I'd add a : use VesperTV theme. So instead of plain
/// black I could have the other theme behind").
void main() {
  late StorageService storage;
  late AppPreferences prefs;

  const song = MusicTrack(
    videoId: 'v1',
    title: 'Blinding Lights',
    artists: [MusicArtistRef('The Weeknd')],
    thumbnail: 'https://lh3.googleusercontent.com/cover=w544-h544-l90-rj',
  );

  Future<void> setUpApp({bool tv = false, bool playing = false}) async {
    SharedPreferences.setMockInitialValues({});
    storage = StorageService();
    await storage.init();
    MusicLibrary.instance = MusicLibrary(storage);
    MusicPlayer.storageHook = storage;
    MusicLook.instance = MusicLook();
    MusicSettingsCard.debugReset();
    if (playing) {
      await storage.setMusicQueue(jsonEncode({
        'songs': [song.toJson()],
        'index': 0,
        'positionMs': 0,
      }));
      MusicPlayer.instance.restore();
    }
    prefs = AppPreferences(storage);
    await prefs.init();
    prefs.isTelevision = tv;
  }

  tearDown(() {
    MusicLibrary.instance = null;
    MusicPlayer.storageHook = null;
    MusicPlayer.instance.debugReset();
    MusicLook.instance = MusicLook();
  });

  Future<void> show(WidgetTester tester, Widget page,
      {Size size = const Size(390, 844)}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ChangeNotifierProvider.value(
        value: prefs, child: MaterialApp(home: page)));
    await tester.pump(const Duration(milliseconds: 100));
  }

  Color? pageColour(WidgetTester tester) => tester
      .widget<Scaffold>(find.byKey(const ValueKey('music-page')).last)
      .backgroundColor;

  test('off at first, kept, synced with the rest of the look, reset', () async {
    await setUpApp();
    final look = MusicLook.instance;
    expect(look.appTheme, isFalse);
    expect(look.isDefault, isTrue);
    look.setFrost(false);
    // Nothing new in what is saved for who never turned it on.
    expect(
        jsonDecode(storage.getMusicLook()!) as Map, isNot(contains('theme')));
    look.setAppTheme(true);
    expect(MusicLook().appTheme, isTrue);
    expect(MusicLook().frost, isFalse);
    expect(look.isDefault, isFalse);
    look.setAppTheme(false);
    expect(MusicLook().appTheme, isFalse);
    look.setAppTheme(true);
    look.reset();
    expect(MusicLook().appTheme, isFalse);
    await storage.setMusicLook('{"theme":"yes"}');
    expect(MusicLook().appTheme, isFalse);
  });

  testWidgets('off: black as ever, whatever the look', (tester) async {
    await setUpApp();
    prefs.setLook(AppLook.dunes);
    await show(tester, const MusicSettingsPage(title: 'Page', children: []));
    expect(find.byType(MusicThemeGround), findsNothing);
    expect(find.byType(DunesBackdrop), findsNothing);
    expect(pageColour(tester), MusicStyle.background);
  });

  for (final (look, ground) in const [
    (AppLook.vesper, VesperBackdrop),
    (AppLook.frost, FrostBackdrop),
    (AppLook.filament, FilamentBackdrop),
    (AppLook.dunes, DunesBackdrop),
    (AppLook.standard, SettingsBackdrop),
  ]) {
    testWidgets('on: ${look.name} stands behind a see-through page',
        (tester) async {
      await setUpApp();
      prefs.setLook(look);
      MusicLook.instance.setAppTheme(true);
      await show(tester, const MusicSettingsPage(title: 'Page', children: []));
      expect(
          find.descendant(
              of: find.byType(MusicThemeGround), matching: find.byType(ground)),
          findsOneWidget);
      expect(pageColour(tester), Colors.transparent);
      final bar = tester.widget<AppBar>(find.byType(AppBar));
      expect(bar.backgroundColor, Colors.transparent);
      expect(bar.scrolledUnderElevation, 0);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('on with OLED black: black is the look', (tester) async {
    await setUpApp();
    prefs.setOledBlack(true);
    MusicLook.instance.setAppTheme(true);
    await show(tester, const MusicSettingsPage(title: 'Page', children: []));
    expect(find.byType(SettingsBackdrop), findsNothing);
    final box = tester.widget<ColoredBox>(find
        .descendant(
            of: find.byType(MusicThemeGround),
            matching: find.byType(ColoredBox))
        .first);
    expect(box.color, Colors.black);
  });

  testWidgets('the switch changes the page it is on, and the look can change',
      (tester) async {
    await setUpApp();
    prefs.setLook(AppLook.dunes);
    await show(tester, const MusicLookScreen());
    Color? panel() => tester
        .widget<Material>(find
            .descendant(
                of: find.byType(MusicPanel).first,
                matching: find.byType(Material))
            .first)
        .color;
    expect(panel(), MusicStyle.card);
    final scaffold = tester.state(find.byKey(const ValueKey('music-page')));
    await tester.tap(find.text('Use VesperTV theme'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(MusicLook.instance.appTheme, isTrue);
    expect(find.byType(DunesBackdrop), findsOneWidget);
    expect(panel(), MusicStyle.cardOnLook);
    // The page itself stayed: its scroll and the remote's place with it.
    expect(tester.state(find.byKey(const ValueKey('music-page'))), scaffold);
    prefs.setLook(AppLook.filament, 'oxblood');
    await tester.pump();
    expect(find.byType(DunesBackdrop), findsNothing);
    expect(find.byType(FilamentBackdrop), findsOneWidget);
    await tester.tap(find.text('Use VesperTV theme'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(MusicThemeGround), findsNothing);
    expect(panel(), MusicStyle.card);
  });

  testWidgets('TV: the remote starts on the first card', (tester) async {
    await setUpApp(tv: true);
    await show(tester, const MusicLookScreen(), size: const Size(960, 540));
    await tester.pump();
    final focused = FocusManager.instance.primaryFocus!.context!;
    expect(
        find.descendant(
            of: find.byType(MusicSettingsCard).first,
            matching: find.byElementPredicate((e) => e == focused)),
        findsOneWidget);
  });

  testWidgets("V-Musik's own tabs stand on it too", (tester) async {
    await setUpApp();
    prefs.setLook(AppLook.vesper);
    MusicLook.instance.setAppTheme(true);
    await show(tester, const MusicScreen());
    expect(find.byType(VesperBackdrop), findsOneWidget);
    // Alive as on Home.
    expect(
        tester
            .widget<VesperBackdrop>(find.byType(VesperBackdrop))
            .shootingStars,
        isTrue);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets("a photo at the top thins out over the look, not to black",
      (tester) async {
    await setUpApp();
    const page = MusicScaffold(
        body: SizedBox(
            height: 200, child: MusicBannerFade(child: Placeholder())));
    await show(tester, page);
    expect(find.byType(ShaderMask), findsNothing);
    MusicLook.instance.setAppTheme(true);
    await tester.pump();
    expect(find.byType(ShaderMask), findsOneWidget);
  });

  testWidgets('Now playing: its own choice, whatever the switch says',
      (tester) async {
    await setUpApp(playing: true);
    prefs.setLook(AppLook.dunes);
    MusicLook.instance.setAppTheme(true);
    await show(tester, const MusicNowPlaying());
    expect(find.byType(DunesBackdrop), findsNothing);
    MusicLook.instance.setBackdrop(MusicBackdrop.theme);
    await tester.pump();
    expect(find.byType(DunesBackdrop), findsOneWidget);
    expect(MusicLook().backdrop, MusicBackdrop.theme);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 3));
  });
}
