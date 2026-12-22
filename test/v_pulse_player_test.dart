// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/game_highlight.dart';
import 'package:nox_iptv/models/sports.dart';
import 'package:nox_iptv/screens/multiview_screen.dart';
import 'package:nox_iptv/screens/player_screen.dart';
import 'package:nox_iptv/screens/settings/settings_catalog.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/game_highlights.dart';
import 'package:nox_iptv/services/multiview_sports.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playing_game.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/sports_channel_matcher.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/utils/route_observer.dart';
import 'package:nox_iptv/widgets/data_pool_overlay.dart';
import 'package:nox_iptv/widgets/player_options_order.dart';
import 'package:nox_iptv/widgets/v_pulse/pulse_card.dart';
import 'package:nox_iptv/widgets/v_pulse/pulse_menu.dart';
import 'package:nox_iptv/widgets/v_pulse/pulse_strip.dart';
import 'package:nox_iptv/widgets/v_pulse/pulse_screen_light.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player_hdr/video_player_hdr.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import 'native_live_zap_test.dart' show ZapController, ZapPlaylist, ZapStorage;

class _Platform extends VideoPlayerPlatform {
  @override
  Future<void> init() async {}
  @override
  Widget buildView(int textureId) => const SizedBox();
  @override
  Future<void> dispose(int textureId) async {}
}

class _Controller extends ZapController {
  _Controller() {
    value = const VideoPlayerHdrValue(
        duration: Duration.zero,
        isInitialized: true,
        isPlaying: true,
        size: Size(1920, 1080));
  }
  @override
  bool isVideoTrackSupportAvailable() => false;
  @override
  bool isAudioTrackSupportAvailable() => false;
}

class _Playback extends PlaybackService {
  _Playback(super.storage, super.playlist);
  final plays = <String>[];
  final history = <bool>[];
  final watched = <String>[];

  /// Channels that can't be played.
  final dead = <String>{};

  @override
  Future<void> play(Channel channel,
      {bool recordHistory = true, bool switchSource = false}) async {
    plays.add(channel.rawId);
    history.add(recordHistory);
    // The channel before is still reported while this one opens.
    await Future<void>.value();
    notifyListeners();
    await Future<void>.value();
    currentChannel = channel;
    playingSince = DateTime.now();
    error = dead.contains(channel.rawId) ? 'HTTP 404' : null;
    notifyListeners();
  }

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

LiveGameChannel _g(String n, {String league = 'eng.1'}) => (
      game: SportsGame(
          id: n,
          league: kSportsLeagues.firstWhere((l) => l.id == league),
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
      matches: [ChannelMatch(_ch('c$n'), MatchReason.name, 1)]
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    PlayingGame.debugReset();
    MultiviewSports.debugGames = (_) async => [_g('1'), _g('2'), _g('3')];
  });
  tearDown(() => MultiviewSports.debugGames = null);

