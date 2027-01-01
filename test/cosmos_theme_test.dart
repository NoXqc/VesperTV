// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nox_iptv/screens/settings/settings_menu_screen.dart';
import 'package:nox_iptv/screens/settings/supporters_lounge_screen.dart';
import 'package:nox_iptv/screens/walkthrough/steps/look_pictures.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/device_memory_service.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/supporters_lounge.dart';
import 'package:nox_iptv/services/vesper_ai/vesper_tools.dart';
import 'package:nox_iptv/services/viewer_profile_service.dart';
import 'package:nox_iptv/utils/app_store.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:nox_iptv/utils/looks.dart';
import 'package:nox_iptv/utils/theme_light.dart';
import 'package:nox_iptv/utils/vesper_sky.dart';
import 'package:nox_iptv/widgets/vesper_backdrop.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Cosmos, the supporters' theme (owner, 2026-12-30: "a theme for them isn't
/// a *feature* it's simply cosmetic"; "Gold dust and Nebula ... both in the
/// same theme with just a switch ... make sure we can still adjust
/// brightness"; "all three are nice").
class _Host implements VesperHost {
  @override
  Future<bool> confirm(String question, Map<String, Object?> args) async =>
      true;
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  late StorageService storage;
  late AppPreferences prefs;
  final lounge = SupportersLounge.instance;

  setUp(() {
    debugFoldSettingsSections = true;
    resetSettingsFolds();
    addTearDown(() => debugFoldSettingsSections = false);
    lounge.debugReset();
    ThemeLight.load(null);
    SupportersLounge.debugClient = MockClient((r) async => http.Response(
        jsonEncode(r.url.path.endsWith('/wall')
            ? const {}
            : const {'kind': 'supporter', 'name': 'Mia', 'messages': []}),
        200));
  });
  tearDown(() {
    lounge.debugReset();
    SupportersLounge.debugClient = null;
    debugAppStoreBuild = null;
    ThemeLight.load(null);
  });

  Future<void> start([Map<String, Object> saved = const {}]) async {
    SharedPreferences.setMockInitialValues(saved);
    storage = StorageService();
    await storage.init();
    lounge.load(await SharedPreferences.getInstance());
    prefs = AppPreferences(storage);
    await prefs.init();
  }

  /// The app closed and opened again on what it saved; [without] the code =
  /// another device of theirs that has none.
  Future<void> restart({bool without = false}) async {
    final p = await SharedPreferences.getInstance();
    lounge.debugReset();
    await start({
      for (final k in p.getKeys())
        if (!without || k != AppConstants.keySupporter) k: p.get(k)!,
    });
  }

  Future<void> unlock() async =>
      expect(await lounge.unlock('VESPER-7K2Q-M4XD'), isNull);

  group('without a code', () {
    test('it can not be put on, by any way in', () async {
      await start();
      prefs.setTheme('cosmos');
      prefs.setLook(AppLook.cosmos, 'nebula');
      prefs.setVesper('aurora');
      expect(prefs.themeId, 'dark');
      expect(prefs.vesperOn, isNull);
      // Another theme isn't lost by trying.
      prefs.setLook(AppLook.vesper, 'forest');
      prefs.setTheme('cosmos');
      expect((prefs.themeId, prefs.lookVersion), ('vesper', 'forest'));
    });

    test('its colours are not offered, nor is it in the setup', () async {
      await start();
      expect(AppPreferences.palettes, [
        ...AppConstants.cyberpunkPalettes,
        ...AppConstants.heroPalettes,
      ]);
      expect(AppLook.offered, isNot(contains(AppLook.cosmos)));
      await unlock();
      expect(AppPreferences.palettes.map((p) => p.id),
          containsAll(['gold_dust', 'nebula', 'aurora', 'black_hole']));
      expect(AppLook.offered, contains(AppLook.cosmos));
    });
  });

  test('each sky comes with its accent, and is there after a restart',
      () async {
    await start();
    prefs.setLook(AppLook.vesper, 'blue');
    prefs.setPalette(
        AppConstants.cyberpunkPalettes.firstWhere((p) => p.id == 'red'));
    await unlock();
    prefs.setTheme('cosmos');
    expect((prefs.themeId, prefs.lookVersion, prefs.palette.id),
        ('cosmos', 'gold_dust', 'gold_dust'));
    for (final sky in [
      'nebula',
      'aurora',
      'black_hole',
      'gold_dust',
      'nebula'
    ]) {
      prefs.setLook(AppLook.cosmos, sky);
      expect((prefs.lookVersion, prefs.palette.id), (sky, sky));
      expect(prefs.vesperOn!.cosmos, isTrue);
    }
    await restart();
    expect((prefs.themeId, prefs.lookVersion, prefs.palette.id),
        ('cosmos', 'nebula', 'nebula'));

    // The Vesper theme has kept its own, and Cosmos comes back as it was.
    prefs.setTheme('vesper');
    expect((prefs.lookVersion, prefs.palette.id), ('blue', 'red'));
    prefs.setTheme('cosmos');
    expect((prefs.lookVersion, prefs.palette.id), ('nebula', 'nebula'));
  });

  test('with a code: every theme in a row, then Standard, leaves no trace',
      () async {
    await start();
    await unlock();
    prefs.setOledBlack(true); // a new install's
    for (final l in [...AppLook.values, ...AppLook.values.reversed]) {
      prefs.setLook(l);
      expect(prefs.look, l);
      expect(
          [
            prefs.oledBlack,
            prefs.frostTheme,
            prefs.vesper.isNotEmpty,
            prefs.filament.isNotEmpty,
            prefs.dunes.isNotEmpty,
          ].where((v) => v),
          hasLength(1),
          reason: l.id);
    }
    prefs.setLook(AppLook.cosmos);
    prefs.setLook(AppLook.standard);
    expect(prefs.oledBlack, isTrue);
    expect(prefs.vesper, isEmpty);
  });

  test('a colour the viewer took stays with every sky', () async {
    await start();
    await unlock();
    prefs.setTheme('cosmos');
    prefs.setPalette(
        AppConstants.cyberpunkPalettes.firstWhere((p) => p.id == 'eclipse'));
    prefs.setLook(AppLook.cosmos, 'aurora');
    expect(prefs.palette.id, 'eclipse');
  });

  test('on a device without the code it is Deep blue, and nothing is lost',
      () async {
    await start();
    await unlock();
    prefs.setTheme('cosmos');
    prefs.setLook(AppLook.cosmos, 'nebula');
    await restart(without: true);
    expect((prefs.themeId, prefs.lookVersion), ('vesper', 'blue'));
    expect(prefs.vesperOn, VesperGround.blue);
    expect(prefs.palette.id, 'purple_magenta');
    // The code typed there: Cosmos at once, without a restart.
    var told = 0;
    prefs.addListener(() => told++);
    await unlock();
    expect(told, 1);
    expect((prefs.themeId, prefs.lookVersion, prefs.palette.id),
        ('cosmos', 'nebula', 'nebula'));
    // And taken off again.
    await lounge.lock();
    expect((prefs.themeId, prefs.palette.id), ('vesper', 'purple_magenta'));
  });

  test('Theme brightness: each sky its own, the ground with it', () async {
    await start();
    await unlock();
    prefs.setTheme('cosmos');
    final made = VesperGround.goldDust.panel;
    prefs.setThemeLight(50);
    expect(prefs.themeLight, 50);
    expect(VesperGround.goldDust.panel.r, closeTo(made.r / 2, 0.001));
    prefs.setLook(AppLook.cosmos, 'nebula');
    expect(prefs.themeLight, 100);
    prefs.setThemeLight(130);
    prefs.setLook(AppLook.cosmos, 'gold_dust');
    expect(prefs.themeLight, 50);
  });

  test('Vesper AI: with a code only, and it says why not', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await start();
    final playlist = PlaylistManager(storage, CatalogDatabase());
    final box = VesperToolbox(
      storage: storage,
      playlist: playlist,
      playback: PlaybackService(storage, playlist),
      epg: EpgService(storage),
      prefs: prefs,
      host: _Host(),
    );
    Future<Map<String, dynamic>> set(String key, String value) async =>
        await box
                .call('settings', {'action': 'set', 'key': key, 'value': value})
            as Map<String, dynamic>;
    for (final (key, value) in [
      ('vesper_theme', 'nebula'),
      ('theme', 'gold_dust')
    ]) {
      expect('${(await set(key, value))['error']}', contains('code'));
    }
    expect(prefs.themeId, 'dark');
    await unlock();
    expect((await set('vesper_theme', 'nebula'))['error'], isNull);
    expect((prefs.themeId, prefs.lookVersion), ('cosmos', 'nebula'));
  });

  group('the skies', () {
    testWidgets('are painted at any size, each its own', (tester) async {
      await tester.runAsync(() async {
        final seen = <String>{};
        // The black hole is a picture: black_hole_test.dart.
        for (final g in VesperGround.values
            .where((g) => g.cosmos && g != VesperGround.blackHole)) {
          for (final size in const [
            Size(960, 540),
            Size(390, 844),
            Size(160, 90)
          ]) {
            final recorder = ui.PictureRecorder();
            paintNightSky(Canvas(recorder), size, g);
            final image = await recorder
                .endRecording()
                .toImage(size.width.round(), size.height.round());
            final data = (await image.toByteData())!.buffer.asUint8List();
            image.dispose();
            var sum = 0, holes = 0;
            for (var i = 0; i < data.length; i += 4) {
              sum += data[i] + data[i + 1] + data[i + 2];
              if (data[i + 3] != 255) holes++;
            }
            final mean = sum / (data.length / 4) / 3;
            // Dark enough for white text, lighter than plain black, and
            // nothing left unpainted at an edge.
            expect(mean, inInclusiveRange(6, 60), reason: '${g.id} $size');
            expect(holes, 0, reason: '${g.id} $size');
            seen.add('${g.id} ${mean.toStringAsFixed(3)}');
          }
        }
        expect(seen, hasLength(9));
      });
    });

    testWidgets('brightness only changes how the picture is drawn',
        (tester) async {
      tester.view.physicalSize = const Size(960, 540);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      Future<RawImage> shown() async {
        await tester.pumpWidget(MaterialApp(
            home: VesperBackdrop(VesperGround.nebula,
                key: UniqueKey(), shootingStars: false)));
        return tester
            .widget<RawImage>(find.byKey(const ValueKey('vesper-sky')));
      }

      final made = await shown();
      final image = made.image!.clone();
      addTearDown(image.dispose);
      expect(made.color, isNull);
      ThemeLight.set(VesperGround.nebula.lightKey, 40);
      final dark = await shown();
      expect(dark.image!.isCloneOf(image), isTrue);
      expect(dark.color, isNotNull);
    });
  });

  group('Settings > Appearance > Theme', () {
    Future<void> open(WidgetTester tester) async {
      tester.view.physicalSize = const Size(960, 540);
      tester.view.devicePixelRatio = 1;
      DeviceTypeService.television = true;
      addTearDown(() {
        tester.view.reset();
        DeviceTypeService.television = false;
      });
      prefs.isTelevision = true;
      final playlist = PlaylistManager(storage, CatalogDatabase());
      final playback = PlaybackService(storage, playlist);
      await tester.pumpWidget(MultiProvider(providers: [
        Provider.value(value: storage),
        ChangeNotifierProvider.value(value: prefs),
        ChangeNotifierProvider.value(value: playlist),
        ChangeNotifierProvider.value(value: playback),
        ChangeNotifierProvider(create: (_) => EpgService(storage)),
        ChangeNotifierProvider(create: (_) => ArchiveService(storage)),
        ChangeNotifierProvider(
            create: (_) => ViewerProfileService(storage, playlist, playback)),
      ], child: const MaterialApp(home: SettingsMenuScreen())));
      await tester.pumpAndSettle();
      for (final k in [
        LogicalKeyboardKey.arrowDown,
        LogicalKeyboardKey.arrowRight,
        LogicalKeyboardKey.select,
      ]) {
        await tester.sendKeyEvent(k);
        await tester.pumpAndSettle();
      }
    }

    final tile = find.byKey(const ValueKey('look-cosmos'));

    testWidgets('locked: everyone sees it, OK opens the lounge',
        (tester) async {
      await start();
      await open(tester);
      expect(tile, findsOneWidget);
      expect(find.descendant(of: tile, matching: find.byType(LockedPicture)),
          findsOneWidget);
      expect(tester.getRect(tile).bottom, lessThanOrEqualTo(540));
      await tester.tap(tile);
      await tester.pumpAndSettle();
      expect(find.byType(SupportersLoungeScreen), findsOneWidget);
      expect(prefs.themeId, 'dark');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('with a code: OK puts it on, with its three skies',
        (tester) async {
      await start();
      await unlock();
      await open(tester);
      expect(find.byType(LockedPicture), findsNothing);
      await tester.tap(tile);
      await tester.pumpAndSettle();
      expect(prefs.themeId, 'cosmos');
      expect(find.byKey(const ValueKey('setting-look_colour')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('App Store builds have no trace of it', (tester) async {
      debugAppStoreBuild = true;
      await start();
      await open(tester);
      expect(find.byKey(const ValueKey('look-dunes')), findsOneWidget);
      expect(tile, findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });
}
