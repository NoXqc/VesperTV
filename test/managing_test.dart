// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

// Manage a profile of another device (services/manage/managing.dart): it
// opens here, nothing plays or is remembered in it, and Done goes back.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/viewer_profile.dart';
import 'package:nox_iptv/screens/manage/managing_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/cloud_sync_service.dart';
import 'package:nox_iptv/services/manage/managing.dart';
import 'package:nox_iptv/services/parental_pin.dart';
import 'package:nox_iptv/services/play_on_tv/play_on_tv_protocol.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/profile_gate.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/viewer_profile_service.dart';
import 'package:nox_iptv/widgets/managing_banner.dart';
import 'package:nox_iptv/widgets/top_notice_overlay.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'wide_guide_back_test.dart' show GuidePlaylist;

class _Sync extends CloudSyncService {
  _Sync(super.storage);
  final log = <String>[];
  @override
  Future<void> freshenProfile(String viewerId) async => log.add('in $viewerId');
  @override
  Future<void> noteManaged(Iterable<String> slots) async =>
      log.add('note ${slots.join(',')}');
  @override
  Future<int> syncNow({bool pushLocal = true}) async {
    log.add('sync');
    return 0;
  }
}

/// Its files in memory: a widget test has no time for real ones.
class _MemoryStorage extends StorageService {
  final files = <String, String>{};
  @override
  Future<String?> readCacheFile(String name) async => files[name];
  @override
  Future<void> writeCacheFile(String name, String content) async =>
      files[name] = content;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late StorageService storage;
  late PlaybackService playback;
  late ViewerProfileService viewers;
  late _Sync sync;
  final told = <Set<String>>[];

