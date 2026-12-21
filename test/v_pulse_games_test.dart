// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/sports.dart';
import 'package:nox_iptv/models/v_pulse.dart';
import 'package:nox_iptv/screens/sports_screen.dart' show sportsGameWithLooks;
import 'package:nox_iptv/services/multiview_sports.dart';
import 'package:nox_iptv/services/sports_channel_matcher.dart';
import 'package:nox_iptv/services/sports_service.dart' show parseEspnScoreboard;
import 'package:nox_iptv/services/v_pulse_games.dart';

final _t0 = DateTime.utc(2026, 12, 21, 20, 0);

SportsLeague _league(String id) => sportsLeagueById(id)!;

SportsTeam _team(String id, String name, {String? score, String? color}) =>
    SportsTeam(
      id: id,
      name: name,
      shortName: name,
      abbreviation:
          name.substring(0, name.length >= 3 ? 3 : name.length).toUpperCase(),
      score: score,
      color: color,
    );

SportsGame _game({
  String id = '1',
  String leagueId = 'eng.1',
  DateTime? start,
  GameState state = GameState.live,
  String statusText = '',
  String? homeScore = '1',
  String? awayScore = '1',
  String homeId = 'h1',
  String awayId = 'a1',
  int? period,
  String? clock,
  List<SportsRedCard> redCards = const [],
  bool shootout = false,
  SportsSituation? situation,
}) =>
    SportsGame(
      id: id,
      league: _league(leagueId),
      start: start ?? _t0,
      state: state,
      statusText: statusText,
      home: _team(homeId, 'Home', score: homeScore),
      away: _team(awayId, 'Away', score: awayScore),
      period: period,
      clock: clock,
      redCards: redCards,
      shootout: shootout,
      situation: situation,
    );

ChannelMatch _match([String id = 'ch1']) => ChannelMatch(
      Channel(
        id: 'p1::$id',
        rawId: id,
        playlistId: 'p1',
        name: 'Sports $id',
        group: 'Sports',
        url: 'http://example.com/$id',
      ),
      MatchReason.name,
      100,
    );

LiveGameChannel _live(SportsGame game, {bool withChannel = true}) => (
      game: game,
      matches: withChannel ? [_match(game.id)] : const <ChannelMatch>[],
    );

