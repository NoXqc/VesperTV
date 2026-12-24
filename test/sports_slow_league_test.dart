import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nox_iptv/models/sports.dart';
import 'package:nox_iptv/services/sports_service.dart';

/// Kal-el23's leagues (LOG-TYR68L): ESPN's answered in 0.2 s and the page
/// waited 32 s for the seven TheSportsDB ones behind their rate limit.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final now = DateTime.now();
  final noon = DateTime(now.year, now.month, now.day, 12);
  final espn = jsonEncode({
    'events': [
      {
        'id': '1',
        'date': noon.toUtc().toIso8601String(),
        'status': {
          'type': {'state': 'pre', 'shortDetail': ''}
        },
        'competitions': [
          {
            'competitors': [
              for (final side in ['home', 'away'])
                {
                  'homeAway': side,
                  'team': {'id': side, 'displayName': 'Team $side'}
                }
            ]
          }
        ],
      }
    ]
  });
  String two(int n) => '$n'.padLeft(2, '0');
  final u = noon.toUtc();
  final boxing = jsonEncode({
    'events': [
      {
        'idEvent': '9',
        'strEvent': 'Smith vs Jones',
        'strTimestamp': u.toIso8601String().substring(0, 19),
        'dateEvent': '${u.year}-${two(u.month)}-${two(u.day)}',
        'strTime': '${two(u.hour)}:00:00',
      }
    ]
  });

  test('a slow TheSportsDB league does not hold up the others', () async {
    final gate = Completer<void>();
    final service = SportsService.forTesting(MockClient((r) async {
      if (r.url.host.contains('espn')) return http.Response(espn, 200);
      await gate.future;
      return http.Response(boxing, 200);
    }));
    final leagues = [
      sportsLeagueById('nba')!,
      sportsLeagueById('boxing')!,
    ];
    Future<Set<String>> load() async => {
          for (final g in await service
              .gamesForDay(leagues, now,
                  slowWait: const Duration(milliseconds: 100))
              .timeout(const Duration(seconds: 5)))
            g.league.id
        };

    expect(await load(), {'nba'});
    // Still loading: not "no games that day".
    expect(service.hasReliableSchedule(leagues[1], now), isFalse);
    gate.complete();
    await Future<void>.delayed(const Duration(milliseconds: 600));
    expect(await load(), {'nba', 'boxing'});
  });

  test('alone on the page it is waited for', () async {
    final service = SportsService.forTesting(MockClient((r) async {
      await Future<void>.delayed(const Duration(milliseconds: 250));
      return http.Response(boxing, 200);
    }));
    final games = await service.gamesForDay([sportsLeagueById('boxing')!], now,
        slowWait: const Duration(milliseconds: 50));
    expect(games, isNotEmpty);
  });
}
