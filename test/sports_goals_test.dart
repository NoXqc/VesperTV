import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/sports.dart';
import 'package:nox_iptv/services/sports_service.dart';

Map<String, dynamic> _play(String type, bool scoring,
        {String? scorer,
        List<String> assists = const [],
        int a = 0,
        int h = 0}) =>
    {
      'type': {'abbreviation': type, 'text': type},
      'scoringPlay': scoring,
      'period': {'displayValue': '2nd'},
      'clock': {'displayValue': '13:14'},
      'team': {'id': '13'},
      'awayScore': a,
      'homeScore': h,
      'participants': [
        if (scorer != null)
          {
            'type': 'scorer',
            'athlete': {'shortName': scorer}
          },
        for (final x in assists)
          {
            'type': 'assister',
            'athlete': {'shortName': x}
          },
      ],
    };

void main() {
  test('hockey: every goal from plays, with assists and running score', () {
    final body = jsonEncode({
      'plays': [
        _play('faceoff', false),
        _play('goal', true,
            scorer: 'S. Durzi', assists: ['P. Dorofeyev', 'T. Kartye'], h: 1),
        _play('shot', false),
        _play('goal', true, scorer: 'O. Bjorkstrand', h: 4),
        // A basketball basket is a scoring play too, but not a goal.
        _play('jumpshot', true, scorer: 'X. Hoop', h: 6),
      ],
    });
    final s = parseEspnSummary((body, '13', '25'));
    expect(s.goals.map((g) => g.scorer), ['S. Durzi', 'O. Bjorkstrand']);
    final first = s.goals.first;
    expect(first.period, '2nd');
    expect(first.minute, '13:14');
    expect(first.assists, ['P. Dorofeyev', 'T. Kartye']);
    expect(first.score, '0-1');
    expect(first.teamId, '13');
    expect(s.goals.last.assists, isEmpty); // unassisted
  });

  test('football: touchdowns and field goals for the goals alert', () {
    Map<String, dynamic> score(String type, String text, String team, int q,
            String clock, int a, int h) =>
        {
          'type': {'text': type},
          'text': text,
          'team': {'id': team},
          'period': {'number': q},
          'clock': {'displayValue': clock},
          'awayScore': a,
          'homeScore': h,
        };
    final body = jsonEncode({
      'scoringPlays': [
        score('Field Goal Good', 'Ryan Fitzgerald 39 Yd Field Goal ', '29', 1,
            '11:43', 3, 0),
        score(
            'Passing Touchdown',
            'Tucker Kraft 12 Yd pass from Jordan Love (Trey Smack PAT Failed)',
            '9',
            1,
            '5:08',
            3,
            6),
        score('Safety', 'Team safety', '29', 2, '9:00', 5, 6),
        score('Rushing Touchdown', 'Josh Jacobs 1 Yd Rush (Trey Smack Kick)',
            '9', 5, '6:33', 5, 13),
      ],
    });
    final plays = parseEspnSummary((body, '9', '29')).scoringPlays;
    expect(plays.map((p) => p.scorer),
        ['FG: Ryan Fitzgerald', 'TD: Tucker Kraft', 'TD: Josh Jacobs']);
    expect(plays[1].period, 'Q1');
    expect(plays[1].minute, '5:08');
    expect(plays.last.period, 'OT');
    expect(plays.last.score, '5-13');
    expect(plays.last.teamId, '9');
  });

  // The goals alert's Player photos (shapes from ESPN's answers, 2026-12).
  group('the players on a goal', () {
    Map<String, dynamic> athlete(int id, String name, {String? sport}) => {
          'id': '$id',
          'displayName': name,
          'shortName': '${name[0]}. ${name.split(' ').last}',
          if (sport != null)
            'headshot': {
              'href':
                  'https://a.espncdn.com/i/headshots/$sport/players/full/$id.png'
            },
        };
    String small(String sport, int id) =>
        'https://a.espncdn.com/combiner/i?img=/i/headshots/$sport/players/'
        'full/$id.png&w=280&h=204';

    test('hockey: the scorer first, then the assists, with photos', () {
      final s = parseEspnSummary((
        jsonEncode({
          'plays': [
            {
              'type': {'abbreviation': 'goal'},
              'scoringPlay': true,
              'team': {'id': '10'},
              'participants': [
                {
                  'type': 'assister',
                  'athlete': athlete(4233594, 'Nick Suzuki', sport: 'nhl')
                },
                {
                  'type': 'scorer',
                  'athlete': athlete(4565236, 'Cole Caufield', sport: 'nhl')
                },
                {'type': 'assister', 'athlete': athlete(1, 'New Guy')},
              ],
            }
          ],
        }),
        '10',
        '21'
      ));
      final players = s.goals.single.players;
      expect(players.map((p) => (p.role, p.name, p.pictureUrl)), [
        (GoalRole.goal, 'Cole Caufield', small('nhl', 4565236)),
        (GoalRole.assist, 'Nick Suzuki', small('nhl', 4233594)),
        (GoalRole.assist, 'New Guy', null),
      ]);
    });

    test('soccer: shirts from the line-ups, an assist only when it says so',
        () {
      Map<String, dynamic> goal(String type, String text, List<Map> who) => {
            'scoringPlay': true,
            'type': {'text': type},
            'text': text,
            'team': {'id': '337'},
            'participants': [
              for (final w in who) {'athlete': w}
            ],
          };
      Map<String, dynamic> shirt(Map<String, dynamic> a) => {
            'athlete': {
              ...a,
              'jerseyImages': [
                {'href': 'https://stitcher.espn.com/${a['id']}.png'}
              ],
            }
          };
      final ouattara = athlete(1, 'Dango Ouattara');
      final thiago = athlete(2, 'Igor Thiago', sport: 'soccer');
      final s = parseEspnSummary((
        jsonEncode({
          'rosters': [
            {
              'roster': [shirt(ouattara), shirt(thiago)]
            }
          ],
          'keyEvents': [
            goal('Goal', 'Goal! Assisted by Igor Thiago.', [
              {'id': '1', 'displayName': 'Dango Ouattara'},
              {'id': '2', 'displayName': 'Igor Thiago'},
            ]),
            goal('Goal - Free-kick', 'Goal! From a free kick.', [
              {'id': '1', 'displayName': 'Dango Ouattara'},
              {'id': '2', 'displayName': 'Igor Thiago'},
            ]),
            goal('Own Goal', "Own Goal by Dara O'Shea, Ipswich Town.", [
              {'id': '9', 'displayName': "Dara O'Shea"},
            ]),
          ],
        }),
        '337',
        '361'
      ));
      expect(s.goals[0].players.map((p) => (p.role, p.name, p.pictureUrl)), [
        (GoalRole.goal, 'Dango Ouattara', 'https://stitcher.espn.com/1.png'),
        // A photo wins over the shirt.
        (GoalRole.assist, 'Igor Thiago', small('soccer', 2)),
      ]);
      expect(s.goals[1].players.map((p) => p.name), ['Dango Ouattara']);
      expect(s.goals[2].players.single.role, GoalRole.ownGoal);
      expect(s.goals[2].players.single.pictureUrl, isNull);
    });

    test('football: who scored and who threw, photos from the box score', () {
      Map<String, dynamic> play(String type, String text) => {
            'type': {'text': type},
            'text': text,
          };
      final s = parseEspnSummary((
        jsonEncode({
          'boxscore': {
            'players': [
              {
                'statistics': [
                  {
                    'athletes': [
                      {'athlete': athlete(7, 'Jordan Love', sport: 'nfl')},
                      {'athlete': athlete(8, 'Chris Brooks', sport: 'nfl')},
                    ]
                  }
                ]
              }
            ]
          },
          'scoringPlays': [
            play('Passing Touchdown',
                'Chris Brooks 11 Yd pass from Jordan Love (Trey Smack Kick)'),
            play('Rushing Touchdown',
                'Jordan Love 12 Yd Rush (Trey Smack Kick)'),
            play('Field Goal Good', 'Trey Smack 21 Yd Field Goal  '),
          ],
        }),
        '9',
        '15'
      ));
      expect(
          s.scoringPlays[0].players.map((p) => (p.role, p.name, p.photoUrl)), [
        (GoalRole.touchdown, 'Chris Brooks', small('nfl', 8)),
        (GoalRole.pass, 'Jordan Love', small('nfl', 7)),
      ]);
      expect(s.scoringPlays[1].players.map((p) => p.name), ['Jordan Love']);
      expect(s.scoringPlays[2].players.single.role, GoalRole.fieldGoal);
      expect(s.scoringPlays[2].players.single.photoUrl, isNull);
    });
  });
}