void main() {
  group('badgeFor — soccer (section 3b)', () {
    test('penalties when shootout is on, never when finished on penalties', () {
      expect(
        VPulseGames.badgeFor(
          _game(leagueId: 'eng.1', shootout: true, statusText: 'Penalties'),
          now: _t0,
        ),
        PulseBadge.penalties,
      );
      expect(
        VPulseGames.badgeFor(
          _game(leagueId: 'eng.1', statusText: 'Shootout'),
          now: _t0,
        ),
        PulseBadge.penalties,
      );
      expect(
        VPulseGames.badgeFor(
          _game(leagueId: 'eng.1', statusText: 'SO'),
          now: _t0,
        ),
        PulseBadge.penalties,
      );
      // Whole-word "SO" only.
      expect(
        VPulseGames.badgeFor(
          _game(
              leagueId: 'eng.1',
              statusText: 'SOCCER',
              homeScore: '3',
              awayScore: '0'),
          now: _t0,
        ),
        isNull,
      );
      expect(
        VPulseGames.badgeFor(
          _game(
              leagueId: 'eng.1',
              statusText: 'Delayed so far',
              homeScore: '3',
              awayScore: '0'),
          now: _t0,
        ),
        isNull,
      );
      // Finished on penalties -> ended, not penalties.
      expect(
        VPulseGames.badgeFor(
          _game(
            leagueId: 'eng.1',
            state: GameState.post,
            shootout: true,
            statusText: 'FT-Pens',
          ),
          now: _t0,
        ),
        PulseBadge.ended,
      );
    });

    test('scored lasts 3 minutes after score rises', () {
      final g =
          _game(leagueId: 'eng.1', period: 1, clock: "22'", statusText: "22'");
      expect(
        VPulseGames.badgeFor(g,
            now: _t0.add(const Duration(minutes: 3)), scoredAt: _t0),
        PulseBadge.scored,
      );
      expect(
        VPulseGames.badgeFor(
          g,
          now: _t0.add(const Duration(minutes: 3, seconds: 1)),
          scoredAt: _t0,
        ),
        isNull,
      );
    });

    test('overtime (extra time) vs 2nd-half stoppage time 90\'+4\'', () {
      expect(
        VPulseGames.badgeFor(
          _game(leagueId: 'eng.1', period: 3, clock: "92'", statusText: "92'"),
          now: _t0,
        ),
        PulseBadge.overtime,
      );
      expect(
        VPulseGames.badgeFor(
          _game(leagueId: 'eng.1', statusText: 'Extra Time'),
          now: _t0,
        ),
        PulseBadge.overtime,
      );
      // 90'+4' in period 2 is stoppage time, not extra time -> finalMinutes when close.
      expect(
        VPulseGames.badgeFor(
          _game(
            leagueId: 'eng.1',
            period: 2,
            clock: "90'+4'",
            statusText: "90'+4'",
            homeScore: '2',
            awayScore: '1',
          ),
          now: _t0,
        ),
        PulseBadge.finalMinutes,
      );
      // 90'+4' when not close -> null.
      expect(
        VPulseGames.badgeFor(
          _game(
            leagueId: 'eng.1',
            period: 2,
            clock: "90'+4'",
            statusText: "90'+4'",
            homeScore: '3',
            awayScore: '1',
          ),
          now: _t0,
        ),
        isNull,
      );
    });

    test('finalMinutes and close exact minute and goal-diff boundaries', () {
      // 79' -> close, 80' -> finalMinutes.
      expect(
        VPulseGames.badgeFor(
          _game(
              leagueId: 'eng.1',
              period: 2,
              clock: "79'",
              homeScore: '1',
              awayScore: '1'),
          now: _t0,
        ),
        PulseBadge.close,
      );
      expect(
        VPulseGames.badgeFor(
          _game(
              leagueId: 'eng.1',
              period: 2,
              clock: "80'",
              homeScore: '1',
              awayScore: '1'),
          now: _t0,
        ),
        PulseBadge.finalMinutes,
      );
      expect(
        VPulseGames.badgeFor(
          _game(
              leagueId: 'eng.1',
              period: 2,
              clock: "80'",
              homeScore: '2',
              awayScore: '1'),
          now: _t0,
        ),
        PulseBadge.finalMinutes,
      );
      expect(
        VPulseGames.badgeFor(
          _game(
              leagueId: 'eng.1',
              period: 2,
              clock: "80'",
              homeScore: '3',
              awayScore: '1'),
          now: _t0,
        ),
        isNull,
      );
      // 59' -> null, 60' -> close.
      expect(
        VPulseGames.badgeFor(
          _game(
              leagueId: 'eng.1',
              period: 2,
              clock: "59'",
              homeScore: '1',
              awayScore: '0'),
          now: _t0,
        ),
        isNull,
      );
      expect(
        VPulseGames.badgeFor(
          _game(
              leagueId: 'eng.1',
              period: 2,
              clock: "60'",
              homeScore: '1',
              awayScore: '0'),
          now: _t0,
        ),
        PulseBadge.close,
      );
    });

    test('redCard uses 5 match minutes and handles 45\'+4\' into 2nd half', () {
      const card = SportsRedCard(teamId: 'h1', minute: "31'");
      expect(
        VPulseGames.badgeFor(
          _game(
              leagueId: 'eng.1',
              period: 1,
              clock: "31'",
              redCards: const [card]),
          now: _t0,
        ),
        PulseBadge.redCard,
      );
      expect(
        VPulseGames.badgeFor(
          _game(
              leagueId: 'eng.1',
              period: 1,
              clock: "36'",
              redCards: const [card]),
          now: _t0,
        ),
        PulseBadge.redCard,
      );
      expect(
        VPulseGames.badgeFor(
          _game(
              leagueId: 'eng.1',
              period: 1,
              clock: "37'",
              redCards: const [card]),
          now: _t0,
        ),
        isNull,
      );

      // Stoppage-time red card at 45'+4' followed by halftime then 2nd half.
      const stoppageCard = SportsRedCard(teamId: 'h1', minute: "45'+4'");
      expect(
        VPulseGames.badgeFor(
          _game(
            leagueId: 'eng.1',
            period: 1,
            clock: "45'+4'",
            statusText: "45'+4'",
            redCards: const [stoppageCard],
          ),
          now: _t0,
        ),
        PulseBadge.redCard,
      );
      expect(
        VPulseGames.badgeFor(
          _game(
            leagueId: 'eng.1',
            period: 1,
            clock: "45'",
            statusText: 'HT',
            redCards: const [stoppageCard],
          ),
          now: _t0,
        ),
        PulseBadge.halftime,
      );
      expect(
        VPulseGames.badgeFor(
          _game(
            leagueId: 'eng.1',
            period: 2,
            clock: "46'",
            statusText: "46'",
            redCards: const [stoppageCard],
          ),
          now: _t0,
        ),
        PulseBadge.redCard,
      );
      expect(
        VPulseGames.badgeFor(
          _game(
            leagueId: 'eng.1',
            period: 2,
            clock: "50'",
            statusText: "50'",
            redCards: const [stoppageCard],
          ),
          now: _t0,
        ),
        PulseBadge.redCard,
      );
      expect(
        VPulseGames.badgeFor(
          _game(
            leagueId: 'eng.1',
            period: 2,
            clock: "51'",
            statusText: "51'",
            redCards: const [stoppageCard],
          ),
          now: _t0,
        ),
        isNull,
      );
    });

    test('halftime and priority order', () {
      expect(
        VPulseGames.badgeFor(
          _game(leagueId: 'eng.1', period: 1, clock: "45'", statusText: 'HT'),
          now: _t0,
        ),
        PulseBadge.halftime,
      );
      // finalMinutes beats redCard.
      expect(
        VPulseGames.badgeFor(
          _game(
            leagueId: 'eng.1',
            period: 2,
            clock: "82'",
            homeScore: '1',
            awayScore: '1',
            redCards: const [SportsRedCard(teamId: 'h1', minute: "80'")],
          ),
          now: _t0,
        ),
        PulseBadge.finalMinutes,
      );
      // redCard beats close.
      expect(
        VPulseGames.badgeFor(
          _game(
            leagueId: 'eng.1',
            period: 2,
            clock: "64'",
            homeScore: '1',
            awayScore: '1',
            redCards: const [SportsRedCard(teamId: 'h1', minute: "62'")],
          ),
          now: _t0,
        ),
        PulseBadge.redCard,
      );
      // penalties beats scored and overtime.
      expect(
        VPulseGames.badgeFor(
          _game(
            leagueId: 'eng.1',
            period: 4,
            shootout: true,
            statusText: 'Penalties',
          ),
          now: _t0,
          scoredAt: _t0,
        ),
        PulseBadge.penalties,
      );
    });
  });

  group('badgeFor — football (section 3b)', () {
    test(
        'overtime, finalMinutes (5:00/5:01, 8/9 pts), redZone, close, halftime',
        () {
      expect(
        VPulseGames.badgeFor(
          _game(
              leagueId: 'nfl',
              period: 5,
              clock: '8:00',
              homeScore: '20',
              awayScore: '20'),
          now: _t0,
        ),
        PulseBadge.overtime,
      );
      // Exact limits: 5:00 / 5:01 and 8 / 9 points.
      expect(
        VPulseGames.badgeFor(
          _game(
              leagueId: 'nfl',
              period: 4,
              clock: '5:00',
              homeScore: '21',
              awayScore: '13'),
          now: _t0,
        ),
        PulseBadge.finalMinutes,
      );
      expect(
        VPulseGames.badgeFor(
          _game(
              leagueId: 'nfl',
              period: 4,
              clock: '5:01',
              homeScore: '21',
              awayScore: '13'),
          now: _t0,
        ),
        PulseBadge.close,
      );
      expect(
        VPulseGames.badgeFor(
          _game(
              leagueId: 'nfl',
              period: 4,
              clock: '5:00',
              homeScore: '22',
              awayScore: '13'),
          now: _t0,
        ),
        isNull,
      );
      // Red zone in 2nd quarter.
      expect(
        VPulseGames.badgeFor(
          _game(
            leagueId: 'nfl',
            period: 2,
            clock: '7:30',
            homeScore: '14',
            awayScore: '0',
            situation: const SportsSituation(redZone: true),
          ),
          now: _t0,
        ),
        PulseBadge.redZone,
      );
      // Red zone beats close, loses to finalMinutes.
      expect(
        VPulseGames.badgeFor(
          _game(
            leagueId: 'nfl',
            period: 4,
            clock: '10:00',
            homeScore: '20',
            awayScore: '17',
            situation: const SportsSituation(redZone: true),
          ),
          now: _t0,
        ),
        PulseBadge.redZone,
      );
      expect(
        VPulseGames.badgeFor(
          _game(
            leagueId: 'nfl',
            period: 4,
            clock: '4:00',
            homeScore: '20',
            awayScore: '17',
            situation: const SportsSituation(redZone: true),
          ),
          now: _t0,
        ),
        PulseBadge.finalMinutes,
      );
      // Halftime.
      expect(
        VPulseGames.badgeFor(
          _game(
              leagueId: 'college-football',
              period: 2,
              clock: '0:00',
              statusText: 'Halftime'),
          now: _t0,
        ),
        PulseBadge.halftime,
      );
      // Football never shows penalties.
      expect(
        VPulseGames.badgeFor(
          _game(
              leagueId: 'nfl',
              period: 2,
              clock: '8:00',
              shootout: true,
              homeScore: '14',
              awayScore: '0'),
          now: _t0,
        ),
        isNull,
      );
    });
  });

  group('badgeFor — hockey (section 3b)', () {
    test('shootout vs period 5 playoff 2OT, finalMinutes, close, intermission',
        () {
      // Shootout via whole-word SO or shootout flag.
      expect(
        VPulseGames.badgeFor(
          _game(leagueId: 'nhl', period: 5, statusText: 'SO'),
          now: _t0,
        ),
        PulseBadge.penalties,
      );
      expect(
        VPulseGames.badgeFor(
          _game(
              leagueId: 'nhl',
              period: 5,
              shootout: true,
              statusText: 'Shootout'),
          now: _t0,
        ),
        PulseBadge.penalties,
      );
      // Period 5 without shootout = 2nd OT in NHL playoffs -> overtime, NOT penalties.
      expect(
        VPulseGames.badgeFor(
          _game(
              leagueId: 'nhl', period: 5, clock: '12:00', statusText: '2nd OT'),
          now: _t0,
        ),
        PulseBadge.overtime,
      );
      // Finished in shootout -> ended, NOT penalties.
      expect(
        VPulseGames.badgeFor(
          _game(
            leagueId: 'nhl',
            state: GameState.post,
            period: 5,
            shootout: true,
            statusText: 'Final/SO',
          ),
          now: _t0,
        ),
        PulseBadge.ended,
      );
      // "SO" inside another word does not trigger shootout.
      expect(
        VPulseGames.badgeFor(
          _game(
              leagueId: 'nhl',
              period: 1,
              statusText: 'SEASON',
              homeScore: '3',
              awayScore: '0'),
          now: _t0,
        ),
        isNull,
      );
      // 3rd period: 5:00 vs 5:01, 1 goal vs 2 goals.
      expect(
        VPulseGames.badgeFor(
          _game(
              leagueId: 'nhl',
              period: 3,
              clock: '5:00',
              homeScore: '2',
              awayScore: '1'),
          now: _t0,
        ),
        PulseBadge.finalMinutes,
      );
      expect(
        VPulseGames.badgeFor(
          _game(
              leagueId: 'nhl',
              period: 3,
              clock: '5:01',
              homeScore: '2',
              awayScore: '1'),
          now: _t0,
        ),
        PulseBadge.close,
      );
      expect(
        VPulseGames.badgeFor(
          _game(
              leagueId: 'nhl',
              period: 3,
              clock: '5:00',
              homeScore: '3',
              awayScore: '1'),
          now: _t0,
        ),
        isNull,
      );
      // Intermission (including End of 2nd with 0:00 clock).
      expect(
        VPulseGames.badgeFor(
          _game(
              leagueId: 'nhl',
              period: 2,
              clock: '0:00',
              statusText: 'End of 2nd'),
          now: _t0,
        ),
        PulseBadge.halftime,
      );
      expect(
        VPulseGames.badgeFor(
          _game(
              leagueId: 'nhl',
              period: 1,
              clock: '0:00',
              statusText: '1st Intermission'),
          now: _t0,
        ),
        PulseBadge.halftime,
      );
    });
  });

  group('badgeFor — basketball (section 3b)', () {
    test('NBA: never scored, OT, 3:00/3:01, 6/7/8/9 pts, halftime', () {
      // Basketball never shows scored.
      expect(
        VPulseGames.badgeFor(
          _game(
              leagueId: 'nba',
              period: 2,
              clock: '8:00',
              homeScore: '40',
              awayScore: '38'),
          now: _t0,
          scoredAt: _t0,
        ),
        isNull,
      );
      expect(
        VPulseGames.badgeFor(
          _game(
              leagueId: 'nba',
              period: 5,
              clock: '4:00',
              homeScore: '105',
              awayScore: '105'),
          now: _t0,
        ),
        PulseBadge.overtime,
      );
      expect(
        VPulseGames.badgeFor(
          _game(
              leagueId: 'nba',
              period: 4,
              clock: '3:00',
              homeScore: '98',
              awayScore: '92'),
          now: _t0,
        ),
        PulseBadge.finalMinutes,
      );
      expect(
        VPulseGames.badgeFor(
          _game(
              leagueId: 'nba',
              period: 4,
              clock: '3:01',
              homeScore: '98',
              awayScore: '92'),
          now: _t0,
        ),
        PulseBadge.close,
      );
      expect(
        VPulseGames.badgeFor(
          _game(
              leagueId: 'nba',
              period: 4,
              clock: '3:00',
              homeScore: '99',
              awayScore: '92'),
          now: _t0,
        ),
        PulseBadge.close,
      );
      expect(
        VPulseGames.badgeFor(
          _game(
              leagueId: 'nba',
              period: 4,
              clock: '3:00',
              homeScore: '100',
              awayScore: '92'),
          now: _t0,
        ),
        PulseBadge.close,
      );
      expect(
        VPulseGames.badgeFor(
          _game(
              leagueId: 'nba',
              period: 4,
              clock: '3:00',
              homeScore: '101',
              awayScore: '92'),
          now: _t0,
        ),
        isNull,
      );
      expect(
        VPulseGames.badgeFor(
          _game(
              leagueId: 'nba',
              period: 2,
              clock: '0:00',
              statusText: 'Halftime'),
          now: _t0,
        ),
        PulseBadge.halftime,
      );
    });

    test('men\'s college basketball uses 2 halves; women\'s uses 4 quarters',
        () {
      expect(
        VPulseGames.badgeFor(
          _game(
            leagueId: 'basketball.mens-college-basketball',
            period: 2,
            clock: '3:00',
            homeScore: '65',
            awayScore: '59',
          ),
          now: _t0,
        ),
        PulseBadge.finalMinutes,
      );
      expect(
        VPulseGames.badgeFor(
          _game(
            leagueId: 'basketball.mens-college-basketball',
            period: 2,
            clock: '3:01',
            homeScore: '65',
            awayScore: '59',
          ),
          now: _t0,
        ),
        PulseBadge.close,
      );
      expect(
        VPulseGames.badgeFor(
          _game(
            leagueId: 'basketball.mens-college-basketball',
            period: 3,
            clock: '4:00',
            homeScore: '70',
            awayScore: '70',
          ),
          now: _t0,
        ),
        PulseBadge.overtime,
      );
      // Women's college basketball: period 2 is Q2 (not final period), period 4 is Q4.
      expect(
        VPulseGames.badgeFor(
          _game(
            leagueId: 'basketball.womens-college-basketball',
            period: 2,
            clock: '2:00',
            homeScore: '32',
            awayScore: '30',
          ),
          now: _t0,
        ),
        isNull,
      );
      expect(
        VPulseGames.badgeFor(
          _game(
            leagueId: 'basketball.womens-college-basketball',
            period: 4,
            clock: '3:00',
            homeScore: '65',
            awayScore: '59',
          ),
          now: _t0,
        ),
        PulseBadge.finalMinutes,
      );
      expect(
        VPulseGames.badgeFor(
          _game(
            leagueId: 'basketball.womens-college-basketball',
            period: 5,
            clock: '4:00',
            homeScore: '70',
            awayScore: '70',
          ),
          now: _t0,
        ),
        PulseBadge.overtime,
      );
    });
  });

  group('badgeFor — other sports and unknown status text', () {
    test('other sports only get scored, halftime if feed says so, ended', () {
      final baseball = _game(
        leagueId: 'mlb',
        period: 9,
        clock: '1:00',
        statusText: 'Bot 9th',
        homeScore: '3',
        awayScore: '3',
      );
      expect(VPulseGames.badgeFor(baseball, now: _t0), isNull);
      expect(VPulseGames.badgeFor(baseball, now: _t0, scoredAt: _t0),
          PulseBadge.scored);
      expect(
        VPulseGames.badgeFor(
          _game(leagueId: 'mlb', statusText: 'Halftime'),
          now: _t0,
        ),
        PulseBadge.halftime,
      );
      expect(
        VPulseGames.badgeFor(
          _game(leagueId: 'mlb', state: GameState.post, statusText: 'Final'),
          now: _t0,
        ),
        PulseBadge.ended,
      );
    });

    test('unknown status text and malformed clock never throw', () {
      expect(
        VPulseGames.badgeFor(
          _game(
            leagueId: 'eng.1',
            statusText: 'Weather Delay — Lightning',
            clock: '??:??',
            homeScore: 'TBD',
            awayScore: null,
          ),
          now: _t0,
        ),
        isNull,
      );
    });
  });

  group('VPulseGames.update — score memory, order, missing, ended, filters',
      () {
    test(
        'first sight at 2-1 is not a goal; score rise shows GOAL for 3 min; disallowed goal clears immediately',
        () {
      final pulse = VPulseGames();
      final g1 = _game(
          id: '10',
          leagueId: 'eng.1',
          period: 1,
          clock: "30'",
          homeScore: '2',
          awayScore: '1');
      // Opening V-Pulse at 2-1 shows no GOAL.
      var cards = pulse.update([_live(g1)], now: _t0);
      expect(cards.single.badge, isNull);

      // Score goes up to 3-1 at +1 min -> GOAL.
      final t1 = _t0.add(const Duration(minutes: 1));
      final g2 = _game(
          id: '10',
          leagueId: 'eng.1',
          period: 1,
          clock: "31'",
          homeScore: '3',
          awayScore: '1');
      cards = pulse.update([_live(g2)], now: t1);
      expect(cards.single.badge, PulseBadge.scored);

      // Still GOAL at +3:00 after the score went up, gone at +3:01.
      cards =
          pulse.update([_live(g2)], now: t1.add(const Duration(minutes: 3)));
      expect(cards.single.badge, PulseBadge.scored);
      cards = pulse.update([_live(g2)],
          now: t1.add(const Duration(minutes: 3, seconds: 1)));
      expect(cards.single.badge, isNull);

      // Another goal at +5 min, then disallowed (score drops back) -> cleared at once.
      final t2 = _t0.add(const Duration(minutes: 5));
      final g3 = _game(
          id: '10',
          leagueId: 'eng.1',
          period: 1,
          clock: "35'",
          homeScore: '4',
          awayScore: '1');
      cards = pulse.update([_live(g3)], now: t2);
      expect(cards.single.badge, PulseBadge.scored);

      final disallowed = _game(
          id: '10',
          leagueId: 'eng.1',
          period: 1,
          clock: "36'",
          homeScore: '3',
          awayScore: '1');
      cards = pulse.update([_live(disallowed)],
          now: t2.add(const Duration(seconds: 30)));
      expect(cards.single.badge, isNull);
    });

    test('basketball score rise never shows scored', () {
      final pulse = VPulseGames();
      final g1 = _game(
          id: 'b1',
          leagueId: 'nba',
          period: 2,
          clock: '8:00',
          homeScore: '40',
          awayScore: '38');
      pulse.update([_live(g1)], now: _t0);
      final g2 = _game(
          id: 'b1',
          leagueId: 'nba',
          period: 2,
          clock: '7:45',
          homeScore: '43',
          awayScore: '38');
      final cards =
          pulse.update([_live(g2)], now: _t0.add(const Duration(seconds: 15)));
      expect(cards.single.badge, isNull);
    });

    test(
        'initial sort (homeId, My Teams, closest & latest) stays stable as games start and change',
        () {
      final pulse = VPulseGames();
      final blowout = _game(
          id: 'blowout',
          leagueId: 'eng.1',
          period: 2,
          clock: "85'",
          homeScore: '4',
          awayScore: '0');
      final closeEarly = _game(
          id: 'early',
          leagueId: 'eng.1',
          period: 1,
          clock: "20'",
          homeScore: '1',
          awayScore: '1');
      final closeLate = _game(
          id: 'late',
          leagueId: 'eng.1',
          period: 2,
          clock: "82'",
          homeScore: '1',
          awayScore: '1');
      final followed = _game(
          id: 'myteam',
          leagueId: 'eng.1',
          period: 1,
          clock: "15'",
          homeScore: '3',
          awayScore: '0',
          homeId: 'fav');
      final home = _game(
          id: 'home',
          leagueId: 'eng.1',
          period: 1,
          clock: "10'",
          homeScore: '5',
          awayScore: '0');

      var cards = pulse.update(
        [
          _live(blowout),
          _live(closeEarly),
          _live(closeLate),
          _live(followed),
          _live(home)
        ],
        now: _t0,
        homeId: 'eng.1:home',
        followedTeams: {const FollowedTeam('eng.1', 'fav')},
      );
      expect(
        cards.map((c) => c.game.id).toList(),
        ['home', 'myteam', 'late', 'early', 'blowout'],
      );
      expect(cards.first.pinned, isTrue);
      expect(cards.skip(1).every((c) => !c.pinned), isTrue);

      // Scores flip and homeId changes, plus a new game starts: existing order
      // never changes, new game joins at the end, pinned updates to new homeId.
      final blowoutTied = _game(
          id: 'blowout',
          leagueId: 'eng.1',
          period: 2,
          clock: "88'",
          homeScore: '4',
          awayScore: '4');
      final newbie = _game(
          id: 'new',
          leagueId: 'eng.1',
          period: 1,
          clock: "5'",
          homeScore: '0',
          awayScore: '0');
      cards = pulse.update(
        [
          _live(blowoutTied),
          _live(closeEarly),
          _live(closeLate),
          _live(followed),
          _live(home),
          _live(newbie)
        ],
        now: _t0.add(const Duration(minutes: 1)),
        homeId: 'eng.1:late',
        followedTeams: {const FollowedTeam('eng.1', 'fav')},
      );
      expect(
        cards.map((c) => c.game.id).toList(),
        ['home', 'myteam', 'late', 'early', 'blowout', 'new'],
      );
      expect(cards.firstWhere((c) => c.game.id == 'late').pinned, isTrue);
      expect(cards.firstWhere((c) => c.game.id == 'home').pinned, isFalse);
    });

    test('ended games stay 3 min (and while holdEnded), then leave', () {
      final pulse = VPulseGames();
      final g1 = _game(
          id: '1',
          leagueId: 'nhl',
          period: 3,
          clock: '1:00',
          homeScore: '2',
          awayScore: '2');
      final g2 = _game(
          id: '2',
          leagueId: 'nhl',
          period: 2,
          clock: '10:00',
          homeScore: '1',
          awayScore: '0');
      pulse.update([_live(g1), _live(g2)], now: _t0);

      // Game 1 finishes.
      final tEnd = _t0.add(const Duration(minutes: 1));
      final g1Final = _game(
        id: '1',
        leagueId: 'nhl',
        state: GameState.post,
        statusText: 'Final',
        homeScore: '3',
        awayScore: '2',
      );
      var cards = pulse.update([_live(g1Final), _live(g2)], now: tEnd);
      expect(cards.map((c) => c.game.id).toList(), ['1', '2']);
      expect(cards.first.badge, PulseBadge.ended);

      // Feed drops finished game 1 on next poll; it still shows ended until 3 min.
      cards = pulse.update([_live(g2)],
          now: tEnd.add(const Duration(minutes: 2, seconds: 59)));
      expect(cards.map((c) => c.game.id).toList(), ['1', '2']);
      expect(cards.first.badge, PulseBadge.ended);

      // Past 3 min while strip has remote (holdEnded: true) -> stays.
      cards = pulse.update(
        [_live(g2)],
        now: tEnd.add(const Duration(minutes: 3, seconds: 10)),
        holdEnded: true,
      );
      expect(cards.map((c) => c.game.id).toList(), ['1', '2']);
      expect(cards.first.badge, PulseBadge.ended);

      // Strip dismissed (holdEnded: false) -> leaves and does not rejoin if post persists.
      cards = pulse.update(
        [_live(g1Final), _live(g2)],
        now: tEnd.add(const Duration(minutes: 3, seconds: 11)),
        holdEnded: false,
      );
      expect(cards.map((c) => c.game.id).toList(), ['2']);
    });

    test(
        'missing is not ended: keeps card & score with no badge, leaves after 3 min, keeps place if back',
        () {
      final pulse = VPulseGames();
      final g1 = _game(
          id: '1',
          leagueId: 'eng.1',
          period: 2,
          clock: "82'",
          homeScore: '1',
          awayScore: '1');
      final g2 = _game(
          id: '2',
          leagueId: 'eng.1',
          period: 2,
          clock: "70'",
          homeScore: '2',
          awayScore: '1');
      pulse.update([_live(g1), _live(g2)], now: _t0);

      // Game 1 goes missing (e.g. channel match dropped) while game 3 starts.
      final tMiss = _t0.add(const Duration(seconds: 30));
      final g3 = _game(
          id: '3',
          leagueId: 'eng.1',
          period: 1,
          clock: "10'",
          homeScore: '0',
          awayScore: '0');
      var cards = pulse.update([_live(g2), _live(g3)], now: tMiss);
      expect(cards.map((c) => c.game.id).toList(), ['1', '2', '3']);
      expect(cards.first.badge, isNull); // NOT PulseBadge.ended!
      expect(cards.first.game.home.score, '1');
      expect(cards.first.game.away.score, '1');

      // Game 1 comes back before 3 min -> keeps its original slot (index 0) and live badge.
      final g1Back = _game(
          id: '1',
          leagueId: 'eng.1',
          period: 2,
          clock: "84'",
          homeScore: '1',
          awayScore: '1');
      cards = pulse.update(
        [_live(g2), _live(g3), _live(g1Back)],
        now: tMiss.add(const Duration(minutes: 2)),
      );
      expect(cards.map((c) => c.game.id).toList(), ['1', '2', '3']);
      expect(cards.first.badge, PulseBadge.finalMinutes);

      // Game 1 goes missing again and stays gone 3 minutes -> removed without FINAL.
      final tMiss2 = tMiss.add(const Duration(minutes: 3));
      cards = pulse.update([_live(g2), _live(g3)], now: tMiss2);
      expect(cards.first.badge, isNull);
      cards = pulse.update(
        [_live(g2), _live(g3)],
        now: tMiss2.add(const Duration(minutes: 3)),
      );
      expect(cards.map((c) => c.game.id).toList(), ['2', '3']);
    });

    test('filters out empty channels, hidden games, and other leagues', () {
      final pulse = VPulseGames();
      final epl = _game(id: '1', leagueId: 'eng.1');
      final noChannel = _game(id: '2', leagueId: 'eng.1');
      final nhl = _game(id: '3', leagueId: 'nhl');

      var cards = pulse.update(
        [_live(epl), _live(noChannel, withChannel: false), _live(nhl)],
        now: _t0,
        leagueId: 'eng.1',
      );
      expect(cards.map((c) => c.game.id).toList(), ['1']);

      cards = pulse.update(
        [_live(epl)],
        now: _t0.add(const Duration(seconds: 10)),
        leagueId: 'eng.1',
        hiddenIds: const {'eng.1:1'},
      );
      expect(cards, isEmpty);
    });

    test('sportsGameWithLooks preserves period, clock, redCards and shootout',
        () {
      final g = _game(
        leagueId: 'eng.1',
        period: 2,
        clock: "81'",
        redCards: const [SportsRedCard(teamId: 'h1', minute: "79'")],
        shootout: true,
      );
      final filled = sportsGameWithLooks(g, {
        'h1': _team('h1', 'Home', color: 'ff0000'),
      });
      expect(filled.home.color, 'ff0000');
      expect(filled.period, 2);
      expect(filled.clock, "81'");
      expect(
          filled.redCards, const [SportsRedCard(teamId: 'h1', minute: "79'")]);
      expect(filled.shootout, isTrue);
    });
  });

  group('real fixtures through parseEspnScoreboard', () {
    SportsGame parseFixture(String name, String leagueId) {
      final body = File('test/fixtures/v_pulse/$name').readAsStringSync();
      final games = parseEspnScoreboard((body, _league(leagueId)));
      expect(games, hasLength(1));
      return games.single;
    }

    test('football_overtime.json', () {
      final g = parseFixture('football_overtime.json', 'nfl');
      expect(g.id, '401873128');
      expect(g.state, GameState.post);
      expect(g.period, 5);
      expect(g.clock, '0:00');
      expect(g.redCards, isEmpty);
      expect(g.shootout, isFalse);
      expect(VPulseGames.badgeFor(g, now: _t0), PulseBadge.ended);
    });

    test('hockey_overtime.json', () {
      final g = parseFixture('hockey_overtime.json', 'nhl');
      expect(g.id, '401892975');
      expect(g.state, GameState.post);
      expect(g.period, 4);
      expect(g.clock, '0:00');
      expect(g.redCards, isEmpty);
      expect(g.shootout, isFalse);
      expect(VPulseGames.badgeFor(g, now: _t0), PulseBadge.ended);
    });

    test('soccer_penalty_goal.json (open-play penalty is not a shootout)', () {
      final g = parseFixture('soccer_penalty_goal.json', 'eng.1');
      expect(g.id, '401879204');
      expect(g.state, GameState.post);
      expect(g.period, 2);
      expect(g.clock, "90'+5'");
      expect(g.redCards, isEmpty);
      expect(g.shootout, isFalse);
      expect(VPulseGames.badgeFor(g, now: _t0), PulseBadge.ended);
    });

    test('soccer_red_card.json', () {
      final g = parseFixture('soccer_red_card.json', 'eng.1');
      expect(g.id, '401879203');
      expect(g.state, GameState.post);
      expect(g.period, 2);
      expect(g.clock, "90'+7'");
      expect(g.redCards, const [SportsRedCard(teamId: '337', minute: "31'")]);
      expect(g.shootout, isFalse);
      expect(VPulseGames.badgeFor(g, now: _t0), PulseBadge.ended);
    });

    test('non-list details object does not drop the game', () {
      final raw = jsonDecode(
        File('test/fixtures/v_pulse/football_overtime.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      final events = raw['events'] as List;
      final comp = ((events.first as Map)['competitions'] as List).first as Map;
      comp['details'] = {'unexpected': true};

      final games = parseEspnScoreboard((jsonEncode(raw), _league('nfl')));
      expect(games, hasLength(1));
      expect(games.single.id, '401873128');
      expect(games.single.redCards, isEmpty);
      expect(games.single.shootout, isFalse);
    });
  });
}
