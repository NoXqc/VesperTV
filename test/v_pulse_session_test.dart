// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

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
        List<String>? channels}) =>
    (
      game: SportsGame(
          id: id,
          league: kSportsLeagues.firstWhere((l) => l.id == league),
          start: DateTime(2026, 12, 21, 15),
          state: state,
          statusText: "20'",
          clock: "20'",
          period: 1,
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
}
