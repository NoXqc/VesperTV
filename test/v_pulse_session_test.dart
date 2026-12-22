// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

// Comes with flutter_test.
// ignore: depend_on_referenced_packages
import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/sports.dart';
import 'package:nox_iptv/models/v_pulse.dart';
import 'package:nox_iptv/services/multiview_sports.dart';
import 'package:nox_iptv/services/sports_channel_matcher.dart';
import 'package:nox_iptv/services/v_pulse_session.dart';

Channel _ch(String id) => Channel(
    id: id,
    rawId: id,
    playlistId: 'p',
    name: id,
    url: 'http://x/$id',
    group: 'S');

LiveGameChannel _g(String id,
        {String home = '0',
        String league = 'eng.1',
        GameState state = GameState.live,
        int hour = 15,
        int period = 1,
        String clock = "20'",
        List<String>? channels}) =>
    (
      game: SportsGame(
          id: id,
          league: kSportsLeagues.firstWhere((l) => l.id == league),
          start: DateTime(2026, 12, 21, hour),
          state: state,
          statusText: clock,
          clock: clock,
          period: period,
          home: SportsTeam(
              id: 'h$id',
              name: 'H$id',
              shortName: 'H$id',
              abbreviation: 'H',
              score: home),
          away: SportsTeam(
              id: 'a$id',
              name: 'A$id',
              shortName: 'A$id',
              abbreviation: 'A',
              score: '0')),
      matches: [
        for (final c in channels ?? ['c$id'])
          ChannelMatch(_ch(c), MatchReason.name, 1)
      ]
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<LiveGameChannel> feed;
  late List<String> played, watched;
  late int left, menus;
  late bool hideScores;

  void run(void Function(FakeAsync t, VPulseSession s, VPulseKeys k) body) {
    feed = [_g('1'), _g('2'), _g('3'), _g('4')];
    played = [];
    watched = [];
    left = menus = 0;
    hideScores = false;
    fakeAsync((t) {
      final t0 = DateTime(2026, 12, 21, 15, 20);
      final s = VPulseSession(
          feed: () async => feed,
          play: (c) => played.add(c.id),
          onWatched: (c) => watched.add(c.id),
          onLeave: () => left++,
          hideScores: () => hideScores,
          now: () => t0.add(t.elapsed));
      final k = VPulseKeys(session: s, onMenu: () => menus++);
      s.start(_ch('c1'));
      t.flushMicrotasks();
      body(t, s, k);
      k.dispose();
      s.dispose();
      t.elapse(const Duration(seconds: 1));
    });
  }

  KeyEvent down(LogicalKeyboardKey k) => KeyDownEvent(
      physicalKey: PhysicalKeyboardKey.arrowUp,
      logicalKey: k,
      timeStamp: Duration.zero);
  KeyEvent up(LogicalKeyboardKey k) => KeyUpEvent(
      physicalKey: PhysicalKeyboardKey.arrowUp,
      logicalKey: k,
      timeStamp: Duration.zero);
  const ms = Duration(milliseconds: 1);

  test('starts on the game of the channel that plays, opens nothing', () {
    run((t, s, k) {
      expect(s.games, hasLength(4));
      expect(s.playingId, 'eng.1:1');
      expect(s.games.first.pinned, isTrue);
      expect(played, isEmpty);
    });
  });

  test('skipping three cards opens exactly one channel, after the rest', () {
    run((t, s, k) {
      for (var i = 0; i < 3; i++) {
        k.handle(down(LogicalKeyboardKey.arrowRight));
        k.handle(up(LogicalKeyboardKey.arrowRight));
        t.elapse(ms * 300);
      }
      expect(played, isEmpty);
      expect(s.targetId, 'eng.1:4');
      t.elapse(ms * 500);
      expect(played, ['c4']);
      expect(s.playingId, 'eng.1:4');
      expect(s.targetId, isNull);
    });
  });

  test('back on the game on screen: nothing opens; OK goes at once', () {
    run((t, s, k) {
      s.step(1);
      s.step(-1);
      t.elapse(const Duration(seconds: 2));
      expect(played, isEmpty);
      s.step(-1);
      k.handle(down(LogicalKeyboardKey.select));
      k.handle(up(LogicalKeyboardKey.select));
      t.elapse(ms * 100);
      expect(played, ['c4'], reason: 'Left from the first card = the last');
    });
  });

  test('hold Up leaves, hold Down opens the menu, taps do neither', () {
    run((t, s, k) {
      for (final key in [
        LogicalKeyboardKey.arrowUp,
        LogicalKeyboardKey.arrowDown
      ]) {
        s.hideStrip();
        k.handle(down(key));
        t.elapse(ms * 200);
        k.handle(up(key));
        t.elapse(ms * 800);
        expect((left, menus), (0, 0));
        expect(s.stripVisible, isTrue);
      }
      k.handle(down(LogicalKeyboardKey.arrowUp));
      t.elapse(ms * 650);
      expect((left, menus), (1, 0));
      k.handle(up(LogicalKeyboardKey.arrowUp));
      t.elapse(ms * 200);
      k.handle(down(LogicalKeyboardKey.arrowDown));
      t.elapse(ms * 650);
      expect((left, menus), (1, 1));
      expect(played, isEmpty);
    });
  });

  test('a remote that repeats a held key as new presses still holds', () {
    run((t, s, k) {
      for (var i = 0; i < 12; i++) {
        k.handle(down(LogicalKeyboardKey.arrowDown));
        t.elapse(ms * 30);
        k.handle(up(LogicalKeyboardKey.arrowDown));
        t.elapse(ms * 40);
      }
      expect(menus, 1);
    });
  });

  test('hold OK goes back to the main game and does not also tap', () {
    run((t, s, k) {
      s.step(2);
      s.goNow();
      expect(played, ['c3']);
      k.handle(down(LogicalKeyboardKey.select));
      t.elapse(ms * 700);
      k.handle(up(LogicalKeyboardKey.select));
      t.elapse(ms * 300);
      expect(played, ['c3', 'c1']);
      expect(s.playingId, 'eng.1:1');
    });
  });

  test('a failed channel: the next one once, then No signal and back', () {
    run((t, s, k) {
      feed = [
        _g('1'),
        _g('2', channels: ['a', 'b', 'c'])
      ];
      s.refresh();
      t.flushMicrotasks();
      s.channelPlays('c1');
      s.step(1);
      s.goNow();
      s.channelFailed('a');
      expect(played, ['a', 'b']);
      s.channelFailed('a');
      expect(played, ['a', 'b'], reason: 'a late report of the old channel');
      s.channelFailed('b');
      expect(played, ['a', 'b', 'c1']);
      expect(s.playingId, 'eng.1:1');
      expect(s.noSignalIds, {'eng.1:2'});
      s.channelFailed('c1');
      expect(played, hasLength(3), reason: 'never a loop');
    });
  });

  test('a dead channel reported as playing is never the one to go back to', () {
    run((t, s, k) {
      // While it opens, the player still says "playing" of the one before.
      s.step(1);
      s.goNow();
      s.channelPlays('c2');
      t.elapse(const Duration(seconds: 1));
      s.channelFailed('c2');
      expect(played, ['c2', 'c1']);
      expect(s.playingId, 'eng.1:1');
      // One that really played is.
      s.step(2);
      s.goNow();
      s.channelPlays('c3');
      t.elapse(const Duration(seconds: 4));
      s.step(1);
      s.goNow();
      s.channelFailed('c4');
      expect(played.last, 'c3');
      expect(s.playingId, 'eng.1:3');
    });
  });

  test('a chosen channel plays and is told to be remembered', () {
    fakeAsync((t) {
      final kept = <String>[], opened = <String>[];
      final s = VPulseSession(
          feed: () async => [
                _g('1'),
                _g('2', channels: ['a', 'b'])
              ],
          play: (c) => opened.add(c.id),
          onChannelChosen: (g, c) => kept.add('${g.game.id}=${c.id}'));
      s.start(_ch('c1'));
      t.flushMicrotasks();
      expect(s.channelOf('eng.1:2')!.id, 'a');
      s.chooseChannel('eng.1:2', _ch('b'));
      expect(opened, ['b']);
      expect(kept, isEmpty, reason: 'not before it plays');
      s.channelPlays('b');
      t.elapse(const Duration(seconds: 4));
      expect(kept, ['2=b']);
      expect(s.channelOf('eng.1:2')!.id, 'b');
      expect(s.playingId, 'eng.1:2');
      // One that doesn't open is not remembered; the game's best one plays.
      s.chooseChannel('eng.1:2', _ch('dead'));
      s.channelFailed('dead');
      expect(opened, ['b', 'dead', 'a']);
      s.channelPlays('a');
      t.elapse(const Duration(seconds: 4));
      expect(kept, ['2=b']);
      expect(s.channelOf('eng.1:2')!.id, 'a');
      s.dispose();
      t.elapse(const Duration(seconds: 1));
    });
  });

  test('the channel before is still its own while the next one opens', () {
    run((t, s, k) {
      s.step(1);
      s.goNow();
      expect(s.owns('c1'), isTrue);
      expect(s.owns('c2'), isTrue);
      expect(s.owns('news'), isFalse);
    });
  });

  test('the strip hides after 5 s and comes back for a goal elsewhere', () {
    run((t, s, k) {
      t.elapse(const Duration(seconds: 6));
      expect(s.stripVisible, isFalse);
      feed = [_g('1'), _g('2', home: '1'), _g('3'), _g('4')];
      t.elapse(const Duration(seconds: 25));
      expect(s.stripVisible, isTrue);
      expect(s.games[1].badge, PulseBadge.scored);
    });
  });

  test('Hide scores: a goal elsewhere never brings the strip back', () {
    run((t, s, k) {
      hideScores = true;
      t.elapse(const Duration(seconds: 6));
      feed = [_g('1'), _g('2', home: '1'), _g('3'), _g('4')];
      t.elapse(const Duration(seconds: 25));
      expect(s.stripVisible, isFalse);
    });
  });

  test('a finished game says FINAL; one finished before never joins', () {
    run((t, s, k) {
      feed = [
        _g('1'),
        _g('2', state: GameState.post),
        _g('3'),
        _g('4'),
        _g('9', state: GameState.post)
      ];
      s.refresh();
      t.flushMicrotasks();
      expect(s.games.map((g) => g.game.id), ['1', '2', '3', '4']);
      expect(s.games[1].badge, PulseBadge.ended);
    });
  });

  test('the games known by name show at once, the guide adds the rest', () {
    fakeAsync((t) {
      final full = Completer<List<LiveGameChannel>>();
      final s = VPulseSession(
          feed: () => full.future,
          quickFeed: () async => [_g('2'), _g('3')],
          play: (c) {});
      s.start(_ch('c1'));
      t.flushMicrotasks();
      expect([for (final g in s.games) g.game.id], ['2', '3']);
      expect(s.loaded, isFalse);
      expect(s.playingId, isNull);
      t.elapse(const Duration(seconds: 6));
      expect(s.stripVisible, isFalse);

      // The guide knows the game on screen: it comes first.
      full.complete([_g('1'), _g('2'), _g('3')]);
      t.flushMicrotasks();
      expect([for (final g in s.games) g.game.id], ['1', '2', '3']);
      expect(s.playingId, 'eng.1:1');
      expect(s.stripVisible, isTrue);
      s.dispose();
      t.elapse(const Duration(seconds: 1));
    });
  });

  test('the guide never moves the cards under the thumb', () {
    fakeAsync((t) {
      final full = Completer<List<LiveGameChannel>>();
      final s = VPulseSession(
          feed: () => full.future,
          quickFeed: () async => [_g('2'), _g('3')],
          play: (c) {});
      s.start(_ch('c1'));
      t.flushMicrotasks();
      s.step(1);
      full.complete([_g('1'), _g('2'), _g('3')]);
      t.flushMicrotasks();
      expect([for (final g in s.games) g.game.id], ['2', '3', '1']);
      s.dispose();
      t.elapse(const Duration(seconds: 1));
    });
  });

  test('"Looking for live games" stays until there is an answer', () {
    fakeAsync((t) {
      final full = Completer<List<LiveGameChannel>>();
      final s = VPulseSession(
          feed: () => full.future, quickFeed: () async => [], play: (c) {});
      s.start(_ch('c1'));
      t.elapse(const Duration(seconds: 50));
      expect(s.stripVisible, isTrue);
      full.complete([]);
      t.elapse(const Duration(seconds: 4));
      expect(s.stripVisible, isTrue, reason: 'no games: said for 5 s');
      t.elapse(const Duration(seconds: 2));
      expect(s.stripVisible, isFalse);
      s.dispose();
      t.elapse(const Duration(seconds: 1));
    });
  });

  test('one live game: the next three that start, then they keep their place',
      () {
    run((t, s, k) {
      LiveGameChannel pre(String id, int hour) =>
          _g(id, state: GameState.pre, hour: hour);
      List<String> ids() => [for (final g in s.games) g.game.id];
      s.showLeague(null);
      feed = [
        _g('1'),
        pre('8', 22),
        pre('5', 19),
        pre('7', 21),
        pre('6', 20),
        _g('0', state: GameState.pre, hour: 18, channels: []),
      ];
      t.elapse(const Duration(minutes: 4));
      expect(ids(), ['1', '5', '6', '7']);
      expect(s.playingId, 'eng.1:1');
      expect(played, isEmpty);

      // 5 starts, 9 appears live: nothing moves, 8 stays out.
      feed = [_g('1'), pre('8', 22), _g('5'), pre('7', 21), pre('6', 20)];
      feed.add(_g('9'));
      t.elapse(const Duration(seconds: 31));
      expect(ids(), ['1', '5', '6', '7', '9']);
    });
    // Two live games: nothing that hasn't started.
    run((t, s, k) {
      feed = [_g('1'), _g('2'), _g('5', state: GameState.pre, hour: 19)];
      t.elapse(const Duration(minutes: 4));
      expect([for (final g in s.games) g.game.id], ['1', '2']);
    });
  });

  test('a close finish elsewhere brings the cards back, once per game', () {
    run((t, s, k) {
      List<LiveGameChannel> with2(String clock, String home) => [
            _g('1'),
            _g('20', league: 'nba', period: 4, clock: clock, home: home),
          ];
      feed = with2('5:00', '4');
      t.elapse(const Duration(seconds: 40));
      expect(s.stripVisible, isFalse);
      feed = with2('2:50', '4');
      // The feed is read every 30 s: just after the next time.
      t.elapse(const Duration(seconds: 21));
      expect(s.games.firstWhere((g) => g.game.id == '20').badge,
          PulseBadge.finalMinutes);
      expect(s.stripVisible, isTrue);
      t.elapse(const Duration(seconds: 6));
      expect(s.stripVisible, isFalse);
      // Out of reach and close again: not news twice.
      feed = with2('2:00', '9');
      t.elapse(const Duration(seconds: 24));
      feed = with2('1:30', '4');
      t.elapse(const Duration(seconds: 30));
      expect(s.stripVisible, isFalse);
    });
  });

  test('goal pop-ups stay away for the games on the cards only', () {
    run((t, s, k) {
      expect(VPulseSession.shows(_g('2').game), isTrue);
      expect(VPulseSession.shows(_g('9').game), isFalse);
      hideScores = true;
      expect(VPulseSession.shows(_g('2').game), isFalse);
    });
    expect(VPulseSession.shows(_g('2').game), isFalse, reason: 'V-Pulse off');
  });

  test('only a game watched for 30 s goes to Recent', () {
    run((t, s, k) {
      s.step(1);
      s.goNow();
      t.elapse(const Duration(seconds: 10));
      s.step(1);
      s.goNow();
      t.elapse(const Duration(seconds: 31));
      expect(watched, ['c3']);
    });
  });

  test('a feed that fails keeps the cards', () {
    run((t, s, k) {
      final bad = VPulseSession(
          feed: () async => throw StateError('offline'), play: (_) {});
      bad.start(null);
      t.flushMicrotasks();
      expect(bad.loaded, isFalse);
      bad.step(1);
      bad.dispose();
    });
  });

  test('one league, hidden games, Multiview channels', () {
    run((t, s, k) {
      feed = [_g('1'), _g('2'), _g('7', league: 'nfl')];
      s.refresh();
      t.flushMicrotasks();
      expect(s.leagues.map((l) => l.id), ['eng.1', 'nfl']);
      s.showLeague('nfl');
      expect(s.games.map((g) => g.game.id), ['7']);
      s.showLeague(null);
      expect(s.games, hasLength(3));
      s.hide('eng.1:2');
      expect(s.games.map((g) => g.id), isNot(contains('eng.1:2')));
    });
  });

  test(
      'switchOnClick: browsing cards never auto-switches; OK switches; idle hides strip',
      () {
    fakeAsync((t) {
      final t0 = DateTime(2026, 12, 21, 15, 20);
      var always = false;
      final played = <String>[];
      final s = VPulseSession(
        feed: () async => [_g('1'), _g('2'), _g('3')],
        play: (c) => played.add(c.id),
        alwaysShow: () => always,
        switchOnClick: () => true,
        now: () => t0,
      );
      s.start(_ch('c1'));
      t.flushMicrotasks();

      // Move right twice: target follows, rest stays 0, channel never swaps.
      s.step(1);
      expect(s.targetId, 'eng.1:2');
      expect(s.rest.value, 0);
      t.elapse(const Duration(seconds: 2));
      expect(played, isEmpty);
      expect(s.playingId, 'eng.1:1');
      expect(s.targetId, 'eng.1:2');

      // Press OK: switches immediately to target.
      s.goNow();
      expect(played, ['c2']);
      expect(s.playingId, 'eng.1:2');
      expect(s.targetId, isNull);

      // Browse to another card without clicking OK: hides after 5s and clears target.
      s.step(1);
      expect(s.targetId, 'eng.1:3');
      t.elapse(VPulseSession.hideAfter);
      expect(s.stripVisible, isFalse);
      expect(s.targetId, isNull);
      expect(played, ['c2']);

      // With alwaysShow on, browsing stays visible with target highlighted.
      always = true;
      s.step(1);
      expect(s.targetId, 'eng.1:3');
      t.elapse(const Duration(seconds: 10));
      expect(s.stripVisible, isTrue);
      expect(s.targetId, 'eng.1:3');
      expect(played, ['c2']);

      s.dispose();
    });
  });

  test('initialLeagueId filters on start and scopes nextStart', () {
    fakeAsync((t) {
      final t0 = DateTime(2026, 12, 21, 15, 20);
      final nhlPre = (
        game: SportsGame(
            id: 'pre-nhl',
            league: kSportsLeagues.firstWhere((l) => l.id == 'nhl'),
            start: t0.add(const Duration(hours: 2)),
            state: GameState.pre,
            statusText: '',
            home: const SportsTeam(
                id: 'h', name: 'H', shortName: 'H', abbreviation: 'H'),
            away: const SportsTeam(
                id: 'a', name: 'A', shortName: 'A', abbreviation: 'A')),
        matches: [ChannelMatch(_ch('c9'), MatchReason.name, 1)],
      );
      final nflPre = (
        game: SportsGame(
            id: 'pre-nfl',
            league: kSportsLeagues.firstWhere((l) => l.id == 'nfl'),
            start: t0.add(const Duration(hours: 1)),
            state: GameState.pre,
            statusText: '',
            home: const SportsTeam(
                id: 'h', name: 'H', shortName: 'H', abbreviation: 'H'),
            away: const SportsTeam(
                id: 'a', name: 'A', shortName: 'A', abbreviation: 'A')),
        matches: [ChannelMatch(_ch('c8'), MatchReason.name, 1)],
      );
      final s = VPulseSession(
        feed: () async => [_g('1', league: 'nfl'), nhlPre, nflPre],
        play: (_) {},
        initialLeagueId: 'nhl',
        now: () => t0,
      );
      s.start(null);
      t.flushMicrotasks();

      expect(s.leagueId, 'nhl');
      expect(s.games, isEmpty);
      expect(s.nextStart, t0.add(const Duration(hours: 2)));
      expect(s.leagues.map((l) => l.id), ['nfl']);

      s.showLeague(null);
      expect(s.games.map((g) => g.game.id), ['1', 'pre-nfl', 'pre-nhl']);
      expect(s.nextStart, t0.add(const Duration(hours: 1)));
      expect(s.stripVisible, isTrue);

      s.dispose();
    });
  });
}
