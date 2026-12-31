// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

// First setup's "Pick your look" and "How should the guide look?" (owner,
// 2026-12-25: "Is the setup walkthrough updated with all our aesthetic
// changes"): one choice for all the looks, applied at once, and nothing left
// behind by trying them all.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/screens/walkthrough/steps/look_steps.dart';
import 'package:nox_iptv/screens/walkthrough/walkthrough_motion.dart';
import 'package:nox_iptv/screens/walkthrough/walkthrough_step.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:nox_iptv/utils/looks.dart';
import 'package:nox_iptv/widgets/dunes_sand.dart';
import 'package:nox_iptv/widgets/filament_light.dart';
import 'package:nox_iptv/widgets/frost_glass.dart';
import 'package:nox_iptv/widgets/hero_ground.dart';
import 'package:nox_iptv/widgets/vesper_backdrop.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'walkthrough_fake_host.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late StorageService storage;
  late AppPreferences prefs;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    storage = StorageService();
    await storage.init();
    prefs = AppPreferences(storage);
    await prefs.init();
    prefs.isTelevision = true;
  });

  /// What a look is made of; at most one is ever on.
  List<bool> on() => [
        prefs.oledBlack,
        prefs.frostTheme,
        prefs.vesper.isNotEmpty,
        prefs.filament.isNotEmpty,
        prefs.dunes.isNotEmpty,
      ];

  Widget wrap(Widget app) =>
      ChangeNotifierProvider<AppPreferences>.value(value: prefs, child: app);

  Future<void> show(WidgetTester tester, WalkthroughStep step,
          {Size size = walkthroughTvSize, FakeWalkthroughHost? host}) =>
      pumpWalkthroughStep(tester, step, host ?? FakeWalkthroughHost(),
          size: size, wrap: wrap);

  Finder key(String k) => find.byKey(ValueKey('walkthrough-$k'));

  Future<void> press(WidgetTester tester, String k) async {
    await tester.ensureVisible(key(k));
    await tester.tap(key(k));
    await tester.pumpAndSettle();
  }

  group('setLook', () {
    test('every look in a row, then Standard: OLED black is back, no trace',
        () {
      prefs.setOledBlack(true); // a new install's
      expect(prefs.look, AppLook.standard);
      // Cosmos needs a supporter's code (cosmos_theme_test.dart).
      for (final l in [...AppLook.offered, ...AppLook.offered.reversed]) {
        prefs.setLook(l);
        expect(prefs.look, l);
        expect(prefs.lookVersion, l.first);
        expect(on().where((v) => v).length, 1, reason: l.id);
      }
      for (final from in AppLook.offered) {
        prefs.setLook(from);
        prefs.setLook(AppLook.standard);
        expect(on(), [true, false, false, false, false], reason: from.id);
      }
    });

    test('without OLED black it stays off', () {
      for (final l in AppLook.values) {
        prefs.setLook(l);
      }
      prefs.setLook(AppLook.standard);
      expect(on(), everyElement(isFalse));
    });

    test('looks piled up in Settings come off too', () {
      prefs.setOledBlack(true);
      prefs.setFrostTheme(true);
      prefs.setFilament('oxblood');
      prefs.setDunes('night_blue');
      prefs.setLook(AppLook.standard);
      expect(on(), [true, false, false, false, false]);
    });

    test('another colour of the look in use; one it does not have = its first',
        () {
      prefs.setOledBlack(true);
      prefs.setLook(AppLook.dunes, 'black_sun');
      expect(prefs.dunes, 'black_sun');
      prefs.setLook(AppLook.dunes, 'night_white');
      expect(prefs.lookVersion, 'night_white');
      prefs.setLook(AppLook.dunes);
      expect(prefs.lookVersion, 'night_white', reason: 'picked again: kept');
      prefs.setLook(AppLook.vesper, 'night_white');
      expect(prefs.vesper, 'blue');
      // Settings' own "off" finds what it always did.
      prefs.setVesper('');
      expect(prefs.oledBlack, isTrue);
    });

    test('kept: a restart opens in it', () async {
      prefs.setLook(AppLook.filament, 'midnight');
      final again = AppPreferences(storage);
      await again.init();
      expect(again.look, AppLook.filament);
      expect(again.lookVersion, 'midnight');
    });

    test('every look has its words, every colour its own id', () {
      for (final l in AppLook.values) {
        expect(l.label, isNotEmpty);
        expect(l.lineFor(), isNotEmpty);
        expect(l.lineFor(upright: true), isNotEmpty);
        expect(
            {for (final v in l.versions) v.id}, hasLength(l.versions.length));
        expect(l.versions.isEmpty, l.first.isEmpty);
        if (l.first.isNotEmpty) {
          expect(l.versions.map((v) => v.id), contains(l.first));
        }
      }
    });
  });

  group('Pick your look', () {
    testWidgets('a picture puts the look on, its colours show under it',
        (tester) async {
      prefs.setOledBlack(true);
      await show(tester, const LookThemeStep());
      expect(key('look-version-night_tan'), findsNothing);
      await press(tester, 'look-dunes');
      expect(prefs.dunes, 'night_tan');
      expect(prefs.oledBlack, isFalse);
      expect(key('look-version-night_tan'), findsOneWidget);
      await press(tester, 'look-version-night_blue');
      expect(prefs.dunes, 'night_blue');
      await press(tester, 'look-frost');
      expect(prefs.frostTheme, isTrue);
      expect(prefs.dunes, isEmpty);
      expect(key('look-version-night_tan'), findsNothing);
      // Back to Dunes: the sand picked before.
      await press(tester, 'look-dunes');
      expect(prefs.dunes, 'night_blue');
      await press(tester, 'look-standard');
      expect(on(), [true, false, false, false, false]);
    });

    testWidgets(
        'the remote: along the looks, down to the colours, down to Next',
        (tester) async {
      final host = FakeWalkthroughHost();
      await show(tester, const LookThemeStep(), host: host);
      Future<void> send(LogicalKeyboardKey k) async {
        await tester.sendKeyEvent(k);
        await tester.pumpAndSettle();
      }

      bool focusIn(String k) {
        final node = FocusManager.instance.primaryFocus?.context;
        if (node == null) return false;
        final box = tester.renderObject<RenderBox>(key(k));
        final own = node.findRenderObject()! as RenderBox;
        return (box.localToGlobal(Offset.zero) & box.size)
            .inflate(1)
            .contains(own.localToGlobal(own.size.center(Offset.zero)));
      }

      // Next has it, as on every page; Up twice at most reaches the looks.
      for (var i = 0; i < 2 && !focusIn('look-standard'); i++) {
        await send(LogicalKeyboardKey.arrowUp);
      }
      expect(focusIn('look-standard'), isTrue);
      await send(LogicalKeyboardKey.arrowRight);
      expect(focusIn('look-vesper'), isTrue);
      await send(LogicalKeyboardKey.enter);
      expect(prefs.vesper, 'blue');
      expect(focusIn('look-vesper'), isTrue, reason: 'it stays there');
      await send(LogicalKeyboardKey.arrowDown);
      await send(LogicalKeyboardKey.enter);
      expect(prefs.look, AppLook.vesper);
      expect(prefs.vesper, isNot('blue'), reason: 'on a colour now');
      await send(LogicalKeyboardKey.arrowDown);
      await send(LogicalKeyboardKey.enter);
      expect(host.calls, hasLength(1), reason: 'on the buttons');
    });

    testWidgets('a pick moves nothing: the check never wraps a name',
        (tester) async {
      await show(tester, const LookThemeStep());
      final keys = ['standard', 'vesper', 'frost', 'filament', 'dunes', 'hero'];
      List<Rect> places() =>
          [for (final k in keys) tester.getRect(key('look-$k'))];
      final before = places();
      expect({for (final r in before) r.height}, hasLength(1));
      final next = tester.getRect(find.text('Next'));
      // (The looks with colours: the test font is so wide that those take
      // several lines here, one in a real one.)
      for (final k in ['frost', 'standard']) {
        await press(tester, 'look-$k');
        expect(places(), before, reason: k);
        expect(tester.getRect(find.text('Next')), next);
      }
    });

    testWidgets('a phone held upright: every look the TV has, none left out',
        (tester) async {
      // Owner, 2026-12-30, on an iPhone: "filaments was missing on the
      // walkthrough". A new look is checked here by itself.
      prefs.isTelevision = false;
      await show(tester, const LookThemeStep(), size: walkthroughPhoneSize);
      for (final l in AppLook.offered) {
        expect(key('look-${l.id}'), findsOneWidget, reason: l.id);
      }
      expect(AppLook.offered, contains(AppLook.filament));
      for (final l in AppLook.offered) {
        await press(tester, 'look-${l.id}');
        expect(prefs.look, l);
        expect(find.text(l.lineFor(upright: true)), findsOneWidget,
            reason: 'what a phone gets of ${l.id}');
        expect(tester.takeException(), isNull, reason: l.id);
      }
    });
  });

  group('How should the guide look?', () {
    testWidgets('the pictures are Settings\' own switches', (tester) async {
      final host = FakeWalkthroughHost();
      await show(tester, const LookGuideStep(), host: host);
      expect(prefs.guideLarger, isFalse, reason: 'the standard');
      await press(tester, 'guide-larger');
      expect(prefs.guideLarger, isTrue);
      expect(storage.getGuideLarger(), isTrue);
      await press(tester, 'guide-behind');
      expect(prefs.guideFullVideo, isTrue);
      expect(prefs.guideLarger, isTrue, reason: 'two choices, not one');
      await press(tester, 'guide-normal');
      await press(tester, 'guide-corner');
      expect(prefs.guideLarger, isFalse);
      expect(prefs.guideFullVideo, isFalse);
      await tapWalkthroughAction(tester, 'Next');
      expect(host.calls, ['next']);
    });

    testWidgets('not in Basic, the Live guide or on an upright phone',
        (tester) async {
      Future<bool> available({Size size = walkthroughTvSize}) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
            wrap(const MaterialApp(home: Scaffold(body: Text('x')))));
        return const LookGuideStep()
            .available(tester.element(find.text('x')), WalkthroughAnswers());
      }

      expect(await available(), isTrue);
      prefs.setGuideViewMode('live');
      expect(await available(), isFalse);
      prefs.setGuideViewMode('timeline');
      await prefs.setMinimalist(true);
      expect(await available(), isFalse);
      await prefs.setMinimalist(false);
      prefs.isTelevision = false;
      expect(await available(size: walkthroughPhoneSize), isFalse);
    });
  });

  testWidgets('the walkthrough\'s own ground is the look picked',
      (tester) async {
    await tester.pumpWidget(wrap(const MaterialApp(
        home: WalkthroughSky(serial: 0, direction: 0, shooting: false))));
    await tester.pumpAndSettle();
    final grounds = {
      // The Hero theme's stands on it too.
      AppLook.vesper: find.byWidgetPredicate(
          (w) => w is VesperBackdrop && w.ground.hero == null),
      AppLook.hero: find.byType(HeroGround),
      AppLook.frost: find.byType(FrostBackdrop),
      AppLook.filament: find.byType(FilamentBackdrop),
      AppLook.dunes: find.byType(DunesBackdrop),
    };
    for (final l in [...AppLook.offered, AppLook.vesper, AppLook.standard]) {
      prefs.setLook(l);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      for (final MapEntry(key: look, value: finder) in grounds.entries) {
        expect(finder, look == l ? findsOneWidget : findsNothing,
            reason: '${l.id}: ${look.id}');
      }
    }
  });

  test('a swatch is its own two colours; no Platinum any more', () {
    for (final p in AppConstants.cyberpunkPalettes) {
      expect(p.swatch, [p.primary, p.secondary]);
      expect(p.label, isNot('Platinum'));
    }
    expect(AppConstants.cyberpunkPalettes.first.label, 'Ivory');
  });
}