  setUp(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
            'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
            (_) async => const StandardMessageCodec().encodeMessage([null]));
    SharedPreferences.setMockInitialValues({});
    storage = _MemoryStorage();
    await storage.init();
    ViewerProfile profile(String id, String name, {bool kids = false}) =>
        ViewerProfile(
            id: id,
            name: name,
            colorIndex: 1,
            isRestricted: kids,
            createdAt: DateTime(2026));
    await storage.setViewerProfiles([
      ViewerProfile.main(),
      profile('vpmom', 'Mom'),
      profile('vpkid', 'Kid', kids: true),
    ]);
    final playlist = GuidePlaylist(storage);
    playback = PlaybackService(storage, playlist);
    viewers = ViewerProfileService(storage, playlist, playback);
    sync = _Sync(storage);
    Managing.instance.attach(
        storage: storage,
        sync: sync,
        playlist: playlist,
        viewers: viewers,
        nudge: (slots) async {
          told.add(slots);
          return {
            'tv': PlayOnTvResult.synced,
            'kitchen': PlayOnTvResult.offline
          };
        });
    told.clear();
    TopNotice.current.value = null;
  });
  tearDown(() {
    Managing.instance.debugSet(null);
    ProfileGate.managing = null;
    ManagingScreen.showing.value = false;
  });

  var behind = 0;
  final nav = GlobalKey<NavigatorState>();
  Future<BuildContext> pumpApp(WidgetTester tester, {bool tv = true}) async {
    tester.view.physicalSize = tv ? const Size(960, 540) : const Size(420, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final prefs = AppPreferences(storage)..isTelevision = tv;
    await prefs.init();
    addTearDown(prefs.dispose);
    late BuildContext context;
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: prefs),
        Provider.value(value: storage),
        Provider.value(value: ParentalPin(storage)),
      ],
      child: MaterialApp(
          theme: ThemeData.dark(),
          navigatorKey: nav,
          builder: (context, child) => Stack(children: [
                child!,
                ManagingBanner(navigatorKey: nav),
              ]),
          home: Builder(builder: (c) {
            context = c;
            // As the app's root: built again for another profile, taking the
            // remote as it mounts.
            return Scaffold(
                body: ListenableBuilder(
                    listenable: viewers,
                    builder: (_, __) => TextButton(
                        key: ValueKey(viewers.active.id),
                        autofocus: true,
                        onPressed: () => behind++,
                        child: const Text('the tabs'))));
          })),
    ));
    return context;
  }

  Future<bool> start(BuildContext context, [String id = 'vpmom']) =>
      Managing.instance.start(context,
          viewerId: id, devices: {'tv': "Mom's TV", 'kitchen': 'Kitchen'});

  const film = {
    'id': 'p::xt_vod_1',
    'rawId': 'xt_vod_1',
    'playlistId': 'p',
    'name': 'Film',
    'group': 'Films',
    'url': 'http://127.0.0.1:1/film.mp4',
  };

  testWidgets('opens her profile after a sync; Done goes back and sends',
      (tester) async {
    final context = await pumpApp(tester);
    expect(await start(context), isTrue);
    expect(sync.log, ['in vpmom'], reason: 'her own changes first');
    expect(Managing.on, isTrue);
    expect(viewers.active.id, 'vpmom');
    expect(storage.getActiveViewerId(), 'vpmom');
    await tester.pump();
    expect(find.textContaining('Managing Mom'), findsOneWidget);

    expect(await Managing.instance.finish(context), isTrue);
    await tester.pump();
    expect(viewers.active.id, ViewerProfile.mainId);
    expect(Managing.on, isFalse);
    expect(storage.getManaging(), isNull);
    expect(sync.log, ['in vpmom', 'note tv,kitchen', 'sync']);
    expect(TopNotice.current.value!.text,
        "Already on Mom's TV. Kitchen: when VesperTV opens there.");
    expect(told, [
      {'tv', 'kitchen'}
    ]);
    expect(find.textContaining('Managing Mom'), findsNothing);
  });

  testWidgets('a change that goes up while managing: her devices sync now',
      (tester) async {
    final context = await pumpApp(tester);
    expect(sync.onSent, isNull);
    await start(context);
    sync.onSent!();
    await tester.pump();
    expect(told, [
      {'tv', 'kitchen'}
    ]);
    await Managing.instance.finish(context);
    await tester.pump();
    expect(sync.onSent, isNull, reason: 'over: the usual two minutes');
  });

  test('what Done says', () {
    String text(Map<String, String> devices,
            [Map<String, PlayOnTvResult> answers = const {}]) =>
        Managing.sentText(
            ManagedProfile(
                viewerId: 'vpmom', name: 'Mom', devices: devices, back: 'main'),
            answers);
    expect(text({}),
        'Sent. Every device that shows Mom gets it within a few minutes.');
    expect(text({'a': 'Den'}), 'Den: within a few minutes.');
    expect(
        text({'a': 'Den', 'b': 'Pixel'},
            {'a': PlayOnTvResult.syncedlater, 'b': PlayOnTvResult.update}),
        'Already on Den. Some of it shows once VesperTV starts again there. '
        'Pixel: within a few minutes.');
  });

  testWidgets('nothing plays, and nothing goes in her history or searches',
      (tester) async {
    final context = await pumpApp(tester);
    final channel = Channel.fromJson(Map<String, dynamic>.from(film));
    await start(context);
    await tester.runAsync(() => playback.play(channel));
    expect(playback.currentChannel, isNull);
    expect(playback.error, contains('while you manage Mom'));
    expect(TopNotice.current.value!.text, playback.error);
    await tester.runAsync(() => playback.recordWatched(channel));
    expect(playback.recentlyPlayed, isEmpty);
    await storage.addRecentSearch('hockey');
    expect(storage.getRecentSearches(), isEmpty);

    await Managing.instance.finish(context);
    await tester.pump();
    expect(playback.error, isNull);
    await storage.addRecentSearch('hockey');
    expect(storage.getRecentSearches(), ['hockey']);
  });

  testWidgets('another profile picked here ends it', (tester) async {
    final context = await pumpApp(tester);
    await start(context);
    await viewers.switchTo(context, 'vpkid');
    expect(Managing.on, isFalse);
    expect(storage.getManaging(), isNull);
    expect(viewers.active.id, 'vpkid');
  });

  testWidgets('not her profile while it is the one open, nor twice',
      (tester) async {
    final context = await pumpApp(tester);
    expect(await start(context, ViewerProfile.mainId), isFalse);
    expect(await start(context, 'gone'), isFalse);
    expect(Managing.on, isFalse);
    expect(await start(context), isTrue);
    expect(await start(context, 'vpkid'), isFalse);
    expect(viewers.active.id, 'vpmom');
  });

  testWidgets('a restart goes back to this device\'s own profile',
      (tester) async {
    final context = await pumpApp(tester);
    await start(context);
    final next = StorageService();
    await next.init();
    expect(next.getActiveViewerId(), 'vpmom');
    await Managing.restoreAtStart(next);
    expect(next.getActiveViewerId(), ViewerProfile.mainId);
    expect(next.getManaging(), isNull);
    // Nothing to undo: another profile was opened since.
    await next.setActiveViewerId('vpkid');
    await next.setManaging('{"v":"vpmom","b":"main","d":"x"}');
    await Managing.restoreAtStart(next);
    expect(next.getActiveViewerId(), 'vpkid');
  });

  testWidgets('Done asks the PIN only once VesperTV was away', (tester) async {
    await ParentalPin(storage).setPin('1234');
    final context = await pumpApp(tester);
    await start(context, 'vpkid');
    // Out of a Kids profile: no PIN, the one who opened it presses Done.
    expect(await Managing.instance.finish(context), isTrue);

    await start(context, 'vpkid');
    Managing.instance.backNeedsPin = true;
    final done = Managing.instance.finish(context);
    await tester.pumpAndSettle();
    expect(find.text('Enter PIN'), findsOneWidget);
    nav.currentState!.pop();
    await tester.pumpAndSettle();
    expect(await done, isFalse);
    expect(viewers.active.id, 'vpkid');
    expect(Managing.on, isTrue);
  });

  testWidgets('its page: Back is Done; opened by Back at the root',
      (tester) async {
    final context = await pumpApp(tester);
    ProfileGate.managing = () {
      if (!Managing.on) return false;
      ManagingScreen.open(nav.currentState!);
      return true;
    };
    expect(ProfileGate.backToSelector(), isFalse);
    await start(context);
    expect(ProfileGate.wouldReturnToSelector, isTrue);
    expect(ProfileGate.backToSelector(), isTrue);
    await tester.pumpAndSettle();
    expect(find.text('Managing Mom'), findsOneWidget);
    expect(find.textContaining('Back from the tabs'), findsNothing,
        reason: 'the bar steps aside on its own page');
    for (final key in ['playlists', 'settings', 'app', 'done']) {
      expect(find.byKey(ValueKey('managing-$key')), findsOneWidget);
    }
    // Remote: the first row has it, Down three times is Done.
    for (var i = 0; i < 3; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('the tabs'), findsOneWidget);
    expect(find.text('Managing Mom'), findsNothing);
    expect(viewers.active.id, ViewerProfile.mainId);

    await start(context);
    ManagingScreen.open(nav.currentState!);
    await tester.pumpAndSettle();
    await nav.currentState!.maybePop();
    await tester.pumpAndSettle();
    expect(Managing.on, isFalse);
    expect(find.text('the tabs'), findsOneWidget);
  });

  testWidgets('the app built again behind its page never keeps the remote',
      (tester) async {
    behind = 0;
    final context = await pumpApp(tester);
    unawaited(() async {
      if (await start(context)) {
        unawaited(ManagingScreen.open(nav.currentState!));
      }
    }());
    await tester.pumpAndSettle();
    for (var i = 0; i < 3; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
    }
    // Another switch under the open page (Done waits for the new home).
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(behind, 0);
    expect(Managing.on, isFalse);
  });

  testWidgets('Open VesperTV as her: the tabs, the bar; a tap on it comes back',
      (tester) async {
    final context = await pumpApp(tester, tv: false);
    await start(context);
    ManagingScreen.open(nav.currentState!);
    await tester.pumpAndSettle();
    final open = find.byKey(const ValueKey('managing-app'));
    await tester.ensureVisible(open);
    await tester.tap(open);
    await tester.pumpAndSettle();
    expect(find.text('the tabs'), findsOneWidget);
    expect(Managing.on, isTrue);
    await tester.tap(find.byKey(const ValueKey('managing-banner')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('managing-done')), findsOneWidget);
  });
}
