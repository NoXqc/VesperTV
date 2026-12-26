import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/screens/settings/theme_light_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:nox_iptv/utils/dunes.dart';
import 'package:nox_iptv/utils/filament.dart';
import 'package:nox_iptv/utils/looks.dart';
import 'package:nox_iptv/utils/theme_light.dart';
import 'package:nox_iptv/utils/vesper_sky.dart';
import 'package:nox_iptv/widgets/dunes_sand.dart';
import 'package:nox_iptv/widgets/filament_light.dart';
import 'package:nox_iptv/widgets/frost_bake.dart';
import 'package:nox_iptv/widgets/frost_glass.dart';
import 'package:nox_iptv/widgets/settings_scaffold.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Settings > Appearance > Theme > Theme brightness (owner, 2026-12-26: "the
/// deep blue looks nice on TV A but looks too light on TV B and I'd like it
/// darker there").
void main() {
  late StorageService storage;
  late AppPreferences prefs;

  Future<void> start([Map<String, Object> saved = const {}]) async {
    SharedPreferences.setMockInitialValues(saved);
    storage = StorageService();
    await storage.init();
    prefs = AppPreferences(storage);
    await prefs.init();
    prefs.isTelevision = true;
  }

  setUp(start);
  tearDown(() => ThemeLight.load(null));

  int argb(Color c) => c.toARGB32();

  test('as made until changed; darker and lighter keep the hue', () {
    const made = Color(0xFF0C2E63);
    expect(identical(ThemeLight.on('vesper.blue', made), made), isTrue);
    expect(argb(VesperGround.blue.glow), 0xFF0C2E63);
    ThemeLight.set('vesper.blue', 50);
    expect(argb(VesperGround.blue.glow), 0xFF061732);
    expect(argb(VesperGround.blue.panelFill) >> 24, 0x9E,
        reason: 'as see-through as before');
    ThemeLight.set('vesper.blue', 150);
    expect(argb(VesperGround.blue.glow), 0xFF124595);
    // The others stay.
    expect(argb(VesperGround.oxblood.glow), 0xFF350604);
    expect(argb(FilamentGround.midnight.glow), 0xFF051533);
  });

  test('only the stops; what is saved comes back', () {
    expect(ThemeLight.stops, hasLength(15));
    expect(ThemeLight.stops, contains(ThemeLight.asMade));
    final json = ThemeLight.set('frost', 63);
    expect(ThemeLight.percentOf('frost'), 60);
    ThemeLight.load(null);
    expect(ThemeLight.percentOf('frost'), 100);
    ThemeLight.load(json);
    expect(ThemeLight.percentOf('frost'), 60);
    expect(ThemeLight.set('frost', 100), isNull, reason: 'nothing to keep');
    for (final bad in ['no', '[3]', '{"frost":"x"}', '{"frost":900}']) {
      ThemeLight.load(bad);
      expect(ThemeLight.percentOf('frost'), 100, reason: bad);
    }
  });

  test("a picture: black over it, or dodged; Settings' own dim counts in", () {
    expect(ThemeLight.filter('dunes.night_tan'), isNull);
    final dim = ThemeLight.filter('dunes.night_tan', dim: 0.35)!;
    expect(dim.color.a, closeTo(0.35, 0.001));
    expect(dim.mode, BlendMode.srcATop);
    ThemeLight.set('dunes.night_tan', 50);
    final dark = ThemeLight.filter('dunes.night_tan', dim: 0.35)!;
    expect(dark.color.a, closeTo(1 - 0.5 * 0.65, 0.001));
    ThemeLight.set('dunes.night_tan', 150);
    final lit = ThemeLight.filter('dunes.night_tan')!;
    expect(lit.mode, BlendMode.colorDodge);
    expect(1 / (1 - lit.color.r), closeTo(1.5, 0.001));
  });

  test('each theme colour has its own; pure black and no theme have none', () {
    expect(prefs.themeLightKey, isNull);
    prefs.setThemeLight(50);
    expect(storage.getThemeLight(), isNull);
    prefs.setLook(AppLook.vesper, 'black');
    expect(prefs.themeLightKey, isNull);
    prefs.setLook(AppLook.vesper, 'blue');
    prefs.setThemeLight(60);
    prefs.setLook(AppLook.vesper, 'forest');
    expect(prefs.themeLight, 100);
    prefs.setLook(AppLook.filament, 'black');
    prefs.setThemeLight(20);
    prefs.setLook(AppLook.dunes, 'night_blue');
    expect(prefs.themeLightKey, DunesLook.nightBlue.lightKey);
    prefs.setLook(AppLook.frost);
    expect(prefs.themeLightKey, ThemeLight.frost);
    prefs.setLook(AppLook.vesper, 'blue');
    expect(prefs.themeLight, 60);
  });

  test("this device's: kept over a restart and for every profile, in its "
      'backup, never in a transfer or a sync', () async {
    prefs.setLook(AppLook.vesper, 'blue');
    prefs.setThemeLight(40);
    expect(storage.exportForTransfer().keys,
        isNot(contains(AppConstants.keyThemeLight)));
    expect(storage.exportForSync().keys,
        isNot(contains(AppConstants.keyThemeLight)));
    expect(storage.exportForBackup().keys,
        contains(AppConstants.keyThemeLight));
    await storage.setActiveViewerId('kid');
    prefs.reloadPaletteForViewer();
    prefs.setLook(AppLook.vesper, 'blue');
    expect(prefs.themeLight, 40);

    ThemeLight.load(null);
    final again = AppPreferences(storage);
    await again.init();
    expect(ThemeLight.percentOf(VesperGround.blue.lightKey), 40);
  });

  /// What is on screen at [at], after everything settled.
  Future<Color> pixel(WidgetTester tester, Offset at) async {
    await tester.pumpAndSettle();
    final view = tester.binding.renderViews.first;
    late Color found;
    await tester.runAsync(() async {
      final image = await (view.debugLayer! as OffsetLayer)
          .toImage(Offset.zero & const Size(960, 540));
      final data = (await image.toByteData(
          format: ui.ImageByteFormat.rawStraightRgba))!;
      final i = (at.dy.round() * 960 + at.dx.round()) * 4;
      found = Color.fromARGB(255, data.getUint8(i), data.getUint8(i + 1),
          data.getUint8(i + 2));
      image.dispose();
    });
    return found;
  }

  Future<void> show(WidgetTester tester, Widget page) async {
    tester.view.physicalSize = const Size(960, 540);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MultiProvider(
        providers: [
          Provider.value(value: storage),
          ChangeNotifierProvider.value(value: prefs),
        ],
        child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: ThemeData.dark(),
            home: page)));
    await tester.pumpAndSettle();
  }

  testWidgets('a ground on screen follows at once: Vesper, Filament, Frost',
      (tester) async {
    final bake = FrostBake();
    addTearDown(bake.dispose);
    await show(
        tester,
        Consumer<AppPreferences>(
            builder: (_, p, __) => switch (p.look) {
                  AppLook.filament => FilamentBackdrop(p.filamentOn!),
                  AppLook.frost => FrostBackdrop(
                      primary: p.palette.primary,
                      secondary: p.palette.secondary,
                      bake: bake),
                  _ => const SettingsBackdrop(),
                }));
    for (final (look, version) in [
      (AppLook.vesper, 'blue'),
      (AppLook.filament, 'midnight'),
      (AppLook.frost, ''),
    ]) {
      prefs.setLook(look, version);
      const at = Offset(250, 120);
      final made = await pixel(tester, at);
      prefs.setThemeLight(50);
      final dark = await pixel(tester, at);
      prefs.setThemeLight(150);
      final lit = await pixel(tester, at);
      double sum(Color c) => c.r + c.g + c.b;
      expect(sum(dark), closeTo(sum(made) * 0.5, 0.03), reason: look.id);
      expect(sum(lit), closeTo(sum(made) * 1.5, 0.03), reason: look.id);
      prefs.setThemeLight(100);
      expect(await pixel(tester, at), made, reason: look.id);
    }
  });

  testWidgets('Dunes: its picture is drawn darker or lighter', (tester) async {
    prefs.setLook(AppLook.dunes, 'night_tan');
    await show(
        tester,
        Consumer<AppPreferences>(
            builder: (_, p, __) => DunesBackdrop(p.dunesOn!)));
    Image image() => tester.widget<Image>(find.byType(Image));
    expect(image().color, isNull);
    prefs.setThemeLight(40);
    await tester.pump();
    expect(image().color!.a, closeTo(0.6, 0.001));
    prefs.setThemeLight(120);
    await tester.pump();
    expect(image().colorBlendMode, BlendMode.colorDodge);
  });

  testWidgets('the page: Left darker, Right lighter, Reset', (tester) async {
    prefs.setLook(AppLook.vesper, 'blue');
    await show(tester, const ThemeLightScreen());
    expect(find.text('Vesper theme · Deep blue'), findsOneWidget);
    Future<void> press(LogicalKeyboardKey key, [int times = 1]) async {
      for (var i = 0; i < times; i++) {
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
      }
    }

    await press(LogicalKeyboardKey.arrowLeft, 4);
    expect(prefs.themeLight, 60);
    expect(find.text('60%'), findsOneWidget);
    await press(LogicalKeyboardKey.arrowLeft, 20);
    expect(prefs.themeLight, 10);
    await press(LogicalKeyboardKey.arrowRight, 20);
    expect(prefs.themeLight, 150);
    await press(LogicalKeyboardKey.arrowDown);
    await press(LogicalKeyboardKey.select);
    expect(prefs.themeLight, 100);
    expect(storage.getThemeLight(), isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the page fits a phone, upright and on its side',
      (tester) async {
    prefs.setLook(AppLook.vesper, 'oxblood');
    await show(tester, const ThemeLightScreen());
    for (final size in const [Size(390, 844), Size(844, 390)]) {
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: '$size');
    }
  });
}
