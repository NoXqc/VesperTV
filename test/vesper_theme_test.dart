// Settings > Appearance > Theme > Vesper theme (owner, 2026-12-18 as Deep blue,
// 2026-12-23 in four colours): the original look under a night sky with golden
// stars, never with Frost or OLED black, and shooting stars that schedule
// nothing between them.
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/l10n/de.dart';
import 'package:nox_iptv/l10n/el.dart';
import 'package:nox_iptv/l10n/es.dart';
import 'package:nox_iptv/l10n/fr.dart';
import 'package:nox_iptv/l10n/it.dart';
import 'package:nox_iptv/l10n/pl.dart';
import 'package:nox_iptv/l10n/pt.dart';
import 'package:nox_iptv/l10n/uk.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/profile_keys.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/sync_parts.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:nox_iptv/utils/filament.dart';
import 'package:nox_iptv/utils/refined_finish.dart';
import 'package:nox_iptv/utils/vesper_sky.dart';
import 'package:nox_iptv/widgets/phone_pill_bar.dart';
import 'package:nox_iptv/widgets/settings_scaffold.dart';
import 'package:nox_iptv/widgets/vesper_backdrop.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  Future<(AppPreferences, StorageService)> prefsOf() async {
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService();
    await storage.init();
    final prefs = AppPreferences(storage);
    await prefs.init();
    return (prefs, storage);
  }

  group('never with Frost or OLED black', () {
    test('on turns Frost off; off puts it back', () async {
      final (prefs, storage) = await prefsOf();
      prefs.setFrostTheme(true);
      prefs.setVesper('blue');
      expect(prefs.frostTheme, isFalse);
      expect(prefs.vesperOn, VesperGround.blue);
      expect(storage.getFrostTheme(), isFalse);
      prefs.setVesper('');
      expect(prefs.frostTheme, isTrue);
      expect(prefs.vesperOn, isNull);
      expect(storage.getDeepBlueBefore(), '');
    });

    test('on turns OLED black off; off puts it back', () async {
      final (prefs, _) = await prefsOf();
      prefs.setOledBlack(true);
      prefs.setVesper('blue');
      expect(prefs.oledBlack, isFalse);
      expect(prefs.vesperOn, VesperGround.blue);
      prefs.setVesper('');
      expect(prefs.oledBlack, isTrue);
    });

    test('off with nothing turned off leaves Frost and OLED black off',
        () async {
      final (prefs, _) = await prefsOf();
      prefs.setVesper('blue');
      prefs.setVesper('');
      expect(prefs.frostTheme, isFalse);
      expect(prefs.oledBlack, isFalse);
    });

    test('Frost or OLED black on turns it off', () async {
      final (prefs, storage) = await prefsOf();
      prefs.setVesper('blue');
      prefs.setFrostTheme(true);
      expect(prefs.vesper, '');
      expect(storage.getDeepBlue(), isFalse);
      // Frost off afterwards doesn't bring it back.
      prefs.setFrostTheme(false);
      expect(prefs.vesper, '');
      prefs.setVesper('blue');
      prefs.setOledBlack(true);
      expect(prefs.vesper, '');
      expect(prefs.vesperOn, isNull);
    });

    test('saved per viewer, read back on load', () async {
      final (prefs, storage) = await prefsOf();
      prefs.setVesper('blue');
      final again = AppPreferences(storage);
      await again.init();
      expect(again.vesper, 'blue');
      expect(again.vesperOn, VesperGround.blue);
    });

    test('another colour keeps what was on before', () async {
      final (prefs, _) = await prefsOf();
      prefs.setFrostTheme(true);
      prefs.setVesper('blue');
      for (final g in VesperGround.values
          .where((g) => !g.cosmos && g.hero == null)) {
        prefs.setVesper(g.id);
        expect(prefs.vesperOn, g);
        expect(prefs.frostTheme, isFalse);
      }
      prefs.setVesper('');
      expect(prefs.frostTheme, isTrue);
    });
  });

  // Nobody's screen changes with the update: Deep blue was a switch.
  group('saved while it was Deep blue', () {
    Future<(AppPreferences, StorageService)> saved(
        Map<String, Object> values) async {
      SharedPreferences.setMockInitialValues(values);
      final storage = StorageService();
      await storage.init();
      final prefs = AppPreferences(storage);
      await prefs.init();
      return (prefs, storage);
    }

    test('on = the same blue; off = off', () async {
      final (on, _) = await saved(
          {AppConstants.keyDeepBlue: true, AppConstants.keyOledBlack: false});
      expect(on.vesperOn, VesperGround.blue);
      expect(on.vesper, 'blue');
      final (off, _) = await saved(
          {AppConstants.keyDeepBlue: false, AppConstants.keyOledBlack: false});
      expect(off.vesperOn, isNull);
      // The colours are Deep blue's own.
      expect([
        VesperGround.blue.glow,
        VesperGround.blue.middle,
        VesperGround.blue.edge,
        VesperGround.blue.panel
      ], const [
        Color(0xFF0C2E63),
        Color(0xFF061740),
        Color(0xFF020716),
        Color(0xFF040F2C)
      ]);
    });

    test('an older version on a synced device still reads the switch',
        () async {
      final (prefs, storage) = await prefsOf();
      prefs.setVesper('forest');
      expect(storage.getDeepBlue(), isTrue);
      prefs.setVesper('');
      expect(storage.getDeepBlue(), isFalse);
    });

    test('a colour this version does not know is blue', () async {
      final (prefs, _) = await saved({
        AppConstants.keyDeepBlue: true,
        AppConstants.keyVesperGround: 'purple',
        AppConstants.keyOledBlack: false,
      });
      expect(prefs.vesperOn, VesperGround.blue);
    });

    test('Filament off brings its colour back', () async {
      final (prefs, _) = await prefsOf();
      prefs.setVesper('oxblood');
      prefs.setFilament('midnight');
      expect(prefs.vesperOn, isNull);
      expect(prefs.filamentOn, FilamentGround.midnight);
      prefs.setFilament('');
      expect(prefs.vesperOn, VesperGround.oxblood);
    });
  });

  test("the colours: pure black, and Filament's own red and green", () {
    const black = Color(0xFF000000);
    expect([
      VesperGround.black.glow,
      VesperGround.black.middle,
      VesperGround.black.edge,
      VesperGround.black.panel
    ], everyElement(black));
    for (final (sky, line) in [
      (VesperGround.oxblood, FilamentGround.oxblood),
      (VesperGround.forest, FilamentGround.forest),
    ]) {
      expect([sky.glow, sky.middle, sky.edge],
          [line.glow, line.middle, line.edge]);
      expect(sky.id, line.id);
    }
  });

  test('its words are in every language', () {
    for (final words in [kDe, kEl, kEs, kFr, kIt, kPl, kPt, kUk]) {
      for (final s in [
        'Vesper theme',
        'Deep blue',
        'OLED black',
      ]) {
        expect(words[s], isNotNull, reason: s);
      }
      expect(words.keys.where((k) => k.startsWith('A night sky with golden')),
          hasLength(1));
    }
  });

  test('a profile setting in the Look (appearance) part', () {
    expect(profileKeyNames, contains(AppConstants.keyDeepBlue));
    expect(profileKeyNames, contains(AppConstants.keyDeepBlueBefore));
    expect(profileKeyNames, contains(AppConstants.keyVesperGround));
    expect(syncPartOf(AppConstants.keyVesperGround), SyncPart.appearance);
    expect(syncPartOf(AppConstants.keyDeepBlue), SyncPart.appearance);
  });

  testWidgets('the night sky is painted once, the stars stay still',
      (tester) async {
    tester.view.physicalSize = const Size(960, 540);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(
        home: VesperBackdrop(VesperGround.blue, shootingStars: false)));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('vesper-sky')), findsOneWidget);
    expect(tester.binding.hasScheduledFrame, isFalse);
    await tester.pump(const Duration(seconds: 30));
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  // Owner, 2026-12-23: "a Vesper theme in OLED black carrying the stars and
  // shooting stars".
  testWidgets('every colour carries the same golden stars, OLED black too',
      (tester) async {
    await tester.runAsync(() async {
      const size = Size(480, 270);
      Future<List<int>> pixels(VesperGround g) async {
        final recorder = ui.PictureRecorder();
        paintNightSky(Canvas(recorder), size, g);
        final image = await recorder.endRecording().toImage(480, 270);
        final data = await image.toByteData();
        image.dispose();
        return data!.buffer.asUint8List();
      }

      int gold(List<int> p) {
        var n = 0;
        for (var i = 0; i < p.length; i += 4) {
          if (p[i] > 90 && p[i + 1] > 70 && p[i] >= p[i + 2]) n++;
        }
        return n;
      }

      final black = await pixels(VesperGround.black);
      var dark = 0;
      for (var i = 0; i < black.length; i += 4) {
        if (black[i] == 0 && black[i + 1] == 0 && black[i + 2] == 0) dark++;
      }
      expect(dark / (480 * 270), greaterThan(0.95),
          reason: 'pure black between the stars');
      for (final g in VesperGround.values
          .where((g) => !g.cosmos && g.hero == null)) {
        expect(gold(await pixels(g)), greaterThan(20), reason: g.id);
      }
    });
  });

  testWidgets('another colour paints another sky', (tester) async {
    tester.view.physicalSize = const Size(960, 540);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    ui.Image shown() => tester
        .widget<RawImage>(find.byKey(const ValueKey('vesper-sky')))
        .image!;
    await tester.pumpWidget(const MaterialApp(
        home: VesperBackdrop(VesperGround.blue, shootingStars: false)));
    final blue = shown().clone();
    addTearDown(blue.dispose);
    await tester.pumpWidget(const MaterialApp(
        home: VesperBackdrop(VesperGround.black, shootingStars: false)));
    expect(shown().isCloneOf(blue), isFalse);
    // And back: the first one was dropped, it is painted again.
    await tester.pumpWidget(const MaterialApp(
        home: VesperBackdrop(VesperGround.blue, shootingStars: false)));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Settings pages: the night sky without a scope, from the setting',
      (tester) async {
    final (prefs, _) = await prefsOf();
    prefs.setVesper('blue');
    await tester.pumpWidget(ChangeNotifierProvider.value(
        value: prefs,
        child: const MaterialApp(home: SettingsGradientBackground())));
    expect(find.byKey(const ValueKey('vesper-sky')), findsOneWidget);
    prefs.setVesper('');
    await tester.pump();
    expect(find.byKey(const ValueKey('vesper-sky')), findsNothing);
  });

  group('shooting stars', () {
    Finder streak() => find.byKey(const ValueKey('vesper-shooting-star'));

    testWidgets('one at a time, nothing scheduled between them',
        (tester) async {
      await tester.pumpWidget(const MaterialApp(home: ShootingStars()));
      await tester.pumpAndSettle();
      expect(streak(), findsNothing);
      expect(tester.binding.hasScheduledFrame, isFalse);
      // Before the first can come: no frames at all.
      for (var i = 0; i < 9; i++) {
        await tester.pump(const Duration(seconds: 1));
        expect(tester.binding.hasScheduledFrame, isFalse, reason: 'second $i');
      }
      // By 20 s one has started: frames while it runs, ~0.8 s.
      var seen = false;
      for (var i = 0; i < 12 && !seen; i++) {
        await tester.pump(const Duration(seconds: 1));
        seen = streak().evaluate().isNotEmpty;
      }
      expect(seen, isTrue);
      expect(tester.binding.hasScheduledFrame, isTrue);
      await tester.pump(const Duration(milliseconds: 900));
      await tester.pump();
      expect(streak(), findsNothing);
      // Then quiet again until the next.
      expect(tester.binding.hasScheduledFrame, isFalse);
      await tester.pump(const Duration(seconds: 5));
      expect(tester.binding.hasScheduledFrame, isFalse);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('covered (TickerMode off): none', (tester) async {
      await tester.pumpWidget(const MaterialApp(
          home: TickerMode(enabled: false, child: ShootingStars())));
      for (var i = 0; i < 45; i++) {
        await tester.pump(const Duration(seconds: 1));
        expect(streak(), findsNothing);
        expect(tester.binding.hasScheduledFrame, isFalse);
      }
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('another page on top: none', (tester) async {
      await tester.pumpWidget(MaterialApp(
          home: Builder(
              builder: (context) => Stack(children: [
                    const ShootingStars(),
                    TextButton(
                        onPressed: () => Navigator.of(context).push(
                            MaterialPageRoute<void>(
                                builder: (_) => const Scaffold())),
                        child: const Text('open')),
                  ]))));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      for (var i = 0; i < 45; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      expect(
          find.byKey(const ValueKey('vesper-shooting-star'),
              skipOffstage: false),
          findsNothing);
      await tester.pumpWidget(const SizedBox());
    });
  });

  // Round 2 (owner's 1354 photo): no grey-black boxes on the blue.
  group('read from the scope', () {
    Future<BuildContext> pump(WidgetTester tester,
        {required bool blue, bool refined = true}) async {
      late BuildContext ctx;
      await tester.pumpWidget(MaterialApp(
          theme: ThemeData(extensions: [RefinedFinish(enabled: refined)]),
          home: VesperSky(
              ground: blue ? VesperGround.blue : null,
              child: Builder(builder: (c) {
                ctx = c;
                return const SizedBox();
              }))));
      return ctx;
    }

    testWidgets('Refined finish glass: a see-through navy, not grey-black',
        (tester) async {
      final wash = Colors.white.withValues(alpha: 0.04);
      var ctx = await pump(tester, blue: true);
      final blue = RefinedFinish.surface(ctx, wash);
      expect(blue.a, closeTo(VesperGround.panelAlpha, 0.01));
      expect(blue.b, greaterThan(blue.r));
      ctx = await pump(tester, blue: false);
      final off = RefinedFinish.surface(ctx, wash);
      expect(off.a, greaterThanOrEqualTo(0.78));
    });

    testWidgets(
        'a box the remote is not on comes back as it was (no glass, '
        'no shadow), like OLED black', (tester) async {
      final box = BoxDecoration(
          color: Colors.white.withValues(alpha: 0.04),
          borderRadius: BorderRadius.circular(8));
      var ctx = await pump(tester, blue: true);
      expect(RefinedFinish.decorate(ctx, box), same(box));
      final focused = RefinedFinish.decorate(ctx, box, focused: true);
      expect(focused.boxShadow, isNotEmpty, reason: 'focus keeps its look');
      ctx = await pump(tester, blue: false);
      expect(RefinedFinish.decorate(ctx, box), isNot(same(box)));
    });

    testWidgets('the top pill: navy with its light edge, not grey glass',
        (tester) async {
      Future<Color?> pillColor(bool blue) async {
        await tester.pumpWidget(MaterialApp(
            home: VesperSky(
                ground: blue ? VesperGround.blue : null,
                child: const Center(
                    child: PhonePillShell(
                        child: SizedBox(width: 200, height: 40))))));
        final box = tester
            .widgetList<Container>(find.descendant(
                of: find.byType(PhonePillShell),
                matching: find.byType(Container)))
            .map((c) => c.decoration)
            .whereType<BoxDecoration>()
            .first;
        return box.gradient == null ? box.color : null;
      }

      expect(await pillColor(true), VesperGround.blue.panelFill);
      expect(await pillColor(false), isNull, reason: 'the grey glass gradient');
    });
  });
}
