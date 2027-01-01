// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/screens/desktop_player_screen.dart';
import 'package:nox_iptv/screens/remote_button_actions.dart';
import 'package:nox_iptv/screens/settings/settings_catalog.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/archive_playback_sources.dart';
import 'package:nox_iptv/services/desktop_live_recovery.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/remote_buttons.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/utils/route_observer.dart';
import 'package:nox_iptv/utils/seek_keys.dart';
import 'package:nox_iptv/utils/seek_step.dart';
import 'package:nox_iptv/utils/skip_step.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'native_live_zap_test.dart' show ZapPlaylist, ZapStorage;

/// media_kit's player without libmpv, one hour into a two-hour film.
class _Player implements Player {
  final seeks = <Duration>[];
  final opened = <String>[];
  final _events = StreamController<void>.broadcast();

  @override
  PlayerState state = const PlayerState(
      playing: true,
      width: 1920,
      height: 1080,
      position: Duration(hours: 1),
      duration: Duration(hours: 2));

  @override
  late final PlayerStream stream = () {
    Stream<T> of<T>(T Function(PlayerState s) read) =>
        _events.stream.map((_) => read(state)).distinct();
    Stream<T> none<T>() => Stream<T>.empty();
    return PlayerStream(
        none(),
        of((s) => s.playing),
        of((s) => s.completed),
        of((s) => s.position),
        of((s) => s.duration),
        none(),
        none(),
        none(),
        of((s) => s.buffering),
        none(),
        none(),
        none(),
        none(),
        none(),
        none(),
        none(),
        none(),
        none(),
        none(),
        none(),
        of((s) => s.width),
        of((s) => s.height),
        none(),
        none(),
        none());
  }();

  @override
  Future<void> seek(Duration duration) async {
    seeks.add(duration);
    state = state.copyWith(position: duration);
    _events.add(null);
  }

  @override
  Future<void> open(Playable playable, {bool play = true}) async =>
      opened.add((playable as Media).uri.split('/').last);

  @override
  Future<void> stop() async {}

  @override
  Future<void> dispose() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      invocation.isMethod && '${invocation.memberName}'.contains('set')
          ? Future<void>.value()
          : null;
}

class _Video implements VideoController {
  _Video(this.player);
  @override
  final Player player;
  @override
  final notifier = ValueNotifier<PlatformVideoController?>(null);
  @override
  final id = ValueNotifier<int?>(null);
  @override
  final rect = ValueNotifier<Rect?>(null);
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

Channel _title(String raw) => Channel(
    id: 'p::$raw',
    rawId: raw,
    playlistId: 'p',
    name: raw,
    url: 'http://x/$raw',
    group: 'S');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final windows = TargetPlatformVariant.only(TargetPlatform.windows);
  const left = LogicalKeyboardKey.arrowLeft;
  const right = LogicalKeyboardKey.arrowRight;
  const up = LogicalKeyboardKey.arrowUp;
  const down = LogicalKeyboardKey.arrowDown;
  const pageUp = LogicalKeyboardKey.pageUp;
  const pageDown = LogicalKeyboardKey.pageDown;
  const hour = Duration(hours: 1);

  setUp(() => SkipStep.seconds = SkipStep.defaultSeconds);
  tearDown(() => SkipStep.seconds = SkipStep.defaultSeconds);

  group('SeekKeys', () {
    test('small, middle and large steps', () {
      const keys = SeekKeys();
      expect(keys.stepOf(left), const Duration(seconds: -10));
      expect(keys.stepOf(right), const Duration(seconds: 10));
      expect(keys.stepOf(down), const Duration(minutes: -1));
      expect(keys.stepOf(up), const Duration(minutes: 1));
      expect(keys.stepOf(pageDown), const Duration(minutes: -10));
      expect(keys.stepOf(pageUp), const Duration(minutes: 10));
      expect(keys.stepOf(LogicalKeyboardKey.space), isNull);
    });

    test('Left / Right follow the Skip buttons, the others their own', () {
      SkipStep.seconds = 30;
      const keys = SeekKeys(arrows: 120, pages: 300);
      expect(keys.stepOf(right), const Duration(seconds: 30));
      expect(keys.stepOf(up), const Duration(minutes: 2));
      expect(keys.stepOf(pageDown), const Duration(minutes: -5));
    });

    test('a long jump stops before the end, a tap may reach it', () {
      const film = Duration(hours: 2);
      const near = Duration(hours: 1, minutes: 55);
      const ten = Duration(minutes: 10);
      expect(SeekKeys.land(near, ten, film), film - SeekKeys.endRoom);
      // Already in the last seconds: it stays there, never back.
      const last = Duration(hours: 1, minutes: 59, seconds: 55);
      expect(SeekKeys.land(last, ten, film), last);
      expect(SeekKeys.land(last, SkipStep.tap, film), film);
      expect(
          SeekKeys.land(const Duration(minutes: 3), -ten, film), Duration.zero);
      // A length that isn't known holds nothing back.
      expect(SeekKeys.land(near, ten, Duration.zero), near + ten);
    });
  });

