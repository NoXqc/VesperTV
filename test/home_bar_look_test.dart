// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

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
import 'package:nox_iptv/services/viewer_profile_service.dart';
import 'package:nox_iptv/utils/focus_look.dart';
import 'package:nox_iptv/utils/route_observer.dart';
import 'package:nox_iptv/widgets/filament_light.dart';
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
    prefs.setTabLayout(tabs, [
      for (final id in AppPreferences.mainTabIds)
        if (!tabs.contains(id)) id,
    ]);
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
