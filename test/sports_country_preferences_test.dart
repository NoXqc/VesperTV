import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/epg_program.dart';
import 'package:nox_iptv/models/profile_copy.dart';
import 'package:nox_iptv/models/sports.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/sports_channel_countries.dart';
import 'package:nox_iptv/services/sports_channel_library.dart';
import 'package:nox_iptv/services/sports_channel_matcher.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'handoff_sports_regression_test.dart' show channel, game;

class _Guide extends EpgService {
  _Guide(super.storage, this.programmes);
  final List<EpgProgram> programmes;
  int calls = 0;
  @override
  Future<List<EpgProgram>> findProgrammesByTitle(
      DateTime from, DateTime to, List<String> terms) async {
    calls++;
    return programmes;
  }

  @override
  Future<double?> guideCoverageAt(DateTime at) async => null;
}

EpgProgram programme(Channel channel, SportsGame game, [String? title]) =>
    EpgProgram(
        channelId: channel.rawId,
        title: title ?? '${game.home.name} vs ${game.away.name}',
        start: game.start,
        stop: game.start.add(const Duration(hours: 3)));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late StorageService storage;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    storage = StorageService();
    await storage.init();
  });

  test(
      'Canadian brands, explicit tags and ambiguous European brands are conservative',
      () {
    for (final name in [
      'TSN 1',
      'TSN+ 04',
      'Sportsnet ONE',
      'RDS 2',
      'TVA Sports 2'
    ]) {
      expect(SportsChannelCountries.infer(channel(name, name)), 'CA');
    }
    for (final name in [
      'SportsNet LA',
      'SportsNet Pittsburgh',
      'Spectrum SportsNet'
    ]) {
      expect(SportsChannelCountries.infer(channel(name, name)), 'US');
    }
    for (final name in [
      'Sky Sports Football',
      'DAZN 1',
      'beIN Sports',
      'Eurosport 1',
      'ITV 4'
    ]) {
      expect(SportsChannelCountries.infer(channel(name, name)), null);
    }
    expect(SportsChannelCountries.infer(channel('a', 'CAFR | RDS')), 'CA');
    expect(SportsChannelCountries.infer(channel('b', '[GB] Sky Sports')), 'UK');
    expect(
        SportsChannelCountries.infer(channel('c', 'FR - beIN Sports')), 'FR');
    expect(SportsChannelCountries.infer(channel('d', 'RO - RDS')), 'RO');
    final grouped = Channel(
        id: 'p::grouped',
        rawId: 'grouped',
        playlistId: 'p',
        name: 'beIN Sports 1',
        group: 'France | Sports',
        url: '');
    expect(SportsChannelCountries.infer(grouped), 'FR');
    expect(
        SportsChannelCountries.infer(channel('flag', '🇫🇷 FR | beIN Sports')),
        'FR');
    expect(
        SportsChannelCountries.infer(Channel(
            id: 'p::romanian',
            rawId: 'romanian',
            playlistId: 'p',
            name: 'RDS',
            group: 'Romania | Sports',
            url: '')),
        'RO');
  });

  test(
      'country preferences reorder existing EPG matches without changing scores or queries',
      () async {
    final g = game('one', DateTime.now().toUtc());
    final live = [
      channel('us', 'US - ESPN 4K'),
      channel('tsn', 'TSN 1 FHD'),
      channel('sn', 'Sportsnet ONE HD'),
      channel('rds', 'RDS 2 HD'),
      channel('tva', 'TVA Sports HD'),
      channel('unknown', 'Mystery Sports HD')
    ];
    final guide = _Guide(storage, [for (final c in live) programme(c, g)]);
    final matcher = SportsChannelMatcher(guide);
    await matcher.prepare(live);
    final picks = SportsChannelPicks.load(storage);
    final key = SportsChannelPicks.eventKey(g);
    final before = (await matcher.matchDay([g], picks, limit: 100))[key]!;
    expect(before.first.channel.id, 'p::us');
    final calls = guide.calls;
    await storage.setSportsPreferredCountries(['CA']);
    final after = (await matcher.matchDay([g], picks, limit: 100))[key]!;
    expect(after.take(4).map((m) => m.channel.id).toSet(),
        {'p::tsn', 'p::sn', 'p::rds', 'p::tva'});
    expect(after.map((m) => m.channel.id).toSet(),
        before.map((m) => m.channel.id).toSet());
    expect({for (final m in after) m.channel.id: (m.reason, m.score, m.detail)},
        {for (final m in before) m.channel.id: (m.reason, m.score, m.detail)});
    expect(guide.calls, calls); // same guide cache; preference needs no query
    await storage.setSportsPreferredCountries([]);
    expect(
        (await matcher.matchDay([g], picks, limit: 100))[key]!
            .map((m) => m.channel.id),
        before.map((m) => m.channel.id));
    guide.dispose();
  });

  test(
      'French football guide matches can precede UK 4K without adding a wrong-game French feed',
      () async {
    final g = SportsGame(
        id: 'football',
        league: sportsLeagueById('eng.1')!,
        start: DateTime.now().toUtc(),
        state: GameState.pre,
        statusText: '',
        home: const SportsTeam(
            id: 'ars',
            name: 'Arsenal',
            shortName: 'Arsenal',
            abbreviation: 'ARS'),
        away: const SportsTeam(
            id: 'che',
            name: 'Chelsea',
            shortName: 'Chelsea',
            abbreviation: 'CHE'));
    final uk = channel('uk', 'UK - Sky Sports 4K'),
        fr = channel('fr', 'FR - Canal+ Sport HD'),
        wrong = channel('wrong', 'FR - beIN Sports 2 HD');
    final guide = _Guide(storage, [
      programme(uk, g),
      programme(fr, g),
      programme(wrong, g, 'Liverpool vs Everton')
    ]);
    final matcher = SportsChannelMatcher(guide);
    await matcher.prepare([uk, fr, wrong]);
    await storage.setSportsPreferredCountries(['FR']);
    final result =
        (await matcher.matchDay([g], SportsChannelPicks.load(storage)))
            .values
            .single;
    expect(result.first.channel.id, fr.id);
    expect(result.map((m) => m.channel.id), isNot(contains(wrong.id)));
    expect(result.map((m) => m.channel.id), contains(uk.id));
    guide.dispose();
  });

  test(
      'a Canadian broadcaster suggestion cannot precede an EPG-confirmed US game',
      () async {
    final base = game('one', DateTime.now().toUtc());
    final g = SportsGame(
        id: base.id,
        league: base.league,
        start: base.start,
        state: base.state,
        statusText: '',
        home: base.home,
        away: base.away,
        broadcasts: ['TSN']);
    final us = channel('us', 'US - ESPN HD'), ca = channel('ca', 'TSN');
    final guide = _Guide(storage, [programme(us, g)]);
    final matcher = SportsChannelMatcher(guide);
    await matcher.prepare([us, ca]);
    await storage.setSportsPreferredCountries(['CA']);
    final result =
        (await matcher.matchDay([g], SportsChannelPicks.load(storage)))
            .values
            .single;
    expect(result.first.channel.id, us.id);
    expect(result.last.reason, MatchReason.network);
    expect(result.last.channel.id, ca.id);
    guide.dispose();
  });

  test(
      'explicit game/team picks win; quality sorts within country; absent preferences preserve fallback order',
      () async {
    await storage.setSportsPreferredCountries(['CA']);
    final picks = SportsChannelPicks.load(storage);
    final live = [
      channel('us', 'US - ESPN 4K'),
      channel('hd', 'TSN 1 HD'),
      channel('4k', 'TSN 2 4K')
    ];
    final confirmed = [
      for (final c in live)
        ChannelMatch(c, MatchReason.guide, 80, gameEvidence: true)
    ];
    expect(picks.orderMatches(confirmed).map((m) => m.channel.id),
        ['p::4k', 'p::hd', 'p::us']);
    expect(
        picks
            .orderMatches([
              ChannelMatch(live.first, MatchReason.pick, 1000),
              ...confirmed.skip(1)
            ])
            .first
            .channel
            .id,
        'p::us');
    await storage.setSportsPreferredCountries(['FR']);
    expect(picks.orderMatches(confirmed), preferSportsSources(confirmed));
    await storage.setSportsPreferredCountries([]);
    await storage.setSportsPreferQuality(false);
    expect(identical(picks.orderMatches(confirmed), confirmed), true);
  });

  test(
      'manual country corrections win over inferred brands and keep unknown explicit',
      () async {
    final tsn = channel('tsn', 'TSN 1');
    final unknown = channel('unknown', 'CA - Event TV');
    await storage.setSportsPreferredCountries(['FR']);
    final store = SportsChannelLists(storage);
    store.tags[tsn.id] = {
      'Country': ['fr']
    };
    store.tags[unknown.id] = {
      'Country': ['Unknown']
    };
    await store.save();
    expect(SportsCountryPreferences.load(storage).prefers(tsn), true);
    await storage.setSportsPreferredCountries(['CA']);
    expect(SportsCountryPreferences.load(storage).prefers(tsn), false);
    expect(SportsCountryPreferences.load(storage).prefers(unknown), false);
    await storage.setSportsChannelLists('{bad data');
    expect(SportsCountryPreferences.load(storage).prefers(tsn), true);
  });

  test(
      'preferences are viewer-scoped, copyable with Sports and travel in backup/transfer',
      () async {
    await storage.setSportsPreferredCountries(['CA', 'FR']);
    final payload = storage.exportForTransfer();
    expect(payload.keys.any((k) => k.contains('sports_preferred_countries')),
        true);
    expect(
        storage
            .exportForBackup()
            .keys
            .any((k) => k.contains('sports_preferred_countries')),
        true);
    await storage.copyMainToViewer('new', {ProfileCopy.sports},
        restricted: false);
    await storage.setActiveViewerId('other');
    expect(storage.getSportsPreferredCountries(), isEmpty);
    await storage.setSportsPreferredCountries(['GR']);
    await storage.setActiveViewerId('new');
    expect(storage.getSportsPreferredCountries(), ['CA', 'FR']);
    await storage.setActiveViewerId('main');
    expect(storage.getSportsPreferredCountries(), ['CA', 'FR']);
    await storage.setSportsPreferredCountries([]);
    await storage.importForTransfer(payload);
    expect(storage.getSportsPreferredCountries(), ['CA', 'FR']);
  });

  // LOG-DLKKV5 (dajokahn, SHIELD): "I just really wish that ABC would show up
  // as the top choice for a game that's on ABC and not some uk dazn channel".
  group('the listed US network', () {
    Channel at(String id, String name, String group, [String playlist = 'p']) =>
        Channel(
            id: '$playlist::$id',
            rawId: id,
            playlistId: playlist,
            name: name,
            group: group,
            url: '');
    final start = DateTime.utc(2026, 12, 26, 20, 30);
    SportsGame bowl(
            {String id = 'bowl',
            String league = 'college-football',
            List<String> broadcasts = const ['ABC'],
            DateTime? when}) =>
        SportsGame(
            id: id,
            league: sportsLeagueById(league)!,
            start: when ?? start,
            state: GameState.live,
            statusText: '',
            home: const SportsTeam(
                id: '153',
                name: 'North Carolina Tar Heels',
                shortName: 'North Carolina',
                abbreviation: 'UNC'),
            away: const SportsTeam(
                id: '356',
                name: 'Illinois Fighting Illini',
                shortName: 'Illinois',
                abbreviation: 'ILL'),
            broadcasts: broadcasts);
    final dazn = at(
        'dazn',
        '(UK) (Dazn 036) | NCAA Football | Mayo Bowl: Illinois vs. North Carolina (2026-12-26 20:30:00)',
        'Sports | DAZN UK');
    final event = at(
        'event',
        'NCAAF 05: Illinois vs. North Carolina @ 26 Dec 03:30 PM ET',
        'US | NCAAF');
    final abc = at('abc', 'ABC', 'US | Entertainment');
    final memphis = at('watn', 'TN | Memphis | ABC 24 WATN', 'US | Local ABC');
    final houston =
        at('ktrk', 'TX | Houston | ABC 13 KTRK FHD', 'US | Local ABC');
    final viewer = [dazn, event, abc, memphis, houston];

    Future<List<ChannelMatch>> found(
        List<Channel> live, List<String> countries,
        {String title = 'College Football: Illinois vs North Carolina',
        Set<String>? listed,
        SportsGame? g,
        List<SportsGame> others = const [],
        String? playlist,
        bool guide = true}) async {
      final it = g ?? bowl();
      final epg = _Guide(storage, [
        for (final c in live)
          if (listed?.contains(c.rawId) ??
              (c.rawId != 'dazn' && c.rawId != 'event'))
            programme(c, it, title)
      ]);
      final matcher = SportsChannelMatcher(epg);
      await matcher.prepare(live);
      await storage.setSportsPreferredCountries(countries);
      await storage.setSportsPreferredPlaylist(playlist);
      final out = await matcher.matchDay(
          [it, ...others], SportsChannelPicks.load(storage),
          limit: 100, guide: guide);
      epg.dispose();
      return out[SportsChannelPicks.eventKey(it)]!;
    }

    List<String> ids(List<ChannelMatch> list) =>
        [for (final m in list) m.channel.rawId];

    test('goes first once the United States is chosen, alone or not', () async {
      for (final countries in [
        ['US'],
        ['US', 'UK'],
        ['US', 'CA', 'UK'],
      ]) {
        expect(ids(await found(viewer, countries)).first, 'abc',
            reason: '$countries');
        // The guide only says what sport it is: the schedule's word counts.
        final guess =
            await found(viewer, countries, title: 'College Football');
        expect(ids(guess).first, 'abc', reason: '$countries, no teams');
        expect(guess.first.reason, MatchReason.network);
        // V-Pulse's first answer, before the guide is read.
        expect(ids(await found(viewer, countries, guide: false)).first, 'abc',
            reason: '$countries, names only');
      }
    });

    test('changes nothing else: same channels, scores, and order without it',
        () async {
      final before = await found(viewer, []);
      final after = await found(viewer, ['US', 'UK']);
      // Houston's FHD first (the better picture), then the name feeds.
      expect(ids(before), ['ktrk', 'dazn', 'event', 'abc', 'watn']);
      expect({
        for (final m in after) m.channel.rawId: (m.reason, m.score, m.detail)
      }, {
        for (final m in before) m.channel.rawId: (m.reason, m.score, m.detail)
      });
      for (final countries in [
        ['UK'],
        ['UK', 'CA'],
      ]) {
        expect(ids(await found(viewer, countries)),
            ['dazn', 'ktrk', 'event', 'abc', 'watn'],
            reason: '$countries');
      }
    });

    test('the viewer\'s own pick stays first', () async {
      final g = bowl();
      await SportsChannelPicks.load(storage).pickForGame(g, dazn.id);
      expect(ids(await found(viewer, ['US'], g: g)).take(2), ['dazn', 'abc']);
    });

    test('4K, another confirmed channel and the playlist keep their places',
        () async {
      final event4k = at('event4k',
          'US | 4K EVENT 1: Illinois vs. North Carolina', 'US | Events');
      expect(
          ids(await found([...viewer, event4k], ['US'],
                  listed: {'abc', 'watn', 'ktrk'}))
              .take(2),
          ['event4k', 'abc']);
      await storage.setSportsPreferQuality(false);
      expect(
          ids(await found([...viewer, event4k], ['US'],
                  listed: {'abc', 'watn', 'ktrk'}))
              .first,
          'abc');
      await storage.setSportsPreferQuality(true);
      // Canada and the US chosen: TSN in FHD led over ABC, and still does.
      final tsn = at('tsn', 'TSN 1 FHD', 'Canada');
      expect(ids(await found([tsn, abc, dazn], ['US', 'CA'])).take(2),
          ['tsn', 'abc']);
      // Another regional broadcast the guide confirms isn't ABC's to pass.
      final msg = at('msg', 'US | MSG FHD', 'US | Sports');
      expect(ids(await found([msg, abc, event], ['US'])),
          ['msg', 'abc', 'event']);
      final mine = at('mine', 'NCAAF 01: Illinois vs. North Carolina',
          'US | NCAAF', 'q');
      expect(
          ids(await found([...viewer, mine], ['US'],
                  playlist: 'q', listed: {'abc'}))
              .take(2),
          ['mine', 'abc']);
    });

    test('a guess only when that network can\'t be on another game', () async {
      const plain = 'Football';
      final cbs = at('cbs', 'CBS', 'US | Entertainment');
      final nfl = bowl(league: 'nfl', broadcasts: ['CBS']);
      // NFL Sundays: CBS has a game per region.
      expect(ids(await found([dazn, cbs], ['US'], g: nfl, title: plain)),
          ['dazn', 'cbs']);
      // Its own guide names this one: sure.
      expect(ids(await found([dazn, cbs], ['US'], g: nfl)), ['cbs', 'dazn']);
      final same = bowl(id: 'two', when: start.add(const Duration(hours: 1)));
      final later = bowl(id: 'two', when: start.add(const Duration(hours: 4)));
      expect(
          ids(await found([dazn, abc], ['US'], title: plain, others: [same])),
          ['dazn', 'abc']);
      expect(
          ids(await found([dazn, abc], ['US'], title: plain, others: [later])),
          ['abc', 'dazn']);
      // A regional network has several feeds: only with the guide's word.
      final nesn = at('nesn', 'US | NESN', 'US | Sports');
      final regional = bowl(broadcasts: ['NESN']);
      expect(ids(await found([dazn, nesn], ['US'], g: regional, title: plain)),
          ['dazn', 'nesn']);
      expect(
          ids(await found([dazn, nesn], ['US', 'UK'], g: regional)).first,
          'nesn');
    });

    test('another country\'s ABC is not it', () async {
      final au = at('au', 'ABC', 'Australia | Entertainment');
      final unknown = at('unknown', 'ABC', 'Entertainment');
      for (final c in [au, unknown]) {
        expect(ids(await found([dazn, c], ['US'], title: 'College Football')),
            ['dazn', c.rawId]);
      }
    });

    test('a US state is not a country', () async {
      final states = {
        'CA | Los Angeles | ABC 7 KABC': 'US',
        'DE | Wilmington | ABC 6 WPVI': 'US',
        'AL | Birmingham | ABC 33/40': 'US',
        'AR | Little Rock | KATV': 'US',
        'MT | Billings | CBS 2 KTVQ': 'US',
        // Kept in a US group, still Canadian.
        'CA | TSN 1': 'CA',
        'CA | CBC Toronto': 'CA',
        'CA: Sportsnet ONE': 'CA',
        'CA | ABC HD': 'CA',
        'CA | Sportsnet | West': 'CA',
      };
      for (final MapEntry(key: name, value: country) in states.entries) {
        expect(SportsChannelCountries.infer(at('x', name, 'US | Local')),
            country,
            reason: name);
      }
      expect(
          SportsChannelCountries.infer(
              at('x', 'DE | ABC Sport', 'Germany | Sports')),
          'DE');
      expect(
          SportsChannelCountries.infer(
              at('x', 'CA | ABC Spark', 'Canada | Entertainment')),
          'CA');
      final wbma = at('wbma', 'AL | Birmingham | ABC 33 WBMA', 'US | Local ABC');
      final list = await found([dazn, event, wbma, abc], ['US']);
      expect(ids(list), ['abc', 'event', 'wbma', 'dazn']);
      expect(list.firstWhere((m) => m.channel.rawId == 'wbma').score, 80);
    });
  });
}
