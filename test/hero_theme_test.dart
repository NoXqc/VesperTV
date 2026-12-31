// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:io';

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
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/vesper_ai/vesper_tools.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:nox_iptv/utils/hero_look.dart';
import 'package:nox_iptv/utils/looks.dart';
import 'package:nox_iptv/utils/refined_finish.dart';
import 'package:nox_iptv/utils/theme_light.dart';
import 'package:nox_iptv/utils/vesper_sky.dart';
import 'package:nox_iptv/widgets/hero_box.dart';
import 'package:nox_iptv/widgets/hero_details.dart';
import 'package:nox_iptv/widgets/hero_ground.dart';
import 'package:nox_iptv/widgets/hero_stage.dart';
import 'package:nox_iptv/widgets/vesper_backdrop.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The Hero theme (owner, 2026-12-30: "Build them for everyone kids will love
/// these. Brightness always adjustable"), without anybody's names or signs.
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

  setUp(() => ThemeLight.load(null));
  tearDown(() => ThemeLight.load(null));

  Future<void> start([Map<String, Object> saved = const {}]) async {
    SharedPreferences.setMockInitialValues(saved);
    storage = StorageService();
    await storage.init();
    prefs = AppPreferences(storage);
    await prefs.init();
  }

  Future<void> restart() async {
    final p = await SharedPreferences.getInstance();
    await start({for (final k in p.getKeys()) k: p.get(k)!});
  }

  group('the setting', () {
    test('for everyone, without a code: four, each with its accent', () async {
      await start();
      expect(AppLook.offered, contains(AppLook.hero));
      expect(AppLook.hero.versions.map((v) => v.id),
          [for (final h in HeroLook.values) h.id]);
      prefs.setLook(AppLook.vesper, 'blue');
      prefs.setPalette(
          AppConstants.cyberpunkPalettes.firstWhere((p) => p.id == 'red'));
      prefs.setTheme('hero');
      expect((prefs.themeId, prefs.lookVersion, prefs.palette.id),
          ('hero', 'ink', 'ink'));
      for (final h in [...HeroLook.values, HeroLook.armour]) {
        prefs.setLook(AppLook.hero, h.id);
        expect((prefs.look, prefs.lookVersion, prefs.palette.id),
            (AppLook.hero, h.id, h.id));
        expect(prefs.vesperOn!.hero, h);
        expect(VesperGround.of(h.id)!.lightKey, h.lightKey);
      }
      await restart();
      expect((prefs.themeId, prefs.lookVersion, prefs.palette.id),
          ('hero', 'armour', 'armour'));
      // The theme before kept its own, and this one comes back as it was.
      prefs.setTheme('vesper');
      expect((prefs.lookVersion, prefs.palette.id), ('blue', 'red'));
      prefs.setTheme('hero');
      expect((prefs.lookVersion, prefs.palette.id), ('armour', 'armour'));
    });

    test('a colour the viewer took stays with all four', () async {
      await start();
      prefs.setTheme('hero');
      prefs.setPalette(
          AppConstants.cyberpunkPalettes.firstWhere((p) => p.id == 'eclipse'));
      prefs.setLook(AppLook.hero, 'rage');
      expect(prefs.palette.id, 'eclipse');
    });

    test('its edges are there on a new install, and Transparent if picked',
        () async {
      await start();
      prefs.setColumnLines('none');
      prefs.setTheme('hero');
      expect(prefs.columnLines, '');
      prefs.setColumnLines('none');
      prefs.setTheme('frost');
      prefs.setTheme('hero');
      expect(prefs.columnLines, 'none');
    });

    test('a theme never used takes the colours from before it', () async {
      await start();
      prefs.setPalette(
          AppConstants.cyberpunkPalettes.firstWhere((p) => p.id == 'red'));
      prefs.setColumnLines('none');
      prefs.setLook(AppLook.hero, 'rage');
      expect(prefs.themePalette('dunes').id, 'red');
      prefs.setLook(AppLook.hero, 'thunder');
      await restart();
      prefs.setTheme('dunes');
      expect((prefs.palette.id, prefs.columnLines), ('red', 'none'));
      // A colour picked on Hero is the viewer's: that one goes along.
      prefs.setTheme('hero');
      prefs.setPalette(
          AppConstants.cyberpunkPalettes.firstWhere((p) => p.id == 'eclipse'));
      expect(prefs.themePalette('frost').id, 'eclipse');
      prefs.setTheme('frost');
      expect(prefs.palette.id, 'eclipse');
      expect(AppLook.offered.map((l) => l.id), isNot(contains('usual')));
    });

    test("the Vesper theme's shades are its own four", () {
      expect(AppLook.vesper.versions.map((v) => v.id),
          ['black', 'oxblood', 'forest', 'blue']);
    });

    test('brightness: every one of them, each its own', () async {
      await start();
      prefs.setTheme('hero');
      for (final h in HeroLook.values) {
        prefs.setLook(AppLook.hero, h.id);
        expect(prefs.themeLightKey, h.lightKey);
        expect(prefs.themeLight, 100);
        final cell = h.cell, live = h.live;
        prefs.setThemeLight(50);
        expect(h.cell.r, closeTo(cell.r / 2, 0.002), reason: h.id);
        expect(h.live.g, closeTo(live.g / 2, 0.002), reason: h.id);
        // The words don't change with it.
        expect(h.on, HeroLook.values[h.index].on);
        // The boxes are painted again.
        expect(HeroBox(h, HeroPart.cell).light, 50);
      }
      prefs.setLook(AppLook.hero, 'ink');
      prefs.setThemeLight(120);
      prefs.setLook(AppLook.hero, 'rage');
      expect(prefs.themeLight, 50);
    });

    test('Vesper AI puts it on and off', () async {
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
      Future<Map<String, dynamic>> call(String action, String key,
              [Object? value]) async =>
          await box.call('settings', {
            'action': action,
            'key': key,
            if (value != null) 'value': value,
          }) as Map<String, dynamic>;
      expect((await call('set', 'hero_theme', 'thunder'))['error'], isNull);
      expect((prefs.themeId, prefs.lookVersion), ('hero', 'thunder'));
      // It isn't one of the Vesper theme's colours.
      expect('${await call('get', 'vesper_theme')}', contains('off'));
      expect((await call('set', 'theme_brightness', 70))['error'], isNull);
      expect(prefs.themeLight, 70);
      expect((await call('set', 'hero_theme', 'off'))['error'], isNull);
      expect(prefs.vesperOn?.hero, isNull);
      // Off when another theme is on: that one stays.
      prefs.setLook(AppLook.vesper, 'forest');
      await call('set', 'hero_theme', 'off');
      expect((prefs.themeId, prefs.lookVersion), ('vesper', 'forest'));
    });

    test('its words are in every language, and name nobody', () {
      final names = RegExp(
          r'venom|spider-?man|iron ?man|thor\b|hulk|superman|batman|marvel|'
          r'avenger|kryptoni|\bstark\b|mjolnir|symbiot',
          caseSensitive: false);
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
        final about = words.keys.where((k) =>
            k.startsWith('Ink and webs,') || k.startsWith('Four looks: ink'));
        expect(about, hasLength(2), reason: code);
        for (final s in [
          'Hero',
          for (final p in AppConstants.heroPalettes) p.label,
          ...about,
        ]) {
          expect(words[s], isNotNull, reason: '$code: $s');
          expect(s, isNot(matches(names)));
          expect(words[s], isNot(matches(names)), reason: code);
        }
      }
      for (final f in [
        'lib/utils/hero_look.dart',
        for (final n in ['box', 'details', 'ground', 'stage'])
          'lib/widgets/hero_$n.dart',
        'docs/remote.html',
        'tools/heroes/ground.py',
      ]) {
        expect(File(f).readAsStringSync(), isNot(matches(names)), reason: f);
      }
    });
  });

  test('the grounds are there, and small enough for every device', () {
    for (final h in HeroLook.values) {
      final file = File(h.picture);
      expect(file.existsSync(), isTrue, reason: h.picture);
      expect(file.lengthSync(), lessThan(600 * 1024), reason: h.picture);
    }
  });

  test('its words can be read: on the plate, and on the boxes', () {
    double contrast(Color a, Color b) {
      final x = a.computeLuminance(), y = b.computeLuminance();
      return (x > y ? x + .05 : y + .05) / (x > y ? y + .05 : x + .05);
    }

    for (final h in HeroLook.values) {
      Color solid(Color c) => c.withValues(alpha: 1);
      // Behind the words' own height: the middle of the plate.
      expect(contrast(h.on, h.plate[1]), greaterThan(4.5), reason: h.id);
      for (final box in [h.cell, h.live, h.glass]) {
        expect(contrast(Colors.white, solid(box)), greaterThan(7),
            reason: h.id);
        expect(contrast(h.soft, solid(box)), greaterThan(4.5), reason: h.id);
      }
      for (final t in h.tab) {
        expect(contrast(h.onTab, t), greaterThan(4.5), reason: h.id);
      }
    }
  });

  test('boxes: any size, inside their place, never a jump of the words', () {
    for (final h in HeroLook.values) {
      for (final size in const [
        Size(2, 2),
        Size(9, 36),
        Size(60, 36),
        Size(900, 36),
        Size(240, 44),
      ]) {
        final r = Offset.zero & size;
        for (final path in [h.box(r), h.box(r, big: true), h.frame(r)]) {
          final b = path.getBounds();
          expect(b.width, greaterThan(0), reason: '${h.id} $size');
          if (size.shortestSide > 30) {
            expect(r.inflate(0.6).contains(b.topLeft), isTrue,
                reason: '${h.id} $size $b');
            expect(r.inflate(0.6).contains(b.bottomRight), isTrue,
                reason: '${h.id} $size $b');
          }
        }
      }
      for (final part in HeroPart.values) {
        final box = HeroBox(h, part);
        expect(box, HeroBox(h, part));
        expect(box.hashCode, HeroBox(h, part).hashCode);
        if (part != HeroPart.frame) {
          expect(box.padding, EdgeInsets.zero);
        }
      }
    }
  });

  testWidgets('every part paints, still and at every moment of its run',
      (tester) async {
    final run = HeroRun.instance;
    addTearDown(() => run.show(0));
    for (final h in HeroLook.values) {
      for (final part in HeroPart.values) {
        for (final width in const [8.0, 70.0, 176.0, 620.0]) {
          await tester.pumpWidget(Center(
            child: Container(
                width: width, height: 36, decoration: HeroBox(h, part)),
          ));
          if (part != HeroPart.plate) continue;
          run.travel = .6;
          for (var t = .1; t < .6 + HeroRun.after(h); t += .13) {
            run.show(t);
            await tester.pump();
          }
          run.show(0);
          await tester.pump();
        }
      }
      expect(tester.takeException(), isNull, reason: h.id);
    }
  });

  group('the ground', () {
    testWidgets('its picture, at the brightness, without stars',
        (tester) async {
      for (final h in HeroLook.values) {
        await tester.pumpWidget(MaterialApp(
            home: VesperBackdrop(VesperGround.of(h.id)!, key: UniqueKey())));
        Image shown() => tester.widget<Image>(find.byType(Image));
        expect((shown().image as AssetImage).assetName, h.picture);
        expect(shown().color, isNull);
        expect(find.byKey(const ValueKey('vesper-sky')), findsNothing);
        ThemeLight.set(h.lightKey, 40);
        await tester.pumpWidget(MaterialApp(
            home: VesperBackdrop(VesperGround.of(h.id)!,
                key: UniqueKey(), dim: 0.5)));
        expect(shown().color, isNotNull);
      }
      // Nothing left waiting: no star to come.
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a phone held upright: the part with something in it, darker',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      for (final (size, upright) in const [
        (Size(390, 844), true),
        (Size(844, 390), false),
        (Size(960, 540), false),
      ]) {
        tester.view.physicalSize = size;
        for (final h in HeroLook.values) {
          await tester.pumpWidget(
              MaterialApp(home: HeroGround(h, key: UniqueKey())));
          final image = tester.widget<Image>(find.byType(Image));
          expect(image.alignment,
              upright ? Alignment(h.upright, 0) : Alignment.center);
          expect(image.color, upright ? isNotNull : isNull);
        }
      }
    });
  });

  group('the animation', () {
    late FocusNode a, b;
    setUp(() {
      a = FocusNode();
      b = FocusNode();
    });
    tearDown(() {
      a.dispose();
      b.dispose();
      HeroRun.instance.show(0);
    });

    Widget row(FocusNode node, HeroLook look) => Padding(
          padding: const EdgeInsets.all(8),
          child: ListenableBuilder(
            listenable: node,
            builder: (_, __) => Container(
              width: 240,
              height: 40,
              decoration: node.hasFocus
                  ? HeroBox(look, HeroPart.plate, fine: true)
                  : const BoxDecoration(),
              child: Focus(focusNode: node, child: const SizedBox.expand()),
            ),
          ),
        );

    Widget page(HeroLook look, {bool on = true, bool still = false}) =>
        MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(
                size: const Size(800, 600), disableAnimations: still),
            child: HeroStage(
                look: on ? look : null,
                child: Column(children: [
                  const SizedBox(height: 200),
                  row(a, look),
                  row(b, look),
                ])),
          ),
        );

    Future<void> rest(WidgetTester tester, FocusNode node) async {
      node.requestFocus();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1900));
      expect(HeroRun.instance.on, isFalse, reason: 'too soon');
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump(const Duration(milliseconds: 50));
    }

    testWidgets('plays once the remote rests, ends, and waits', (tester) async {
      for (final h in HeroLook.values) {
        await tester.pumpWidget(page(h));
        await rest(tester, h.index.isEven ? a : b);
        expect(HeroRun.instance.on, isTrue, reason: h.id);
        var frames = 0;
        while (HeroRun.instance.on && frames < 200) {
          await tester.pump(const Duration(milliseconds: 33));
          frames++;
        }
        expect(frames * .033, lessThan(4.5), reason: h.id);
        // At rest nothing asks for a frame, until the next one 30 s later.
        await tester.pump();
        expect(tester.binding.hasScheduledFrame, isFalse, reason: h.id);
        await tester.pump(const Duration(seconds: 31));
        await tester.pump(const Duration(milliseconds: 50));
        expect(HeroRun.instance.on, isTrue, reason: '${h.id} again');
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await tester.pump();
      }
    });

    testWidgets("a press puts it out in the press's own frame",
        (tester) async {
      await tester.pumpWidget(page(HeroLook.ink));
      await rest(tester, a);
      expect(HeroRun.instance.on, isTrue);
      b.requestFocus();
      await tester.pump();
      expect(HeroRun.instance.on, isFalse);
      await tester.pump();
      expect(tester.binding.hasScheduledFrame, isFalse);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('never with animations off, over Multiview or when off',
        (tester) async {
      for (final (still, live, on) in const [
        (true, true, true),
        (false, false, true),
        (false, true, false),
      ]) {
        GlassBlur.movingVideo = () => !live;
        addTearDown(() => GlassBlur.movingVideo = () => false);
        await tester.pumpWidget(page(HeroLook.rage, still: still, on: on));
        await rest(tester, a);
        await tester.pump(const Duration(seconds: 40));
        expect(HeroRun.instance.on, isFalse, reason: '$still $live $on');
        a.unfocus();
        await tester.pumpWidget(const SizedBox());
        await tester.pump();
      }
    });

    testWidgets('nothing under another page', (tester) async {
      final nav = GlobalKey<NavigatorState>();
      await tester.pumpWidget(MaterialApp(
          navigatorKey: nav,
          home: HeroStage(
              look: HeroLook.thunder, child: row(a, HeroLook.thunder))));
      a.requestFocus();
      await tester.pump();
      nav.currentState!.push(MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: SizedBox())));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 40));
      expect(HeroRun.instance.on, isFalse);
      await tester.pumpWidget(const SizedBox());
    });
  });

  test('the way there ends at the box, wherever that is', () {
    const size = Size(960, 540);
    const bar = Rect.fromLTWH(96, 16, 768, 44);
    const tab = Rect.fromLTWH(400, 16, 74, 44);
    const divider = Rect.fromLTWH(276, 68, 1, 456);
    for (final focus in const [
      Rect.fromLTWH(544, 366, 176, 36), // a programme
      Rect.fromLTWH(24, 255, 244, 40), // a group
      Rect.fromLTWH(700, 18, 74, 40), // a tab
      Rect.fromLTWH(28, 500, 150, 36), // a card's name
    ]) {
      for (final (b, t, d) in const [
        (bar, tab, divider),
        (bar, null, null),
        (null, null, divider),
        (null, null, null),
      ]) {
        final way =
            heroWay(size: size, focus: focus, bar: b, tab: t, divider: d);
        expect(focus.inflate(5).contains(way.last), isTrue,
            reason: '$focus ${way.last}');
        for (final p in way) {
          expect((Offset.zero & size).inflate(6).contains(p), isTrue,
              reason: '$focus $p');
        }
        for (final h in HeroLook.values) {
          final trip = HeroTrip.of(h,
              size: size, focus: focus, bar: b, tab: t, divider: d);
          expect(trip.travel, inInclusiveRange(0.05, 2.1));
          expect(trip.points.every((p) => p.isFinite), isTrue);
        }
      }
    }
  });

  testWidgets('the details: a long name gets smaller, never cut lines',
      (tester) async {
    tester.view.physicalSize = const Size(960, 540);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    for (final h in HeroLook.values) {
      for (final (title, width) in const [
        ('News', 360.0),
        ('A Very Long Programme Name That Never Ends, The Second Part', 360.0),
        ('Ειδήσεις και Новини', 620.0),
      ]) {
        await tester.pumpWidget(MaterialApp(
          home: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
                width: width,
                height: 172,
                child: HeroDetails(
                    look: h,
                    channel: 'Channel',
                    title: title,
                    day: 'Fri, Dec 25',
                    start: '14:00',
                    stop: '15:00',
                    done: .4,
                    about: 'What it is about. ' * 30)),
          ),
        ));
        expect(tester.takeException(), isNull, reason: '${h.id} $title');
      }
    }
  });
}
