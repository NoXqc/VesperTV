import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/l10n/de.dart';
import 'package:nox_iptv/l10n/el.dart';
import 'package:nox_iptv/l10n/es.dart';
import 'package:nox_iptv/l10n/fr.dart';
import 'package:nox_iptv/l10n/it.dart';
import 'package:nox_iptv/l10n/pl.dart';
import 'package:nox_iptv/l10n/pt.dart';
import 'package:nox_iptv/l10n/uk.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/epg_program.dart';
import 'package:nox_iptv/models/sports.dart';
import 'package:nox_iptv/screens/sports_standings_screen.dart';
import 'package:nox_iptv/services/epg_database.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/pwhl_teams.dart';
import 'package:nox_iptv/services/sports_channel_library.dart';
import 'package:nox_iptv/services/sports_channel_matcher.dart';
import 'package:nox_iptv/services/sports_service.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/widgets/team_match_card.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The guide scan as the database does it (as sports_uk_match_test).
class _Guide extends EpgService {
  _Guide(super.storage, this.rows);
  final List<EpgRow> rows;

  @override
  Future<List<EpgProgram>> findProgrammesByTitle(
          DateTime from, DateTime to, List<String> terms) async =>
      [
        for (final r in filterSportsTitles((
          rows,
          terms,
          from.millisecondsSinceEpoch,
          to.millisecondsSinceEpoch
        )))
          EpgProgram(
              channelId: r.channelId,
              title: r.title,
              description: r.description,
              start: DateTime.fromMillisecondsSinceEpoch(r.startMs),
              stop: DateTime.fromMillisecondsSinceEpoch(r.stopMs))
      ];

  @override
  Future<double?> guideCoverageAt(DateTime at) async => null;
}

