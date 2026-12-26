// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/epg_program.dart';
import 'package:nox_iptv/models/sports.dart';
import 'package:nox_iptv/services/epg_database.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/sports_channel_matcher.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Guide extends EpgService {
  _Guide(super.storage, this.programmes);
  final List<EpgProgram> programmes;

  @override
  Future<List<EpgProgram>> findProgrammesByTitle(
      DateTime from, DateTime to, List<String> terms) async {
    bool cue(String title) =>
        EpgDatabase.sportsCues.any((c) => title.toLowerCase().contains(c));
    final rows = [
      for (final p in programmes)
        (
          channelId: p.channelId,
          startMs: p.start.millisecondsSinceEpoch,
          stopMs: p.stop.millisecondsSinceEpoch,
          title: p.title,
          description: cue(p.title) ? p.description : null,
          image: null,
        )
    ];
    final kept = filterSportsTitles(
        (rows, terms, from.millisecondsSinceEpoch, to.millisecondsSinceEpoch));
    return [
      for (final r in kept)
        EpgProgram(
            channelId: r.channelId,
            title: r.title,
            description: r.description,
            start: DateTime.fromMillisecondsSinceEpoch(r.startMs),
            stop: DateTime.fromMillisecondsSinceEpoch(r.stopMs))
    ];
  }

  @override
  Future<double?> guideCoverageAt(DateTime at) async => null;
}

Channel _ch(String id, String name) => Channel(
    id: 'p::$id',
    rawId: id,
    playlistId: 'p',
    name: name,
    group: 'Sports',
    url: 'http://x/$id.ts');

SportsTeam _team(String id, String name, String abbr) =>
    SportsTeam(id: id, name: name, shortName: name, abbreviation: abbr);