  Future<void> run(
      WidgetTester tester, Future<void> Function(_Playback playback) check,
      {bool vPulse = false,
      bool early = false,
      Future<void> Function(StorageService storage)? configure}) async {
    final platform = VideoPlayerPlatform.instance;
    VideoPlayerPlatform.instance = _Platform();
    addTearDown(() => VideoPlayerPlatform.instance = platform);
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final storage = ZapStorage();
    await storage.init();
    if (configure != null) await configure(storage);
    final prefs = AppPreferences(storage);
    await prefs.init();
    prefs.isTelevision = true;
    final playlist = ZapPlaylist(storage);
    final playback = _Playback(storage, playlist)
      ..controller = _Controller()
      ..currentChannel = _ch('c1');
    final epg = EpgService(storage);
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
            builder: (_) => PlayerScreen(channel: _ch('c1'), vPulse: vPulse)));
    if (vPulse) {
      // Not until all is still: the cards hide themselves after 5 s.
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    } else {
      await tester.pumpAndSettle();
    }
    playback.plays.clear();
    playback.history.clear();
    if (!vPulse) PlayerOptionsOrder.activate('v_pulse');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    if (!early) {
      // The light goes round first, then the cards rise.
      for (var i = 0;
          i < 40 && find.byType(PulseCard).evaluate().isEmpty;
          i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }
    await check(playback);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6));
    playback.dispose();
    playlist.dispose();
    epg.dispose();
    prefs.dispose();
  }

  testWidgets('Sports Trak button: the player opens with V-Pulse on',
      (tester) async {
    await run(tester, vPulse: true, (playback) async {
      expect(find.byType(PulseCard), findsNWidgets(3));
      expect(playback.plays, isEmpty, reason: 'one stream, not opened twice');
    });
  });

  const right = LogicalKeyboardKey.arrowRight;
  const down = LogicalKeyboardKey.arrowDown;
  const up = LogicalKeyboardKey.arrowUp;
  Future<void> hold(WidgetTester t, LogicalKeyboardKey key) async {
    await t.sendKeyDownEvent(key);
    for (var i = 0; i < 14; i++) {
      await t.pump(const Duration(milliseconds: 50));
      await t.sendKeyRepeatEvent(key);
    }
    await t.sendKeyUpEvent(key);
    await t.pump(const Duration(milliseconds: 300));
  }

  testWidgets('the games are found, the light goes round, the cards rise',
      (tester) async {
    final found = Completer<List<LiveGameChannel>>();
    MultiviewSports.debugGames = (_) => found.future;
    await run(tester, early: true, (playback) async {
      final light = find.byType(PulseScreenLight);
      await tester.pump(const Duration(seconds: 2));
      expect(find.text('Looking for live games…'), findsOneWidget);
      expect(light, findsNothing);

      found.complete([_g('1'), _g('2'), _g('3')]);
      await tester.pump();
      await tester.pump();
      expect(light, findsOneWidget);
      expect(find.text('Looking for live games…'), findsNothing);
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 34));
      }
      expect(find.byType(PulseCard), findsNothing, reason: 'still going round');
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 34));
      }
      expect(find.byType(PulseCard), findsNWidgets(3));
    });
  });

  testWidgets('one press of Back closes the menu only', (tester) async {
    await run(tester, (playback) async {
      await hold(tester, down);
      expect(find.byType(PulseMenu), findsOneWidget);
      // The cards hid themselves meanwhile.
      await tester.pump(const Duration(milliseconds: 5100));
      // The key, then Android's own Back for the same press.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.goBack,
          physicalKey: PhysicalKeyboardKey.escape);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.binding.handlePopRoute();
      await tester.pump(const Duration(milliseconds: 50));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.goBack,
          physicalKey: PhysicalKeyboardKey.escape);
      await tester.binding.handlePopRoute();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(PulseMenu), findsNothing);
      expect(find.byType(PulseStrip), findsOneWidget, reason: 'V-Pulse is on');
      // A new press leaves V-Pulse.
      await tester.pump(const Duration(seconds: 1));
      await tester.binding.handlePopRoute();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(PulseStrip), findsNothing);
      expect(find.byType(PlayerScreen), findsOneWidget);
    });
  });

  testWidgets('the menu goes by itself 6 s after the last key', (tester) async {
    await run(tester, (playback) async {
      await hold(tester, down);
      await tester.pump(const Duration(seconds: 4));
      await tester.sendKeyEvent(right);
      await tester.pump(const Duration(seconds: 4));
      expect(find.byType(PulseMenu), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(PulseMenu), findsNothing);
      expect(find.byType(PulseStrip), findsOneWidget);
    });
  });

  testWidgets('Right twice skips a game: one channel, nothing in Recent yet',
      (tester) async {
    await run(tester, (playback) async {
      expect(find.byType(PulseCard), findsNWidgets(3));
      await tester.sendKeyEvent(right);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.sendKeyEvent(right);
      await tester.pump(const Duration(milliseconds: 300));
      expect(playback.plays, isEmpty);
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 70));
      }
      expect(playback.plays, ['c3']);
      expect(playback.history, [false]);
      expect(find.byType(PulseCard), findsNWidgets(3), reason: 'still on');
      await tester.pump(const Duration(seconds: 31));
      expect(playback.watched, ['c3']);
    });
  });

  GameHighlight clip(String id, int minute) => GameHighlight(
      id: 'espn:$id',
      title: id,
      kind: HighlightKind.play,
      source: 'ESPN',
      url: 'http://x/$id.m3u8',
      at: DateTime(2026, 12, 21, 15, minute));

  testWidgets('clips of the live game: newest first, then back to the game',
      (tester) async {
    GameHighlights.instance.debugReset();
    addTearDown(GameHighlights.instance.debugReset);
    GameHighlights.instance.summaryOf = (_) async => SportsGameSummary(
        videos: [clip('first', 10), clip('second', 20), clip('third', 30)]);
    await run(tester, (playback) async {
      final button = find.byKey(const ValueKey('pulse-menu-highlights'));
      // The Up Next card's shared clock never stops: a pending timer here.
      await tester
          .element(find.byType(PlayerScreen))
          .read<StorageService>()
          .setUpNextMode('off');
      await hold(tester, down);
      expect(button, findsOneWidget);

      // Back out of the list: the game plays on, not opened again.
      await tester.tap(button);
      await tester.pumpAndSettle(const Duration(milliseconds: 50));
      expect(tester.getTopLeft(find.text('third')).dy,
          lessThan(tester.getTopLeft(find.text('first')).dy));
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle(const Duration(milliseconds: 50));
      expect(playback.plays, isEmpty);

      // The second: the third follows, then the live game by itself.
      await tester.pump(const Duration(seconds: 1));
      await hold(tester, down);
      await tester.tap(button);
      await tester.pumpAndSettle(const Duration(milliseconds: 50));
      await tester.tap(find.text('second'));
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(playback.currentChannel?.name, 'second');
      expect(playback.nextUpChannel?.name, 'third');
      final c = playback.controller!;
      c.value = c.value.copyWith(isCompleted: true);
      await tester.pump(const Duration(milliseconds: 100));
      expect(playback.currentChannel?.name, 'second', reason: 'not the last');
      c.value = c.value.copyWith(isCompleted: false);
      await playback.play(playback.nextUpChannel!, recordHistory: false);
      await tester.pump(const Duration(milliseconds: 100));
      c.value = c.value.copyWith(isCompleted: true);
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(playback.plays.last, 'c1');
      expect(find.byType(PlayerScreen), findsOneWidget);
      expect(find.byType(PulseStrip), findsOneWidget, reason: 'V-Pulse is on');
    });
  });

  testWidgets('Hide scores: no Highlights button on a live game',
      (tester) async {
    GameHighlights.instance.debugReset();
    addTearDown(GameHighlights.instance.debugReset);
    var asked = 0;
    GameHighlights.instance.summaryOf = (_) async {
      asked++;
      return SportsGameSummary(videos: [clip('first', 10)]);
    };
    await run(tester, (playback) async {
      final page = tester.element(find.byType(PlayerScreen));
      await page.read<StorageService>().setSportsHideScores(true);
      asked = 0;
      await hold(tester, down);
      expect(find.byType(PulseMenu), findsOneWidget);
      expect(find.byKey(const ValueKey('pulse-menu-highlights')), findsNothing);
      expect(asked, 0);
    });
  });

  testWidgets('the light goes round once, not after every new player',
      (tester) async {
    await run(tester, (playback) async {
      tester.element(find.byType(PlayerScreen)).read<AppPreferences>()
        ..dataOverlay = true
        ..dataOverlayShown = true
        ..dataOverlayItems = {'resolution'};
      playback.notifyListeners();
      await tester.pump();
      expect(find.byType(AndroidDataPoolOverlay), findsOneWidget);
      final strip = tester.state(find.byType(PulseStrip));
      // A channel that didn't open: the player goes, a new one comes.
      final c = playback.controller;
      playback.controller = null;
      playback.notifyListeners();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byType(PulseScreenLight), findsNothing);
      playback.controller = c;
      playback.notifyListeners();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byType(PulseScreenLight), findsNothing);
      expect(tester.state(find.byType(PulseStrip)), same(strip));
    });
  });

  testWidgets('Hold Down opens the menu every time', (tester) async {
    await run(tester, (playback) async {
      for (var i = 0; i < 3; i++) {
        await hold(tester, down);
        expect(find.byType(PulseMenu), findsOneWidget, reason: 'time ${i + 1}');
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle(const Duration(milliseconds: 50));
        expect(find.byType(PulseMenu), findsNothing);
        await tester.pump(const Duration(seconds: 1));
      }
    });
  });

  testWidgets('no clips yet: no Highlights button', (tester) async {
    GameHighlights.instance.debugReset();
    addTearDown(GameHighlights.instance.debugReset);
    GameHighlights.instance.summaryOf = (_) async => const SportsGameSummary();
    await run(tester, (playback) async {
      await hold(tester, down);
      expect(find.byType(PulseMenu), findsOneWidget);
      expect(find.byKey(const ValueKey('pulse-menu-highlights')), findsNothing);
    });
  });

  testWidgets('hold Up leaves V-Pulse and stays in the player', (tester) async {
    await run(tester, (playback) async {
      await hold(tester, up);
      expect(find.byType(PulseCard), findsNothing);
      expect(find.byType(PlayerScreen), findsOneWidget);
      expect(playback.plays, isEmpty,
          reason: 'the rest of the hold must not change the channel');
    });
  });

  testWidgets('hold Down opens the menu on its first row; Back closes it',
      (tester) async {
    await run(tester, (playback) async {
      await hold(tester, down);
      expect(find.byType(PulseMenu), findsOneWidget);
      final first = tester.widget<InkWell>(find
          .descendant(
              of: find.byKey(const ValueKey('pulse-menu-multiview')),
              matching: find.byType(InkWell))
          .first);
      expect(first.focusNode?.hasFocus, isTrue,
          reason: 'the held Down must not walk the menu');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle(const Duration(milliseconds: 50));
      expect(find.byType(PulseMenu), findsNothing);
      await tester.sendKeyEvent(right);
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 70));
      }
      expect(playback.plays, ['c2'], reason: 'the keys are back');
    });
  });

  testWidgets('Back: the cards, then V-Pulse, then the player', (tester) async {
    await run(tester, (playback) async {
      await tester.binding.handlePopRoute();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byType(PulseCard), findsNothing);
      await tester.sendKeyEvent(down);
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byType(PulseCard), findsNWidgets(3), reason: 'still on');
      await tester.binding.handlePopRoute();
      await tester.pump(const Duration(milliseconds: 50));
      await tester.binding.handlePopRoute();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byType(PlayerScreen), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle(const Duration(milliseconds: 50));
      expect(find.byType(PlayerScreen), findsNothing);
    });
  });

  testWidgets('a dead channel: No signal, back to the game before',
      (tester) async {
    await run(tester, (playback) async {
      playback.dead.add('c2');
      await tester.sendKeyEvent(right);
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(playback.plays, ['c2', 'c1']);
      expect(find.text('No signal'), findsOneWidget);
    });
  });

  testWidgets('another channel (CH+, number keys) ends V-Pulse',
      (tester) async {
    await run(tester, (playback) async {
      await playback.play(_ch('news'));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump();
      expect(find.byType(PulseCard), findsNothing);
      expect(playback.plays, ['news']);
    });
  });

  testWidgets('Multiview from the menu opens every ticked game',
      (tester) async {
    await run(tester, (playback) async {
      await hold(tester, down);
      await tester.tap(find.byKey(const ValueKey('pulse-menu-multiview')));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.byKey(const ValueKey('pulse-menu-mv-eng.1:2')));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.byKey(const ValueKey('pulse-menu-mv-confirm')));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      final page = tester.widget<MultiviewScreen>(find.byType(MultiviewScreen));
      expect([
        page.initialChannel?.rawId ?? page.handover?.channel.rawId,
        ...page.initialChannels.map((c) => c.rawId)
      ], [
        'c1',
        'c2'
      ]);
    });
  });

  testWidgets('click-to-switch setting: browse freely, press OK to switch',
      (tester) async {
    await run(
      tester,
      configure: (s) => s.setVPulseSwitchOnClick(true),
      (playback) async {
        await tester.sendKeyEvent(right);
        for (var i = 0; i < 15; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(playback.plays, isEmpty,
            reason: 'click mode never auto-switches on rest');
        await tester.sendKeyEvent(LogicalKeyboardKey.select);
        await tester.pump(const Duration(milliseconds: 100));
        expect(playback.plays, ['c2']);
      },
    );
  });

  testWidgets(
      'Hold Down > Leagues: Favourite league filters and persists; All restores',
      (tester) async {
    MultiviewSports.debugGames = (_) async => [
          _g('1', league: 'nhl'),
          _g('2', league: 'nhl'),
          _g('3', league: 'nfl'),
        ];
    await run(
      tester,
      configure: (s) => s.setSportsFavoriteLeague('nhl'),
      (playback) async {
        final storage = Provider.of<StorageService>(
            tester.element(find.byType(PlayerScreen)),
            listen: false);
        expect(find.byType(PulseCard), findsNWidgets(3));

        await hold(tester, down);
        expect(find.text('Leagues'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('pulse-menu-filter')));
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.text('All leagues'), findsOneWidget);
        expect(find.text('Favourite league'), findsOneWidget);
        expect(find.text('NHL'), findsWidgets);
        expect(find.byIcon(Icons.star_outline_rounded), findsOneWidget);
        expect(find.text('NFL'), findsWidgets);

        await tester.tap(find.byKey(const ValueKey('pulse-menu-filter-nhl')));
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.byType(PulseCard), findsNWidgets(2));
        expect(storage.getVPulseFavoriteLeagueOnly(), isTrue);

        await hold(tester, down);
        await tester.tap(find.byKey(const ValueKey('pulse-menu-filter')));
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.byIcon(Icons.star_rounded), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('pulse-menu-filter-')));
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.byType(PulseCard), findsNWidgets(3));
        expect(storage.getVPulseFavoriteLeagueOnly(), isFalse);
      },
    );
  });

  testWidgets('empty favourite league still opens Leagues picker on Hold Down',
      (tester) async {
    MultiviewSports.debugGames = (_) async => [_g('1', league: 'nfl')];
    await run(
      tester,
      early: true,
      configure: (s) async {
        await s.setSportsFavoriteLeague('nhl');
        await s.setVPulseFavoriteLeagueOnly(true);
      },
      (playback) async {
        final storage = Provider.of<StorageService>(
            tester.element(find.byType(PlayerScreen)),
            listen: false);
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(find.byType(PulseCard), findsNothing);
        expect(find.text('No live games on your channels right now'),
            findsOneWidget);

        await hold(tester, down);
        expect(find.byType(PulseMenu), findsOneWidget);
        expect(
            find.byKey(const ValueKey('pulse-menu-filter-')), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('pulse-menu-filter-')));
        await tester.pump(const Duration(milliseconds: 200));

        expect(find.byType(PulseCard), findsOneWidget);
        expect(storage.getVPulseFavoriteLeagueOnly(), isFalse);
      },
    );
  });

  testWidgets(
      'Settings > Sports Trak has V-Pulse section with always-show, switch mode and leagues',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final storage = ZapStorage();
    await storage.init();
    await storage.setSportsFavoriteLeague('nhl');
    final prefs = AppPreferences(storage);
    await prefs.init();
    addTearDown(prefs.dispose);

    late List<SettingsSection> sections;
    late StateSetter rebuild;
    await tester.pumpWidget(MultiProvider(
      providers: [
        Provider<StorageService>.value(value: storage),
        ChangeNotifierProvider<AppPreferences>.value(value: prefs),
      ],
      child: MaterialApp(
        home: StatefulBuilder(builder: (context, setState) {
          rebuild = setState;
          sections = SettingsCatalog(context, refresh: () => setState(() {}))
              .build()
              .firstWhere((c) => c.id == 'sports')
              .sections;
          return const SizedBox.shrink();
        }),
      ),
    ));

    final channels = sections.firstWhere((s) => s.title == 'Channels');
    expect(channels.items.any((i) => i.id == 'v_pulse_always_show'), isFalse,
        reason: 'Always show the games moved into V-Pulse section');

    final vPulse = sections.firstWhere((s) => s.title == 'V-Pulse');
    expect(vPulse.items.map((i) => i.id).toList(), [
      'v_pulse_always_show',
      'v_pulse_switch_mode',
      'v_pulse_leagues',
    ]);

    final alwaysShow = vPulse.items[0] as SettingsToggle;
    expect(alwaysShow.value, isFalse);
    alwaysShow.onChanged(true);
    await tester.pump();
    expect(storage.getVPulseAlwaysShow(), isTrue);

    final switchMode = vPulse.items[1] as SettingsChoice;
    expect(switchMode.selected, 'swap');
    switchMode.onPick('click');
    await tester.pump();
    expect(storage.getVPulseSwitchOnClick(), isTrue);
    switchMode.onPick('swap');
    await tester.pump();
    expect(storage.getVPulseSwitchOnClick(), isFalse);

    final leagues = vPulse.items[2] as SettingsChoice;
    expect(leagues.selected, 'all');
    final favOption = leagues.options.firstWhere((o) => o.value == 'favorite');
    expect(favOption.subtitle, 'NHL');
    expect(favOption.dimmed, isFalse);
    leagues.onPick('favorite');
    await tester.pump();
    expect(storage.getVPulseFavoriteLeagueOnly(), isTrue);
    leagues.onPick('all');
    await tester.pump();
    expect(storage.getVPulseFavoriteLeagueOnly(), isFalse);

    await storage.setSportsFavoriteLeague(null);
    rebuild(() {});
    await tester.pump();
    final noFavLeagues = sections
        .firstWhere((s) => s.title == 'V-Pulse')
        .items[2] as SettingsChoice;
    final noFavOption =
        noFavLeagues.options.firstWhere((o) => o.value == 'favorite');
    expect(noFavOption.subtitle, 'Star a league in Edit leagues first');
    expect(noFavOption.dimmed, isTrue);
  });
}
