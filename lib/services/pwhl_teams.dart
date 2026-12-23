// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import '../models/sports.dart';
import 'sports_text.dart';

/// What ESPN's PWHL feed leaves out: the teams' colours (every other ESPN
/// league sends them; without them the game cards stay grey) and where a
/// team plays. Guides mostly title a game "PWHL Hockey" (Radio-Canada:
/// "Hockey LPHF") and only name the arena in the description: "From the
/// Canadian Tire Centre in Kanata, Ontario." A quarter of the 2026-27 games
/// start within half an hour of another one (46 of 180, 2026-12-23), so the
/// arena is what says which game a channel shows.
class PwhlTeam {
  const PwhlTeam(this.color, this.altColor, this.places);

  /// Hex without `#`, read off the teams' logos.
  final String color, altColor;

  /// The home city and arena, as [sportsNormalize] writes them.
  final List<String> places;

  static const leagueId = 'hockey.pwhl';

  static bool isPwhl(SportsLeague league) => league.id == leagueId;

  /// By ESPN team id (hockey/pwhl/teams, 2026-12-23).
  static const byId = <String, PwhlTeam>{
    '135279': PwhlTeam('153f36', 'b3e2d8',
        [' boston ', ' lowell ', ' tsongas ', ' agganis ']),
    '135280': PwhlTeam('a51b2f', 'fdb81e',
        [' ottawa ', ' kanata ', ' canadian tire centre ', ' td place ']),
    '135281': PwhlTeam('0f447f', 'f7c233', [' vancouver ', ' pacific coliseum ']),
    '135282': PwhlTeam(
        '842634', '0b1e43', [' montreal ', ' laval ', ' place bell ']),
    '135283': PwhlTeam(
        '00b9b3', '011e42', [' new york ', ' newark ', ' prudential center ']),
    '135284': PwhlTeam('9e7dc5', '230f62', [
      ' minnesota ',
      ' saint paul ',
      ' st paul ',
      ' grand casino arena ',
      ' xcel energy center ',
    ]),
    '135285': PwhlTeam(
        'fdd006', '0c1d38', [' toronto ', ' coca cola coliseum ']),
    '135286': PwhlTeam('2b71b8', 'ff8f1c', [' san jose ', ' sap center ']),
    '135287': PwhlTeam(
        '000000', 'cecece', [' detroit ', ' little caesars arena ']),
    '135288': PwhlTeam(
        '0a5458', '8cb7c9', [' seattle ', ' climate pledge arena ']),
    '135289': PwhlTeam('64111d', 'f2a900', [' hamilton ', ' td coliseum ']),
    '135290': PwhlTeam('686f12', 'ffb81c', [' vegas ', ' las vegas ']),
  };

  /// The entry for a team of ESPN's JSON; null for any other league's. The
  /// logo's folder says the league: a schedule's own team has no uid.
  static PwhlTeam? ofJson(Map<String, dynamic> team) {
    final entry = byId[team['id']?.toString()];
    if (entry == null) return null;
    final logos = team['logos'];
    final logo = team['logo'] ??
        (logos is List && logos.isNotEmpty ? (logos.first as Map)['href'] : '');
    return logo.toString().contains('/teamlogos/pwhl/') ? entry : null;
  }

  /// Whether [normalized] names the league, in English or in French.
  static bool named(String normalized) =>
      normalized.contains(' pwhl ') || normalized.contains(' lphf ');

  static List<String> _placesOf(SportsTeam t) => byId[t.id]?.places ?? const [];

  /// [normalized] names the league and both teams, by city alone or not:
  /// "PWHL 03: Boston @ Seattle". A city without the league's name is as
  /// likely the NHL's or the NBA's game.
  static bool namesGame(
          SportsGame g, List<List<String>> teams, String normalized) =>
      isPwhl(g.league) &&
      named(normalized) &&
      teams.length == 2 &&
      _names(g.home, teams[0], normalized) &&
      _names(g.away, teams[1], normalized);

  static bool _names(SportsTeam t, List<String> phrases, String text) =>
      phrases.any(text.contains) ||
      (_placesOf(t).firstOrNull != null && text.contains(_placesOf(t).first));

  /// A description says this is [g]: its home arena or city, or one of its
  /// teams ("From Climate Pledge Arena in Seattle.", "with New York Sirens
  /// action").
  static bool describes(
          SportsGame g, List<List<String>> teams, String normalized) =>
      _placesOf(g.home).any(normalized.contains) ||
      teams.any((phrases) => phrases.any(normalized.contains));
}
