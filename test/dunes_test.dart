// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

// Settings > Appearance > Theme > Dunes (utils/dunes.dart, owner 2026-12-24:
// "Build all four as different options"): one look at a time, the slab keeps
// every size, and the wind never blows while the remote moves.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/l10n/de.dart';
import 'package:nox_iptv/l10n/el.dart';
import 'package:nox_iptv/l10n/es.dart';
import 'package:nox_iptv/l10n/fr.dart';
import 'package:nox_iptv/l10n/it.dart';
import 'package:nox_iptv/l10n/l10n.dart';
import 'package:nox_iptv/l10n/pl.dart';
import 'package:nox_iptv/l10n/pt.dart';
import 'package:nox_iptv/l10n/uk.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/epg_program.dart';
import 'package:nox_iptv/models/m3u_group.dart';
import 'package:nox_iptv/screens/tv_home_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/startup_jobs.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/viewer_profile_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:nox_iptv/utils/dunes.dart';
import 'package:nox_iptv/utils/filament.dart';
import 'package:nox_iptv/widgets/dunes_details.dart';
import 'package:nox_iptv/widgets/dunes_sand.dart';
import 'package:nox_iptv/widgets/tv_top_pill.dart';
import 'package:provider/provider.dart';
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

Future<int> _framesIn(WidgetTester tester, Duration d) async {
  var n = 0;
  for (var t = 0; t < d.inMilliseconds; t += 50) {
    if (await _asks(tester, const Duration(milliseconds: 50))) n++;
  }
  return n;
}

class _Channels extends PlaylistManager {
  _Channels(StorageService storage) : super(storage, CatalogDatabase());

  late final list = [
    for (var i = 1; i <= 9; i++)
      Channel(
          id: 'p::a$i',
          rawId: 'a$i',
          playlistId: 'p',
          name: 'Channel $i',
          group: 'Liga',
          url: 'https://example.com/a$i')
  ];

  @override
  List<Channel> get channels => list;

  @override
  List<M3uGroup> get tvGroups => [
        M3uGroup(title: 'Liga', playlistId: 'p', channels: list),
        M3uGroup(title: 'News', playlistId: 'p', channels: list),
      ];

  @override
  List<Channel> visibleChannels(
          {String? playlistId, String? groupTitle, required String category}) =>
      list;
}

class _Guide extends EpgService {
  _Guide(super.storage);

  static final _hour = DateTime.now().copyWith(
      minute: 0, second: 0, millisecond: 0, microsecond: 0);

  static List<EpgProgram> _day(String id) => [
        for (var h = -2; h < 8; h++)
          EpgProgram(
              channelId: id,
              title: 'Show $h',
              description: 'What it is about.',
              start: _hour.add(Duration(hours: h)),
              stop: _hour.add(Duration(hours: h + 1))),
      ];

  @override
  List<EpgProgram> getPrograms(String channelId) => _day(channelId);

  @override
  EpgProgram? getCurrentProgram(String channelId) => _day(channelId)[2];
}

