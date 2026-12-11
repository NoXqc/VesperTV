// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/screens/home_screen.dart';
import 'package:nox_iptv/screens/music/music_screen.dart';
import 'package:nox_iptv/screens/sports_screen.dart';
import 'package:nox_iptv/screens/tv_home_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/home_rows.dart';
import 'package:nox_iptv/services/music/music_library.dart';
import 'package:nox_iptv/services/music/music_player.dart';
import 'package:nox_iptv/services/music/music_remote_keys.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/remote_buttons.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/viewer_profile_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:nox_iptv/utils/route_observer.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'browse_video_transition_test.dart' show BrowsePlayback;
import 'native_live_zap_test.dart' show ZapStorage;
import 'wide_guide_back_test.dart' show GuidePlaylist, GuideEpg;

/// Reddit (2026-12-11): "when I am on the main sports hub or home page the
/// live tv or vmusic is constantly playing ... anyway to stop as soon as I
/// go back from that livetv or music page". Owner: add both settings, and
/// the remote's Play/Pause stops a live channel but not the music.
void main() {
  group('Keep playing on Home and Sports Trak', () {
    late AppPreferences prefs;
    late BrowsePlayback playback;
    late GuidePlaylist playlist;
    late NavigatorState navigator;

    Future<void> pumpHome(WidgetTester tester, {required bool keep}) async {
      addTearDown(() => HomeScreen.rootPill.value = null);
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues(
          {AppConstants.keyShowClock: false});
      final storage = ZapStorage();
      await storage.init();
      await storage
          .setHomeRows([for (final kind in HomeRowKind.values) '-${kind.id}']);
      prefs = AppPreferences(storage);
      await prefs.init();
      prefs.isTelevision = true;
      prefs.setMainTabs('pill');
      prefs.setKeepLiveOnPages(keep);
      playlist = GuidePlaylist(storage);
      playback = BrowsePlayback(storage, playlist, false)
        ..currentChannel = playlist.live;
      final epg = GuideEpg(storage);
      final viewers = ViewerProfileService(storage, playlist, playback);
      final archive = ArchiveService(storage);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMessageHandler(
              'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
              (_) async => const StandardMessageCodec().encodeMessage([null]));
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
              home: const TvHomeScreen())));
      navigator = tester.state<NavigatorState>(find.byType(Navigator));
      await tester.pumpAndSettle();
      addTearDown(() async {
        await tester.pump(const Duration(seconds: 20));
        await tester.pumpWidget(const SizedBox());
        viewers.dispose();
        playback.dispose();
        playlist.dispose();
        prefs.dispose();
        epg.dispose();
        archive.dispose();
        await tester.pump();
      });
    }

    Future<void> back(WidgetTester tester) async {
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
    }

    test('on by default, per profile', () async {
      SharedPreferences.setMockInitialValues({});
      final storage = StorageService();
      await storage.init();
      final prefs = AppPreferences(storage);
      await prefs.init();
      expect(prefs.keepLiveOnPages, isTrue);
      prefs.setKeepLiveOnPages(false);
      expect(storage.getKeepLiveOnPages(), isFalse);
      final saved = (await SharedPreferences.getInstance()).getKeys();
      expect(saved.where((k) => k.contains(AppConstants.keyKeepLiveOnPages)),
          isNotEmpty,
          reason: 'saved, read back from the stored form');
      final again = AppPreferences(storage);
      await again.init();
      expect(again.keepLiveOnPages, isFalse);
      prefs.dispose();
      again.dispose();
    });

    for (final (page, slot, type) in [
      ('Home', 'top-pill-Home', HomeScreen),
      ('Sports Trak', 'top-pill-sports', SportsScreen),
    ]) {
      testWidgets('$page, setting on: the channel goes on playing',
          (tester) async {
        await pumpHome(tester, keep: true);
        await tester.tap(find.byKey(ValueKey(slot)));
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        expect(find.byType(type), findsOneWidget);
        expect(playback.stopCalls, 0);
        expect(playback.currentChannel, same(playlist.live));
        await back(tester);
        expect(playback.played, isEmpty, reason: 'it never stopped');
        expect(tester.takeException(), isNull);
      });

      testWidgets('$page, setting off: stopped, back in the guide on return',
          (tester) async {
        await pumpHome(tester, keep: false);
        await tester.tap(find.byKey(ValueKey(slot)));
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        expect(find.byType(type), findsOneWidget);
        expect(playback.stopCalls, 1);
        expect(playback.currentChannel, isNull);
        expect(playback.pendingResumeChannel, same(playlist.live));
        await back(tester);
        expect(find.byType(type), findsNothing);
        expect(playback.played, [same(playlist.live)],
            reason: 'the guide plays it again, as after Media Hub');
        expect(tester.takeException(), isNull);
      });
    }

    // The Spartan's review: a game card on Home or a launcher row opens
    // Sports Trak without the tabs; the setting applies there too.
    testWidgets('Sports Trak opened from a card, setting off: stopped too',
        (tester) async {
      await pumpHome(tester, keep: false);
      unawaited(navigator.push(
          MaterialPageRoute<void>(builder: (_) => const SportsScreen())));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(playback.stopCalls, 1);
      expect(playback.pendingResumeChannel, same(playlist.live));
      await back(tester);
      expect(playback.played, [same(playlist.live)]);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Sports Trak opened from a card, setting on: keeps playing',
        (tester) async {
      await pumpHome(tester, keep: true);
      unawaited(navigator.push(
          MaterialPageRoute<void>(builder: (_) => const SportsScreen())));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(playback.stopCalls, 0);
      await back(tester);
      expect(playback.played, isEmpty);
      expect(tester.takeException(), isNull);
    });

    test('a launch channel waits for its own profile, at most an hour', () {
      final channel = Channel(
          id: 'p1::ch',
          rawId: 'ch',
          playlistId: 'p1',
          name: 'BBC One',
          group: 'UK',
          url: 'http://x/1.ts');
      final now = DateTime.now();
      TvHomeScreen.resumeWhenBack(channel, 'main');
      expect(TvHomeScreen.takeLaunchParked('kids'), isNull,
          reason: 'another profile never gets it');
      expect(TvHomeScreen.takeLaunchParked('main'), isNull,
          reason: 'dropped, not kept for later');
      TvHomeScreen.resumeWhenBack(channel, 'main');
      expect(
          TvHomeScreen.takeLaunchParked('main',
              now: now.add(const Duration(hours: 2))),
          isNull,
          reason: 'too old');
      TvHomeScreen.resumeWhenBack(channel, 'main');
      expect(TvHomeScreen.takeLaunchParked('main'), same(channel));
      expect(TvHomeScreen.takeLaunchParked('main'), isNull, reason: 'once');
    });
  });

  group('V-Musik', () {
    late StorageService storage;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      storage = StorageService();
      await storage.init();
      MusicLibrary.instance = MusicLibrary(storage);
      MusicPlayer.storageHook = storage;
      MusicRemoteKeys.debugReset();
    });

    tearDown(() {
      MusicLibrary.instance = null;
      MusicPlayer.storageHook = null;
      MusicPlayer.instance.debugReset();
      MusicPlayer.instance.keepAfterLeaving = true;
      MusicPlayer.instance.playWhenReady = false;
    });

    test('Keep playing after leaving: saved and read back per profile',
        () async {
      final player = MusicPlayer(storage: () => storage);
      expect(player.keepAfterLeaving, isTrue);
      player.setKeepAfterLeaving(false);
      final other = MusicPlayer(storage: () => storage)..restore();
      expect(other.keepAfterLeaving, isFalse,
          reason: 'restored from the saved settings');
      other.setKeepAfterLeaving(true);
      final third = MusicPlayer(storage: () => storage)..restore();
      expect(third.keepAfterLeaving, isTrue);
      expect(storage.getMusicSettings(), isNot(contains('keepAfterLeaving')),
          reason: 'the default is not written');
    });

    test('leftMusic pauses only with the setting off and music playing', () {
      final player = MusicPlayer(storage: () => storage);
      player.playWhenReady = true;
      player.leftMusic();
      expect(player.playWhenReady, isTrue, reason: 'on: keeps playing');
      player.keepAfterLeaving = false;
      player.leftMusic();
      expect(player.playWhenReady, isFalse);
    });

    for (final keep in [true, false]) {
      testWidgets('Back from V-Musik, keep playing $keep', (tester) async {
        tester.view.physicalSize = const Size(960, 540);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final prefs = AppPreferences(storage);
        await prefs.init();
        prefs.isTelevision = true;
        final player = MusicPlayer.instance..restore();
        player.keepAfterLeaving = keep;
        await tester.pumpWidget(ChangeNotifierProvider.value(
            value: prefs,
            child: MaterialApp(
                home: Builder(
                    builder: (context) => TextButton(
                        onPressed: () => openMusic(context),
                        child: const Text('open'))))));
        await tester.tap(find.text('open'));
        await tester.pump(const Duration(seconds: 1));
        await tester.pump(const Duration(seconds: 1));
        expect(find.byType(MusicScreen), findsOneWidget);
        player.playWhenReady = true;
        tester.state<NavigatorState>(find.byType(Navigator)).pop();
        await tester.pump();
        expect(player.playWhenReady, keep,
            reason: 'on the pop, not after the page slid away');
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pump(const Duration(milliseconds: 500));
        expect(find.byType(MusicScreen), findsNothing);
        await tester.pumpWidget(const SizedBox());
        // The paused queue's save (2 s).
        await tester.pump(const Duration(seconds: 3));
        prefs.dispose();
      });
    }

    test('the remote: Play/Pause, Pause and Stop pause playing music', () {
      final player = MusicPlayer.instance;
      for (final key in [
        LogicalKeyboardKey.mediaPlayPause,
        LogicalKeyboardKey.mediaPause,
        LogicalKeyboardKey.mediaStop,
      ]) {
        player.playWhenReady = true;
        final physical = PhysicalKeyboardKey(key.keyId);
        expect(
            MusicRemoteKeys.handle(KeyDownEvent(
                physicalKey: physical,
                logicalKey: key,
                timeStamp: Duration.zero)),
            KeyEventResult.handled,
            reason: key.debugName);
        expect(player.playWhenReady, isFalse, reason: key.debugName);
        expect(
            MusicRemoteKeys.handle(KeyRepeatEvent(
                physicalKey: physical,
                logicalKey: key,
                timeStamp: Duration.zero)),
            KeyEventResult.handled,
            reason: 'its repeats are taken too');
        expect(
            MusicRemoteKeys.handle(KeyUpEvent(
                physicalKey: physical,
                logicalKey: key,
                timeStamp: Duration.zero)),
            KeyEventResult.handled,
            reason: 'and its release');
      }
    });

    test('the remote: paused music, Play, other keys, remote assistance', () {
      final player = MusicPlayer.instance;
      KeyEventResult down(LogicalKeyboardKey key) =>
          MusicRemoteKeys.handle(KeyDownEvent(
              physicalKey: PhysicalKeyboardKey(key.keyId),
              logicalKey: key,
              timeStamp: Duration.zero));
      KeyEventResult up(LogicalKeyboardKey key) =>
          MusicRemoteKeys.handle(KeyUpEvent(
              physicalKey: PhysicalKeyboardKey(key.keyId),
              logicalKey: key,
              timeStamp: Duration.zero));
      expect(down(LogicalKeyboardKey.mediaPlayPause), KeyEventResult.ignored,
          reason: 'paused music: the page gets the key (never starts it)');
      expect(up(LogicalKeyboardKey.mediaPlayPause), KeyEventResult.ignored);
      player.playWhenReady = true;
      expect(down(LogicalKeyboardKey.mediaPlay), KeyEventResult.ignored,
          reason: 'Play on playing music does nothing new');
      expect(down(LogicalKeyboardKey.select), KeyEventResult.ignored);
      expect(player.playWhenReady, isTrue);
      MusicRemoteKeys.suspended++;
      addTearDown(() => MusicRemoteKeys.suspended--);
      expect(down(LogicalKeyboardKey.mediaPlayPause), KeyEventResult.ignored,
          reason: 'remote assistance sends it to the other device');
      expect(player.playWhenReady, isTrue);
    });

    // The Spartan's review: Flutter calls every early key handler, so a
    // Play/Pause learned in Settings > Remote buttons (with a hold action,
    // run on release) would pause here AND reach the page from there.
    test('a learned Play/Pause button is left to Remote buttons', () async {
      final buttons = RemoteButtons.instance
        ..attach(storage)
        ..isActive = (() => true);
      addTearDown(buttons.reset);
      await buttons.saveBinding(RemoteBinding(
          keyId: LogicalKeyboardKey.mediaPlayPause.keyId,
          short: 'play_pause',
          hold: 'stop'));
      final player = MusicPlayer.instance..playWhenReady = true;
      expect(
          MusicRemoteKeys.handle(const KeyDownEvent(
              physicalKey: PhysicalKeyboardKey.mediaPlayPause,
              logicalKey: LogicalKeyboardKey.mediaPlayPause,
              timeStamp: Duration.zero)),
          KeyEventResult.ignored);
      expect(player.playWhenReady, isTrue,
          reason: 'RemoteButtonActions pauses it (pauseIfPlaying)');
      expect(MusicRemoteKeys.pauseIfPlaying('remote button play_pause'),
          isTrue);
      expect(player.playWhenReady, isFalse);
    });

    test('a release that never came: the next press starts over', () {
      final player = MusicPlayer.instance..playWhenReady = true;
      KeyEvent ev(KeyEvent Function(
                  {required PhysicalKeyboardKey physicalKey,
                  required LogicalKeyboardKey logicalKey,
                  required Duration timeStamp})
              make) =>
          make(
              physicalKey: PhysicalKeyboardKey.mediaPlayPause,
              logicalKey: LogicalKeyboardKey.mediaPlayPause,
              timeStamp: Duration.zero);
      KeyEvent down() => ev(KeyDownEvent.new);
      KeyEvent repeat() => ev(KeyRepeatEvent.new);
      KeyEvent up() => ev(KeyUpEvent.new);
      expect(MusicRemoteKeys.handle(down()), KeyEventResult.handled);
      // The app left mid-press: no release. The music is paused now, so the
      // next press is the page's, all of it.
      expect(MusicRemoteKeys.handle(down()), KeyEventResult.ignored);
      expect(MusicRemoteKeys.handle(repeat()), KeyEventResult.ignored);
      expect(MusicRemoteKeys.handle(up()), KeyEventResult.ignored);
      expect(player.playWhenReady, isFalse);
    });

    testWidgets('a page gets Play/Pause only once the music is paused',
        (tester) async {
      MusicRemoteKeys.install();
      final player = MusicPlayer.instance;
      var pageGot = 0;
      await tester.pumpWidget(MaterialApp(
          home: Focus(
              autofocus: true,
              onKeyEvent: (_, event) {
                if (event is KeyDownEvent &&
                    event.logicalKey == LogicalKeyboardKey.mediaPlayPause) {
                  pageGot++;
                  return KeyEventResult.handled;
                }
                return KeyEventResult.ignored;
              },
              child: const SizedBox())));
      await tester.pump();
      player.playWhenReady = true;
      await tester.sendKeyEvent(LogicalKeyboardKey.mediaPlayPause);
      expect(player.playWhenReady, isFalse, reason: 'the music paused');
      expect(pageGot, 0, reason: 'Home did not also play its card');
      await tester.sendKeyEvent(LogicalKeyboardKey.mediaPlayPause);
      expect(pageGot, 1, reason: 'next press: the page, as before');
      expect(player.playWhenReady, isFalse);
      // The paused queue's save (2 s).
      await tester.pump(const Duration(seconds: 3));
    });
  });
}
