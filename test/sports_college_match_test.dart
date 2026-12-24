import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/epg_program.dart';
import 'package:nox_iptv/models/sports.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/sports_channel_matcher.dart';
import 'package:nox_iptv/services/sports_service.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Kal-el23 (Discord, 2026-12-23): "there are times when I have to keep
/// prompting [ChatGPT] to find and match the remaining games". ESPN+ event
/// channels name the schools ("Jackson State vs. Saint Louis"); the matcher
/// only knew "Jackson St" and "Jackson State Tigers".
class _Guide extends EpgService {
  _Guide(super.storage, this.programmes);
  final List<EpgProgram> programmes;
  @override
  Future<List<EpgProgram>> findProgrammesByTitle(
          DateTime from, DateTime to, List<String> terms) async =>
      programmes;
  @override
  Future<double?> guideCoverageAt(DateTime at) async => null;
}

const mens = 'basketball.mens-college-basketball';
const womens = 'basketball.womens-college-basketball';

/// (school, ESPN's short name, nickname)
typedef School = (String, String, String);

SportsGame game(
    String league, String id, School away, School home, DateTime start) {
  Map<String, Object?> side(String where, School s) => {
        'homeAway': where,
        'team': {
          'id': '$where-${s.$1}',
          'location': s.$1,
          'shortDisplayName': s.$2,
          'displayName': '${s.$1} ${s.$3}',
          'abbreviation': s.$1.substring(0, 2).toUpperCase(),
        },
      };
  return parseEspnScoreboard((
    jsonEncode({
      'events': [
        {
          'id': id,
          'date': start.toIso8601String(),
          'status': {
            'type': {'state': 'pre', 'shortDetail': ''}
          },
          'competitions': [
            {
              'competitors': [side('home', home), side('away', away)]
            }
          ],
        }
      ]
    }),
    sportsLeagueById(league)!
  )).single;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late StorageService storage;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    storage = StorageService();
    await storage.init();
  });

  Future<List<String>> matched(SportsGame g, List<String> names,
      {List<EpgProgram> guide = const []}) async {
    final matcher = SportsChannelMatcher(_Guide(storage, guide));
    await matcher.prepare([
      for (final (i, n) in names.indexed)
        Channel(
            id: 'p::$i',
            rawId: 'c$i',
            playlistId: 'p',
            name: n,
            url: 'http://x/$i',
            group: 'USA | ESPN+'),
    ]);
    final out = await matcher.matchDay([g], SportsChannelPicks.load(storage));
    return [
      for (final m
          in out[SportsChannelPicks.eventKey(g)] ?? const <ChannelMatch>[])
        m.channel.name
    ];
  }

  // 3 PM Eastern.
  final three = DateTime.utc(2026, 12, 21, 20);

  test('real ESPN+ names of Dec 21, 2026 find their games', () async {
    const rows = <(String, School, School)>[
      (
        'ESPN+ 42: UNC Asheville vs. UAB @ Dec 21 3:00PM ET',
        ('UNC Asheville', 'UNC Asheville', 'Bulldogs'),
        ('UAB', 'UAB', 'Blazers')
      ),
      (
        'ESPN+ 43: UIC vs. Missouri State @ Dec 21 3:00PM ET',
        ('UIC', 'UIC', 'Flames'),
        ('Missouri State', 'Missouri St', 'Bears')
      ),
      (
        'ESPN+ 44: Utah vs. #25 Arizona State @ Dec 21 3:00PM ET',
        ('Utah', 'Utah', 'Utes'),
        ('Arizona State', 'Arizona St', 'Sun Devils')
      ),
      (
        'ESPN+ 47: San José State vs. San Diego @ Dec 21 3:00PM ET',
        ('San José State', 'San José St', 'Spartans'),
        ('San Diego', 'San Diego', 'Toreros')
      ),
      (
        'ESPN+ 52: Northern Arizona vs. Iowa State @ Dec 21 3:00PM ET',
        ('Northern Arizona', 'N Arizona', 'Lumberjacks'),
        ('Iowa State', 'Iowa State', 'Cyclones')
      ),
    ];
    final names = [for (final r in rows) r.$1];
    for (final (n, (name, away, home)) in rows.indexed) {
      expect(await matched(game(mens, '$n', away, home, three), names), [name]);
    }
  });

  const rider = ('Rider', 'Rider', 'Broncs');
  const manhattan = ('Manhattan', 'Manhattan', 'Jaspers');

  test('the other game of the same two schools that day is not listed',
      () async {
    const names = [
      'ESPN+ 1: Manhattan vs. Rider @ Dec 21 6:00PM ET',
      'ESPN+ 2: Rider vs. Manhattan @ Dec 21 3:00PM ET',
      "ESPN+ 3: Women's Basketball: Rider vs. Manhattan",
    ];
    expect(await matched(game(mens, '1', rider, manhattan, three), names),
        [names[1]]);
    expect(
        await matched(
            game(womens, '2', manhattan, rider,
                three.add(const Duration(hours: 3))),
            names),
        [names[0], names[2]]);
  });

  test('an hour apart: the one starting on time comes first', () async {
    const names = [
      'ESPN+ 1: Manhattan vs. Rider @ Dec 21 2:00PM ET',
      'ESPN+ 22: Rider vs. Manhattan @ Dec 21 3:00PM ET',
    ];
    expect(await matched(game(mens, '1', rider, manhattan, three), names),
        [names[1], names[0]]);
  });

  test('a game without a set time (midnight Eastern) keeps its channel',
      () async {
    const name = 'ESPN+ 1: Rider vs. Manhattan @ Dec 21 7:00PM ET';
    expect(
        await matched(
            game(mens, '1', rider, manhattan, DateTime.utc(2026, 12, 21, 5)),
            const [name]),
        [name]);
  });

  test("a women's guide title is not the men's game", () async {
    EpgProgram programme(String channel, String title) => EpgProgram(
        channelId: channel,
        title: title,
        start: three,
        stop: three.add(const Duration(hours: 2)));
    final guide = [
      programme('c0', "Women's College Basketball: Rider at Manhattan"),
      programme('c1', 'College Basketball: Rider at Manhattan'),
    ];
    expect(
        await matched(
            game(mens, '1', rider, manhattan, three), const ['SNY', 'MSG'],
            guide: guide),
        ['MSG']);
  });

  test('a city alone still names no professional team', () async {
    final g = game('nba', '1', ('Boston', 'Celtics', 'Celtics'),
        ('New York', 'Knicks', 'Knicks'), three);
    expect(
        await matched(g, const [
          'ESPN+ 1: Boston vs. New York @ Dec 21 3:00PM ET',
          'NBA 01: Celtics vs. Knicks @ Dec 21 3:00PM ET',
        ]),
        ['NBA 01: Celtics vs. Knicks @ Dec 21 3:00PM ET']);
  });
}
