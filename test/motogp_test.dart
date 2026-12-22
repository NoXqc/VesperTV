// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/epg_program.dart';
import 'package:nox_iptv/models/sports.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/sports_channel_library.dart';
import 'package:nox_iptv/services/sports_channel_matcher.dart';
import 'package:nox_iptv/services/sports_db_source.dart';
import 'package:nox_iptv/services/sports_service.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/widgets/sports_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

String _fixture(String name) =>
    File('test/fixtures/$name').readAsStringSync();

Channel _channel(String id, String name) => Channel(
      id: 'p::$id',
      rawId: id,
      playlistId: 'p',
      name: name,
      group: 'Sports',
      url: 'https://example.com/$id',
    );

class _FakeGuide extends EpgService {
  _FakeGuide(super.storage, this.programmes);
  final List<EpgProgram> programmes;

  @override
  Future<List<EpgProgram>> findProgrammesByTitle(
          DateTime from, DateTime to, List<String> terms) async =>
      programmes;

  @override
  Future<double?> guideCoverageAt(DateTime at) async => 1.0;
}

void main() {
  final motogp = sportsLeagueById('racing.motogp')!;

  test('MotoGP league sits next to Formula 1 in the bank', () {
    expect(motogp.id, 'racing.motogp');
    expect(motogp.espnPath, 'racing/motogp');
    expect(motogp.sportsDbId, '4407');
    expect(motogp.name, 'MotoGP');
    expect(motogp.shortName, 'MOTOGP');
    expect(motogp.region, 'Motorsport');
    expect(motogp.sport, 'racing');
    expect(motogp.kind, SportsKind.racing);
    expect(motogp.hasStandings, isFalse);
    expect(motogp.dateOnlyAtMidnight, isTrue);
    expect(motogp.seriesPhrases, containsAll(['motogp', 'moto gp']));
    expect(motogp.logoUrl,
        'https://r2.thesportsdb.com/images/media/league/badge/gg3c201768486075.png');
    expect(SportsBackdrop.sportIcon(motogp), Icons.sports_motorsports);

    final ids = [for (final l in kSportsLeagueBank) l.id];
    expect(ids.toSet().length, ids.length, reason: 'duplicate league ids');
    expect(ids.indexOf('racing.motogp'), ids.indexOf('racing.f1') + 1);
  });

  test('Qatar round 20: cards, titles, sessions, venue and top 5 leaders', () {
    final games = parseSportsDbEvents(
        (_fixture('sportsdb_motogp_round20_2026.json'), motogp));
    // Free Practice 1, Practice, Free Practice 2 and Qualifying 1 are left out.
    expect(games, hasLength(3));
    expect([for (final g in games) g.event?.session],
        unorderedEquals(['Qualifying', 'Sprint', 'Race']));

    for (final g in games) {
      expect(g.isEventOnly, isTrue);
      expect(g.title, 'Qatar Grand Prix');
      expect(g.event?.title, 'Qatar Grand Prix');
      expect(g.event?.venue, 'Lusail International Circuit, Lusail, Qatar');
      expect(g.home.id, isEmpty);
      expect(g.away.id, isEmpty);
      expect(g.home.name, 'Qatar Grand Prix');
      expect(g.home.abbreviation, 'MOTOGP');
      expect(g.end, isNull);
      expect(g.state, GameState.post);
    }

    final race = games.singleWhere((g) => g.event?.session == 'Race');
    expect(race.id, '2366135');
    expect(race.start, DateTime.utc(2026, 11, 8, 16));
    expect(
      [
        for (final e in race.event!.leaders) (e.position, e.name, e.value),
      ],
      [
        ('1', 'Marco Bezzecchi', '41:29.173'),
        ('2', 'Marc Marquez', '+3.083'),
        ('3', 'Raul Fernandez', '+3.614'),
        ('4', 'Ai Ogura', '+4.885'),
        ('5', 'Enea Bastianini', '+6.948'),
      ],
    );

    final sprint = games.singleWhere((g) => g.event?.session == 'Sprint');
    expect(sprint.id, '2366134');
    expect(sprint.start, DateTime.utc(2026, 11, 7, 16));
    expect(
      [
        for (final e in sprint.event!.leaders) (e.position, e.name, e.value),
      ],
      [
        ('1', 'Marc Marquez', '18:46.450'),
        ('2', 'Fabio Di Giannantonio', '+0.862'),
        ('3', 'Jorge Martin', '+1.519'),
        ('4', 'Raul Fernandez', '+2.700'),
        ('5', 'Johann Zarco', '+3.720'),
      ],
    );

    final qual = games.singleWhere((g) => g.event?.session == 'Qualifying');
    expect(qual.id, '2568428');
    expect(
      [
        for (final e in qual.event!.leaders) (e.position, e.name, e.value),
      ],
      [
        ('1', 'Marco Bezzecchi', '1:50.028'),
        ('2', 'Marc Marquez', '+0.266s'),
        ('3', 'Fabio Di Giannantonio', '+0.299s'),
        ('4', 'Raul Fernandez', '+0.429s'),
        ('5', 'Francesco Bagnaia', '+0.564s'),
      ],
    );
  });

  test('Valencia round 22: top 5, space-separated row, old null-status Q2', () {
    final games = parseSportsDbEvents(
        (_fixture('sportsdb_motogp_round22_2026.json'), motogp));
    expect(games, hasLength(3));
    expect([for (final g in games) g.title],
        everyElement('Valencia Grand Prix'));

    final qual = games.singleWhere((g) => g.event?.session == 'Qualifying');
    expect(qual.state, GameState.post);
    expect(qual.event!.leaders, isEmpty);

    final race = games.singleWhere((g) => g.event?.session == 'Race');
    expect(
      [
        for (final e in race.event!.leaders) (e.position, e.name, e.value),
      ],
      [
        ('1', 'Raul Fernandez', '40:46.900'),
        ('2', 'Marc Marquez', '+2.200'),
        ('3', 'Pedro Acosta', '+2.418'),
        ('4', 'Marco Bezzecchi', '+3.660'),
        ('5', 'Jorge Martin', '+7.555'),
      ],
    );

    // Varying whitespace before `/` (line 6 of Valencia GP) also parses.
    final body = jsonEncode({
      'events': [
        {
          'idEvent': '99',
          'strEvent': 'Valencia GP',
          'strTimestamp': '2026-11-29T13:00:00',
          'strStatus': 'FT',
          'strResult':
              '6\t/Ai Ogura /SuperFile Trackhouse MotoGP Team\t\t/+10.309\t\r\n',
        }
      ]
    });
    final parsed = parseSportsDbEvents((body, motogp)).single;
    expect(parsed.event!.leaders, hasLength(1));
    expect(
      (
        parsed.event!.leaders.single.position,
        parsed.event!.leaders.single.name,
        parsed.event!.leaders.single.value,
      ),
      ('6', 'Ai Ogura', '+10.309'),
    );
  });

  test('Thailand 2027 round 1: 00:00:00 becomes a date-only card', () {
    final games = parseSportsDbEvents(
        (_fixture('sportsdb_motogp_round1_2027.json'), motogp));
    expect(games, hasLength(2));

    final sprint = games.singleWhere((g) => g.event?.session == 'Sprint');
    expect(sprint.title, 'Thailand Grand Prix');
    expect(sprint.state, GameState.pre);
    expect(sprint.start, DateTime.utc(2027, 3, 6, 4));
    expect(sprint.end, DateTime.utc(2027, 3, 6, 4));
    expect(sprint.event!.leaders, isEmpty);

    final race = games.singleWhere((g) => g.event?.session == 'Race');
    expect(race.title, 'Thailand Grand Prix');
    expect(race.state, GameState.pre);
    expect(race.start, DateTime.utc(2027, 3, 7, 4));
    expect(race.end, DateTime.utc(2027, 3, 7, 4));
    expect(race.event!.leaders, isEmpty);
  });

  test('old empty-status MotoGP event is post, never live from the clock', () {
    final now = DateTime.now().toUtc();
    DateTime nonMidnight(DateTime t) =>
        t.hour == 0 && t.minute == 0 ? t.subtract(const Duration(minutes: 10)) : t;
    String iso(DateTime t) =>
        nonMidnight(t).toIso8601String().substring(0, 19);

    final body = jsonEncode({
      'events': [
        {
          'idEvent': 'france',
          'strEvent': 'France GP',
          'strTimestamp': '2026-05-10T12:00:00',
          'strStatus': '',
          'strResult': '',
        },
        {
          'idEvent': 'old',
          'strEvent': 'Italy GP',
          'strTimestamp': iso(now.subtract(const Duration(hours: 5))),
          'strStatus': '',
          'strResult': '',
        },
        {
          'idEvent': 'recent',
          'strEvent': 'Germany GP',
          'strTimestamp': iso(now.subtract(const Duration(hours: 1))),
          'strStatus': '',
          'strResult': '',
        },
      ]
    });
    final games = parseSportsDbEvents((body, motogp));
    expect(games.singleWhere((g) => g.id == 'france').state, GameState.post);
    expect(games.singleWhere((g) => g.id == 'old').state, GameState.post);
    // Never show LIVE from the clock: empty status within 4h stays pre.
    expect(games.singleWhere((g) => g.id == 'recent').state, GameState.pre);

    // Other SportsDB leagues keep their own status handling.
    final soccer = sportsLeagueById('cro.1')!;
    final soccerBody = jsonEncode({
      'events': [
        {
          'idEvent': 's1',
          'strTimestamp': '2026-05-10T12:00:00',
          'strHomeTeam': 'Hajduk Split',
          'strAwayTeam': 'Dinamo Zagreb',
          'strStatus': '',
        }
      ]
    });
    expect(parseSportsDbEvents((soccerBody, soccer)).single.state,
        GameState.pre);
  });

  test('broken result text and standings tails are skipped safely', () {
    final body = jsonEncode({
      'events': [
        {
          'idEvent': 'broken-race',
          'strEvent': 'Spain GP',
          'strTimestamp': '2026-04-26T12:00:00',
          'strStatus': 'FT',
          'strResult': 'Race red-flagged\r\n'
              'not a rider line\r\n'
              '1\t/Marc Marquez\t/Ducati\t/not-a-time\r\n'
              '1\t/ /Ducati\t/40:00.000\r\n'
              '----------------------------------------------------\r\n'
              'Current Championship Standings\r\n'
              '1 /Marc Marquez /Ducati /431\r\n',
        },
        {
          'idEvent': 'partial-race',
          'strEvent': 'Austria GP',
          'strTimestamp': '2026-08-16T12:00:00',
          'strStatus': 'FT',
          'strResult': 'garbage header\r\n'
              '1\t/Marco Bezzecchi\t/Aprilia Racing\t/41:10.000\r\n'
              'bad line without slashes\r\n'
              '2\t/Marc Marquez\t/Ducati\t/+1.234\r\n'
              '----------------------------------------------------\r\n'
              '1\t/Someone\t/Team\t/41:10.000\r\n',
        },
        {
          'idEvent': 'broken-qual',
          'strEvent': 'Spain Qualifying 2',
          'strTimestamp': '2026-04-25T10:00:00',
          'strStatus': 'FT',
          'strResult': '1. No time here (Ducati) - POLE\r\n'
              'Free-form summary paragraph with no table.\r\n',
        },
      ]
    });

    final games = parseSportsDbEvents((body, motogp));
    final brokenRace = games.singleWhere((g) => g.id == 'broken-race');
    expect(brokenRace.event!.leaders, isEmpty);

    final partialRace = games.singleWhere((g) => g.id == 'partial-race');
    expect(
      [
        for (final e in partialRace.event!.leaders)
          (e.position, e.name, e.value),
      ],
      [
        ('1', 'Marco Bezzecchi', '41:10.000'),
        ('2', 'Marc Marquez', '+1.234'),
      ],
    );

    final brokenQual = games.singleWhere((g) => g.id == 'broken-qual');
    expect(brokenQual.event!.leaders, isEmpty);
  });

  test('strResult survives SportsDbSource.slimEvents', () {
    final slim = SportsDbSource.slimEvents(
        _fixture('sportsdb_motogp_round20_2026.json'));
    final games = parseSportsDbEvents((slim, motogp));
    expect(games, hasLength(3));
    for (final g in games) {
      expect(g.event!.leaders, hasLength(5), reason: g.event?.session);
    }
  });

  test('capped day fetches round via roundUrls, drops other days, no ESPN',
      () async {
    final dayBody = _fixture('sportsdb_motogp_day_2026-11-07.json');
    final roundBody = _fixture('sportsdb_motogp_round20_2026.json');

    expect(SportsDbSource.cardRounds(motogp, dayBody), isNull);
    final urls = SportsDbSource.roundUrls(motogp, dayBody);
    expect(urls, hasLength(1));
    expect(urls.single.toString(),
        endsWith('eventsround.php?id=4407&r=20&s=2026'));

    // Build a capped Saturday day that omits the Sprint Race (3 of 5 events),
    // so only the round lookup can supply the Sprint Race.
    final roundEvents = (jsonDecode(roundBody) as Map)['events'] as List;
    final cappedSat = jsonEncode({
      'events': [
        for (final e in roundEvents)
          if (const {'2568492', '2568427', '2568428'}
              .contains((e as Map)['idEvent']))
            e,
      ],
    });

    final requested = <Uri>[];
    final client = MockClient((request) async {
      requested.add(request.url);
      if (request.url.path.endsWith('eventsday.php') &&
          request.url.queryParameters['d'] == '2026-11-07') {
        return http.Response(cappedSat, 200);
      }
      if (request.url.path.endsWith('eventsround.php') &&
          request.url.queryParameters['id'] == '4407' &&
          request.url.queryParameters['r'] == '20') {
        return http.Response(roundBody, 200);
      }
      return http.Response('{"events":null}', 200);
    });

    final service = SportsService.forTesting(client);
    final satLocal = DateTime.utc(2026, 11, 7, 14).toLocal();
    final games = await service.gamesForDay([motogp], satLocal);

    expect(requested.any((u) => u.host.contains('espn')), isFalse);
    expect(
        requested.any((u) =>
            u.path.endsWith('eventsround.php') &&
            u.queryParameters['id'] == '4407' &&
            u.queryParameters['r'] == '20'),
        isTrue);
    expect([for (final g in games) g.id],
        unorderedEquals(['2568428', '2366134']));
    // Sunday's Qatar GP from the same round is dropped for Saturday.
    expect(games.any((g) => g.id == '2366135'), isFalse);

    // No standings table -> no network call for standings or gameSummary.
    final before = requested.length;
    expect(await service.standings(motogp), isNull);
    final race = parseSportsDbEvents((roundBody, motogp))
        .singleWhere((g) => g.id == '2366135');
    expect((await service.gameSummary(race))?.isEmpty, isTrue);
    expect(requested.length, before);
  });

  test('channel library tags MotoGP as racing; matcher skips Moto2/Moto3/classics/replays',
      () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService();
    await storage.init();

    final motoChannel = _channel('1', 'UK | MotoGP HD');
    final spacedChannel = _channel('2', 'Moto GP Live');
    final lib = SportsChannelLibrary([motoChannel, spacedChannel]);
    expect(lib.tagsFor(motoChannel)['Sport'], contains('racing'));
    expect(lib.tagsFor(motoChannel)['League'], contains('racing.motogp'));
    expect(lib.tagsFor(spacedChannel)['Sport'], contains('racing'));

    final race = parseSportsDbEvents(
            (_fixture('sportsdb_motogp_round20_2026.json'), motogp))
        .singleWhere((g) => g.id == '2366135');
    final start = race.start;
    final stop = start.add(const Duration(hours: 2));

    final channels = [
      _channel('m2ch', 'Moto2: Qatar Grand Prix'),
      _channel('m3ch', 'Moto3: Qatar Grand Prix'),
      _channel('clch', 'MotoGP Classics'),
      _channel('rpch', 'MotoGP Replay'),
      _channel('tnt1', 'UK | TNT Sports 1'),
      _channel('tnt2', 'UK | TNT Sports 2'),
      _channel('tnt3', 'UK | TNT Sports 3'),
      _channel('tnt4', 'UK | TNT Sports 4'),
      _channel('tnt5', 'UK | TNT Sports 5'),
      _channel('tnt6', 'UK | TNT Sports 6'),
      _channel('tnt7', 'UK | TNT Sports 7'),
    ];
    final guide = _FakeGuide(storage, [
      EpgProgram(
          channelId: 'tnt1',
          title: 'Moto2: Qatar Grand Prix',
          start: start,
          stop: stop),
      EpgProgram(
          channelId: 'tnt2',
          title: 'Moto3: Qatar Grand Prix',
          start: start,
          stop: stop),
      EpgProgram(
          channelId: 'tnt3',
          title: 'MotoGP: Moto2 Race',
          start: start,
          stop: stop),
      EpgProgram(
          channelId: 'tnt4',
          title: 'MotoGP Classics: 2015 Qatar Grand Prix',
          start: start,
          stop: stop),
      EpgProgram(
          channelId: 'tnt5',
          title: 'MotoGP: Qatar Grand Prix (R)',
          start: start,
          stop: stop),
      EpgProgram(
          channelId: 'tnt6',
          title: 'Live MotoGP: Qatar Grand Prix',
          start: start,
          stop: stop),
      // The whole race day: the MotoGP race is in it.
      EpgProgram(
          channelId: 'tnt7',
          title: 'Qatar Grand Prix: Moto3, Moto2 & MotoGP',
          start: start.subtract(const Duration(hours: 2, minutes: 30)),
          stop: stop),
    ]);

    final matcher = SportsChannelMatcher(guide);
    await matcher.prepare(channels);
    final matches = await matcher.matchDay(
        [race], SportsChannelPicks.load(storage));
    final ids = [
      for (final m in matches[SportsChannelPicks.eventKey(race)] ?? const [])
        m.channel.rawId
    ];
    expect(ids, unorderedEquals(['tnt6', 'tnt7']));
  });
}
