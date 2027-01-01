// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nox_iptv/l10n/l10n.dart';
import 'package:nox_iptv/models/sports.dart';
import 'package:nox_iptv/screens/sports_my_teams_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/game_reminders.dart';
import 'package:nox_iptv/services/sports_follows.dart';
import 'package:nox_iptv/services/sports_service.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// My Teams read the followed league alone: on 2026-12-30 ESPN's own lists
/// had Arsenal's FA Cup game of Jan 8, Barcelona's cup game of Jan 7 and
/// Cruzeiro's six Mineiro games, and the page showed none of them.
Map<String, Object> _event(
        String id, DateTime start, String opponent, String slug, String name,
        {bool finished = false}) =>
    {
      'id': id,
      'date': start.toUtc().toIso8601String(),
      'league': {'slug': slug, 'name': name, 'abbreviation': name},
      'competitions': [
        {
          'date': start.toUtc().toIso8601String(),
          'status': {
            'type': {'state': finished ? 'post' : 'pre', 'shortDetail': ''}
          },
          'competitors': [
            {
              'homeAway': 'home',
              if (finished) 'score': '2',
              'team': {
                'id': '2022',
                'displayName': 'Cruzeiro',
                'shortDisplayName': 'Cruzeiro',
                'abbreviation': 'CRU'
              }
            },
            {
              'homeAway': 'away',
              if (finished) 'score': '1',
              'team': {
                'id': 'o$id',
                'displayName': opponent,
                'shortDisplayName': opponent,
                'abbreviation': 'OPP'
              }
            },
          ],
        }
      ],
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final serieA = sportsLeagueById('bra.1')!;
  final now = DateTime.now();

  /// ESPN between two Brazilian seasons: the list of every competition has
  /// the new season's fixtures, last season's results are the league's.
  SportsService espn(List<String> asked, {bool allFails = false}) =>
      SportsService.forTesting(MockClient((r) async {
        asked.add(r.url.path);
        final all = r.url.path.contains('/soccer/all/');
        if (all && allFails) return http.Response('', 500);
        if (!r.url.path.endsWith('/schedule')) return http.Response('{}', 200);
        final fixtures = r.url.queryParameters['fixture'] == 'true';
        final league = [
          _event('9', now.add(const Duration(days: 12)), 'Vitoria', 'bra.1',
              'Brazilian Serie A')
        ];
        return http.Response(
            jsonEncode({
              'team': {
                'id': '2022',
                'displayName': 'Cruzeiro',
                'abbreviation': 'CRU',
                'recordSummary': '22-6-10',
              },
              'events': fixtures
                  ? [
                      if (all)
                        _event('1', now.add(const Duration(days: 3)),
                            'Villa Nova', 'bra.camp.mineiro', 'Brazil Mineiro'),
                      if (all)
                        _event('2', now.add(const Duration(days: 6)), 'Remo',
                            'bra.test_cup', 'Test Cup'),
                      ...league,
                    ]
                  : all
                      ? const []
                      : [
                          _event('0', now.subtract(const Duration(days: 27)),
                              'Internacional', 'bra.1', 'Brazilian Serie A',
                              finished: true)
                        ],
            }),
            200);
      }));

  test('every competition, and the last game between two seasons', () async {
    final asked = <String>[];
    final s = (await espn(asked).teamEverywhere(serieA, '2022'))!;
    expect(s.league, serieA);
    expect(s.team.record, '22-6-10');
    expect(s.games.map((g) => g.id), ['0', '1', '2', '9']);
    expect(s.nextGame!.league.id, 'bra.camp.mineiro');
    expect(s.lastGame!.id, '0');
    expect(asked, hasLength(4));
  });

  test('ESPN refusing the whole list: the league alone, as before', () async {
    final s = (await espn([], allFails: true).teamEverywhere(serieA, '2022'))!;
    expect(s.games.map((g) => g.id), ['0', '9']);
  });

  test('other sports ask what they asked before', () async {
    final asked = <String>[];
    await espn(asked).teamEverywhere(sportsLeagueById('nhl')!, '2022');
    expect(asked, hasLength(1));
    expect(asked.single, contains('/hockey/nhl/teams/2022/schedule'));
  });

  group('reminders for every game of a club', () {
    late StorageService storage;
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      storage = StorageService();
      await storage.init();
    });

    SportsGame game(SportsLeague league, String id, String home) => SportsGame(
        id: id,
        league: league,
        start: now.add(const Duration(days: 2)).toUtc(),
        state: GameState.pre,
        statusText: '',
        home: SportsTeam(
            id: home,
            name: home,
            shortName: home,
            abbreviation: '',
            logoUrl: 'logo-$home'),
        away: const SportsTeam(
            id: 'x', name: 'X', shortName: 'X', abbreviation: '', logoUrl: 'x'),
        broadcasts: const []);

    test('its cups too, and turned off they all go', () async {
      final mineiro = game(sportsLeagueById('bra.camp.mineiro')!, 'm', '2022');
      final league = game(serieA, 'l', '2022');
      final other = game(sportsLeagueById('bra.camp.mineiro')!, 'o', '7632');
      final reminders = GameReminders(storage,
          loadSchedule: (l, id) async => SportsTeamSchedule(
              league: l, team: mineiro.home, games: [mineiro, league, other]));
      addTearDown(reminders.dispose);
      const team = FollowedTeam('bra.1', '2022');
      await reminders.setTeam(team, true);
      expect(reminders.isSet(mineiro), isTrue);
      expect(reminders.isSet(league), isTrue);
      expect(reminders.isSet(other), isFalse);
      expect(
          reminders.entries.map((e) => e.logoUrl), everyElement('logo-2022'));
      await reminders.setTeam(team, false);
      expect(reminders.entries, isEmpty);
    });

    test("not another source's team or another sport's with the same number",
        () async {
      final reminders =
          GameReminders(storage, loadSchedule: (_, __) async => null);
      addTearDown(reminders.dispose);
      await reminders.setTeam(const FollowedTeam('bra.1', '2022'), true);
      final baiano = sportsLeagueById('bra.camp.baiano')!;
      expect(baiano.sportsDbId, isNotNull);
      final a = game(baiano, 'a', '2022');
      final b = game(sportsLeagueById('nhl')!, 'b', '2022');
      reminders.reconcile([a, b]);
      expect(reminders.entries, isEmpty);
    });
  });

  testWidgets('My Teams lists the cup games and names their competition',
      (tester) async {
    L10n.code = 'en';
    tester.view.physicalSize = const Size(960, 540);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (_) async => Directory.systemTemp.path);
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService();
    await storage.init();
    final prefs = AppPreferences(storage);
    await prefs.init();
    final follows = SportsFollows.load(storage);
    await follows.follow('bra.1', '2022');
    final reminders = GameReminders(storage);
    final matched = <SportsGame>[];
    await tester.pumpWidget(MultiProvider(
        providers: [
          Provider.value(value: storage),
          ChangeNotifierProvider.value(value: prefs),
          ChangeNotifierProvider.value(value: reminders),
        ],
        child: MaterialApp(
            theme: ThemeData.dark(),
            home: SportsMyTeamsScreen(
                leagues: [serieA],
                follows: follows,
                hideScores: false,
                service: espn([]),
                matchGames: (games) async {
                  matched.addAll(games);
                  return {};
                },
                onActivate: (_, __) async {},
                onMenu: (_, __) async {}))));
    // Schedules parse on a worker isolate, outside fake test time.
    await tester.runAsync(() async {
      for (var i = 0; i < 100 && matched.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 40));
        await tester.pump();
      }
    });
    await tester.pump();
    expect(find.text('vs Villa Nova'), findsOneWidget);
    expect(find.textContaining('Campeonato Mineiro'), findsOneWidget);
    expect(find.textContaining('MINEIRO'), findsOneWidget, reason: 'next game');
    expect(find.textContaining('Test Cup'), findsOneWidget);
    expect(find.text('vs Vitoria'), findsOneWidget);
    // A league game says nothing more than before.
    expect(find.textContaining('Brasileirão'), findsNothing);
    expect(find.textContaining('W 2-1 vs Internacional'), findsOneWidget);
    expect(matched.map((g) => g.id), containsAll(['1', '2', '9']));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
