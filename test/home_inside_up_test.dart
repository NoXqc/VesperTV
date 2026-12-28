// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/archive_models.dart';
import 'package:nox_iptv/screens/home_screen.dart';
import 'package:nox_iptv/screens/tv_home_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/home_rows.dart';
import 'package:nox_iptv/services/hub_digital_releases.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/viewer_profile_service.dart';
import 'package:nox_iptv/utils/route_observer.dart';
import 'package:nox_iptv/widgets/tv_top_pill.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'native_live_zap_test.dart' show ZapStorage;
import 'wide_guide_back_test.dart' show GuidePlaylist, GuideEpg;

class _Hub extends ArchiveService {
  _Hub(super.storage, this.on);
  final bool on;

  @override
  ArchiveSource? get whatsNewSource => on ? HubDigitalReleases.source : null;

  @override
  Future<List<ArchiveMeta>> whatsNew(ArchiveType type) async => [
        for (var i = 1; i <= 2; i++)
          ArchiveMeta(
              id: '${type.wire}$i', type: type, name: 'T$i', year: '2026'),
      ];
}

/// Home INSIDE the TV home (`embedded`: Startup > Open on Home with Live TV
/// hidden, kept through a profile switch): it answers the arrows itself, so
/// Up at its top was lost and only Back led to the top pill (the owner's
/// friend, Fire Stick, 2026-12-28). Home as a page over the TV home has its
/// own pill and always worked (home_top_pill_test).
void main() {
  Future<void> settle(WidgetTester tester, [int n = 10]) async {
    for (var i = 0; i < n; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await settle(tester, 6);
  }

  BuildContext? at() => FocusManager.instance.primaryFocus?.context;
  bool inPill() => at()?.findAncestorWidgetOfExactType<TvTopPill>() != null;
  bool inHome() => at()?.findAncestorWidgetOfExactType<HomeScreen>() != null;

  Future<void> run(
    WidgetTester tester, {
    required bool hideProfiles,
    bool rows = true,
    bool slideshow = false,
    bool pill = true,
    List<String>? tabs,
    required Future<void> Function(
            AppPreferences prefs, ValueNotifier<int> viewer)
        body,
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
        rows && kind == HomeRowKind.recentChannels ? kind.id : '-${kind.id}',
    ]);
    await storage.setHideProfiles(hideProfiles);
    await storage.setHomeWhatsNew(slideshow);
    final prefs = AppPreferences(storage);
    await prefs.init();
    prefs.isTelevision = true;
    prefs.setMainTabs(pill ? 'pill' : 'column');
    prefs.setHideLiveTv(true);
    if (tabs != null) {
      prefs.setTabLayout(tabs, [
        for (final id in AppPreferences.mainTabIds)
          if (!tabs.contains(id)) id,
      ]);
    }
    final playlist = GuidePlaylist(storage);
    final playback = PlaybackService(storage, playlist);
    await playback.recordWatched(playlist.live);
    final epg = GuideEpg(storage);
    final viewers = ViewerProfileService(storage, playlist, playback);
    final archive = _Hub(storage, slideshow);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
            'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
            (_) async => const StandardMessageCodec().encodeMessage([null]));
    final viewer = ValueNotifier<int>(0);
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
        navigatorObservers: [appRouteObserver],
        // As main.dart: Home for the first viewer, TV after a remount.
        home: ValueListenableBuilder<int>(
          valueListenable: viewer,
          builder: (_, n, __) => TvHomeScreen(
              key: ValueKey('viewer$n'), initialTab: n == 0 ? 'Home' : 'TV'),
        ),
      ),
    ));
    await settle(tester, 20);
    expect(tester.widget<HomeScreen>(find.byType(HomeScreen)).embedded, isTrue);
    await body(prefs, viewer);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 30));
    viewers.dispose();
    playback.dispose();
    playlist.dispose();
    epg.dispose();
    archive.dispose();
    prefs.dispose();
    viewer.dispose();
    await tester.pump();
  }

  /// From anywhere on Home, Up comes to the pill within [presses].
  Future<void> upToPill(WidgetTester tester, int presses) async {
    expect(inHome(), isTrue, reason: 'starts on Home');
    for (var i = 0; i < presses && !inPill(); i++) {
      await press(tester, LogicalKeyboardKey.arrowUp);
    }
    expect(inPill(), isTrue);
  }

  for (final hide in [true, false]) {
    testWidgets('Up from the first row reaches the pill; profiles hidden: $hide',
        (tester) async {
      await run(tester, hideProfiles: hide, body: (_, __) async {
        await press(tester, LogicalKeyboardKey.arrowDown);
        await upToPill(tester, hide ? 1 : 2);
        // A held Up stays there, Down comes back to Home.
        await press(tester, LogicalKeyboardKey.arrowUp);
        expect(inPill(), isTrue);
        await press(tester, LogicalKeyboardKey.arrowDown);
        expect(inHome(), isTrue);
        await upToPill(tester, 2);
      });
    });

    testWidgets('an empty Home too; profiles hidden: $hide', (tester) async {
      await run(tester, hideProfiles: hide, rows: false, body: (_, __) async {
        await press(tester, LogicalKeyboardKey.arrowDown);
        await upToPill(tester, 2);
      });
    });

    testWidgets("from What's New too; profiles hidden: $hide", (tester) async {
      await run(tester, hideProfiles: hide, slideshow: true,
          body: (_, __) async {
        await press(tester, LogicalKeyboardKey.arrowDown);
        await upToPill(tester, 3);
      });
    });
  }

  testWidgets('Home moved into More: Up lands on a slot that shows',
      (tester) async {
    await run(tester, hideProfiles: true, tabs: ['ondemand', 'search', 'TV'],
        body: (_, __) async {
      await press(tester, LogicalKeyboardKey.arrowDown);
      await upToPill(tester, 1);
      expect(FocusManager.instance.primaryFocus, isNot(isA<FocusScopeNode>()));
    });
  });

  // His screen: Home inside the TV home while the pill shows TV.
  testWidgets('kept through a profile switch that shows Live TV again',
      (tester) async {
    await run(tester, hideProfiles: true, tabs: ['ondemand', 'search', 'TV'],
        body: (prefs, viewer) async {
      prefs.setHideLiveTv(false);
      viewer.value++;
      await settle(tester, 20);
      expect(tester.widget<HomeScreen>(find.byType(HomeScreen)).embedded,
          isTrue);
      expect(find.byKey(const ValueKey('top-pill-TV')), findsOneWidget);
      await press(tester, LogicalKeyboardKey.arrowDown);
      await upToPill(tester, 2);
    });
  });

  // Home took the remote on the pill for lost: the next arrow or OK pulled
  // it back into Home, so Back was no way out either.
  testWidgets('on the pill the arrows and OK are the pill\'s: OK leaves Home',
      (tester) async {
    await run(tester, hideProfiles: true, tabs: ['ondemand', 'search', 'TV'],
        body: (prefs, viewer) async {
      prefs.setHideLiveTv(false);
      viewer.value++;
      await settle(tester, 20);
      await press(tester, LogicalKeyboardKey.arrowDown);
      await tester.binding.handlePopRoute();
      await settle(tester, 6);
      expect(inPill(), isTrue, reason: 'Back leads to the pill');
      await press(tester, LogicalKeyboardKey.arrowLeft);
      expect(inPill(), isTrue, reason: 'Left moves along the pill');
      expect(at()?.findAncestorWidgetOfExactType<TvTopPill>(), isNotNull);
      await press(tester, LogicalKeyboardKey.select);
      expect(find.byType(HomeScreen), findsNothing,
          reason: 'OK on TV opens it');
    });
  });

  testWidgets('the tabs column: Up stays on Home, and the column keeps the '
      'remote once it is there', (tester) async {
    await run(tester, hideProfiles: true, pill: false, body: (_, __) async {
      await press(tester, LogicalKeyboardKey.arrowDown);
      await press(tester, LogicalKeyboardKey.arrowUp);
      expect(inHome(), isTrue);
      await tester.binding.handlePopRoute();
      await settle(tester, 6);
      expect(inHome(), isFalse, reason: 'Back leads to the tabs');
      final tab = FocusManager.instance.primaryFocus;
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(inHome(), isFalse, reason: 'Down moves along the tabs');
      expect(FocusManager.instance.primaryFocus, isNot(tab));
    });
  });

  testWidgets("one clock: the bar's above, not Home's own too", (tester) async {
    final clock = RegExp(r'^\d{1,2}:\d{2}( [AP]M)?$');
    for (final pill in [true, false]) {
      for (final hideProfiles in [false, true]) {
        await run(tester, hideProfiles: hideProfiles, pill: pill,
            body: (_, __) async {
          expect(
              find.byWidgetPredicate(
                  (w) => w is Text && clock.hasMatch(w.data ?? '')),
              findsOneWidget,
              reason: 'pill $pill, profiles hidden $hideProfiles');
        });
      }
    }
  });
}
