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

/// Behind another app, the TV home screen's game rows searched an unchanged
/// guide for the same games every 15 minutes, 30-50 s each time (owner's
/// Homatics, 2026-12-26): a search is asked again when the guide changed.
class _Guide extends EpgService {
  _Guide(super.storage);
  int searches = 0;
  int revision = 0;
  bool empty = false;

  @override
  int get guideRevision => revision;

  @override
  Future<List<EpgProgram>> findProgrammesByTitle(
      DateTime from, DateTime to, List<String> terms) async {
    searches++;
    return [
      if (!empty)
        EpgProgram(
            channelId: 'one',
            title: 'Rovers v United',
            start: DateTime.parse('2046-12-13T19:00Z'),
            stop: DateTime.parse('2046-12-13T21:00Z')),
    ];
  }

  @override
  Future<double?> guideCoverageAt(DateTime at) async => null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the guide is searched again only when it changed', () async {
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService();
    await storage.init();
    var now = DateTime(2046, 12, 13, 12);
    SportsChannelMatcher.debugNow = () => now;
    addTearDown(() => SportsChannelMatcher.debugNow = DateTime.now);
    final guide = _Guide(storage);
    addTearDown(guide.dispose);
    final picks = SportsChannelPicks.load(storage);
    final matcher = SportsChannelMatcher(guide);
    await matcher.prepare([
      Channel(
          id: 'p::one',
          rawId: 'one',
          playlistId: 'p',
          name: 'Channel One',
          group: 'Sports',
          url: 'http://x/one.ts')
    ]);
    SportsTeam team(String id, String name) =>
        SportsTeam(id: id, name: name, shortName: name, abbreviation: '');
    final game = SportsGame(
        id: 'g',
        league: sportsLeagueById('eng.1')!,
        start: DateTime.parse('2046-12-13T19:00Z'),
        state: GameState.pre,
        statusText: '',
        home: team('h', 'Rovers'),
        away: team('a', 'United'),
        broadcasts: const []);
    Future<int> found() async =>
        (await matcher.matchDay([game], picks)).values.single.length;

    expect(await found(), 1);
    expect(guide.searches, 1);
    // Every poll and every row of the next hours: the same answer.
    for (var i = 0; i < 12; i++) {
      now = now.add(const Duration(minutes: 20));
      expect(await found(), 1);
    }
    expect(guide.searches, 1);
    // An update came in.
    guide.revision++;
    expect(await found(), 1);
    expect(guide.searches, 2);
    // Six hours at most.
    now = now.add(const Duration(hours: 7));
    await found();
    expect(guide.searches, 3);

    // Nothing found (or the search failed): 15 minutes, as before.
    guide
      ..revision += 1
      ..empty = true;
    expect(await found(), 0);
    expect(guide.searches, 4);
    now = now.add(const Duration(minutes: 10));
    await found();
    expect(guide.searches, 4);
    now = now.add(const Duration(minutes: 10));
    guide.empty = false;
    expect(await found(), 1);
    expect(guide.searches, 5);
  });
}
