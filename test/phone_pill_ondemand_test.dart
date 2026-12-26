// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/tuliprox.dart';
import 'package:nox_iptv/services/recording_service.dart';
import 'package:nox_iptv/screens/recordings_screen.dart';
import 'package:nox_iptv/screens/tv_home_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/viewer_profile_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:nox_iptv/utils/route_observer.dart';
import 'package:nox_iptv/widgets/phone_pill_bar.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'wide_guide_back_test.dart' show GuideEpg, MovieGuidePlaylist;

/// Owner (iPhone photo, 2026-12-11): "Clean up the phone pill. We could have
/// the same thing as TV pill. on demand with the two options as sub menus",
/// then "Favorites should be in that same sub menu like the TV". The phone's
/// bottom pill has the TV pill's slots in the viewer's tab order, On Demand
/// holds Movies / Series / Favourites in a small pill above it.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late StorageService storage;
  late AppPreferences prefs;

  setUp(() async {
    SharedPreferences.setMockInitialValues({AppConstants.keyShowClock: false});
    storage = StorageService();
    await storage.init();
    prefs = AppPreferences(storage);
    await prefs.init();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
            'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
            (_) async => const StandardMessageCodec().encodeMessage([null]));
  });
  tearDown(() => prefs.dispose());

  Future<void> pumpHome(WidgetTester tester,
      {double width = 390, double height = 844, double statusBar = 0}) async {
    tester.view.physicalSize = Size(width, height);
    tester.view.devicePixelRatio = 1;
    tester.view.padding = FakeViewPadding(top: statusBar);
    tester.view.viewPadding = FakeViewPadding(top: statusBar);
    addTearDown(tester.view.reset);
    prefs.isTelevision = false;
    final playlist = MovieGuidePlaylist(storage);
    final playback = PlaybackService(storage, playlist);
    final epg = GuideEpg(storage);
    final viewers = ViewerProfileService(storage, playlist, playback);
    await tester.pumpWidget(MultiProvider(
      providers: [
        Provider.value(value: storage),
        ChangeNotifierProvider.value(value: prefs),
        ChangeNotifierProvider<PlaylistManager>.value(value: playlist),
        ChangeNotifierProvider.value(value: playback),
        ChangeNotifierProvider<EpgService>.value(value: epg),
        ChangeNotifierProvider.value(value: viewers),
        ChangeNotifierProvider(create: (_) => ArchiveService(storage)),
      ],
      child: MaterialApp(
        navigatorObservers: [appRouteObserver],
        home: const TvHomeScreen(),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  }

  List<PhonePillSlot> slots(WidgetTester tester, Type bar) => tester
      .widgetList<PhonePillSlot>(find.descendant(
          of: find.byType(bar), matching: find.byType(PhonePillSlot)))
      .toList();
  List<String> labels(WidgetTester tester) =>
      [for (final s in slots(tester, PhonePillBar)) s.label];
  List<String> subLabels(WidgetTester tester) =>
      [for (final s in slots(tester, PhonePillSubBar)) s.label];
  String? selectedSub(WidgetTester tester) => slots(tester, PhonePillSubBar)
      .where((s) => s.selected)
      .map((s) => s.label)
      .firstOrNull;
  Future<void> tapPill(WidgetTester tester, String label) async {
    await tester.tap(find.descendant(
        of: find.byType(PhonePillBar), matching: find.text(label)));
    await tester.pumpAndSettle();
  }

  Future<void> tapSub(WidgetTester tester, String label) async {
    await tester.tap(find.descendant(
        of: find.byType(PhonePillSubBar), matching: find.text(label)));
    await tester.pumpAndSettle();
  }

  testWidgets('the slots are the TV pill\'s, in the viewer\'s tab order',
      (tester) async {
    await pumpHome(tester);
    // Favourites is not a slot of its own: it lives inside On Demand.
    expect(labels(tester), [
      'Home',
      'Sports Trak',
      'TV',
      'On Demand',
      'Media Hub',
      'V-Musik',
    ]);
    // The viewer's order, and a tab moved to More leaves the pill.
    prefs.setTabLayout(
        ['Home', 'TV', 'ondemand', 'hub', 'music', 'sports'], const []);
    await tester.pumpAndSettle();
    expect(labels(tester),
        ['Home', 'TV', 'On Demand', 'Media Hub', 'V-Musik', 'Sports Trak']);
    prefs.setTabLayout(['Home', 'TV', 'ondemand', 'hub', 'music'], ['sports']);
    await tester.pumpAndSettle();
    expect(labels(tester), ['Home', 'TV', 'On Demand', 'Media Hub', 'V-Musik']);
    // ...and waits in the ☰ menu.
    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    expect(find.text(AppConstants.sportsTabName), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the status bar\'s room is left once, not again over the groups',
      (tester) async {
    // Owner's photo (2026-12-25, Dunes on their phone): an empty strip as
    // tall as the status bar between the buttons and Favourites.
    Future<(double, double)> places(double statusBar) async {
      await pumpHome(tester, statusBar: statusBar);
      await tapPill(tester, 'TV');
      final at = (
        tester.getRect(find.byTooltip('More')).bottom,
        tester.getRect(find.text('Favourites')).top
      );
      await tester.pumpWidget(const SizedBox());
      return at;
    }

    final (bar0, first0) = await places(0);
    final (bar, first) = await places(48);
    expect(bar, greaterThan(bar0),
        reason: 'the page starts under the status bar');
    expect(first - bar, first0 - bar0);
  });

  testWidgets('On Demand opens its default; its choices float above the pill',
      (tester) async {
    await pumpHome(tester);
    expect(find.byType(PhonePillSubBar), findsNothing,
        reason: 'not on an On Demand tab');
    prefs.setOnDemandDefault('TV Shows');
    await tester.pumpAndSettle();
    await tapPill(tester, 'On Demand');
    expect(subLabels(tester), ['Movies', 'Series']);
    expect(selectedSub(tester), 'Series');
    // The small pill is right above the tab pill, centred.
    final sub = tester.getRect(find.byType(PhonePillSubBar));
    final bar = tester.getRect(find.byType(PhonePillBar));
    expect(sub.bottom, lessThanOrEqualTo(bar.top));
    expect(bar.top - sub.bottom, lessThan(12));
    // The page ends above both (never under the last row).
    final page = tester.getRect(find
        .descendant(
            of: find.byType(PhonePillLayout),
            matching: find.byType(IndexedStack),
            skipOffstage: false)
        .first);
    expect(page.bottom, lessThanOrEqualTo(sub.top));

    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'a pick switches the tab and closes the choices; On Demand reopens '
      'them on the current choice', (tester) async {
    prefs.setOnDemandDefault('TV Shows');
    await pumpHome(tester);
    await tapPill(tester, 'On Demand');
    expect(selectedSub(tester), 'Series');
    await tapSub(tester, 'Movies');
    expect(find.byType(PhonePillSubBar), findsNothing,
        reason: 'a selection was made');
    // On Demand again: the choices, still on Movies (not the default).
    await tapPill(tester, 'On Demand');
    expect(subLabels(tester), ['Movies', 'Series']);
    expect(selectedSub(tester), 'Movies');
    // A tap on the tab already on screen closes them too.
    await tapSub(tester, 'Movies');
    expect(find.byType(PhonePillSubBar), findsNothing);
    // On Demand toggles: open, then closed, then open on the same choice.
    await tapPill(tester, 'On Demand');
    expect(find.byType(PhonePillSubBar), findsOneWidget);
    await tapPill(tester, 'On Demand');
    expect(find.byType(PhonePillSubBar), findsNothing);
    await tapPill(tester, 'On Demand');
    expect(selectedSub(tester), 'Movies', reason: 'never back to the default');
    // Another slot closes them (and the tab goes).
    await tapPill(tester, 'TV');
    expect(find.byType(PhonePillSubBar), findsNothing);
    await tapPill(tester, 'Home');
    expect(find.byType(PhonePillSubBar), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('another slot closes the open choices', (tester) async {
    await pumpHome(tester);
    await tapPill(tester, 'On Demand');
    expect(find.byType(PhonePillSubBar), findsOneWidget);
    await tapPill(tester, 'Media Hub');
    expect(find.byType(PhonePillSubBar), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a scroll of the page closes the choices', (tester) async {
    // A short screen, so the page has something to scroll.
    await pumpHome(tester, height: 560);
    await tapPill(tester, 'On Demand');
    expect(find.byType(PhonePillSubBar), findsOneWidget);
    // The finger on the page: one drag.
    await tester.drag(
        find.byType(Scrollable).hitTestable().first, const Offset(0, -80));
    await tester.pumpAndSettle();
    expect(find.byType(PhonePillSubBar), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the Favourites tab is a third choice, in the same sub-pill',
      (tester) async {
    prefs.setShowFavouritesTab(true);
    await pumpHome(tester);
    expect(labels(tester), isNot(contains('Favourites')),
        reason: 'no slot of its own');
    await tapPill(tester, 'On Demand');
    expect(subLabels(tester), ['Movies', 'Series', 'Favourites']);
    await tapSub(tester, 'Favourites');
    expect(find.byType(PhonePillSubBar), findsNothing);
    await tapPill(tester, 'On Demand');
    expect(selectedSub(tester), 'Favourites');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('one choice left: no sub-pill, On Demand is that tab',
      (tester) async {
    prefs.setHideShows(true);
    await pumpHome(tester);
    expect(prefs.onDemandTabs, ['Movies']);
    await tapPill(tester, 'On Demand');
    expect(find.byType(PhonePillSubBar), findsNothing);
    await tapPill(tester, 'On Demand');
    expect(find.byType(PhonePillSubBar), findsNothing);
    // On Demand is lit: it is the Movies tab on screen.
    expect(
        slots(tester, PhonePillBar)
            .where((s) => s.selected)
            .map((s) => s.label),
        ['On Demand']);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  for (final width in [360.0, 390.0, 430.0]) {
    testWidgets('no overflow at $width px, every slot has its room',
        (tester) async {
      prefs.setShowFavouritesTab(true);
      await pumpHome(tester, width: width, height: 800);
      await tapPill(tester, 'On Demand');
      expect(find.byType(PhonePillSubBar), findsOneWidget);
      // Each slot shows its icon and a whole label, wide enough to read.
      for (final slot in find
          .descendant(
              of: find.byType(PhonePillBar),
              matching: find.byType(PhonePillSlot))
          .evaluate()) {
        expect(
            tester.getSize(find.byWidget(slot.widget)).width, greaterThan(50));
      }
      final sub = tester.getRect(find.byType(PhonePillSubBar));
      expect(sub.left, greaterThanOrEqualTo(0));
      expect(sub.right, lessThanOrEqualTo(width));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('frosted: the page\'s bottom padding grows by the sub-pill',
      (tester) async {
    prefs.setFrostedTabBar(true);
    await pumpHome(tester);
    double inset() => tester
        .widget<PhonePillInset>(
            find.byType(PhonePillInset, skipOffstage: false))
        .height;
    final before = inset();
    await tapPill(tester, 'On Demand');
    final sub = tester.getRect(find.byType(PhonePillSubBar));
    expect(inset(), greaterThanOrEqualTo(before + sub.height));
    expect(inset(), 844 - sub.top);
    // A pick closes them: the inset is the bar's alone again, no gap left.
    await tapSub(tester, 'Movies');
    expect(find.byType(PhonePillSubBar), findsNothing);
    expect(inset(), before);
    expect(inset(), 844 - tester.getRect(find.byType(PhonePillBar)).top);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  group('Recordings and Downloads in the phone ☰ menu', () {
    // The suite's default is an Apple-like device (no downloads); Android
    // phones have them (test/flutter_test_config.dart).
    tearDown(() => RecordingService.debugDownloadsSupported = false);

    String label() => RecordingService.supported ? 'Recordings' : 'Downloads';

    Future<void> openMenu(WidgetTester tester) async {
      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      expect(find.text('Settings'), findsOneWidget, reason: 'the menu is up');
    }

    testWidgets(
        'an Android phone: it is there (it sits in More by default), opens '
        'the screen, never twice', (tester) async {
      RecordingService.debugDownloadsSupported = true;
      await pumpHome(tester);
      expect(prefs.moreTabs, contains('recordings'));
      await openMenu(tester);
      expect(find.text(label()), findsOneWidget);
      await tester.tap(find.text(label()));
      await tester.pumpAndSettle();
      expect(find.byType(RecordingsScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('moved among the tabs it is still one entry, no pill slot',
        (tester) async {
      RecordingService.debugDownloadsSupported = true;
      prefs.setTabLayout(
          ['Home', 'TV', 'ondemand', 'hub', 'music', 'sports', 'recordings'],
          const []);
      await pumpHome(tester);
      expect(prefs.tabOrder, contains('recordings'));
      expect(labels(tester), isNot(contains(label())));
      await openMenu(tester);
      expect(find.text(label()), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('Hide Recordings on: gone', (tester) async {
      RecordingService.debugDownloadsSupported = true;
      prefs.setHideRecordings(true);
      await pumpHome(tester);
      await openMenu(tester);
      expect(find.text(label()), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets(
        'an iPhone (no downloads): nothing unless a server or a '
        'network folder has recordings', (tester) async {
      RecordingService.debugDownloadsSupported = false;
      await pumpHome(tester);
      await openMenu(tester);
      expect(find.text('Recordings'), findsNothing);
      expect(find.text('Downloads'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('an iPhone with a server DVR on: Recordings, once',
        (tester) async {
      RecordingService.debugDownloadsSupported = false;
      Tuliprox.instance.serverDvr.value = true;
      addTearDown(() => Tuliprox.instance.serverDvr.value = false);
      await pumpHome(tester);
      await openMenu(tester);
      expect(find.text('Recordings'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  });
}
