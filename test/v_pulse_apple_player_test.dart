// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/sports.dart';
import 'package:nox_iptv/screens/desktop_player_screen.dart';
import 'package:nox_iptv/screens/v_pulse_player.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/desktop_live_recovery.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/live_timeshift.dart';
import 'package:nox_iptv/services/multiview_sports.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playing_game.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/sports_channel_matcher.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/utils/route_observer.dart';
import 'package:nox_iptv/widgets/v_pulse/pulse_card.dart';
import 'package:nox_iptv/widgets/v_pulse/pulse_menu.dart';
import 'package:nox_iptv/widgets/v_pulse/pulse_strip.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'native_live_zap_test.dart' show ZapPlaylist, ZapStorage;

/// media_kit's player without libmpv: a channel plays 300 ms after it is
/// opened, a [dead] one never does.
class _Player implements Player {
  final opened = <String>[];
  final dead = <String>{};
  final _events = StreamController<void>.broadcast();

  @override
  PlayerState state = const PlayerState(
      playing: true, width: 1920, height: 1080, position: Duration(minutes: 5));

  void _set(PlayerState s) {
    state = s;
    _events.add(null);
  }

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
  Future<void> open(Playable playable, {bool play = true}) async {
    final id = (playable as Media).uri.split('/').last;
    opened.add(id);
    _set(const PlayerState(playing: true, buffering: true));
    if (dead.contains(id)) return;
    Timer(const Duration(milliseconds: 300), () {
      if (opened.last != id) return;
      _set(const PlayerState(
          playing: true,
          width: 1920,
          height: 1080,
          position: Duration(seconds: 1)));
    });
  }