/// PWHL (owner, 2026-12-23). test/fixtures/pwhl.json = ESPN's answers of that
/// day, trimmed; the guide lines are those of the public Canadian and US
/// guides the same week.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final league = sportsLeagueById('hockey.pwhl')!;
  final espn = jsonDecode(File('test/fixtures/pwhl.json').readAsStringSync())
      as Map<String, dynamic>;
  List<SportsGame> games(String key) =>
      parseEspnScoreboard((jsonEncode(espn[key]), league));

  group('the feed', () {
    test('sits in the League bank under Hockey, off until it is added', () {
      expect(kSportsLeagueBank, contains(league));
      expect(league.region, 'Hockey');
      expect(league.sport, 'hockey');
      expect(kDefaultSportsLeagueIds, isNot(contains(league.id)));
    });

    test('results and games to come, with their teams', () {
      final done = games('finals');
      final torNy = done.singleWhere((g) => g.home.abbreviation == 'TOR');
      expect(torNy.state, GameState.post);
      expect(torNy.away.name, 'New York Sirens');
      expect((torNy.home.score, torNy.away.score), ('4', '2'));
      expect(torNy.home.record, '2-1-1-1');
      expect(torNy.home.logoUrl, contains('/pwhl/'));
      final next = games('tonight');
      expect(next.map((g) => g.state).toSet(), {GameState.pre});
      expect(next.map((g) => '${g.first.shortName} at ${g.second.shortName}'),
          ['Clutch at Charge', 'Fleet at Torrent']);
    });

    test('every card has two colours ESPN does not send', () {
      expect(jsonEncode(espn['tonight']), isNot(contains('"color"')));
      for (final g in [...games('finals'), ...games('tonight')]) {
        expect(TeamCardColors.of(g), isNotNull, reason: g.home.name);
      }
      expect(PwhlTeam.byId, hasLength(12));
      // Any pair of teams looks different.
      final teams = [
        for (final MapEntry(key: id, value: t) in PwhlTeam.byId.entries)
          SportsTeam(
              id: id,
              name: id,
              shortName: id,
              abbreviation: '',
              color: t.color,
              altColor: t.altColor)
      ];
      for (final a in teams) {
        for (final b in teams) {
          if (a.id == b.id) continue;
          final c = TeamCardColors.of(SportsGame(
              id: 'x',
              league: league,
              start: DateTime.utc(2026),
              state: GameState.pre,
              statusText: '',
              home: a,
              away: b))!;
          expect(TeamCardColors.distance(c.away, c.home),
              greaterThanOrEqualTo(TeamCardColors.similar),
              reason: '${a.id} ${b.id}');
        }
      }
    });

    test('a team id of another league keeps its own look', () {
      expect(
          PwhlTeam.ofJson({
            'id': '135279',
            'logo': 'https://a.espncdn.com/i/teamlogos/soccer/500/135279.png'
          }),
          isNull);
    });

    test('the table: both conferences by points, overtime wins apart', () {
      final table = parseEspnStandings((jsonEncode(espn['standings']), league));
      expect(table.groups.map((g) => g.name),
          ['Eastern Conference', 'Western Conference']);
      final east = table.groups.first.rows;
      expect(east.first.team.name, 'Boston Fleet');
      final points = [for (final r in east) int.parse(r.stat('points'))];
      expect(points, [...points]..sort((a, b) => b.compareTo(a)));
      for (final column in sportsStandingColumns(league)) {
        expect(east.first.stat(column.stat), isNotEmpty, reason: column.label);
      }
      expect(sportsStandingColumns(league).map((c) => c.label),
          containsAllInOrder(['W', 'OTW', 'OTL', 'L', 'PTS']));
      expect(
          sportsStandingColumns(sportsLeagueById('nhl')!).map((c) => c.label),
          isNot(contains('OTW')));
    });

    test('its overtime columns speak the languages that name them', () {
      for (final strings in [kFr, kEs, kIt, kPt, kDe, kEl, kPl, kUk]) {
        expect(strings['OTW'], isNotNull);
        expect(strings['OTW'], isNot(strings['OTL']));
      }
    });

    test('a team\'s season (My Teams), with the opponents\' colours', () {
      final s =
          parseEspnTeamSchedule(([jsonEncode(espn['schedule'])], league))!;
      expect(s.team.name, 'Boston Fleet');
      expect(s.team.color, '153f36');
      expect(s.games, hasLength(4));
      for (final g in s.games) {
        expect(g.home.color, isNotNull);
        expect(g.away.color, isNotNull);
      }
    });
  });

  group('its channels', () {
    late StorageService storage;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      storage = StorageService();
      await storage.init();
    });

    Channel ch(String id, String name, [String group = 'CA | SPORTS']) =>
        Channel(
            id: 'p::$id',
            rawId: id,
            playlistId: 'p',
            name: name,
            group: group,
            url: 'http://x/$id.ts');

    // 7 p.m. Eastern, years ahead: a past game leaves the guide scan.
    final faceOff = DateTime.utc(2046, 12, 24);

    SportsGame play(String leagueId, String home, String away,
        {DateTime? start}) {
      final l = sportsLeagueById(leagueId)!;
      SportsTeam side(String name) {
        final (id, code, nick) = switch (name) {
          'Ottawa Charge' => ('135280', 'OTT', 'Charge'),
          'Detroit Clutch' => ('135287', 'DET', 'Clutch'),
          'Seattle Torrent' => ('135288', 'SEA', 'Torrent'),
          'Boston Fleet' => ('135279', 'BOS', 'Fleet'),
          'New York Sirens' => ('135283', 'NY', 'Sirens'),
          'Toronto Sceptres' => ('135285', 'TOR', 'Sceptres'),
          'Montréal Victoire' => ('135282', 'MTL', 'Victoire'),
          'Hamilton Havoc' => ('135289', 'HAM', 'Havoc'),
          'Ottawa Senators' => ('14', 'OTT', 'Senators'),
          'Detroit Red Wings' => ('5', 'DET', 'Red Wings'),
          _ => throw ArgumentError(name),
        };
        return SportsTeam(
            id: id, name: name, shortName: nick, abbreviation: code);
      }

      return SportsGame(
          id: '$leagueId $home',
          league: l,
          start: start ?? faceOff,
          state: GameState.pre,
          statusText: '',
          home: side(home),
          away: side(away));
    }

    Future<Map<SportsGame, List<String>>> match(
        List<SportsGame> games, List<Channel> channels,
        [Map<String, (String, String?)> guide = const {}]) async {
      final epg = _Guide(storage, [
        for (final MapEntry(key: id, value: (title, text)) in guide.entries)
          (
            channelId: id,
            startMs: faceOff.millisecondsSinceEpoch,
            stopMs:
                faceOff.add(const Duration(hours: 3)).millisecondsSinceEpoch,
            title: title,
            // Kept for cue titles only.
            description: EpgDatabase.sportsCues
                    .any((c) => title.toLowerCase().contains(c))
                ? text
                : null,
            image: null,
          )
      ]);
      addTearDown(epg.dispose);
      final matcher = SportsChannelMatcher(epg);
      await matcher.prepare(channels);
      final out =
          await matcher.matchDay(games, SportsChannelPicks.load(storage));
      return {
        for (final g in games)
          g: [
            for (final m in out[SportsChannelPicks.eventKey(g)] ??
                const <ChannelMatch>[])
              m.channel.rawId
          ]
      };
    }

    test('"PWHL Hockey" / "Hockey LPHF" without the teams', () async {
      final g = play('hockey.pwhl', 'Ottawa Charge', 'Detroit Clutch');
      final found = await match([
        g
      ], [
        ch('tsn5', 'CA: TSN 5'),
        ch('cbaft', 'CAFR: ICI Radio-Canada'),
        ch('nesn', 'US: NESN'),
        ch('sn', 'CA: Sportsnet East'),
      ], {
        'tsn5': (
          'Live: PWHL Hockey',
          'From the Canadian Tire Centre in Kanata, Ontario.'
        ),
        'cbaft': ('Hockey LPHF', null),
        'nesn': (
          'PWHL Hockey',
          "Ice hockey action from the women's pro league based in North America."
        ),
        'sn': ('NHL Hockey', 'Detroit Red Wings at Ottawa Senators.'),
      });
      expect(found[g], unorderedEquals(['tsn5', 'cbaft', 'nesn']));
      expect(found[g]!.first, 'tsn5', reason: 'its arena names it');
    });

    test('two games at once: the arena or the team says which', () async {
      final ott = play('hockey.pwhl', 'Ottawa Charge', 'Detroit Clutch');
      final sea = play('hockey.pwhl', 'Seattle Torrent', 'Boston Fleet');
      final ny = play('hockey.pwhl', 'New York Sirens', 'Toronto Sceptres');
      final found = await match([
        ott,
        sea,
        ny
      ], [
        ch('tsn5', 'CA: TSN 5'),
        ch('snp', 'US: SportsNet Pittsburgh'),
        ch('msg', 'US: MSG 2'),
        ch('any', 'US: NESN'),
        ch('teams', 'US: ION'),
      ], {
        'tsn5': (
          'Live: PWHL Hockey',
          'From the Canadian Tire Centre in Kanata, Ontario.'
        ),
        'snp': ('PWHL Hockey', 'From Climate Pledge Arena in Seattle.'),
        'msg': (
          'Live: PWHL Hockey',
          'Watch the PWHL on MSG with New York Sirens action.'
        ),
        'any': ('PWHL Hockey', "The women's pro league."),
        'teams': ('PWHL Hockey: Boston at Seattle', null),
      });
      expect(found[ott], unorderedEquals(['tsn5', 'any']));
      expect(found[sea], unorderedEquals(['teams', 'snp', 'any']));
      expect(found[ny], unorderedEquals(['msg', 'any']));
      expect(found[sea]!.last, 'any');
    });

    test('event channels by nickname, by city, by code', () async {
      final g = play('hockey.pwhl', 'Ottawa Charge', 'Detroit Clutch');
      final found = await match([
        g
      ], [
        ch('nick', 'PWHL 01: Detroit Clutch @ Ottawa Charge', 'Live | PWHL'),
        ch('city', 'PWHL 02: Detroit @ Ottawa', 'Live | PWHL'),
        ch('french', 'LPHF: Clutch de Detroit c. Charge d\'Ottawa'),
        ch('other', 'PWHL 03: Boston @ Seattle', 'Live | PWHL'),
        ch('nba', 'NBA 02: Detroit @ Ottawa', 'Live | NBA'),
        ch('nhl', 'NHL 07: Detroit @ Ottawa', 'Live | NHL'),
        ch('team', 'US - PWHL - OTTAWA CHARGE FHD'),
      ]);
      expect(found[g], unorderedEquals(['nick', 'city', 'french', 'team']));
    });

    test('the NHL and the PWHL share codes, never channels', () async {
      final women = play('hockey.pwhl', 'Ottawa Charge', 'Detroit Clutch');
      final men = play('nhl', 'Ottawa Senators', 'Detroit Red Wings');
      const at = '7pm';
      final channels = [
        ch('n1', 'NHL 07: $at DET @ OTT', 'Live | NHL'),
        ch('n2', 'B07: $at DET @ OTT', 'Hockey'),
        ch('w1', 'PWHL 02: $at DET @ OTT', 'Live | Hockey'),
        ch('w2', 'B02: $at DET @ OTT', 'Live | PWHL'),
        ch('g1', 'CA: TSN 1'),
        ch('g2', 'CA: TSN 2'),
      ];
      final found = await match(
          [women, men],
          channels,
          {
            'g1': ('PWHL: DET @ OTT', null),
            'g2': ('NHL: DET @ OTT', null),
          });
      expect(found[women], unorderedEquals(['w1', 'w2', 'g1']));
      expect(found[men], unorderedEquals(['n1', 'n2', 'g2']));
    });

    test('My Channels: hockey, and the league', () {
      final l = SportsChannelLibrary(const []);
      for (final name in ['PWHL 01 | Fleet @ Torrent', 'LPHF 2']) {
        final tags = l.tagsFor(ch('x', name, 'Live'));
        expect(tags['Sport'], contains('hockey'), reason: name);
        expect(tags['League'], [league.id], reason: name);
      }
    });
  });
}