SportsGame _game(
        String leagueId, String id, SportsTeam home, SportsTeam away) =>
    SportsGame(
        id: id,
        league: sportsLeagueById(leagueId)!,
        start: DateTime.parse('2046-12-23T17:00Z'),
        state: GameState.pre,
        statusText: '',
        home: home,
        away: away);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Saudi Pro League and Saudi King\'s Cup are in the league bank', () {
    final spl = sportsLeagueById('ksa.1')!;
    expect(kSportsLeagueBank, contains(spl), reason: 'offered, not default');
    expect(kSportsLeagues, isNot(contains(spl)));
    expect(spl.espnPath, 'soccer/ksa.1');
    expect(spl.sportsDbId, isNull);
    expect(spl.region, 'World');
    expect(spl.soccer, isTrue);
    expect(spl.hasStandings, isTrue);
    expect(spl.shortName, 'SPL');
    expect(spl.homeTags, ['sa', 'ksa', 'ar', 'arabic']);
    expect(spl.seriesPhrases, contains('saudi pro league'));
    expect(spl.seriesPhrases, isNot(contains('spl')));
    expect(spl.logoUrl, isNotEmpty);

    final cup = sportsLeagueById('ksa.kings.cup')!;
    expect(kSportsLeagueBank, contains(cup), reason: 'offered, not default');
    expect(kSportsLeagues, isNot(contains(cup)));
    expect(cup.espnPath, 'soccer/ksa.kings.cup');
    expect(cup.sportsDbId, isNull);
    expect(cup.region, 'World');
    expect(cup.soccer, isTrue);
    expect(cup.hasStandings, isFalse);
    expect(cup.shortName, 'KSA CUP');
    expect(cup.homeTags, ['sa', 'ksa', 'ar', 'arabic']);
    expect(cup.seriesPhrases, contains('saudi kings cup'));
    expect(cup.seriesPhrases, isNot(contains('kings cup')));
    expect(cup.logoUrl, isNotEmpty);
  });

  group('Saudi channel and guide matching', () {
    late StorageService storage;
    late SportsChannelPicks picks;
    final printer = debugPrint;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      storage = StorageService();
      await storage.init();
      picks = SportsChannelPicks.load(storage);
      SportsChannelMatcher.debugResetLog();
      debugPrint = (String? _, {int? wrapWidth}) {};
    });
    tearDown(() => debugPrint = printer);

    Future<List<ChannelMatch>> match(
        SportsGame game, List<Channel> channels, List<EpgProgram> guide) async {
      final matcher = SportsChannelMatcher(_Guide(storage, guide));
      await matcher.prepare(channels);
      final out = await matcher.matchDay([game], picks, limit: 30);
      return out[SportsChannelPicks.eventKey(game)] ?? const [];
    }

    test('matches hyphenated club names and prefers KSA / SA / AR channels',
        () async {
      final g = _game(
        'ksa.1',
        '1',
        _team('929', 'Al Hilal', 'HIL'),
        _team('817', 'Al Nassr', 'NSR'),
      );
      final found = await match(
        g,
        [
          _ch('fr', 'FR | Canal+ Sport: Al-Hilal vs Al-Nassr'),
          _ch('uk', 'UK | DAZN 1: Al-Hilal vs Al-Nassr'),
          _ch('ar', 'AR | SSC 1: Al-Hilal vs Al-Nassr'),
          _ch('ksa', 'KSA | Thmanyah 1: Al-Hilal vs Al-Nassr'),
        ],
        const [],
      );
      expect(found.map((m) => m.channel.rawId).take(2),
          unorderedEquals(['ar', 'ksa']),
          reason: 'home tags rank above English and foreign feeds');
      expect(found.last.channel.rawId, 'fr');
    });

    test('matches common English transliterations and Neom short name',
        () async {
      final g1 = _game(
        'ksa.1',
        '2',
        _team('22022', 'Al Qadsiah', 'QAD'),
        _team('18459', 'Al Taawoun', 'TAA'),
      );
      final m1 = await match(
        g1,
        [_ch('c1', 'KSA | SSC 2: Al-Qadisiyah vs Al-Taawon')],
        const [],
      );
      expect(m1.map((m) => m.channel.rawId), ['c1']);

      final g2 = _game(
        'ksa.1',
        '3',
        _team('929', 'Al Hilal', 'HIL'),
        _team('130899', 'Neom SC', 'NEOM'),
      );
      final m2 = await match(
        g2,
        [_ch('c2', 'SA | SSC 1: Al Hilal vs Neom')],
        const [],
      );
      expect(m2.map((m) => m.channel.rawId), ['c2']);

      final g3 = _game(
        'ksa.kings.cup',
        '4',
        _team('8363', 'Al Ettifaq', 'ETT'),
        _team('21827', 'Al Fayha', 'FAY'),
      );
      final m3 = await match(
        g3,
        [_ch('c3', 'AR | SSC Extra 1: Al-Ittifaq v Al-Feiha')],
        const [],
      );
      expect(m3.map((m) => m.channel.rawId), ['c3']);
    });

    test('matches exact competition guide titles without ambiguous short names',
        () async {
      final spl = _game(
        'ksa.1',
        '5',
        _team('2276', 'Al Ittihad', 'ITT'),
        _team('8346', 'Al Ahli', 'AHL'),
      );
      final splMatches = await match(
        spl,
        [
          _ch('good', 'US | Fox Soccer Plus'),
          _ch('scot', 'UK | Sky Sports Football'),
        ],
        [
          EpgProgram(
            channelId: 'good',
            title: 'Saudi Pro League',
            start: DateTime.parse('2046-12-23T17:00Z'),
            stop: DateTime.parse('2046-12-23T19:00Z'),
          ),
          EpgProgram(
            channelId: 'scot',
            title: 'SPL Live',
            start: DateTime.parse('2046-12-23T17:00Z'),
            stop: DateTime.parse('2046-12-23T19:00Z'),
          ),
        ],
      );
      expect(splMatches.map((m) => m.channel.rawId), ['good']);

      final cup = _game(
        'ksa.kings.cup',
        '6',
        _team('929', 'Al Hilal', 'HIL'),
        _team('793', 'Al Shabab', 'SHA'),
      );
      final cupMatches = await match(
        cup,
        [
          _ch('good', 'KSA | SSC 1'),
          _ch('other', 'ES | TVE La 1'),
        ],
        [
          EpgProgram(
            channelId: 'good',
            title: "Saudi King's Cup",
            start: DateTime.parse('2046-12-23T17:00Z'),
            stop: DateTime.parse('2046-12-23T19:00Z'),
          ),
          EpgProgram(
            channelId: 'other',
            title: "King's Cup",
            start: DateTime.parse('2046-12-23T17:00Z'),
            stop: DateTime.parse('2046-12-23T19:00Z'),
          ),
        ],
      );
      expect(cupMatches.map((m) => m.channel.rawId), ['good']);
    });
  });
}
