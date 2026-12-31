// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/epg_program.dart';
import 'package:nox_iptv/models/sports.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/sports_channel_matcher.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// GitHub #80 (LOG-JLSX2N, 2026-12-27): a Test match on since Christmas Day
/// moved the whole day's guide search to its first day, so India v Sri Lanka
/// had only the channel playing and "Also on" stayed empty.
class _Guide extends EpgService {
  _Guide(super.storage, this.programmes);
  final List<EpgProgram> programmes;
  final asked = <(DateTime, DateTime)>[];

  /// Like the guide database: the titles holding a term, in that time.
  @override
  Future<List<EpgProgram>> findProgrammesByTitle(
      DateTime from, DateTime to, List<String> terms) async {
    asked.add((from, to));
    return [
      for (final p in programmes)
        if (p.stop.isAfter(from) &&
            p.start.isBefore(to) &&
            terms.any(p.title.toLowerCase().contains))
          p
    ];
  }

  @override
  Future<double?> guideCoverageAt(DateTime at) async => null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late StorageService storage;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    storage = StorageService();
    await storage.init();
  });

  final now = DateTime.now().toUtc();
  Channel ch(String id, String name) => Channel(
      id: 'p::$id',
      rawId: id,
      playlistId: 'p',
      name: name,
      group: 'Sports',
      url: 'http://x/$id.ts');
  SportsTeam team(String name) => SportsTeam(
      id: name,
      name: name,
      shortName: name,
      abbreviation: name.substring(0, 3).toUpperCase());
  SportsGame game(String id, String home, String away, DateTime start,
          {String league = 'cricket.international',
          GameState state = GameState.pre,
          DateTime? lastDay,
          DateTime? end}) =>
      SportsGame(
          id: id,
          league: sportsLeagueById(league)!,
          start: start,
          state: state,
          statusText: '',
          home: team(home),
          away: team(away),
          lastDay: lastDay,
          end: end);
  EpgProgram on(String channel, String title, Duration from, Duration to) =>
      EpgProgram(
          channelId: channel,
          title: title,
          start: now.add(from),
          stop: now.add(to));

  final test1 = game(
      'test', 'Australia', 'England', now.subtract(const Duration(hours: 60)),
      state: GameState.live, lastDay: now.add(const Duration(hours: 48)));
  final tonight =
      game('t20', 'India', 'Sri Lanka', now.add(const Duration(hours: 1)));
  final channels = [
    ch('ppv', 'PPV 15 | India vs Sri Lanka'),
    ch('star', 'Star Sports 1'),
    ch('fox', 'Fox Cricket'),
    ch('old', 'Willow'),
  ];
  final guide = [
    on('star', 'Live Cricket: India v Sri Lanka', const Duration(hours: 1),
        const Duration(hours: 5)),
    // Day three's play, on since seven hours ago.
    on('fox', 'Cricket: Australia v England, Day 3', const Duration(hours: -7),
        const Duration(hours: 1)),
    on('old', 'Cricket: Australia v England, Day 3', const Duration(hours: -8),
        const Duration(hours: -1)),
  ];

  Future<Map<String, Set<String>>> match(List<SportsGame> games,
      {List<EpgProgram>? programmes, List<Channel>? live}) async {
    final matcher = SportsChannelMatcher(_Guide(storage, programmes ?? guide));
    await matcher.prepare(live ?? channels);
    final out = await matcher.matchDay(games, SportsChannelPicks.load(storage));
    return {
      for (final g in games)
        g.id: {
          for (final m in out[SportsChannelPicks.eventKey(g)]!) m.channel.rawId
        }
    };
  }

  test('a Test on since days ago leaves tonight\'s game its guide channels',
      () async {
    expect((await match([tonight]))['t20'], {'ppv', 'star'});
    expect((await match([test1, tonight]))['t20'], {'ppv', 'star'});
  });

  test('its own play today is found, this morning\'s ended one is not',
      () async {
    expect((await match([test1, tonight]))['test'], {'fox'});
    expect((await match([test1]))['test'], {'fox'});
  });

  test('a Test\'s channel named after today\'s date counts', () async {
    final today = '${now.day.toString().padLeft(2, '0')}-'
        '${now.month.toString().padLeft(2, '0')}-${now.year}';
    final found = await match([test1],
        programmes: const [],
        live: [ch('day3', 'CRICKET 1 | Australia vs England | $today')]);
    expect(found['test'], {'day3'});
  });

  test('with a Test or a golf week on, tomorrow evening\'s games stay in',
      () async {
    final tomorrow =
        game('late', 'India', 'Sri Lanka', now.add(const Duration(hours: 40)));
    final programmes = [
      on('star', 'Live Cricket: India v Sri Lanka', const Duration(hours: 40),
          const Duration(hours: 44)),
    ];
    final golf = game(
        'golf', 'Field', 'Leader', now.subtract(const Duration(hours: 50)),
        league: 'golf.pga',
        state: GameState.live,
        end: now.add(const Duration(hours: 20)));
    expect((await match([test1, tomorrow], programmes: programmes))['late'],
        contains('star'));
    expect((await match([golf, tomorrow], programmes: programmes))['late'],
        contains('star'));
  });

  test('a game the feed left live for days doesn\'t move the search', () async {
    final stuck = game(
        'stuck', 'Kenya', 'Nepal', now.subtract(const Duration(hours: 70)),
        state: GameState.live);
    expect((await match([stuck, tonight]))['t20'], {'ppv', 'star'});
  });

  group('the playing channel\'s game', () {
    ChannelMatch m(String name, {bool sure = true}) => ChannelMatch(
        ch(name, name), sure ? MatchReason.guide : MatchReason.network, 50,
        gameEvidence: sure);
    final many = [
      for (var i = 1; i <= 8; i++) m('US: Station $i HD', sure: i > 4),
      m('US: Ninth HD'),
      m('US: Guess HD', sure: false),
      m('US: Station 1 FHD', sure: false),
    ];

    test('the cards\' channels, their copies, then only confirmed ones', () {
      expect([
        for (final x in cardsAndConfirmed(many)) x.channel.name
      ], [
        for (var i = 1; i <= 8; i++) 'US: Station $i HD',
        'US: Ninth HD',
        'US: Station 1 FHD',
      ]);
      expect(cardsAndConfirmed(many.take(8).toList()), many.take(8));
    });

    test('a channel picked from More sources belongs to its game', () {
      SportsGame? of(String name) => gameOnChannel(ch(name, name), [
            tonight
          ], {
            SportsChannelPicks.eventKey(tonight): cardsAndConfirmed(many),
          })?.game;
      expect(of('US: Ninth HD'), tonight);
      expect(of('US: Guess HD'), isNull, reason: 'a network guess only');
    });
  });
}
