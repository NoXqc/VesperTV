// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

// Settings > Appearance > Look > Filament (utils/filament.dart, owner
// 2026-12-22): one look at a time, its light, and that nothing moves while
// the remote does.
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
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:nox_iptv/utils/deep_blue.dart';
import 'package:nox_iptv/utils/eclipse_glow.dart';
import 'package:nox_iptv/utils/filament.dart';
import 'package:nox_iptv/utils/filament_digits.dart';
import 'package:nox_iptv/utils/focus_look.dart';
import 'package:nox_iptv/utils/refined_finish.dart';
import 'package:nox_iptv/widgets/filament_details.dart';
import 'package:nox_iptv/widgets/filament_light.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<AppPreferences> _prefs([Map<String, Object> saved = const {}]) async {
  SharedPreferences.setMockInitialValues(saved);
  final storage = StorageService();
  await storage.init();
  final prefs = AppPreferences(storage);
  await prefs.init();
  addTearDown(prefs.dispose);
  return prefs;
}

/// Time passes without drawing: did anything ask for a frame? Then draws.
Future<bool> _asks(WidgetTester tester, Duration d) async {
  await tester.binding.delayed(d);
  final asked = tester.binding.hasScheduledFrame;
  await tester.pump();
  return asked;
}

void main() {
  group('the setting', () {
    test('turns the look that was on off, and puts it back', () async {
      for (final before in ['frost', 'oled', 'deep_blue', '']) {
        final prefs = await _prefs();
        prefs.setOledBlack(false);
        if (before == 'frost') prefs.setFrostTheme(true);
        if (before == 'oled') prefs.setOledBlack(true);
        if (before == 'deep_blue') prefs.setDeepBlue(true);
        prefs.setFilament('oxblood');
        expect(prefs.filamentOn, FilamentGround.oxblood, reason: before);
        expect([
          prefs.frostTheme,
          prefs.oledBlack,
          prefs.deepBlue
        ], [
          false,
          false,
          false
        ], reason: before);
        // Another ground: what was on before is still remembered.
        prefs.setFilament('forest');
        expect(prefs.filamentOn, FilamentGround.forest);
        prefs.setFilament('');
        expect(prefs.filamentOn, isNull);
        expect([
          prefs.frostTheme,
          prefs.oledBlack,
          prefs.deepBlue
        ], [
          before == 'frost',
          before == 'oled',
          before == 'deep_blue'
        ], reason: before);
      }
    });

    test('another look turns it off for good', () async {
      for (final other in [
        (AppPreferences p) => p.setFrostTheme(true),
        (AppPreferences p) => p.setOledBlack(true),
        (AppPreferences p) => p.setDeepBlue(true),
      ]) {
        final prefs = await _prefs();
        prefs.setFilament('black');
        other(prefs);
        expect(prefs.filament, '');
        expect(prefs.filamentOn, isNull);
      }
    });

    test('is read back, and an unknown ground is off', () async {
      final prefs = await _prefs({
        AppConstants.keyFilament: 'forest',
        AppConstants.keyFilamentBorderless: true,
        AppConstants.keyOledBlack: false,
      });
      expect(prefs.filamentOn, FilamentGround.forest);
      expect(prefs.filamentBorderless, isTrue);
      final odd = await _prefs({
        AppConstants.keyFilament: 'purple',
        AppConstants.keyOledBlack: false,
      });
      expect(odd.filamentOn, isNull);
    });

    test('its words are in every language', () {
      for (final (code, words) in [
        ('de', kDe),
        ('el', kEl),
        ('es', kEs),
        ('fr', kFr),
        ('it', kIt),
        ('pl', kPl),
        ('pt', kPt),
        ('uk', kUk),
      ]) {
        for (final s in [
          'Filament',
          'Borderless',
          'Filament off',
          'Oxblood (very dark red)',
          'Forest (very dark green)',
        ]) {
          expect(words[s], isNotNull, reason: '$code: $s');
        }
        expect(words.keys.where((k) => k.startsWith('Thin lines and big type')),
            hasLength(1),
            reason: code);
        expect(words.keys.where((k) => k.startsWith('Filament without its')),
            hasLength(1),
            reason: code);
      }
    });
  });

  test('both colours are darker than Deep blue all over', () {
    for (final g in [FilamentGround.oxblood, FilamentGround.forest]) {
      expect(g.glow.computeLuminance(),
          lessThan(DeepBlue.sky.computeLuminance() * 0.55));
      expect(g.middle.computeLuminance(),
          lessThan(DeepBlue.night.computeLuminance() * 0.55));
      expect(g.edge.computeLuminance(),
          lessThan(DeepBlue.navy.computeLuminance()));
    }
  });

  test('the light: the ground\'s own with gold, else the theme colour', () {
    const palettes = AppConstants.cyberpunkPalettes;
    for (final p in palettes) {
      final light = Filament.lightOf(FilamentGround.oxblood, p);
      expect(
          light,
          p.id == 'minimal' || p.id == 'dark_gold'
              ? FilamentGround.oxblood.light
              : p.primary,
          reason: p.id);
    }
    // The same scheme object each build (CLAUDE.md §10 frame cost (2)).
    const base = ColorScheme.dark();
    expect(
        identical(Filament.scheme(FilamentGround.black, palettes.first, base),
            Filament.scheme(FilamentGround.black, palettes.first, base)),
        isTrue);
  });

  test('a title splits into a poster and its line', () {
    expect(Filament.split('Hockey LNH : Flyers c. Bruins'),
        ('Hockey LNH', 'Flyers c. Bruins'));
    expect(Filament.split('Shrek 2'), ('Shrek 2', null));
    // A time, a long head, nothing after the colon: whole.
    expect(Filament.split('Les nouvelles de 20:15'),
        ('Les nouvelles de 20:15', null));
    expect(Filament.split('Un titre vraiment beaucoup trop long : la suite').$2,
        isNull);
    expect(Filament.split('Alien:').$2, isNull);
  });

  testWidgets('focus is its own square outline; Quiet keeps its look',
      (tester) async {
    late BoxDecoration lit;
    late bool quietLine;
    Widget page(ThemeData theme, void Function(BuildContext) read) => Theme(
        data: theme,
        child: Builder(builder: (c) {
          read(c);
          return const SizedBox();
        }));
    final base = ThemeData(colorScheme: const ColorScheme.dark());
    await tester.pumpWidget(Directionality(
      textDirection: TextDirection.ltr,
      child: Column(children: [
        page(
            RefinedFinish.apply(base, true, line: true, rim: true),
            (c) => lit = RefinedFinish.decorate(
                c,
                BoxDecoration(
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(width: 2)),
                focused: true)),
        page(RefinedFinish.apply(base, false, line: true, quiet: true),
            (c) => quietLine = FocusLook.lineOf(c)),
      ]),
    ));
    expect(lit, isA<EclipseDecoration>());
    final own = lit as EclipseDecoration;
    expect((own.flat, own.glint), (true, false));
    expect(lit.borderRadius, isNull);
    expect(lit.padding, const EdgeInsets.all(2)); // the text keeps its place
    expect(quietLine, isFalse);
  });

  test('every digit of a clock has its outline', () {
    for (final ch in '0123456789:'.split('')) {
      final (width, path) = kFilamentDigits[ch]!;
      expect(width, greaterThan(100), reason: ch);
      expect(path.computeMetrics().length, greaterThan(0), reason: ch);
    }
  });

  group('the light run', () {
    final rule = GlobalKey(), divider = GlobalKey();
    final a = FocusNode(), b = FocusNode();
    tearDownAll(() {
      a.dispose();
      b.dispose();
    });

    Widget page({bool on = true, bool still = false}) => MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(disableAnimations: still),
            child: FilamentStage(
              on: on,
              light: Colors.amber,
              ruleKey: rule,
              dividerKey: divider,
              child: Column(children: [
                SizedBox(key: rule, height: 50, width: double.infinity),
                Expanded(
                  child: Row(children: [
                    const SizedBox(width: 200),
                    SizedBox(key: divider, width: 1),
                    Expanded(
                      child: Column(children: [
                        Focus(
                            focusNode: a,
                            child: const SizedBox(height: 40, width: 300)),
                        Focus(
                            focusNode: b,
                            child: const SizedBox(height: 40, width: 300)),
                        const SizedBox(
                            width: 400,
                            height: 160,
                            child: FilamentTime('14:00', light: Colors.amber)),
                      ]),
                    ),
                  ]),
                ),
              ]),
            ),
          ),
        );

    Future<int> framesIn(WidgetTester tester, Duration d) async {
      var n = 0;
      for (var t = 0; t < d.inMilliseconds; t += 50) {
        if (await _asks(tester, const Duration(milliseconds: 50))) n++;
      }
      return n;
    }

    testWidgets('runs once the remote rests, then waits', (tester) async {
      await tester.pumpWidget(page());
      a.requestFocus();
      await tester.pump();
      await tester.pumpAndSettle();
      // The first run (450 ms after the press) may have been settled above.
      b.requestFocus();
      await tester.pump();
      await tester.pump(); // the press's own frame
      expect(await framesIn(tester, const Duration(milliseconds: 400)), 0,
          reason: 'before the rest');
      expect(await framesIn(tester, const Duration(milliseconds: 2300)),
          greaterThan(30));
      expect(await framesIn(tester, const Duration(seconds: 17)), 0,
          reason: 'between runs');
      expect(
          await framesIn(tester, const Duration(seconds: 4)), greaterThan(30));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a held arrow: no light, one frame a press', (tester) async {
      await tester.pumpWidget(page());
      a.requestFocus();
      await tester.pumpAndSettle();
      for (var i = 0; i < 20; i++) {
        (i.isEven ? b : a).requestFocus();
        await tester.pump();
        await tester.pump(); // the press's own frame
        expect(await _asks(tester, const Duration(milliseconds: 120)), isFalse,
            reason: 'press $i');
      }
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a press puts a running light out at once', (tester) async {
      await tester.pumpWidget(page());
      a.requestFocus();
      await tester.pump();
      await tester.pump(FilamentStage.rest);
      await tester.pump(const Duration(milliseconds: 500));
      expect(tester.binding.hasScheduledFrame, isTrue, reason: 'running');
      b.requestFocus();
      await tester.pump();
      await tester.pump();
      expect(await _asks(tester, const Duration(milliseconds: 100)), isFalse);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('off, animations off or another page on top: nothing',
        (tester) async {
      for (final (on, still) in [(false, false), (true, true)]) {
        await tester.pumpWidget(page(on: on, still: still));
        await tester.pumpAndSettle();
        a.requestFocus();
        await tester.pump();
        await tester.pump();
        expect(await framesIn(tester, const Duration(seconds: 3)), 0,
            reason: 'on $on, still $still');
      }
      await tester.pumpWidget(page());
      tester
          .state<NavigatorState>(find.byType(Navigator))
          .push(MaterialPageRoute<void>(builder: (_) => const Placeholder()));
      await tester.pumpAndSettle();
      expect(await framesIn(tester, const Duration(seconds: 3)), 0);
      await tester.pumpWidget(const SizedBox());
    });
  });

  testWidgets('details: poster, line, times; a long title takes two lines',
      (tester) async {
    Future<void> show(String title) => tester.pumpWidget(MaterialApp(
        home: Center(
            child: SizedBox(
                width: 420,
                height: 160,
                child: FilamentDetails(
                    channel: 'TVA Sports',
                    title: title,
                    start: '14:00',
                    stop: '16:30',
                    done: 0.4,
                    about: 'Match de la LNH. ' * 20)))));
    await show('Hockey LNH : Flyers c. Bruins');
    expect(find.text('HOCKEY LNH'), findsOneWidget);
    expect(find.text('Flyers c. Bruins'), findsOneWidget);
    expect(find.text('TVA SPORTS'), findsOneWidget);
    expect(find.text('14:00'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await show('Le très long titre de cette émission du dimanche soir');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Borderless draws no line, and lines take no room',
      (tester) async {
    late Filament look;
    await tester.pumpWidget(Filament(
        ground: FilamentGround.black,
        borderless: true,
        child: Builder(builder: (c) {
          look = Filament.of(c)!;
          return const SizedBox();
        })));
    expect(look.side(Filament.rule), BorderSide.none);
    expect(const FilamentLines(bottom: true, color: Colors.white).padding,
        EdgeInsets.zero);
  });
}
