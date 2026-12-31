// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/epg_program.dart';
import 'package:nox_iptv/models/sports.dart';
import 'package:nox_iptv/screens/sports_screen.dart';
import 'package:nox_iptv/services/epg_database.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/sports_channel_matcher.dart';
import 'package:nox_iptv/services/sports_service.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Guide extends EpgService {
  _Guide(super.storage, this.programmes);
  final List<EpgProgram> programmes;

  @override
  Future<List<EpgProgram>> findProgrammesByTitle(
      DateTime from, DateTime to, List<String> terms) async {
    final kept = filterSportsTitles((
      [
        for (final p in programmes)
          (
            channelId: p.channelId,
            startMs: p.start.millisecondsSinceEpoch,
            stopMs: p.stop.millisecondsSinceEpoch,
            title: p.title,
            description: null,
            image: null,
          )
      ],
      terms,
      from.millisecondsSinceEpoch,
      to.millisecondsSinceEpoch
    ));
    return [
      for (final r in kept)
        EpgProgram(
            channelId: r.channelId,
            title: r.title,
            start: DateTime.fromMillisecondsSinceEpoch(r.startMs),
            stop: DateTime.fromMillisecondsSinceEpoch(r.stopMs))
    ];
  }

  @override
  Future<double?> guideCoverageAt(DateTime at) async => null;
}

/// Char/Spardasa (Discord, 2026-12-29): a Cruzeiro fan had none of the six
/// Mineiro games of January. ESPN's own answers of 2026-12-30, cut down.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final espn = jsonDecode(
          File('test/fixtures/espn_mineiro_2027.json').readAsStringSync())
      as Map<String, dynamic>;
  final serieA = sportsLeagueById('bra.1')!;
  final mineiro = sportsLeagueById('bra.camp.mineiro')!;

  test("a Série A club's own row has its Mineiro games, a week ahead", () {
    final schedule =
        parseEspnTeamSchedule(([jsonEncode(espn['schedule'])], serieA))!;
    expect(schedule.games.take(6).map((g) => g.league), everyElement(mineiro));
    expect(schedule.games[6].league, serieA);

    List<String> row(String now) => [
          for (final g
              in sportsTeamRowGames(schedule.games, DateTime.parse(now)))
            g.home.name
        ];
    // The evening of the message: the first game was 8 days away.
    expect(row('2026-12-30T03:54Z'), isEmpty);
    expect(row('2026-12-31T12:00Z'), ['Villa Nova-MG']);
    expect(row('2027-01-06T12:00Z'), ['Villa Nova-MG', 'Cruzeiro']);
    expect(row('2027-01-13T12:00Z').first, 'North EC');
  });

  test('the day of the first round, as ESPN lists it', () {
    final games = parseEspnScoreboard((jsonEncode(espn['day']), mineiro));
    expect(games, hasLength(5));
    expect(games.last.away.name, 'Cruzeiro');
    expect(games.last.start, DateTime.utc(2027, 1, 7, 0, 30));
  });

  test('Mineiro games find their channels', () async {
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService();
    await storage.init();
    SportsTeam team(String id, String name, [String? short]) => SportsTeam(
        id: id, name: name, shortName: short ?? name, abbreviation: '');
    final start = DateTime.utc(2046, 1, 13, 19);
    SportsGame game(String id, SportsTeam home, SportsTeam away) => SportsGame(
        id: id,
        league: mineiro,
        start: start,
        state: GameState.pre,
        statusText: '',
        home: home,
        away: away,
        broadcasts: const []);
    final cruzeiro = game('1', team('4910', 'Villa Nova-MG', 'Villa Nova'),
        team('2022', 'Cruzeiro'));
    final america = game('2', team('20852', 'Pouso Alegre'),
        team('6154', 'América Mineiro', 'América-MG'));
    final democrata =
        game('3', team('17339', 'Tombense'), team('21776', 'Democrata SL'));
    final urt = game('4', team('9460', 'Uberlândia'), team('18399', 'URT'));
    final unnamed = game(
        '5', team('22489', 'Betim FC', 'Betim'), team('22142', 'Itabirito'));

    final titles = {
      'one': 'Villa Nova x Cruzeiro - Campeonato Mineiro',
      'two': 'Pouso Alegre x América-MG',
      'three': 'Tombense x Democrata',
      'four': 'Uberlândia x URT',
      'five': 'Campeonato Mineiro ao vivo',
      // A club, not the competition.
      'no': 'Atlético Mineiro: a história',
    };
    final matcher = SportsChannelMatcher(_Guide(storage, [
      for (final MapEntry(:key, :value) in titles.entries)
        EpgProgram(
            channelId: key,
            title: value,
            start: start,
            stop: start.add(const Duration(hours: 2)))
    ]));
    await matcher.prepare([
      for (final id in titles.keys)
        Channel(
            id: 'p::$id',
            rawId: id,
            playlistId: 'p',
            name: 'BR: Canal $id',
            group: 'Sports',
            url: 'http://x/$id.ts')
    ]);
    final out = await matcher.matchDay([
      cruzeiro,
      america,
      democrata,
      urt,
      unnamed
    ], SportsChannelPicks.load(storage), limit: 30);
    // A listing with only the competition's name comes after the game's own.
    List<String> ids(SportsGame g) =>
        [for (final m in out[SportsChannelPicks.eventKey(g)]!) m.channel.rawId];
    expect(ids(cruzeiro), ['one', 'five']);
    expect(ids(america), ['two', 'five']);
    expect(ids(democrata), ['three', 'five']);
    expect(ids(urt), ['four', 'five']);
    expect(ids(unnamed), ['five']);
  });
}
