// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/screens/home_screen.dart';
import 'package:nox_iptv/screens/tv_home_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/home_rows.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/supporters_lounge.dart';
import 'package:nox_iptv/services/viewer_profile_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:nox_iptv/utils/focus_look.dart';
import 'package:nox_iptv/utils/route_observer.dart';
import 'package:nox_iptv/widgets/filament_light.dart';
import 'package:nox_iptv/widgets/supporter_tag.dart';
import 'package:nox_iptv/widgets/tv_top_pill.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'native_live_zap_test.dart' show ZapStorage;
import 'wide_guide_back_test.dart' show GuidePlaylist, GuideEpg;

/// Home over the TV home wears Filament's and Dunes' bar as the TV home does,
/// at the same place, and shows one clock (the owner's photo, 2026-12-28:
/// the plain round pill with Filament on, 13:45 twice).
void main() {
  setUpAll(() async {
    for (final (family, file) in const [
      ('Anton', 'assets/fonts/Anton.ttf'),
      ('Archivo', 'assets/fonts/Archivo.ttf'),
      ('Jost', 'assets/fonts/Jost.ttf'),
    ]) {
      final bytes = File(file).readAsBytesSync();
      await (FontLoader(family)
            ..addFont(Future.value(ByteData.view(bytes.buffer))))
          .load();
    }
  });

  final clock = RegExp(r'^\d{1,2}:\d{2}( [AP]M)?$');

  Future<void> run(
    WidgetTester tester, {
    String filament = '',
    String dunes = '',
    bool borderless = false,
    bool hideProfiles = false,
    String mainTabs = 'pill',
    bool showClock = true,
    bool allTabs = false,
    String? tag,
    required Future<void> Function(NavigatorState nav) body,
  }) async {
    addTearDown(() => HomeScreen.rootPill.value = null);
    tester.view.physicalSize = const Size(960, 540);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final storage = ZapStorage();
    await storage.init();
    await storage.setHomeRows([
      for (final kind in HomeRowKind.values)
        kind == HomeRowKind.recentChannels ? kind.id : '-${kind.id}',
    ]);
    await storage.setHideProfiles(hideProfiles);
    final prefs = AppPreferences(storage);
    await prefs.init();
    prefs.isTelevision = true;
    prefs.setMainTabs(mainTabs);
    prefs.setShowClock(showClock);
    if (filament.isNotEmpty) prefs.setFilament(filament);
    if (dunes.isNotEmpty) prefs.setDunes(dunes);
    prefs.setFilamentBorderless(borderless);
    // Few enough to need no scrolling: a bar that is a little too long stands
    // a few px along on the TV home, whose open tab it keeps in sight.
    const tabs = ['Home', 'search', 'TV', 'ondemand'];
    if (!allTabs) {
      prefs.setTabLayout(tabs, [
        for (final id in AppPreferences.mainTabIds)
          if (!tabs.contains(id)) id,
      ]);
    }
    if (tag != null) {
      final saved = await SharedPreferences.getInstance();
      await saved.setString(
          AppConstants.keySupporter,
          jsonEncode({
            'code': '7K2QM4XD',
            'kind': tag,
            'name': 'NoX',
            'since': '2026-12',
            'tag': true,
          }));
      SupportersLounge.instance.load(saved);
      addTearDown(SupportersLounge.instance.debugReset);
    }
    final playlist = GuidePlaylist(storage);
    final playback = PlaybackService(storage, playlist);
    await playback.recordWatched(playlist.live);
    final epg = GuideEpg(storage);
    final viewers = ViewerProfileService(storage, playlist, playback);
    final archive = ArchiveService(storage);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
            'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
            (_) async => const StandardMessageCodec().encodeMessage([null]));
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MultiProvider(
      providers: [
        Provider<StorageService>.value(value: storage),
        ChangeNotifierProvider<AppPreferences>.value(value: prefs),
        ChangeNotifierProvider<PlaylistManager>.value(value: playlist),
        ChangeNotifierProvider<PlaybackService>.value(value: playback),
        ChangeNotifierProvider<EpgService>.value(value: epg),
        ChangeNotifierProvider<ViewerProfileService>.value(value: viewers),
        ChangeNotifierProvider<ArchiveService>.value(value: archive),
      ],
      child: MaterialApp(
          navigatorKey: nav,
          debugShowCheckedModeBanner: false,
          navigatorObservers: [appRouteObserver],
          home: const TvHomeScreen()),
    ));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await body(nav.currentState!);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 30));
    viewers.dispose();
    playback.dispose();
    playlist.dispose();
    epg.dispose();
    archive.dispose();
    prefs.dispose();
    await tester.pump();
  }

  Future<void> openHome(WidgetTester tester, NavigatorState nav) async {
    nav.push(MaterialPageRoute<void>(builder: (_) => const HomeScreen()));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byType(HomeScreen), findsOneWidget);
  }

  Finder onHome(Finder what) =>
      find.descendant(of: find.byType(HomeScreen), matching: what);
  Finder homeClocks() => onHome(
      find.byWidgetPredicate((w) => w is Text && clock.hasMatch(w.data ?? '')));

  // One that only keeps its room (Visibility) isn't on screen, nor one in a
  // menu that is folded away.
  int shownClocks(WidgetTester tester, {required bool menuFolded}) =>
      homeClocks()
          .evaluate()
          .where((e) =>
              (e.findAncestorWidgetOfExactType<Visibility>()?.visible ??
                  true) &&
              !(menuFolded &&
                  e.findAncestorWidgetOfExactType<TvTopPill>() != null))
          .length;

  for (final (name, filament, dunes) in const [
    ('Filament', 'midnight', ''),
    ('Dunes', '', 'night_tan'),
  ]) {
    testWidgets("$name: Home's bar is the TV home's, at the same place",
        (tester) async {
      await run(tester, filament: filament, dunes: dunes, body: (nav) async {
        final bar = tester.getRect(find.byType(TopPillGround));
        final slots = {
          for (final id in ['Home', 'search', 'TV', 'more'])
            id: tester.getRect(find.byKey(ValueKey('top-pill-$id'))),
        };
        expect(bar.width, greaterThan(900), reason: 'across the screen');
        ThemeData barTheme(Finder bar) => Theme.of(tester.element(bar));
        final there = barTheme(find.byType(TvTopPill));
        await openHome(tester, nav);
        expect(tester.getRect(onHome(find.byType(TopPillGround))), bar);
        for (final MapEntry(key: id, value: rect) in slots.entries) {
          expect(tester.getRect(onHome(find.byKey(ValueKey('top-pill-$id')))),
              rect,
              reason: id);
        }
        // The same colours, type and square outline.
        final here = barTheme(onHome(find.byType(TvTopPill)));
        expect(here.colorScheme, there.colorScheme);
        expect(here.textTheme.bodyMedium!.fontFamily,
            there.textTheme.bodyMedium!.fontFamily);
        expect(FocusLook.lineOf(tester.element(onHome(find.byType(TvTopPill)))),
            isTrue);
        // Home is the open tab here.
        expect(
            tester
                .widget<TvTopPill>(onHome(find.byType(TvTopPill)))
                .items
                .where((i) => i.selected)
                .map((i) => i.id),
            ['Home']);
        expect(homeClocks(), findsOneWidget);
        if (Platform.environment['HOME_SHOTS'] case final folder?) {
          await expectLater(find.byType(HomeScreen),
              matchesGoldenFile(Uri.file('$folder/bar_$name.png')));
        }
      });
    });
  }

  // Owner's photos, 2026-12-30: with Filament and Dunes only the tag's shield,
  // and More cut off beside the clock.
  for (final (name, filament, dunes) in const [
    ('Filament', 'midnight', ''),
    ('Dunes', '', 'night_tan'),
  ]) {
    testWidgets("$name: a supporter's tag with its word, every tab whole",
        (tester) async {
      for (final (tag, word) in const [
        ('moderator', 'Moderator'),
        ('founder', 'Founder'),
        ('supporter', 'Supporter'),
      ]) {
        await run(tester,
            filament: filament,
            dunes: dunes,
            allTabs: true,
            tag: tag, body: (nav) async {
          void check(Finder Function(Finder) on) {
            final badge = tester.getRect(on(find.byWidgetPredicate(
                (w) => w is SupporterBadge && !w.iconOnly)));
            final bar = tester.getRect(on(find.byType(TvTopPill)));
            expect(on(find.text(word)), findsOneWidget);
            expect(badge.left, bar.right + 10, reason: tag);
            expect(badge.right, lessThanOrEqualTo(944.01));
            final words = tester.getRect(on(find.descendant(
                of: find.byType(TvTopPill),
                matching: find.byType(SingleChildScrollView))));
            for (final id in ['Home', 'multiview', 'music', 'more']) {
              final slot = tester.getRect(on(find.byKey(
                  ValueKey('top-pill-$id'))));
              expect(slot.left, greaterThanOrEqualTo(words.left), reason: id);
              expect(slot.right, lessThanOrEqualTo(words.right), reason: id);
            }
          }

          check((f) => f);
          await openHome(tester, nav);
          check(onHome);
        });
      }
    });

    testWidgets('$name: nobody else sees a difference', (tester) async {
      await run(tester, filament: filament, dunes: dunes, allTabs: true,
          body: (nav) async {
        double width(String id) =>
            tester.getSize(find.byKey(ValueKey('top-pill-$id'))).width;
        // The room beside a word: the look's own, give or take a pixel.
        expect(width('TV'), closeTo(filament.isEmpty ? 44 : 54, 1));
        expect(width('more'), closeTo(filament.isEmpty ? 65 : 75, 1));
        // Its clock is as wide whatever the minute, so they never move.
        final time = find.descendant(
            of: find.byType(TvTopPill),
            matching: find.byWidgetPredicate(
                (w) => w is Text && clock.hasMatch(w.data ?? '')));
        final text = tester.widget<Text>(time);
        final room = tester
            .getSize(find.ancestor(of: time, matching: find.byType(Align)).first)
            .width;
        final widths = [
          for (var d = 0; d < 10; d++)
            (TextPainter(
                    text: TextSpan(
                        text: text.data!.replaceAll(RegExp(r'\d'), '$d'),
                        style: DefaultTextStyle.of(tester.element(time))
                            .style
                            .merge(text.style)),
                    textDirection: TextDirection.ltr)
                  ..layout())
                .width
                .ceilToDouble()
        ]..sort();
        expect(room, widths.last);
      });
    });
  }

  testWidgets('a bar still too long: the tab the remote is on stays in sight',
      (tester) async {
    final scope = FocusScopeNode();
    addTearDown(scope.dispose);
    final taps = ValueNotifier(0);
    addTearDown(taps.dispose);
    tester.view.physicalSize = const Size(700, 540);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({
      AppConstants.keySupporter: jsonEncode({
        'code': '7K2QM4XD',
        'kind': 'moderator',
        'name': 'NoX',
        'since': '2026-12',
        'tag': true,
      })
    });
    SupportersLounge.instance.load(await SharedPreferences.getInstance());
    addTearDown(SupportersLounge.instance.debugReset);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Align(
          alignment: Alignment.topCenter,
          child: ValueListenableBuilder<int>(
            valueListenable: taps,
            builder: (_, n, __) => PillWithSupporterTag(
              pill: TvTopPill(
                scope: scope,
                // The clock, or a spinner beside it.
                trailing: SizedBox(width: 60.0 + n, height: 20),
                items: [
                  for (var i = 0; i < 12; i++)
                    TvPillItem(
                        id: '$i',
                        icon: Icons.tv,
                        label: 'Tab $i',
                        onTap: (_) {}),
                ],
              ),
            ),
          ),
        ),
      ),
    ));
    scope.requestFocus();
    await tester.pump();
    for (var i = 0; i < 12; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump(const Duration(milliseconds: 200));
    }
    void inSight() {
      final last = tester.getRect(find.byKey(const ValueKey('top-pill-11')));
      final view = tester.getRect(find.byType(SingleChildScrollView));
      expect(last.right, lessThanOrEqualTo(view.right));
      expect(last.left, greaterThanOrEqualTo(view.left));
    }

    inSight();
    for (final n in [1, 25, 0, 40]) {
      taps.value = n;
      await tester.pump();
      await tester.pump();
      inSight();
    }
  });

  testWidgets("Filament's line, gone with Borderless", (tester) async {
    for (final borderless in [false, true]) {
      await run(tester, filament: 'black', borderless: borderless,
          body: (nav) async {
        await openHome(tester, nav);
        final line = tester
            .widgetList<DecoratedBox>(onHome(find.descendant(
                of: find.byType(TopPillGround),
                matching: find.byType(DecoratedBox))))
            .map((b) => b.decoration)
            .whereType<FilamentLines>()
            .first;
        expect(line.color == null, borderless);
      });
    }
  });

  testWidgets('no look: the round pill as before, one clock', (tester) async {
    await run(tester, body: (nav) async {
      await openHome(tester, nav);
      final pill = tester.getRect(onHome(find.byType(TopPillGround)));
      expect(pill.top, 8);
      expect(pill.height, 44);
      expect(homeClocks(), findsOneWidget);
      if (Platform.environment['HOME_SHOTS'] case final folder?) {
        await expectLater(find.byType(HomeScreen),
            matchesGoldenFile(Uri.file('$folder/bar_plain.png')));
      }
    });
  });

  testWidgets('one clock whatever shows it', (tester) async {
    for (final hideProfiles in [false, true]) {
      // Off in the bar, a bar that slides away, no bar at all: Home's own.
      for (final (tabs, inBar) in const [
        ('pill', true),
        ('pill', false),
        ('pill_auto', true),
        ('column', true),
      ]) {
        await run(tester,
            hideProfiles: hideProfiles,
            mainTabs: tabs,
            showClock: inBar, body: (nav) async {
          await openHome(tester, nav);
          final own = tabs != 'pill' || !inBar;
          final inThePill = find.descendant(
              of: onHome(find.byType(TvTopPill)), matching: homeClocks());
          expect(homeClocks().evaluate().length - inThePill.evaluate().length,
              own ? 1 : 0,
              reason: "Home's own: $tabs, in the bar $inBar, "
                  'profiles hidden $hideProfiles');
        });
      }
    }
  });

  testWidgets("a menu that slides away: its clock or Home's, never both",
      (tester) async {
    for (final hideProfiles in [false, true]) {
      await run(tester, hideProfiles: hideProfiles, mainTabs: 'pill_auto',
          body: (nav) async {
        await openHome(tester, nav);
        final pill = onHome(find.byType(TvTopPill));
        bool inPill() =>
            FocusManager.instance.primaryFocus?.context
                ?.findAncestorWidgetOfExactType<TvTopPill>() !=
            null;
        double folded() => tester
            .getSize(
                find.ancestor(of: pill, matching: find.byType(ClipRect)).first)
            .height;
        expect(folded(), 0);
        expect(shownClocks(tester, menuFolded: true), 1, reason: "Home's own");
        for (var i = 0; i < 6 && !inPill(); i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
          for (var j = 0; j < 6; j++) {
            await tester.pump(const Duration(milliseconds: 100));
          }
        }
        expect(inPill(), isTrue);
        expect(folded(), greaterThan(40));
        expect(shownClocks(tester, menuFolded: false), 1, reason: "the menu's");
      });
    }
  });
}
