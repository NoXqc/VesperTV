// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

// Settings > Appearance > Theme > Filament (utils/filament.dart, owner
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
import 'package:nox_iptv/models/cyberpunk_palette.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/startup_jobs.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:nox_iptv/utils/vesper_sky.dart';
import 'package:nox_iptv/utils/eclipse_glow.dart';
import 'package:nox_iptv/utils/filament.dart';
import 'package:nox_iptv/utils/filament_digits.dart';
import 'package:nox_iptv/utils/focus_look.dart';
import 'package:nox_iptv/utils/refined_finish.dart';
import 'package:nox_iptv/widgets/filament_details.dart';
import 'package:nox_iptv/widgets/filament_light.dart';
import 'package:nox_iptv/widgets/sports_trak_name.dart';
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
        if (before == 'deep_blue') prefs.setVesper('blue');
        prefs.setFilament('oxblood');
        expect(prefs.filamentOn, FilamentGround.oxblood, reason: before);
        expect([
          prefs.frostTheme,
          prefs.oledBlack,
          prefs.vesper.isNotEmpty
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
          prefs.vesper.isNotEmpty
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
        (AppPreferences p) => p.setVesper('blue'),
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
        AppConstants.keyFilamentNumbers: false,
        AppConstants.keyOledBlack: false,
      });
      expect(prefs.filamentOn, FilamentGround.forest);
      expect(prefs.filamentBorderless, isTrue);
      expect(prefs.filamentNumbers, isFalse);
      final odd = await _prefs({
        AppConstants.keyFilament: 'purple',
        AppConstants.keyOledBlack: false,
      });
      expect(odd.filamentOn, isNull);
      expect(odd.filamentNumbers, isTrue);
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
          'Group numbers',
          'Theme',
          'Filament off',
          'Oxblood (very dark red)',
          'Forest (very dark green)',
          'Midnight (very dark blue)',
        ]) {
          expect(words[s], isNotNull, reason: '$code: $s');
        }
        // The setting's text and first setup's.
        expect(words.keys.where((k) => k.startsWith('Thin lines and big type')),
            hasLength(2),
            reason: code);
        expect(words.keys.where((k) => k.startsWith('Filament without its')),
            hasLength(1),
            reason: code);
      }
    });
  });

  test('its colours are darker than the Vesper theme\'s Deep blue all over', () {
    for (final g in [
      FilamentGround.oxblood,
      FilamentGround.forest,
      FilamentGround.midnight
    ]) {
      expect(g.glow.computeLuminance(),
          lessThan(VesperGround.blue.glow.computeLuminance() * 0.4));
      expect(g.middle.computeLuminance(),
          lessThan(VesperGround.blue.middle.computeLuminance() * 0.4));
      expect(g.edge.computeLuminance(),
          lessThan(VesperGround.blue.edge.computeLuminance()));
    }
  });

  // Owner, 2026-12-23: "match the others themes gold accent with the
  // filaments gold ... The whole gold accent in general".
  test('one gold: every gold theme colour, Filament and the Vesper stars', () {
    const palettes = AppConstants.cyberpunkPalettes;
    for (final p in palettes) {
      final light = Filament.lightOf(p);
      expect(light, p.primary);
      expect(light == vesperGold, p.id == 'minimal' || p.id == 'dark_gold',
          reason: p.id);
    }
    expect(VesperSky.gold, vesperGold);
    expect(SportsTrakName.gold, vesperGold);
    expect(vesperGold, const Color(0xFFFFA938));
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
    final rule = GlobalKey(), divider = GlobalKey(), hours = GlobalKey();
    final a = FocusNode(), b = FocusNode();
    tearDownAll(() {
      a.dispose();
      b.dispose();
    });

    Widget page({bool on = true, bool still = false, bool calm = false}) =>
        MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(disableAnimations: still),
            child: FilamentStage(
              on: on,
              light: Colors.amber,
              barKey: rule,
              barShown: true,
              dividerKey: divider,
              hoursKey: hours,
              calm: calm,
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
      await tester.pump(); // the press's own frame
      expect(await framesIn(tester, const Duration(milliseconds: 1900)), 0,
          reason: 'before the rest');
      expect(await framesIn(tester, const Duration(milliseconds: 3800)),
          greaterThan(30));
      expect(await framesIn(tester, const Duration(seconds: 25)), 0,
          reason: 'between runs');
      expect(
          await framesIn(tester, const Duration(seconds: 6)), greaterThan(30));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('just launched: waits 10 seconds, not the whole launch',
        (tester) async {
      StartupJobs.reset();
      addTearDown(StartupJobs.reset);
      StartupJobs.begin();
      await tester.pumpWidget(page());
      a.requestFocus();
      await tester.pump();
      await tester.pump();
      expect(await framesIn(tester, const Duration(seconds: 9)), 0);
      expect(
          await framesIn(tester, const Duration(seconds: 6)), greaterThan(30));
      expect(StartupJobs.launching, isTrue);
      await tester.pumpWidget(const SizedBox());
      StartupJobs.reset();
    });

    testWidgets('a channel playing: half the frames', (tester) async {
      Future<int> run({required bool calm}) async {
        await tester.pumpWidget(page(calm: calm));
        await tester.pumpAndSettle();
        (calm ? a : b).requestFocus();
        await tester.pump();
        await tester.pump();
        await tester.binding.delayed(FilamentStage.rest);
        await tester.pump();
        var n = 0;
        for (var i = 0; i < 60; i++) {
          if (await _asks(tester, const Duration(milliseconds: 1000 ~/ 60))) {
            n++;
          }
        }
        await tester.pumpWidget(const SizedBox());
        return n;
      }

      expect(await run(calm: false), greaterThan(55));
      expect(await run(calm: true), inInclusiveRange(26, 32));
    });

    testWidgets('someone reading along: no light between their presses',
        (tester) async {
      await tester.pumpWidget(page());
      a.requestFocus();
      await tester.pumpAndSettle();
      for (var i = 0; i < 8; i++) {
        (i.isEven ? b : a).requestFocus();
        await tester.pump();
        await tester.pump();
        expect(await framesIn(tester, const Duration(milliseconds: 1700)), 0,
            reason: 'press $i');
      }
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
      await tester.pump();
      await tester.pump(FilamentStage.rest);
      await tester.pump(const Duration(milliseconds: 300));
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
        expect(await framesIn(tester, const Duration(seconds: 6)), 0,
            reason: 'on $on, still $still');
      }
      await tester.pumpWidget(page());
      tester
          .state<NavigatorState>(find.byType(Navigator))
          .push(MaterialPageRoute<void>(builder: (_) => const Placeholder()));
      await tester.pumpAndSettle();
      expect(await framesIn(tester, const Duration(seconds: 6)), 0);
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('the spark\'s way', () {
    const size = Size(960, 540);
    const hours = Rect.fromLTWH(16, 220, 928, 1);
    const preview = Rect.fromLTWH(17, 17, 283, 158);
    // The preview and the details beside it.
    const above = Rect.fromLTWH(17, 17, 926, 160);

    List<Offset> points(Path way) {
      final line = way.computeMetrics().single;
      return [
        for (var d = 0.0; d <= line.length; d += 2)
          line.getTangentForOffset(d)!.position,
        line.getTangentForOffset(line.length)!.position,
      ];
    }

    test('tabs slid away: from the hours, under the channel, to the programme',
        () {
      const programme = Rect.fromLTWH(227, 341, 300, 40);
      final way = points(filamentWay(
          size: size,
          focus: programme,
          hours: hours,
          divider: const Rect.fromLTWH(16, 16, 1, 508)));
      expect(way.first, const Offset(944, 220.5));
      // Under the channel's name, all along the row, into the programme.
      for (final x in [60.0, 140.0, 220.0]) {
        expect(way.any((p) => (p - Offset(x, 380.5)).distance < 3), isTrue);
      }
      expect(way.last.dy, 380.5);
      expect(programme.inflate(1).contains(way.last), isTrue);
      // Never over the picture or the title (it was, in 1401).
      expect(way.where(above.contains), isEmpty);
      expect(way.where(preview.contains), isEmpty);
    });

    test('tabs shown: from the clock, along their line', () {
      final way = points(filamentWay(
          size: size,
          focus: const Rect.fromLTWH(227, 341, 300, 40),
          bar: const Rect.fromLTWH(16, 16, 928, 56),
          hours: hours,
          divider: const Rect.fromLTWH(16, 80, 1, 444)));
      expect(way.first, const Offset(944, 72));
      expect(way.last.dy, 380.5);
    });

    test('a group above the hours: up the line beside it, then under it', () {
      const group = Rect.fromLTWH(24, 57, 204, 30);
      final way = points(filamentWay(
          size: size,
          focus: group,
          hours: const Rect.fromLTWH(237, 220, 707, 1),
          divider: const Rect.fromLTWH(236, 16, 1, 508)));
      expect(way.first.dy, 220.5);
      expect(way.last, const Offset(24, 86.5));
      expect(
          way.where(const Rect.fromLTWH(238, 17, 283, 160).contains), isEmpty);
    });

    test('a tab, and no line at all', () {
      const bar = Rect.fromLTWH(16, 16, 928, 56);
      final tab = points(filamentWay(
          size: size, focus: const Rect.fromLTWH(420, 28, 50, 32), bar: bar));
      expect(tab.last, const Offset(420, 72));
      final alone = points(filamentWay(
          size: size, focus: const Rect.fromLTWH(227, 341, 300, 40)));
      expect(alone.first.dy, alone.last.dy);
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
    // Whole lines only: the text's box is no taller than its room.
    final about = find.textContaining('Match de la LNH');
    expect(tester.widget<Text>(about).maxLines, greaterThan(0));
    expect(
        tester.getBottomLeft(about).dy,
        lessThanOrEqualTo(
            tester.getBottomLeft(find.byType(FilamentDetails)).dy));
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