  Future<void> wait(WidgetTester t, int ms) async {
    for (var i = 0; i < ms ~/ 50; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> run(WidgetTester tester, Channel channel,
      Future<void> Function(_Player player, StorageService storage) check,
      {ArchivePlaybackSources? sources, bool tv = false}) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final storage = ZapStorage();
    await storage.init();
    await storage.setLiveRewindMinutes(0);
    final prefs = AppPreferences(storage);
    await prefs.init();
    prefs.isTelevision = tv;
    final playlist = ZapPlaylist(storage);
    final playback = PlaybackService(storage, playlist);
    final epg = EpgService(storage);
    final player = _Player();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
            'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
            (_) async => const StandardMessageCodec().encodeMessage([null]));
    final navigator = GlobalKey<NavigatorState>();
    // As main.dart wires the viewer's own keys.
    RemoteButtons.instance
      ..attach(storage)
      ..isActive = (() => true)
      ..runner = RemoteButtonActions(
              navigatorKey: navigator,
              playback: playback,
              prefs: prefs,
              epg: epg,
              toolbox: () => null,
              openVesper: () {},
              toast: (_) {})
          .run;
    addTearDown(() => RemoteButtons.instance.runner = null);
    await tester.pumpWidget(MultiProvider(
        providers: [
          Provider<StorageService>.value(value: storage),
          ChangeNotifierProvider<AppPreferences>.value(value: prefs),
          ChangeNotifierProvider<PlaylistManager>.value(value: playlist),
          ChangeNotifierProvider<PlaybackService>.value(value: playback),
          ChangeNotifierProvider<EpgService>.value(value: epg),
        ],
        child: MaterialApp(
            navigatorKey: navigator,
            navigatorObservers: [appRouteObserver],
            home: const Scaffold(body: Text('GUIDE')))));
    unawaited(tester.state<NavigatorState>(find.byType(Navigator)).push(
        MaterialPageRoute<void>(
            builder: (_) => DesktopPlayerScreen(
                channel: channel,
                sources: sources,
                existingPlayer: player,
                existingController: _Video(player)))));
    // The bar hides by itself after 3 s: the keys work without it.
    await wait(tester, 4500);
    player.seeks.clear();
    await check(player, storage);
    expect(tester.takeException(), isNull);
    DesktopLiveRecovery.of(player).stop();
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 1));
    playback.dispose();
    playlist.dispose();
    epg.dispose();
    prefs.dispose();
  }

  testWidgets('a film: every key skips its own step', (tester) async {
    await run(tester, _title('xt_vod_1'), (player, storage) async {
      expect(find.byIcon(Icons.pause), findsNothing, reason: 'no bar');
      Future<void> press(LogicalKeyboardKey key, Duration to) async {
        player.seeks.clear();
        player.state = player.state.copyWith(position: hour);
        await tester.sendKeyEvent(key);
        // Past the cue, so the next one starts from the film's own place.
        await wait(tester, 1500);
        expect(player.seeks, [to], reason: key.keyLabel);
      }

      await press(left, hour - const Duration(seconds: 10));
      await press(right, hour + const Duration(seconds: 10));
      await press(down, hour - const Duration(minutes: 1));
      await press(up, hour + const Duration(minutes: 1));
      await press(pageDown, hour - const Duration(minutes: 10));
      await press(pageUp, hour + const Duration(minutes: 10));

      await storage.setSeekArrowSeconds(300);
      await storage.setSeekPageSeconds(1800);
      await press(up, hour + const Duration(minutes: 5));
      await press(pageDown, hour - const Duration(minutes: 30));
    });
  }, variant: windows);

  testWidgets('a held key: one seek at the start, one where it was let go',
      (tester) async {
    await run(tester, _title('xt_vod_1'), (player, storage) async {
      await tester.sendKeyDownEvent(up);
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 30));
        await tester.sendKeyRepeatEvent(up);
      }
      expect(player.seeks, [hour + const Duration(minutes: 1)]);
      await tester.sendKeyUpEvent(up);
      expect(player.seeks, hasLength(2));
      expect(player.seeks.last, greaterThan(player.seeks.first));
      await wait(tester, 2000);
      expect(player.seeks, hasLength(2), reason: 'nothing lands later');
    });
  }, variant: windows);

  testWidgets('Enter puts the keyboard on the bar: arrows walk it then',
      (tester) async {
    await run(tester, _title('xt_vod_1'), (player, storage) async {
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await wait(tester, 300);
      expect(find.byIcon(Icons.pause), findsOneWidget);
      final before = FocusManager.instance.primaryFocus;
      await tester.sendKeyEvent(right);
      await wait(tester, 200);
      expect(FocusManager.instance.primaryFocus, isNot(before));
      expect(player.seeks, isEmpty);
    });
  }, variant: windows);

  testWidgets("a film's Stop button goes back to its page", (tester) async {
    await run(tester, _title('xt_vod_1'), (player, storage) async {
      expect(find.text('GUIDE'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await wait(tester, 300);
      await tester.tap(find.byTooltip('Stop playback'));
      await wait(tester, 1500);
      expect(find.byType(DesktopPlayerScreen), findsNothing);
      expect(find.text('GUIDE'), findsOneWidget);
    });
  }, variant: windows);

  ArchivePlaybackSources sources(List<String> asked) => ArchivePlaybackSources(
      load: (id) async {
        asked.add(id);
        return const [];
      },
      current: (_) => null,
      select: (_, __) async => null,
      remember: (_, __) async {});

  testWidgets('a Media Hub title: Right skips, S and the bar open its sources',
      (tester) async {
    final asked = <String>[];
    await run(tester, _title('xt_vod_1'), sources: sources(asked),
        (player, storage) async {
      await tester.sendKeyEvent(right);
      await wait(tester, 500);
      expect(player.seeks, hasLength(1));
      expect(asked, isEmpty);
      expect(find.byTooltip('Sources (S)'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
      await wait(tester, 500);
      expect(asked, hasLength(1));
    });
  }, variant: windows);

  // Android's PlayerScreen does the same: seek_step_test.dart.
  testWidgets("a TV remote's Left / Right seek, Right held = the sources",
      (tester) async {
    addTearDown(() => SeekStep.pictureChoice = null);
    final asked = <String>[];
    await run(tester, _title('xt_vod_1'), tv: true, sources: sources(asked),
        (player, storage) async {
      SeekStep.pictureChoice = 30;
      await tester.sendKeyEvent(right);
      await tester.sendKeyEvent(right);
      await wait(tester, 800);
      expect(player.seeks, [hour + const Duration(minutes: 1)]);
      await tester.sendKeyEvent(left);
      await wait(tester, 800);
      expect(player.seeks.last, hour + const Duration(seconds: 30));
      expect(asked, isEmpty);

      await tester.sendKeyDownEvent(right);
      await wait(tester, 700);
      await tester.sendKeyUpEvent(right);
      await wait(tester, 800);
      expect(asked, hasLength(1));
      expect(player.seeks, hasLength(2), reason: 'the hold seeks nothing');
    });
  }, variant: windows);

  testWidgets("a TV remote with the seek off: Right = the sources at once",
      (tester) async {
    addTearDown(() => SeekStep.pictureChoice = null);
    final asked = <String>[];
    await run(tester, _title('xt_vod_1'), tv: true, sources: sources(asked),
        (player, storage) async {
      SeekStep.pictureChoice = 0;
      await tester.sendKeyEvent(left);
      await tester.sendKeyEvent(right);
      await wait(tester, 800);
      expect(asked, hasLength(1));
      expect(player.seeks, isEmpty);
    });
  }, variant: windows);

  testWidgets('a live channel: the keys keep their jobs', (tester) async {
    await run(tester, _title('espn'), (player, storage) async {
      for (final key in [left, right, up, down, pageUp, pageDown]) {
        await tester.sendKeyEvent(key);
        await wait(tester, 300);
      }
      expect(player.seeks, isEmpty);
      // Neither does a button set to a jump, without Live pause & rewind.
      RemoteButtons.instance.player!.skipBy(const Duration(minutes: 1));
      await wait(tester, 300);
      expect(player.seeks, isEmpty);
    });
  }, variant: windows);

  // Settings > Playback: how far the keys jump, only where there is a
  // keyboard; a pick is what the player reads.
  testWidgets('the two settings rows are for computers', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService();
    await storage.init();
    final prefs = AppPreferences(storage);
    await prefs.init();
    late List<SettingsItem> items;
    await tester.pumpWidget(MultiProvider(
        providers: [
          Provider<StorageService>.value(value: storage),
          ChangeNotifierProvider<AppPreferences>.value(value: prefs),
        ],
        child: MaterialApp(home: Builder(builder: (context) {
          items = [
            for (final c in SettingsCatalog(context, refresh: () {}).build())
              for (final s in c.sections) ...s.items,
          ];
          return const SizedBox();
        }))));
    final rows = {
      for (final item in items.whereType<SettingsChoice>()) item.id: item
    };
    final computer = defaultTargetPlatform == TargetPlatform.windows;
    expect(rows.containsKey('seek_arrows'), computer);
    expect(rows.containsKey('seek_pages'), computer);
    expect(
        [
          for (final item in items.whereType<SettingsLink>())
            if (item.id == 'remote_buttons') item.title,
        ],
        // A phone has no remote: the page isn't offered there.
        [
          if (computer) 'Keyboard and remote buttons'
        ]);
    expect(rows.keys.where((id) => id.startsWith('player_arrow_')), isEmpty,
        reason: "the arrow rows are a TV remote's");
    if (computer) {
      expect(rows['seek_arrows']!.selected, '60');
      expect(rows['seek_pages']!.selected, '600');
      rows['seek_arrows']!.onPick('30');
      rows['seek_pages']!.onPick('300');
      await tester.pump();
      expect(storage.getSeekKeys().arrows, 30);
      expect(storage.getSeekKeys().pages, 300);
    }
    await tester.pumpWidget(const SizedBox());
    prefs.dispose();
  },
      variant: const TargetPlatformVariant(
          {TargetPlatform.windows, TargetPlatform.android}));

  testWidgets('keys of your own: a jump, the sources', (tester) async {
    final asked = <String>[];
    await run(tester, _title('xt_vod_1'), sources: sources(asked),
        (player, storage) async {
      final buttons = RemoteButtons.instance;
      const g = LogicalKeyboardKey.keyG;
      const o = LogicalKeyboardKey.keyO;
      await buttons.saveBinding(
          RemoteBinding(keyId: g.keyId, short: 'back_10m', hold: 'ahead_1m'));
      await buttons
          .saveBinding(RemoteBinding(keyId: o.keyId, short: 'sources'));
      KeyEvent key(LogicalKeyboardKey k, PhysicalKeyboardKey p,
              {bool up = false, bool again = false}) =>
          up
              ? KeyUpEvent(
                  physicalKey: p, logicalKey: k, timeStamp: Duration.zero)
              : again
                  ? KeyRepeatEvent(
                      physicalKey: p, logicalKey: k, timeStamp: Duration.zero)
                  : KeyDownEvent(
                      physicalKey: p, logicalKey: k, timeStamp: Duration.zero);
      const pg = PhysicalKeyboardKey.keyG;
      expect(buttons.handle(key(g, pg)), isTrue);
      expect(buttons.handle(key(g, pg, up: true)), isTrue);
      await wait(tester, 1500);
      expect(player.seeks, [hour - const Duration(minutes: 10)]);

      player.seeks.clear();
      player.state = player.state.copyWith(position: hour);
      buttons.handle(key(g, pg));
      buttons.handle(key(g, pg, again: true));
      buttons.handle(key(g, pg, again: true));
      buttons.handle(key(g, pg, up: true));
      await wait(tester, 1500);
      expect(player.seeks, [hour + const Duration(minutes: 1)]);

      const po = PhysicalKeyboardKey.keyO;
      buttons.handle(key(o, po));
      buttons.handle(key(o, po, up: true));
      await wait(tester, 500);
      expect(asked, hasLength(1));
    });
  }, variant: windows);
}