  @override
  Future<void> stop() async => _set(const PlayerState());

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

class _Playback extends PlaybackService {
  _Playback(super.storage, super.playlist);
  final watched = <String>[];
  @override
  Future<void> recordWatched(Channel channel) async =>
      watched.add(channel.rawId);
}

Channel _ch(String id) => Channel(
    id: 'p::$id',
    rawId: id,
    playlistId: 'p',
    name: id,
    url: 'http://x/$id',
    group: 'S');

LiveGameChannel _g(String n, [List<String>? channels]) => (
      game: SportsGame(
          id: n,
          league: kSportsLeagues.firstWhere((l) => l.id == 'eng.1'),
          start: DateTime(2026, 12, 21, 15),
          state: GameState.live,
          statusText: "20'",
          home: SportsTeam(
              id: 'h$n',
              name: 'Home $n',
              shortName: 'Home $n',
              abbreviation: 'H$n',
              score: '0'),
          away: SportsTeam(
              id: 'a$n',
              name: 'Away $n',
              shortName: 'Away $n',
              abbreviation: 'A$n',
              score: '0')),
      matches: [
        for (final c in channels ?? ['c$n'])
          ChannelMatch(_ch(c), MatchReason.name, 1)
      ]
    );

/// V-Pulse on Apple TV's player (`DesktopPlayerScreen`), on a fake media_kit
/// player. The options tile and Sports Trak's button show on Apple TV only
/// ([vPulseSupported]), so V-Pulse is started by hand here.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    PlayingGame.debugReset();
    MultiviewSports.debugGames = (_) async => [
          _g('1'),
          _g('2', ['dead', 'c2']),
          _g('3')
        ];
  });
  final minutes = LiveTimeshift.minutes;
  tearDown(() {
    MultiviewSports.debugGames = null;
    LiveTimeshift.minutes = minutes;
  });

  const right = LogicalKeyboardKey.arrowRight;
  const down = LogicalKeyboardKey.arrowDown;
  const up = LogicalKeyboardKey.arrowUp;

  Future<void> wait(WidgetTester t, int ms) async {
    for (var i = 0; i < ms ~/ 50; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> hold(WidgetTester t, LogicalKeyboardKey key) async {
    await t.sendKeyDownEvent(key);
    for (var i = 0; i < 14; i++) {
      await t.pump(const Duration(milliseconds: 50));
      await t.sendKeyRepeatEvent(key);
    }
    await t.sendKeyUpEvent(key);
    await wait(t, 300);
  }

  Future<void> run(
      WidgetTester tester,
      Future<void> Function(
              _Player player, _Playback playback, VPulsePlayer screen)
          check) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final storage = ZapStorage();
    await storage.init();
    // Live pause's copy file is real disk work: it never ends on a test's
    // clock.
    await storage.setLiveRewindMinutes(0);
    final prefs = AppPreferences(storage);
    await prefs.init();
    prefs.isTelevision = true;
    final playlist = ZapPlaylist(storage);
    final playback = _Playback(storage, playlist);
    final epg = EpgService(storage);
    final player = _Player();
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
        ],
        child: MaterialApp(
            navigatorObservers: [appRouteObserver],
            home: const Scaffold(body: Text('GUIDE')))));
    tester.state<NavigatorState>(find.byType(Navigator)).push(
        MaterialPageRoute<void>(
            builder: (_) => DesktopPlayerScreen(
                channel: _ch('c1'),
                existingPlayer: player,
                existingController: _Video(player))));
    await wait(tester, 4000);
    final screen =
        tester.state(find.byType(DesktopPlayerScreen)) as VPulsePlayer;
    screen.startPulse();
    // The light goes round, then the cards.
    for (var i = 0; i < 60 && find.byType(PulseCard).evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.byType(PulseCard), findsNWidgets(3));
    playback.watched.clear();
    await check(player, playback, screen);
    expect(tester.takeException(), isNull);
    DesktopLiveRecovery.of(player).stop();
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 1));
    playback.dispose();
    playlist.dispose();
    epg.dispose();
    prefs.dispose();
  }

  testWidgets('Right twice skips a game: one stream, Recent after 30 s',
      (tester) async {
    await run(tester, (player, playback, screen) async {
      await tester.sendKeyEvent(right);
      await wait(tester, 300);
      await tester.sendKeyEvent(right);
      await wait(tester, 300);
      expect(player.opened, isEmpty);
      await wait(tester, 1000);
      expect(player.opened, ['c3']);
      expect(screen.pulsing, isTrue, reason: 'its own channel');
      expect(playback.watched, isEmpty);
      await wait(tester, 31000);
      expect(playback.watched, contains('c3'));
    });
  });

  testWidgets("a channel that doesn't come: the game's next one",
      (tester) async {
    await run(tester, (player, playback, screen) async {
      player.dead.add('dead');
      await tester.sendKeyEvent(right);
      await wait(tester, 6000);
      expect(player.opened.toSet(), {'dead'}, reason: 'only its own retries');
      await wait(tester, 9000);
      expect(player.opened.last, 'c2');
      await wait(tester, 5000);
      expect(screen.pulseSession!.playingId, 'eng.1:2');
      expect(screen.pulseSession!.channelOf('eng.1:2')!.rawId, 'c2');
      expect(player.opened.last, 'c2',
          reason: 'it plays: nothing opened again');
    });
  });

  testWidgets('hold Down = the menu, Back closes it, then V-Pulse, then out',
      (tester) async {
    await run(tester, (player, playback, screen) async {
      Future<void> back() async {
        await tester.binding.handlePopRoute();
        await wait(tester, 900);
      }

      await hold(tester, down);
      expect(find.byType(PulseMenu), findsOneWidget);
      expect(find.byKey(const ValueKey('pulse-menu-highlights')), findsNothing);
      await back();
      expect(find.byType(PulseMenu), findsNothing);
      expect(screen.pulsing, isTrue);
      // The cards first (when they still show), then V-Pulse.
      for (var i = 0; i < 2 && screen.pulsing; i++) {
        await back();
      }
      expect(screen.pulsing, isFalse);
      expect(find.byType(DesktopPlayerScreen), findsOneWidget);
      expect(player.opened, isEmpty, reason: 'the game plays on');
    });
  });

  testWidgets('a picture that comes under the open menu still counts',
      (tester) async {
    await run(tester, (player, playback, screen) async {
      await tester.sendKeyEvent(right);
      await wait(tester, 200);
      await tester.sendKeyEvent(right);
      await wait(tester, 750);
      expect(player.opened, ['c3']);
      await hold(tester, down);
      expect(find.byType(PulseMenu), findsOneWidget);
      await wait(tester, 4000);
      await tester.binding.handlePopRoute();
      await wait(tester, 900);
      // c3 played: it is the one to come back to.
      player.dead.addAll(['dead', 'c2']);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await wait(tester, 27000);
      expect(player.opened.last, 'c3');
      expect(screen.pulseSession!.playingId, 'eng.1:3');
    });
  });

  testWidgets('hold Up leaves V-Pulse; another channel ends it too',
      (tester) async {
    await run(tester, (player, playback, screen) async {
      await hold(tester, up);
      expect(find.byType(PulseStrip), findsNothing);
      expect(player.opened, isEmpty,
          reason: 'the rest of the hold changes no channel');
      screen.startPulse();
      await wait(tester, 3000);
      expect(screen.pulsing, isTrue);
      screen.pulseChannelChanged(_ch('news'));
      expect(screen.pulsing, isFalse);
    });
  });
}