void main() {
  group('the setting', () {
    List<bool> others(AppPreferences p) =>
        [p.frostTheme, p.oledBlack, p.vesper.isNotEmpty, p.filamentOn != null];

    test('turns the look that was on off, and puts it back', () async {
      for (final (i, before)
          in ['frost', 'oled', 'vesper', 'filament', ''].indexed) {
        final prefs = await _prefs();
        prefs.setOledBlack(false);
        if (before == 'frost') prefs.setFrostTheme(true);
        if (before == 'oled') prefs.setOledBlack(true);
        if (before == 'vesper') prefs.setVesper('blue');
        if (before == 'filament') prefs.setFilament('forest');
        prefs.setDunes('night_tan');
        expect(prefs.dunesOn, DunesLook.nightTan, reason: before);
        expect(others(prefs), [false, false, false, false], reason: before);
        // Another of the four: what was on before is still remembered.
        prefs.setDunes('black_sun');
        expect(prefs.dunesOn, DunesLook.blackSun);
        prefs.setDunes('');
        expect(prefs.dunesOn, isNull);
        expect(others(prefs), [for (var k = 0; k < 4; k++) k == i],
            reason: before);
        if (before == 'filament') {
          expect(prefs.filamentOn, FilamentGround.forest);
        }
      }
    });

    test('another look turns it off for good', () async {
      for (final other in [
        (AppPreferences p) => p.setFrostTheme(true),
        (AppPreferences p) => p.setOledBlack(true),
        (AppPreferences p) => p.setVesper('blue'),
        (AppPreferences p) => p.setFilament('black'),
      ]) {
        final prefs = await _prefs();
        prefs.setDunes('night_blue');
        other(prefs);
        expect(prefs.dunes, '');
        expect(prefs.dunesOn, isNull);
        expect(others(prefs).where((on) => on), hasLength(1));
      }
    });

    test('all four are read back; an unknown one is off', () async {
      for (final look in DunesLook.values) {
        final prefs = await _prefs({
          AppConstants.keyDunes: look.id,
          AppConstants.keyOledBlack: false,
        });
        expect(prefs.dunesOn, look);
      }
      final odd = await _prefs({
        AppConstants.keyDunes: 'day_orange',
        AppConstants.keyOledBlack: false,
      });
      expect(odd.dunesOn, isNull);
    });

    test('its words are in every language, and name no film', () {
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
          'Dunes',
          'Dunes off',
          'Night, tan sand',
          'Night, blue sand',
          'Night, white sand',
          'Black sun, white sand',
        ]) {
          expect(words[s], isNotNull, reason: '$code: $s');
        }
        // The setting's text and first setup's two (a phone has its own).
        final about = words.keys.where((k) => k.startsWith('A desert at night'));
        expect(about, hasLength(3), reason: code);
        for (final t in [...about, ...about.map((k) => words[k]!)]) {
          expect(
              t.toLowerCase(),
              isNot(matches(RegExp('arrakis|fremen|atreides|harkonnen|muad|'
                  'sandworm|shai|melange'))),
              reason: code);
        }
      }
    });

    test('every picture it names is in the app', () {
      for (final look in DunesLook.values) {
        for (final f in [
          look.ground,
          look.calm,
          'assets/dunes/sand_${look.sand}.jpg'
        ]) {
          expect(File(f).existsSync(), isTrue, reason: f);
        }
      }
    });
  });

  test('its words can be read: on the sand, and off it', () {
    double contrast(Color a, Color b) {
      final x = a.computeLuminance(), y = b.computeLuminance();
      return (x > y ? x + .05 : y + .05) / (x > y ? y + .05 : x + .05);
    }

    for (final look in DunesLook.values) {
      expect(contrast(look.on, look.grain), greaterThan(4.5),
          reason: '${look.id}: on the sand');
      expect(contrast(look.ink, look.dark), greaterThan(7), reason: look.id);
      expect(contrast(look.mark, look.dark), greaterThan(4.5),
          reason: look.id);
      const base = ColorScheme.dark();
      expect(identical(Dunes.scheme(look, base), Dunes.scheme(look, base)),
          isTrue);
    }
  });

  // Both side columns open left 50 px beside the moons: one word a line.
  testWidgets('no room beside the moons: the words go over them, on a box',
      (tester) async {
    Future<(Rect, Color)> room(double width) async {
      await tester.pumpWidget(Directionality(
          textDirection: TextDirection.ltr,
          child: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                  width: width,
                  height: 150,
                  child: const DunesRoom(
                      look: DunesLook.blackSun,
                      clear: 170,
                      child: SizedBox.expand(key: Key('words')))))));
      final box = tester.widget<Container>(find.descendant(
          of: find.byType(DunesRoom), matching: find.byType(Container)));
      return (tester.getRect(find.byKey(const Key('words'))), box.color!);
    }

    final (wide, clear) = await room(400);
    expect(wide.right, lessThanOrEqualTo(400 - 170));
    expect(clear.a, 0);
    final (narrow, dark) = await room(250);
    expect(narrow.width, greaterThan(190));
    expect(dark.a, greaterThan(.7));
  });

  group('the wind', () {
    final a = FocusNode(), b = FocusNode();
    tearDownAll(() {
      a.dispose();
      b.dispose();
    });

    Widget slab(FocusNode node, {double width = 300}) => ListenableBuilder(
          listenable: node,
          builder: (_, __) => Focus(
            focusNode: node,
            child: Container(
              width: width,
              height: 40,
              decoration: node.hasFocus
                  ? const SandDecoration(DunesLook.nightTan)
                  : const BoxDecoration(),
            ),
          ),
        );

    Widget page(
            {bool on = true,
            bool still = false,
            bool calm = false,
            Widget? body}) =>
        MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(disableAnimations: still),
            child: Stack(children: [
              body ?? Column(children: [slab(a), slab(b)]),
              Positioned.fill(
                  child: DunesGust(DunesLook.nightTan, on: on, calm: calm)),
            ]),
          ),
        );

    Future<void> focus(WidgetTester tester, FocusNode node) async {
      node.requestFocus();
      await tester.pump();
      await tester.pump(); // the press's own frame
    }

    testWidgets('blows once the remote rests, then waits', (tester) async {
      await tester.pumpWidget(page());
      await focus(tester, a);
      expect(await _framesIn(tester, const Duration(milliseconds: 400)), 0,
          reason: 'before the rest');
      expect(await _framesIn(tester, const Duration(milliseconds: 3400)),
          greaterThan(50));
      expect(DunesWind.instance.at, 0);
      expect(await _framesIn(tester, const Duration(seconds: 11)), 0,
          reason: 'between gusts');
      expect(
          await _framesIn(tester, const Duration(seconds: 5)), greaterThan(50));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a move and a press each end it in their own frame',
        (tester) async {
      await tester.pumpWidget(page());
      for (final press in [false, true]) {
        await focus(tester, a);
        await tester.pump(DunesGust.rest);
        await tester.pump(const Duration(milliseconds: 300));
        expect(DunesWind.instance.at, greaterThan(0));
        if (press) {
          await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
        } else {
          b.requestFocus();
        }
        await tester.pump();
        expect(DunesWind.instance.at, 0);
        expect(DunesWind.instance.blowing.value, isFalse);
        await tester.pump();
        // A button that stays down: longer than a held one's wait.
        expect(await _framesIn(tester, const Duration(milliseconds: 400)), 0);
        if (press) await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
        await focus(tester, b);
      }
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a held arrow: one frame a press', (tester) async {
      await tester.pumpWidget(page());
      await focus(tester, a);
      for (var i = 0; i < 20; i++) {
        await focus(tester, i.isEven ? b : a);
        expect(await _asks(tester, const Duration(milliseconds: 120)), isFalse,
            reason: 'press $i');
      }
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a channel playing: half the frames', (tester) async {
      Future<int> run({required bool calm}) async {
        await tester.pumpWidget(page(calm: calm));
        await tester.pumpAndSettle();
        await focus(tester, calm ? a : b);
        await tester.binding.delayed(DunesGust.rest);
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

    testWidgets('off, animations off, another page on top, no slab: nothing',
        (tester) async {
      for (final (on, still) in [(false, false), (true, true)]) {
        await tester.pumpWidget(page(on: on, still: still));
        await tester.pumpAndSettle();
        await focus(tester, a);
        expect(await _framesIn(tester, const Duration(seconds: 6)), 0,
            reason: 'on $on, still $still');
      }
      // Cut by a list's edge: its loose end isn't there to blow.
      await tester.pumpWidget(page(
          body: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
            width: 200,
            height: 40,
            child: ListView(
                scrollDirection: Axis.horizontal, children: [slab(a)])),
      )));
      await focus(tester, a);
      expect(await _framesIn(tester, const Duration(seconds: 6)), 0);
      await tester.pumpWidget(page());
      tester
          .state<NavigatorState>(find.byType(Navigator))
          .push(MaterialPageRoute<void>(builder: (_) => const Placeholder()));
      await tester.pumpAndSettle();
      expect(await _framesIn(tester, const Duration(seconds: 6)), 0);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('just launched: not for 10 seconds', (tester) async {
      StartupJobs.reset();
      addTearDown(StartupJobs.reset);
      StartupJobs.begin();
      await tester.pumpWidget(page());
      await focus(tester, a);
      expect(await _framesIn(tester, const Duration(seconds: 9)), 0);
      expect(
          await _framesIn(tester, const Duration(seconds: 5)), greaterThan(50));
      await tester.pumpWidget(const SizedBox());
      StartupJobs.reset();
    });

    testWidgets('turned off in the middle: calm again', (tester) async {
      await tester.pumpWidget(page());
      await focus(tester, a);
      await tester.pump(DunesGust.rest);
      await tester.pump(const Duration(milliseconds: 300));
      expect(DunesWind.instance.at, greaterThan(0));
      await tester.pumpWidget(MaterialApp(
          home: Stack(children: [
        Column(children: [slab(a), slab(b)]),
      ])));
      await tester.pump();
      expect(DunesWind.instance.at, 0);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('the TV home', () {
    setUp(() {
      L10n.code = 'en';
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMessageHandler(
              'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
              (_) async =>
                  const StandardMessageCodec().encodeMessage([null]));
    });

    Future<AppPreferences> pumpHome(
        WidgetTester tester, Map<String, Object> saved,
        {Size size = const Size(960, 540)}) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({
        AppConstants.keyOledBlack: false,
        AppConstants.keyShowClock: false,
        ...saved,
      });
      final storage = StorageService();
      await storage.init();
      final prefs = AppPreferences(storage);
      await prefs.init();
      prefs.isTelevision = true;
      prefs.keepGroupsOpen = true;
      prefs.guideViewMode = 'timeline';
      final playlist = _Channels(storage);
      final playback = PlaybackService(storage, playlist);
      final epg = _Guide(storage);
      final viewers = ViewerProfileService(storage, playlist, playback);
      await tester.pumpWidget(MultiProvider(providers: [
        Provider.value(value: storage),
        ChangeNotifierProvider.value(value: prefs),
        ChangeNotifierProvider<PlaylistManager>.value(value: playlist),
        ChangeNotifierProvider<PlaybackService>.value(value: playback),
        ChangeNotifierProvider<EpgService>.value(value: epg),
        ChangeNotifierProvider.value(value: viewers),
      ], child: const MaterialApp(home: TvHomeScreen())));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        playback.dispose();
        viewers.dispose();
        playlist.dispose();
        prefs.dispose();
        epg.dispose();
        await tester.pump();
      });
      return prefs;
    }

    Iterable<Element> sand(WidgetTester tester) => find
        .byWidgetPredicate((w) =>
            w is DecoratedBox && w.decoration is SandDecoration ||
            w is Container && w.decoration is SandDecoration)
        .evaluate();

    Future<void> enterGuide(WidgetTester tester) async {
      await tester.tap(find.text('Liga').first);
      await tester.pumpAndSettle();
      for (var i = 0; i < 4; i++) {
        final here = FocusManager.instance.primaryFocus?.context;
        if (here != null && FocusScope.of(here).debugLabel == 'timeline-grid') {
          return;
        }
        // The remote starts on the tabs: under them, or to their right.
        final pill = here?.findAncestorWidgetOfExactType<TvTopPill>() != null;
        await tester.sendKeyEvent(pill
            ? LogicalKeyboardKey.arrowDown
            : LogicalKeyboardKey.arrowRight);
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pumpAndSettle();
      }
      fail('the remote never got into the guide: '
          '${FocusManager.instance.primaryFocus}');
    }

    testWidgets('off: nothing of it is there', (tester) async {
      await pumpHome(tester, {});
      expect(find.byType(DunesBackdrop), findsNothing);
      expect(find.byType(DunesGust), findsNothing);
      expect(sand(tester), isEmpty);
    });

    for (final topPill in [true, false]) {
      testWidgets(
          'on, ${topPill ? 'top pill' : 'left column'}: its ground, sand under '
          'the remote only, and nothing overflows', (tester) async {
        final prefs = await pumpHome(tester, {
          AppConstants.keyDunes: 'night_tan',
          AppConstants.keyMainTabs: topPill ? 'pill' : 'column',
        });
        expect(find.byType(DunesBackdrop), findsOneWidget);
        expect(find.byType(DunesGust), findsOneWidget);
        await enterGuide(tester);
        expect(
            sand(tester).where((e) => e.widget is DecoratedBox), hasLength(1));
        expect(find.byType(DunesDetails), findsOneWidget);
        for (final look in DunesLook.values) {
          prefs.setDunes(look.id);
          await tester.pumpAndSettle();
          expect(
              tester
                  .widget<DunesBackdrop>(find.byType(DunesBackdrop))
                  .look,
              look);
        }
        expect(tester.takeException(), isNull);
        // And off again: the page as it was.
        prefs.setDunes('');
        await tester.pumpAndSettle();
        expect(find.byType(DunesBackdrop), findsNothing);
        expect(sand(tester), isEmpty);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('a step in the guide moves the sand, not a single title',
        (tester) async {
      await pumpHome(tester, {AppConstants.keyDunes: 'night_white'});
      await enterGuide(tester);
      Map<String, Rect> titles() => {
            for (final e in find.textContaining(RegExp(r'^Show ')).evaluate())
              '${(e.widget as Text).data} ${tester.getRect(find.byWidget(e.widget)).top}':
                  tester.getRect(find.byWidget(e.widget))
          };
      final before = titles();
      expect(before, isNotEmpty);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      final after = titles();
      for (final k in before.keys.where(after.containsKey)) {
        expect(after[k]!.topLeft, before[k]!.topLeft, reason: k);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('an upright phone gets the ground only', (tester) async {
      await pumpHome(tester, {AppConstants.keyDunes: 'night_blue'},
          size: const Size(400, 800));
      expect(tester.widget<DunesBackdrop>(find.byType(DunesBackdrop)).moons,
          isFalse);
      expect(find.byType(DunesGust), findsNothing);
      expect(sand(tester), isEmpty);
      expect(tester.takeException(), isNull);
    });
  });
}
