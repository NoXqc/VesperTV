import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;

import '../models/channel.dart';
import '../models/epg_program.dart';
import '../models/sports.dart';
import 'greek_sports_names.dart';
import 'pwhl_teams.dart';
import 'sports_text.dart';

export 'sports_text.dart' show sportsNormalize;
import 'perf_diagnostics.dart';
import '../utils/channel_name_matching.dart';
import 'channel_name_events.dart' show parseChannelNameEvent;
import 'epg_service.dart';
import 'storage_service.dart';
import 'real_4k_channels.dart';
import 'sports_channel_countries.dart';
import '../l10n/l10n.dart';

/// Why a channel was suggested for a game — shown next to it so the user
/// can judge a match at a glance.
/// [teamChannel] and [network] are suggestions the guide didn't confirm
/// (a team's own channel, the broadcaster the schedule lists), and say so.
enum MatchReason { pick, name, guide, teamChannel, network }

extension MatchReasonLabel on MatchReason {
  String get label => switch (this) {
        MatchReason.pick => tr('Your pick'),
        MatchReason.name => tr('Found by its name'),
        MatchReason.guide => tr('Found in the guide'),
        MatchReason.teamChannel => tr("Team's channel, no guide listing"),
        MatchReason.network => tr('Broadcaster, no guide listing'),
      };
}

enum NoMatchCause { hiddenChannel, guideNotReaching, notFound }

/// Why a game has no channel — Discord's top Sports Trak complaint was an
/// unexplained "No channel found" (matching audit, 2026-10-21: of 63 empty
/// results, 45 had no guide programme at game time and 25 matched only a
/// channel the viewer had hidden).
class NoMatch {
  const NoMatch(this.cause, [this.channelName]);
  final NoMatchCause cause;

  /// The hidden channel that names the game ([NoMatchCause.hiddenChannel]).
  final String? channelName;

  /// One line under a game card.
  String get short => switch (cause) {
        NoMatchCause.hiddenChannel =>
          tr('On a hidden channel — OK to pick one'),
        NoMatchCause.guideNotReaching =>
          tr('Not in your guide yet — OK to pick one'),
        NoMatchCause.notFound => tr('No channel found — OK to pick one'),
      };

  /// The channel line of a small game card, where "Pick a channel" goes;
  /// null when nothing more specific than that can be said.
  String? get card => switch (cause) {
        NoMatchCause.hiddenChannel => tr('Only on a hidden channel'),
        NoMatchCause.guideNotReaching => tr('Not in your guide yet'),
        NoMatchCause.notFound => null,
      };

  /// The reason in full (game menu, live games list, player side panel);
  /// each screen adds how to pick a channel there.
  String get reason => switch (cause) {
        NoMatchCause.hiddenChannel => tr(
            'Only found on {channel}, which is hidden in your lists.',
            {'channel': channelName ?? ''}),
        NoMatchCause.guideNotReaching => tr(
            "Your guide doesn't cover this game's time yet. Update the guide closer to the game."),
        NoMatchCause.notFound =>
          tr('No channel name or guide listing names this game.'),
      };
}

/// [sorted] (best first) cut to [limit] distinct channels: each one's best
/// copy in order, then the other quality copies of those same channels
/// (`TSN 1 4K` / `FHD` / `HD`, [channelCopyKey]) after them. Copies used to
/// fill the 8 slots and push real matches out (audit item 5: 39 of 73
/// over-full games lost a guide-matched channel at the cut), and the live
/// list shows only the first 3. The copies stay pickable further down.
List<ChannelMatch> distinctCopiesFirst(List<ChannelMatch> sorted, int limit) {
  final leaders = <ChannelMatch>[];
  final copies = <String, List<ChannelMatch>>{};
  for (final m in sorted) {
    final key = channelCopyKey(m.channel.sourceName);
    final group = key.isEmpty ? null : copies[key];
    if (group != null) {
      group.add(m);
    } else if (leaders.length < limit) {
      leaders.add(m);
      if (key.isNotEmpty) copies[key] = [];
    }
  }
  return [
    ...leaders,
    for (final m in leaders) ...?copies[channelCopyKey(m.channel.sourceName)],
  ];
}

/// What the player may tie a channel to, from a long match list ([all],
/// [distinctCopiesFirst] order): the [cards] channels Sports Trak's cards
/// show, with their copies, then only those the guide or their name says
/// carry the game. A channel picked from More sources (which lists all) used
/// to belong to no game when 8 others came first (issue #80).
List<ChannelMatch> cardsAndConfirmed(List<ChannelMatch> all,
    {int cards = SportsChannelMatcher.cardLimit}) {
  if (all.length <= cards) return all;
  final first = {
    for (final m in all.take(cards)) channelCopyKey(m.channel.sourceName)
  }..remove('');
  return [
    for (final (i, m) in all.indexed)
      if (i < cards ||
          m.gameEvidence ||
          first.contains(channelCopyKey(m.channel.sourceName)))
        m,
  ];
}

/// The game [channel] is showing right now, among [games] (live, or about
/// to start) and their [matches] (keyed by [SportsChannelPicks.eventKey],
/// added sources merged): the full-screen player's left drawer lists that
/// game's other sources. An exact listing beats a quality copy (`TSN 1 SD`
/// while `TSN 1 4K` is listed, [channelCopyKey]), then the user's pick,
/// guide/name evidence, a live game over one about to start, the score.
/// A copy is put in the list after the listed one, so the playing source
/// shows. Null when no game lists the channel.
({SportsGame game, List<ChannelMatch> sources})? gameOnChannel(Channel channel,
    Iterable<SportsGame> games, Map<String, List<ChannelMatch>> matches) {
  final copyKey = channelCopyKey(channel.sourceName);
  ({SportsGame game, List<ChannelMatch> sources})? best;
  var bestRank = -1;
  for (final g in games) {
    final sources = matches[SportsChannelPicks.eventKey(g)];
    if (sources == null || sources.isEmpty) continue;
    var at = sources.indexWhere((m) => m.channel.id == channel.id);
    final exact = at >= 0;
    if (!exact && copyKey.isNotEmpty) {
      at = sources
          .indexWhere((m) => channelCopyKey(m.channel.sourceName) == copyKey);
    }
    if (at < 0) continue;
    final m = sources[at];
    final flags = (exact ? 8 : 0) +
        (m.reason == MatchReason.pick ? 4 : 0) +
        (m.gameEvidence ? 2 : 0) +
        (g.state == GameState.live ? 1 : 0);
    // The flags always outrank the score.
    final total = flags * 100000 + m.score.clamp(0, 99999);
    if (total <= bestRank) continue;
    bestRank = total;
    best = (
      game: g,
      sources: exact
          ? sources
          : [
              ...sources.take(at + 1),
              ChannelMatch(channel, m.reason, m.score,
                  detail: m.detail, gameEvidence: m.gameEvidence),
              ...sources.skip(at + 1),
            ],
    );
  }
  return best;
}

class ChannelMatch {
  const ChannelMatch(this.channel, this.reason, this.score,
      {this.detail, this.gameEvidence = false, this.broadcaster});
  final Channel channel;
  final MatchReason reason;
  final int score;

  /// Both-team/event-name or time-aligned guide evidence; generic series,
  /// team-channel and broadcaster fallbacks remain unconfirmed suggestions.
  final bool gameEvidence;

  /// Guide programme title / network name that produced the match.
  final String? detail;

  /// The network the schedule lists for the game ("ABC"), when this channel
  /// is it: the guide says so too, or nothing speaks against it
  /// ([SportsChannelMatcher._listedAlone]). Only
  /// [SportsChannelPicks.orderMatches] reads it, for a viewer who prefers US
  /// channels.
  final String? broadcaster;
}

/// The user's own game -> channel choices, per viewer. A pick for one game
/// (`events`) wins over a pick for a team (`teams`, "always use TSN 1 for
/// the Canadiens"). Event-named channels are renumbered by providers every
/// day, so those are only ever remembered for the one game.
class SportsChannelPicks {
  SportsChannelPicks._(this._storage, this._events, this.teams);

  factory SportsChannelPicks.load(StorageService storage) {
    final events = <String, _EventPick>{};
    final teams = <String, String>{};
    final raw = storage.getSportsChannelPicks();
    if (raw != null) {
      try {
        final m = jsonDecode(raw) as Map<String, dynamic>;
        final cutoff = DateTime.now()
            .subtract(const Duration(days: 7))
            .millisecondsSinceEpoch;
        (m['events'] as Map<String, dynamic>? ?? {}).forEach((k, v) {
          final p =
              _EventPick((v as Map)['c'] as String, (v['t'] as num).toInt());
          if (p.savedAtMs > cutoff) events[k] = p;
        });
        (m['teams'] as Map<String, dynamic>? ?? {})
            .forEach((k, v) => teams[k] = v as String);
      } catch (_) {
        // Corrupt prefs read back as "no picks", like the other JSON prefs.
      }
    }
    return SportsChannelPicks._(storage, events, teams);
  }

  final StorageService _storage;
  final Map<String, _EventPick> _events;
  final Map<String, String> teams;

  static String eventKey(SportsGame g) => '${g.league.id}:${g.id}';
  static String teamKey(SportsGame g, SportsTeam t) => '${g.league.id}:${t.id}';

  /// Event sports' "always for this series" pick (Sky Sports F1 for every
  /// F1 session). Stored with the team picks, under an empty team id.
  static String seriesKey(SportsGame g) => '${g.league.id}:*';

  /// Channel id the user chose for [g], game pick first, then either team
  /// (event sports: the series).
  String? channelIdFor(SportsGame g) =>
      _events[eventKey(g)]?.channelId ??
      (g.league.kind != SportsKind.team
          ? teams[seriesKey(g)]
          : teams[teamKey(g, g.first)] ?? teams[teamKey(g, g.second)]);

  Future<void> pickForSeries(SportsGame g, String channelId) {
    _reload();
    teams[seriesKey(g)] = channelId;
    _events.remove(eventKey(g));
    return _save();
  }

  Future<void> pickForGame(SportsGame g, String channelId) {
    _reload();
    _events[eventKey(g)] =
        _EventPick(channelId, DateTime.now().millisecondsSinceEpoch);
    return _save();
  }

  Future<void> pickForTeam(SportsGame g, SportsTeam t, String channelId) {
    _reload();
    teams[teamKey(g, t)] = channelId;
    // A fresh team pick should win over an older pick for this game.
    _events.remove(eventKey(g));
    return _save();
  }

  String? preferredChannel(String leagueId, String teamId) =>
      teams['$leagueId:$teamId'];

  /// The My Teams editor does not require a current/upcoming game. A
  /// separately chosen channel for one match continues to override this
  /// team default. Reload first so other open pickers cannot be overwritten.
  Future<void> setPreferredChannel(
      String leagueId, String teamId, String? channelId) {
    _reload();
    final key = '$leagueId:$teamId';
    if (channelId == null) {
      teams.remove(key);
    } else {
      teams[key] = channelId;
    }
    return _save();
  }

  /// The NFL RedZone pill's chosen channel (hold the pill). Stored with the
  /// team picks under a key no league/team id can produce; null = automatic.
  static const _redZoneKey = 'redzone';
  String? get redZoneChannelId => teams[_redZoneKey];

  Future<void> setRedZone(String? channelId) {
    _reload();
    if (channelId == null) {
      teams.remove(_redZoneKey);
    } else {
      teams[_redZoneKey] = channelId;
    }
    return _save();
  }

  Future<void> clearFor(SportsGame g) {
    _reload();
    _events.remove(eventKey(g));
    final c = teams[teamKey(g, g.first)];
    final d = teams[teamKey(g, g.second)];
    if (c != null) teams.remove(teamKey(g, g.first));
    if (d != null) teams.remove(teamKey(g, g.second));
    teams.remove(seriesKey(g));
    return _save();
  }

  bool get preferQuality => _storage.getSportsPreferQuality();

  SportsCountryPreferences get countryPreferences =>
      SportsCountryPreferences.load(_storage);

  String? get preferredPlaylist => _storage.getSportsPreferredPlaylist();

  List<ChannelMatch> orderMatches(List<ChannelMatch> matches,
      {SportsCountryPreferences? countries}) {
    final ordered = preferQuality ? preferSportsSources(matches) : matches;
    final preferences = countries ?? countryPreferences;
    final playlist = preferredPlaylist;
    if (preferences.selected.isEmpty && playlist == null) return ordered;
    final indices = {for (final (i, match) in ordered.indexed) match: i};
    final preferred = {
      for (final match in ordered)
        match: preferences.selected.isNotEmpty &&
            preferences.prefers(match.channel)
    };
    if (!preferred.values.any((value) => value) &&
        !ordered.any((match) => match.channel.playlistId == playlist)) {
      return ordered;
    }
    bool official(ChannelMatch match) =>
        match.broadcaster != null &&
        match.reason != MatchReason.pick &&
        preferences.selected.contains('US') &&
        preferences.isIn(match.channel, 'US');
    final officials = {
      for (final match in ordered)
        if (official(match)) match
    };
    int tier(ChannelMatch match) => match.reason == MatchReason.pick
        ? (match.score >= 1000 ? 0 : 1)
        : match.gameEvidence || officials.contains(match)
            ? 2
            : 3;
    final sorted = [...ordered]..sort((a, b) {
        final evidence = tier(a).compareTo(tier(b));
        if (evidence != 0) return evidence;
        if (tier(a) != 0 && playlist != null) {
          final aPlaylist = a.channel.playlistId == playlist;
          final bPlaylist = b.channel.playlistId == playlist;
          if (aPlaylist != bPlaylist) return aPlaylist ? -1 : 1;
        }
        if (tier(a) != 0 && preferred[a] != preferred[b]) {
          return preferred[a]! ? -1 : 1;
        }
        // Retain quality/copy ordering within each playlist/country group.
        return indices[a]!.compareTo(indices[b]!);
      });
    if (officials.isEmpty) return sorted;
    // ABC before the feeds that only have the game in their name ("(UK)
    // (Dazn 036) | ... Illinois vs. North Carolina" led on LOG-DLKKV5, whose
    // viewer had chosen the countries) and before that network's local
    // stations. Nothing else moves: a better picture the viewer asked for
    // (4K), another preferred channel the guide confirms (TSN) and the
    // preferred playlist keep their places.
    bool yields(ChannelMatch match, RegExp network) {
      if (preferred[match] != true) return true;
      if (preferQuality && _sportsQuality(match.channel) >= 4) return false;
      return match.reason == MatchReason.name ||
          (preferences.isIn(match.channel, 'US') &&
              network.hasMatch(match.channel.sourceName.toUpperCase()));
    }

    for (final match in sorted.where(officials.contains).toList()) {
      final network = RegExp('(?<![A-Z])'
          '${RegExp.escape(match.broadcaster!.toUpperCase())}(?![A-Z])');
      final from = sorted.indexOf(match);
      final to = sorted.indexWhere((other) =>
          tier(other) == 2 &&
          !officials.contains(other) &&
          (other.channel.playlistId == playlist) ==
              (match.channel.playlistId == playlist) &&
          yields(other, network));
      if (to < 0 || to >= from) continue;
      sorted
        ..removeAt(from)
        ..insert(to, match);
    }
    return sorted;
  }

  void _reload() {
    final latest = SportsChannelPicks.load(_storage);
    _events
      ..clear()
      ..addAll(latest._events);
    teams
      ..clear()
      ..addAll(latest.teams);
  }

  Future<void> _save() => _storage.setSportsChannelPicks(jsonEncode({
        'events': _events
            .map((k, v) => MapEntry(k, {'c': v.channelId, 't': v.savedAtMs})),
        'teams': teams,
      }));
}

class _EventPick {
  const _EventPick(this.channelId, this.savedAtMs);
  final String channelId;
  final int savedAtMs;
}

/// Streaming-only services ESPN lists that have no linear channel to find.
const Set<String> _streamingOnly = {
  'ESPN+',
  'PEACOCK',
  'PRIME VIDEO',
  'APPLE TV',
  'APPLE TV+',
  'PARAMOUNT+',
  'NETFLIX',
  'DAZN',
  'NFL+',
  'NBA LEAGUE PASS',
  'NHL.TV',
  'MLB.TV',
  'MAX',
  'YOUTUBE',
  'FUBO',
  'ESPN UNLMTD',
};

/// Regional sports networks as ESPN writes them in `broadcasts` (an
/// abbreviation) -> phrases their channels go by in playlists (normalized,
/// lower case). The exact-name check in matchDay finds none of these:
/// "MNMT" is "US - Monumental Sports Network HD" (NBA user report,
/// 2026-10-21: most regional games had no channel). FanDuel's networks keep
/// their old Bally Sports names on many providers, so both are listed.
const Map<String, List<String>> _networkAliases = {
  'MNMT': ['monumental'],
  'MONUMENTAL': ['monumental'],
  'NBC SPORTS CA': ['nbc sports california', 'nbcs california'],
  'NBCS-CA': ['nbc sports california', 'nbcs california'],
  'NBC SPORTS BA': ['nbc sports bay area', 'nbcs bay area'],
  'NBCS-BA': ['nbc sports bay area', 'nbcs bay area'],
  'NBC SPORTS PH': ['nbc sports philadelphia', 'nbcs philadelphia'],
  'NBCS-PH': ['nbc sports philadelphia', 'nbcs philadelphia'],
  'NBC SPORTS BOS': ['nbc sports boston', 'nbcs boston'],
  'NBCS-BOS': ['nbc sports boston', 'nbcs boston'],
  'CHSN': ['chicago sports network', 'chsn'],
  'GCSEN': ['gulf coast sports', 'gcsen'],
  'YES': ['yes network'],
  'MSG': ['msg'],
  'MSGSN': ['msg sportsnet', 'msg 2', 'msg'],
  'SNY': ['sny'],
  'NESN': ['nesn'],
  'MASN': ['masn'],
  'MARQUEE': ['marquee'],
  'SPECTRUM SN': ['spectrum sportsnet'],
  'SPECTRUM SPORTSNET': ['spectrum sportsnet'],
  'SPECTRUM SPORTSNET LA': ['spectrum sportsnet la', 'sportsnet la'],
  'SNLA': ['spectrum sportsnet la', 'sportsnet la'],
  'ALT': ['altitude'],
  'ALTITUDE': ['altitude'],
  'ROOT SPORTS': ['root sports'],
  'ROOT': ['root sports'],
  'SCHN': ['space city'],
  'SPACE CITY HOME NETWORK': ['space city'],
  'FDSDET': [
    'fanduel sports network detroit',
    'fanduel sports detroit',
    'bally sports detroit'
  ],
  'FDSFL': [
    'fanduel sports network florida',
    'fanduel sports florida',
    'bally sports florida'
  ],
  'FDSSUN': [
    'fanduel sports network sun',
    'fanduel sports sun',
    'bally sports sun'
  ],
  'FDSSE': [
    'fanduel sports network southeast',
    'fanduel sports southeast',
    'bally sports southeast'
  ],
  'FDSSO': [
    'fanduel sports network south',
    'fanduel sports south',
    'bally sports south'
  ],
  'FDSIN': [
    'fanduel sports network indiana',
    'fanduel sports indiana',
    'bally sports indiana'
  ],
  'FDSOH': [
    'fanduel sports network ohio',
    'fanduel sports ohio',
    'bally sports ohio'
  ],
  'FDSWI': [
    'fanduel sports network wisconsin',
    'fanduel sports wisconsin',
    'bally sports wisconsin'
  ],
  'FDSN': [
    'fanduel sports network north',
    'fanduel sports north',
    'bally sports north'
  ],
  'FDSNO': [
    'fanduel sports network new orleans',
    'fanduel sports new orleans',
    'bally sports new orleans'
  ],
  'FDSSW': [
    'fanduel sports network southwest',
    'fanduel sports southwest',
    'bally sports southwest'
  ],
  'FDSMW': [
    'fanduel sports network midwest',
    'fanduel sports midwest',
    'bally sports midwest'
  ],
  'FDSOK': [
    'fanduel sports network oklahoma',
    'fanduel sports oklahoma',
    'bally sports oklahoma'
  ],
  'FDSSD': [
    'fanduel sports network san diego',
    'fanduel sports san diego',
    'bally sports san diego'
  ],
  'FDSWC': [
    'fanduel sports network socal',
    'fanduel sports socal',
    'bally sports socal'
  ],
  'FDSKC': [
    'fanduel sports network kansas city',
    'fanduel sports kansas city',
    'bally sports kansas city'
  ],
  'FDSCIN': [
    'fanduel sports network cincinnati',
    'fanduel sports cincinnati',
    'bally sports ohio'
  ],
};

/// Schedule labels for US national networks that no exact channel name
/// matches ("CBSSN", "NFL Net"). Stricter than [_networkAliases]: the
/// channel must be tagged US and be exactly that network once the tag and
/// quality are stripped — no Canadian USA Network, no West feed, no Plus
/// service, no dated event channel named after the network. Measured on
/// three providers' guides (dev-notes/sports-matcher-audit): 14 empty
/// results got a channel, no wrong ones.
const Map<String, List<String>> _usNetworkNames = {
  'CBSSN': ['cbs sports network'],
  'NFL NET': ['nfl network'],
  'NHL NET': ['nhl network'],
  'NBC SPORTS PHIL': ['nbc sports philadelphia'],
  'USA NET': ['usa network', 'usa network east'],
};

/// National networks as the schedule writes them: the listed one is taken at
/// its word even when the guide only says "College Football"
/// ([SportsChannelMatcher._listedAlone]). Regional ones (NESN, MSG, Scripps
/// Sports) have several feeds under one name: only with the guide's word.
const Set<String> _usNational = {
  'ABC',
  'CBS',
  'NBC',
  'FOX',
  'CW',
  'THE CW',
  'ION',
  'ESPN',
  'ESPN2',
  'ESPNU',
  'ESPNEWS',
  'FS1',
  'FS2',
  'TNT',
  'TBS',
  'TRUTV',
  'USA NET',
  'USA NETWORK',
  'NBCSN',
  'CBSSN',
  'BTN',
  'BIG TEN NETWORK',
  'ACC NETWORK',
  'SEC NETWORK',
  'NFL NET',
  'NBA TV',
  'NHL NET',
  'MLB NET',
};

/// Networks that show a different game of these leagues in each part of the
/// country at the same time (NFL Sundays, FOX's baseball Saturdays, college
/// basketball on CBS): which one the viewer's channel has, only its guide
/// can say.
const Set<String> _regionalWindows = {'CBS', 'FOX', 'NBC', 'ABC'};
const Set<String> _regionalWindowLeagues = {
  'nfl',
  'mlb',
  'basketball.mens-college-basketball',
  'mens-college-basketball',
};

/// A US/Canadian TV station's call sign ("KJZZ-TV", "KUNP 16", "WGN"):
/// its channel names carry it ("US - KJZZ 14 SALT LAKE CITY").
final RegExp _callSign =
    RegExp(r'^([KW][A-Z]{2,3})(?:-(?:TV|DT|CD|LD))?(?: \d+)?$');

const Set<String> _englishTags = {'us', 'usa', 'ca', 'uk', 'en', 'english'};

/// Country/language tags providers put in channel names. Two-letter tags
/// only count as whole words (names are normalized and split on spaces).
const Set<String> _foreignTags = {
  'es',
  'se',
  'fi',
  'de',
  'fr',
  'nl',
  'it',
  'pt',
  'pl',
  'ru',
  'ar',
  'tr',
  'br',
  'mx',
  'dk',
  'no',
  'gr',
  'ro',
  'hu',
  'cz',
  'al',
  'rs',
  'hr',
  'bg',
  'espanol',
  'beisbol',
  'latino',
  'latam',
  'arabic',
  'francais',
};

const _months = {
  'jan': 1,
  'feb': 2,
  'mar': 3,
  'apr': 4,
  'may': 5,
  'jun': 6,
  'jul': 7,
  'aug': 8,
  'sep': 9,
  'sept': 9,
  'oct': 10,
  'nov': 11,
  'dec': 12,
};

/// Team codes that providers and ESPN spell differently ("WAS" vs ESPN's
/// "WSH"). Each group is one team per league; leagues share the groups
/// because a game's two codes are always checked together.
const List<List<String>> _abbrGroups = [
  ['WSH', 'WAS'],
  ['GS', 'GSW'],
  ['NO', 'NOP', 'NOR', 'NOS'],
  ['NY', 'NYK'],
  ['SA', 'SAS'],
  ['UTAH', 'UTA'],
  ['PHX', 'PHO'],
  ['BKN', 'BRK'],
  ['JAX', 'JAC'],
  ['LV', 'LVR'],
  ['VGK', 'VEG'],
  ['NE', 'NWE'],
  ['GB', 'GNB'],
  ['SF', 'SFO', 'SFG'],
  ['TB', 'TAM', 'TBL', 'TBR'],
  ['KC', 'KCC', 'KCR'],
  ['LA', 'LAK'],
  ['NJ', 'NJD'],
  ['SJ', 'SJS'],
  ['MTL', 'MON'],
  ['CGY', 'CAL'],
  ['NSH', 'NAS'],
  ['CBJ', 'CLB'],
  ['CHW', 'CWS'],
  ['SD', 'SDP'],
  ['ARI', 'AZ'],
];

final Map<String, String> _abbrCanonical = {
  for (final group in _abbrGroups)
    for (final code in group) code: group.first,
};

String _canonicalAbbr(String code) => _abbrCanonical[code] ?? code;

/// The ways a guide writes [g] in team codes: "TOR @ BOS", "TOR at BOS",
/// "TOR vs BOS" (either order for vs), "TOR-BOS". Empty for event sports
/// or a missing code.
List<String> _codePairTerms(SportsGame g) {
  if (g.league.kind != SportsKind.team) return const [];
  final a = g.away.abbreviation.trim();
  final h = g.home.abbreviation.trim();
  if (a.length < 2 || h.length < 2 || a == h) return const [];
  return [
    for (final sep in [' @ ', '@', ' at ']) '$a$sep$h',
    for (final (x, y) in [(a, h), (h, a)])
      for (final sep in [' vs ', ' vs. ', ' v ', ' - ', '-']) '$x$sep$y',
  ];
}

/// A channel named after one game in team codes: "B01: 7pm CHA @ DET",
/// "FB01 : 8:15 DAL @ PHI". [minutes] is the 12-hour clock time written in
/// the name (minutes past 12), [zone] its US zone tag (et/ct/mt/pt) if any.
typedef _AbbrEvent = ({
  int index,
  String first,
  String second,
  bool at,
  int minutes,
  String? zone,
  Set<String> sports,
});

/// Words in a provider group that name a sport (ESPN path's first part).
/// "Football" alone may be soccer outside North America.
const Map<String, List<String>> _groupSports = {
  'basketball': ['basketball'],
  'nba': ['basketball'],
  'wnba': ['basketball'],
  'ncaab': ['basketball'],
  'hockey': ['hockey'],
  'nhl': ['hockey'],
  'ahl': ['hockey'],
  'echl': ['hockey'],
  'qmjhl': ['hockey'],
  'lhjmq': ['hockey'],
  'pwhl': ['hockey'],
  'lphf': ['hockey'],
  'baseball': ['baseball'],
  'mlb': ['baseball'],
  'nfl': ['football'],
  'ncaaf': ['football'],
  'cfl': ['football'],
  'football': ['football', 'soccer'],
  'soccer': ['soccer'],
  'mls': ['soccer'],
  'futbol': ['soccer'],
};

/// The sports a channel's group names ("Baseball Playoffs" -> baseball);
/// empty when it names none.
Set<String> _sportsOfGroup(String group) => {
      for (final w in sportsNormalize(group).trim().split(' '))
        ...?_groupSports[w],
    };

final _abbrPair = RegExp(
    r'(?<![A-Za-z])([A-Z]{2,4})\s*(@|vs\.?|VS\.?|v|V|at|AT)\s*([A-Z]{2,4})(?![A-Za-z])');
final _clock = RegExp(
    r'(?<![\d:])(\d{1,2})(?::(\d{2}))?\s*(am|pm|a|p)?(?![\w:])',
    caseSensitive: false);
final _zoneTag = RegExp(r'\b(E|C|M|P)(?:S|D)?T\b');

/// [name] as an abbreviated event channel, or null. Needs both codes and a
/// clock time ("7pm", "7:30pm", "8:15"); a bare "01" is a channel number.
_AbbrEvent? _parseAbbrEvent(int index, String name, String group) {
  if (!name.contains('@') && !name.contains(RegExp(r'\b(vs|VS|v|V|at|AT)\b'))) {
    return null;
  }
  final pair = _abbrPair.firstMatch(name);
  if (pair == null) return null;
  int? minutes;
  for (final m in _clock.allMatches(name)) {
    if (m.group(2) == null && m.group(3) == null) continue;
    final h = int.parse(m.group(1)!);
    final min = int.parse(m.group(2) ?? '0');
    if (h > 23 || min > 59) continue;
    minutes = (h % 12) * 60 + min;
    break;
  }
  if (minutes == null) return null;
  final sep = pair.group(2)!.toLowerCase();
  return (
    index: index,
    first: _canonicalAbbr(pair.group(1)!),
    second: _canonicalAbbr(pair.group(3)!),
    at: sep == '@' || sep == 'at',
    minutes: minutes,
    zone: _zoneTag.firstMatch(name)?.group(1)?.toLowerCase(),
    sports: _sportsOfGroup(group),
  );
}

/// US Eastern offset from UTC at [utc] (DST: second Sunday of March to the
/// first Sunday of November, 2 a.m. local). Event channel times are Eastern.
Duration _easternOffset(DateTime utc) {
  DateTime nthSunday(int month, int n) {
    final first = DateTime.utc(utc.year, month, 1);
    final toSunday = (DateTime.sunday - first.weekday) % 7;
    return first.add(Duration(days: toSunday + 7 * (n - 1)));
  }

  final start = nthSunday(3, 2).add(const Duration(hours: 7));
  final end = nthSunday(11, 1).add(const Duration(hours: 6));
  final dst = !utc.isBefore(start) && utc.isBefore(end);
  return Duration(hours: dst ? -4 : -5);
}

/// App language -> the channel-name country tag that viewer watches. Only
/// Greek so far: French/Spanish/Italian viewers of this app mostly watch
/// North American feeds, which rank first by default.
const Map<String, String> _languageTags = {'el': 'gr'};

/// Finds IPTV channels for games, best signal first (measured on a real
/// provider, see dev-notes/sports-tab.md "Channel-matching test"):
/// 1. the user's own pick,
/// 2. **event channels named after the game** ("NHL | 01 - 7pm Kraken @ Red
///    Wings") — the strongest automatic signal,
/// 3. a guide programme around the start time naming both teams,
/// 4. the national network the provider lists (ESPN, TNT, ...), exact
///    channel-name match only — fuzzy network matching ("Fox" -> 500+
///    channels) was useless in testing.
///
/// Build once per channel list ([prepare]), then [matchDay] per day shown.
class SportsChannelMatcher {
  SportsChannelMatcher(this._epg);

  static SportsChannelMatcher? _shared;

  /// One matcher for the whole app (Sports hub, live list, player side
  /// panel): its channel index and guide-scan cache then survive leaving
  /// Sports — a new one per visit re-indexed every channel and re-ran the
  /// guide scan each time the hub was reopened (owner, 2026-10-17).
  static SportsChannelMatcher shared(EpgService epg) {
    final m = _shared;
    if (m != null && identical(m._epg, epg)) return m;
    return _shared = SportsChannelMatcher(epg);
  }

  final EpgService _epg;

  List<Channel> _channels = const [];
  List<String> _names = const [];
  Map<String, List<int>> _tokenIndex = {};
  Map<String, List<int>> _byCanonical = {};
  Map<String, List<int>> _byEpgId = {};
  Map<String, int> _byId = {};
  List<_AbbrEvent> _abbrEvents = const [];
  int? _preparedFor;

  /// Channels the viewer hid (groups or one by one), never suggested — only
  /// used to say a game's channel is one of them ([whyNoMatch]).
  List<Channel> _hidden = const [];
  List<String>? _hiddenNames;
  Map<String, String> _hiddenByEpgId = {};

  /// Per game ([SportsChannelPicks.eventKey]): the hidden channel whose
  /// name carries it ('' = none), found once per [prepare]. The scan reads
  /// every hidden name, and hidden groups can hold most of a provider:
  /// it ran for each game without a channel on every match (2026-11-25).
  Map<String, String> _hiddenHits = {};

  /// [_hidden]'s names normalized, on first need: hidden groups can hold
  /// most of a provider (every foreign country), and most days every game
  /// has a channel.
  Future<List<String>> _hiddenNormalized() async {
    final done = _hiddenNames;
    if (done != null) return done;
    final hidden = _hidden;
    final names = List<String>.filled(hidden.length, '');
    for (var i = 0; i < hidden.length; i++) {
      if (i % 400 == 399) await Future<void>.delayed(Duration.zero);
      names[i] = sportsNormalize(hidden[i].sourceName);
    }
    if (identical(hidden, _hidden)) _hiddenNames = names;
    return names;
  }

  final Map<String, NoMatch> _noMatch = {};

  /// Why [g] got no channel at its last [matchDay]; null when it has one or
  /// hasn't been matched.
  NoMatch? whyNoMatch(SportsGame g) => _noMatch[SportsChannelPicks.eventKey(g)];

  /// [whyNoMatch] on the app's shared matcher; null before Sports Trak
  /// has matched anything.
  static NoMatch? sharedWhyNoMatch(SportsGame g) => _shared?.whyNoMatch(g);

  Channel? channelById(String id) {
    final i = _byId[id];
    return i == null ? null : _channels[i];
  }

  List<Channel> get channels => _channels;

  /// Indexes [channels] (tens of thousands on big providers). Yields to the
  /// event loop every few thousand rows so a weak box keeps drawing.
  /// [hidden]: the viewer's hidden live channels, see [whyNoMatch].
  ///
  /// One at a time: Home's two loads at launch each built the same index side
  /// by side (LOG-63BD76, `active=[matcherPrepare, matcherPrepare]`). The
  /// second now waits and finds it ready.
  Future<void> prepare(List<Channel> channels,
      {List<Channel> hidden = const []}) async {
    while (_preparing != null) {
      await _preparing;
    }
    final done = Completer<void>();
    _preparing = done.future;
    try {
      await PerfDiagnostics.task(
          'matcherPrepare', () => _prepare(channels, hidden: hidden));
    } finally {
      _preparing = null;
      done.complete();
    }
  }

  Future<void>? _preparing;

  Future<void> _prepare(List<Channel> channels,
      {List<Channel> hidden = const []}) async {
    // visibleChannels() builds a new list per call, so compare a signature
    // rather than identity. Every id, name and guide id goes into it: the
    // old count + first/last id missed a renamed channel or a changed EPG
    // override in the middle, and kept matching against the stale index
    // (matching audit, 2026-10-21).
    // Small slices with a yield between them: a 26,718-channel list in
    // slices of 3,000 held the remote for half a second at a time right
    // after launch (owner's Formuler, LOG-5BW3NJ, `matcherPrepare`).
    var signature = Object.hash(channels.length, hidden.length);
    var n = 0;
    for (final list in [channels, hidden]) {
      for (final c in list) {
        if (++n % 4000 == 0) await Future<void>.delayed(Duration.zero);
        signature = Object.hash(signature, c.id, c.sourceName, c.epgId);
      }
    }
    if (_preparedFor == signature) return;
    final tokenIndex = <String, List<int>>{};
    final byCanonical = <String, List<int>>{};
    final byEpgId = <String, List<int>>{};
    final byId = <String, int>{};
    final abbrEvents = <_AbbrEvent>[];
    channels = List.of(channels);
    hidden = List.of(hidden);
    final names = List<String>.filled(channels.length, '');
    for (var i = 0; i < channels.length; i++) {
      if (i % 400 == 399) await Future<void>.delayed(Duration.zero);
      final c = channels[i];
      final norm = sportsNormalize(c.sourceName);
      names[i] = norm;
      byId[c.id] = i;
      for (final t in norm.trim().split(' ')) {
        if (t.length < 3) continue;
        final list = tokenIndex[t] ??= <int>[];
        if (list.isEmpty || list.last != i) list.add(i);
      }
      final canon = canonicalChannelKey(c.sourceName);
      if (canon.isNotEmpty) (byCanonical[canon] ??= <int>[]).add(i);
      (byEpgId[normalizeEpgId(c.epgId)] ??= <int>[]).add(i);
      if (_parseAbbrEvent(i, c.sourceName, c.group) case final e?) {
        abbrEvents.add(e);
      }
    }
    _channels = channels;
    _abbrEvents = abbrEvents;
    _names = names;
    _tokenIndex = tokenIndex;
    _byCanonical = byCanonical;
    _byEpgId = byEpgId;
    _byId = byId;
    _hidden = hidden;
    _hiddenNames = null;
    _hiddenHits = {};
    _hiddenByEpgId = {
      for (final c in hidden.reversed) normalizeEpgId(c.epgId): c.sourceName,
    };
    _preparedFor = signature;
  }

  /// Name phrases a channel or programme title may use for [t] — nickname
  /// and full name. City names alone are skipped (two New York teams).
  static List<String> _teamPhrases(SportsTeam t, [SportsLeague? league]) {
    final out = <String>{};
    for (final s in [t.shortName, t.name]) {
      final n = sportsNormalize(s);
      if (n.trim().length >= 4 ||
          (league != null &&
              _rugbyUnionBank.contains(league.id) &&
              _shortWholeName(n) &&
              n.trim() != sportsNormalize(t.abbreviation).trim())) {
        out.add(n);
      }
      // A Greek club: how a transliterated Greek title spells it (short
      // ones like "aek" included — they're whole words).
      if (greekTeamFor(n) case final greek?) out.addAll(greek.phrases);
    }
    // Colleges: the school as ESPN's own channels write it ("Jackson State
    // vs. Saint Louis"). Its short name is "Jackson St" and its full name
    // "Jackson State Tigers", so 9 of 13 real ESPN+ channels were missed
    // (Dec 21, 2026). Three letters count here: LSU, USC, UIC, UAB.
    if (league != null && league.isCollege) {
      for (final s in [t.location ?? '', t.shortName]) {
        final n = sportsNormalize(s);
        if (n.trim().length >= 3) out.add(n);
      }
    }
    // One team per city (QMJHL): the city alone too — "Quebec Remparts"
    // minus "Remparts". Only when the short name is the name's last words.
    if (league != null && league.cityNames) {
      final name = sportsNormalize(t.name);
      final nick = sportsNormalize(t.shortName);
      if (nick.trim().isNotEmpty && name != nick && name.endsWith(nick)) {
        final city = '${name.substring(0, name.length - nick.length)} ';
        if (city.trim().length >= 4) out.add(city);
      }
    }
    // Football: the ways UK guides and event channels write a club
    // (LOG-HEATF2: "Man United", "Manchester Utd", "Coventry v Villa").
    // Whole words only (every phrase is padded), and the other team must
    // be named too, so "villa" never finds Villarreal or "man u" Manuel.
    if (league != null && league.soccer) {
      for (final p in out.toList()) {
        for (final (a, b) in const [
          (' united ', ' utd '),
          (' utd ', ' united '),
          (' manchester ', ' man '),
          (' man ', ' manchester '),
        ]) {
          if (p.contains(a)) out.add(p.replaceAll(a, b));
        }
      }
      for (final p in out.toList()) {
        out.addAll(_footballNicknames[p] ?? const []);
      }
    }
    if (league != null && _isBrazilian(league)) {
      for (final s in [t.shortName, t.name]) {
        final n = sportsNormalize(s);
        // CRB, CSA, URT: three letters, but nobody else's.
        if (n == ' crb ' || n == ' csa ' || n == ' urt ') out.add(n);
        // "Sport", "ABC", "ASA", "SSA": a common word, a network or a piece
        // of one ("AU: ABC SPORT"), so only where the title sets two sides.
        if (!_brazilCommonNames.contains(n)) continue;
        out.remove(n);
        for (final sep in const ['x', 'vs', 'v']) {
          out
            ..add('$n$sep ')
            ..add(' $sep$n');
        }
        if (n == ' sport ') {
          out.addAll(const [' sport recife ', ' sport club do recife ']);
        }
      }
    }
    // Rugby union clubs ESPN names one way and guides another ("Pau" =
    // "Section Paloise", "Stade Toulousain" = "Toulouse"): whole words, both
    // teams still required.
    if (league != null && _rugbyUnionBank.contains(league.id)) {
      for (final p in out.toList()) {
        out.addAll(_rugbyNicknames[p] ?? const []);
      }
    }
    return out.toList();
  }

  /// A team whose whole name is one word of three letters ("Pau"): too
  /// short for the 4-letter rule, but as a padded whole word it is never
  /// inside "Paul" or "pause", and the other team must be named too. Rugby
  /// union only: WNBA's Sky and Sun are words of every UK "Sky Sports"
  /// channel and guide title, and no soccer club is known to need it. A
  /// feed's own 3-letter code ("DET", the name written as the code) is not
  /// a name: [_teamPhrases] leaves it out.
  static bool _shortWholeName(String padded) {
    final word = padded.trim();
    return word.length == 3 && RegExp(r'^[a-z]{3}$').hasMatch(word);
  }

  /// The bank leagues whose clubs [_rugbyNicknames] knows (ESPN rugby union
  /// competitions with French, English, Scottish, Irish, Welsh, Italian clubs).
  static const _rugbyUnionBank = {
    'rugby.champions-cup',
    'rugby.top14',
    'rugby.urc',
    'rugby.prem',
  };

  /// Rugby union clubs by the folded name ESPN gives (its team lists for
  /// Champions Cup 271937, Top 14 270559, URC 270557, Premiership 267979,
  /// 2026-12-11) and the other ways guides and event channels write them.
  /// Never a word that several clubs share: "lions", "bulls", "sharks",
  /// "racing" and "paris" alone stay out.
  static const _rugbyNicknames = <String, List<String>>{
    ' bath rugby ': [' bath '],
    ' bayonne ': [' aviron bayonnais ', ' bayonnais '],
    ' bordeaux begles ': [' union bordeaux begles ', ' ubb '],
    ' bristol rugby ': [' bristol bears ', ' bristol '],
    ' cardiff blues ': [' cardiff rugby ', ' cardiff '],
    ' castres olympique ': [' castres '],
    ' clermont auvergne ': [' asm clermont ', ' clermont '],
    ' connacht ': [' connacht rugby '],
    ' edinburgh ': [' edinburgh rugby '],
    ' exeter chiefs ': [' exeter '],
    ' glasgow warriors ': [' glasgow '],
    ' gloucester rugby ': [' gloucester '],
    ' harlequins ': [' quins '],
    ' la rochelle ': [' stade rochelais ', ' stade la rochelle '],
    ' leicester tigers ': [' leicester '],
    ' lyon ': [' lou ', ' lou rugby '],
    ' montpellier herault ': [' montpellier ', ' mhr '],
    ' newcastle falcons ': [' newcastle '],
    ' northampton saints ': [' northampton ', ' saints '],
    ' oyonnax ': [' us oyonnax '],
    ' pau ': [' section paloise ', ' paloise '],
    ' perpignan ': [' usap ', ' usa perpignan '],
    ' sale sharks ': [' sale '],
    ' saracens ': [' sarries '],
    ' stade francais paris ': [' stade francais '],
    ' stade toulousain ': [' toulouse '],
    ' toulon ': [' rc toulon ', ' toulonnais '],
    ' ulster ': [' ulster rugby '],
    ' benetton treviso ': [' benetton ', ' treviso '],
    ' zebre ': [' zebre parma '],
  };

  /// Club nicknames, by the folded name or short name ESPN / TheSportsDB
  /// give. Never a word another club's name holds as a whole word
  /// ("forest": Forest Green Rovers).
  static const _footballNicknames = <String, List<String>>{
    ' manchester united ': [' man u ', ' man utd ', ' man united '],
    ' manchester city ': [' man city '],
    ' tottenham hotspur ': [' spurs ', ' tottenham '],
    ' aston villa ': [' villa '],
    ' nottingham forest ': [' nottm forest ', ' notts forest '],
    ' crystal palace ': [' palace ', ' c palace '],
    ' wolverhampton wanderers ': [' wolves '],
    ' brighton hove albion ': [' brighton '],
    ' west bromwich albion ': [' west brom ', ' wba '],
    ' middlesbrough ': [' boro '],
    ' sheffield united ': [' sheff utd ', ' sheffield utd '],
    ' sheffield wednesday ': [' sheff wed ', ' sheffield wed '],
    ' queens park rangers ': [' qpr '],
    ' hibernian ': [' hibs '],
    ' heart of midlothian ': [' hearts '],
    ' newcastle united ': [' newcastle '],
    ' west ham united ': [' west ham '],
    ' afc bournemouth ': [' bournemouth '],
    ' paris saint germain ': [' psg '],
    // Brazil: ESPN writes the state as a suffix, guides spell it out. A bare
    // "atletico" is three different clubs, so it stays out.
    ' atletico mg ': [' atletico mineiro '],
    ' athletico pr ': [
      ' athletico paranaense ',
      ' atletico paranaense ',
      ' athletico ',
    ],
    // Two clubs in Minas Gerais, told apart by their town's letters on ESPN;
    // guides write "Democrata" (the other team is required too).
    ' democrata sl ': [' democrata '],
    ' democrata gv ': [' democrata '],
    // Saudi Arabia: common English transliterations IPTV event channels and
    // guides use alongside ESPN's spellings.
    ' al qadsiah ': [' al qadisiyah ', ' al qadisiya '],
    ' al ettifaq ': [' al ittifaq '],
    ' al fayha ': [' al feiha '],
    ' al hazem ': [' al hazm '],
    ' al taawoun ': [' al taawon '],
    ' al okhdood ': [' al akhdoud '],
    ' neom sc ': [' neom '],
  };

  static bool _isBrazilian(SportsLeague league) => league.id.startsWith('bra.');

  static const _brazilCommonNames = {' sport ', ' abc ', ' asa ', ' ssa '};

  /// A title naming a Brazilian competition that is not one of its men's
  /// games in general: it sets two sides (this game's would have matched by
  /// name), or is the women's or a youth edition ("Copa do Brasil Sub-20").
  static final _brazilNotTheSeries =
      RegExp(r' (?:x|vs|v|feminin[oa]|sub ?\d\d|aspirantes) ');

  /// A channel name or guide programme that is not the MotoGP session itself:
  /// feeder classes (Moto2 / Moto3 / MotoE), classic/archive shows, highlights
  /// or replays.
  static final _motoGpFeeder = RegExp(r' moto ?[23e](?= )');
  static final _motoGpNotTheSession = RegExp(
      r' (?:classics?|replays?|re ?runs?|highlights?|rewind|review|recap|archive|encore) ');
  static final _repeatTag = RegExp(r'\(R\)(?:\s|$)');

  static bool _isNotMotoGpSession(String normalized, [String? raw]) {
    if (_motoGpNotTheSession.hasMatch(normalized) ||
        (raw != null && _repeatTag.hasMatch(raw))) {
      return true;
    }
    // "Moto3, Moto2 & MotoGP" is the whole race day, the race included.
    final feeders = {
      for (final m in _motoGpFeeder.allMatches(normalized))
        m[0]!.replaceAll(' ', '')
    };
    return feeders.isNotEmpty &&
        !(feeders.length > 1 && normalized.contains(RegExp(r' moto ?gp ')));
  }

  /// The name groups a channel name or guide title must all contain (one
  /// phrase from each). Team sports: the two teams. Fights: the two
  /// fighters (tennis: players), by full or last name — event channels say
  /// "Allen vs Duncan".
  /// Golf/racing: the event alone ("singapore grand prix").
  static List<List<String>> _nameGroups(SportsGame g) {
    if (g.isEventOnly && g.league.kind == SportsKind.fight) {
      var title = (g.event?.title ?? '').replaceAll(RegExp(r'#\d+'), '').trim();
      // "Players Championship 33", "Bahrain Darts Masters Day 1": guides
      // name the event, not its number or day.
      if (g.league.isDarts) {
        title = title
            .replaceAll(RegExp(r'\bday\s*\d+\b', caseSensitive: false), '')
            .replaceAll(RegExp(r'\b\d+\b'), '')
            .trim();
      }
      final normalized = sportsNormalize(title);
      // "Canelo Alvarez vs Terence Crawford": each fighter, not the whole
      // title word for word (channels say "Canelo vs Crawford", a user
      // found no match, 1.0.51).
      final sides = _fightTitleSides(normalized);
      if (sides != null) return sides;
      final names = <String>{if (title.isNotEmpty) normalized};
      final lower = title.toLowerCase();
      final shows = g.league.id == 'wrestling.wwe'
          ? ['raw', 'smackdown', 'nxt']
          : g.league.id == 'wrestling.aew'
              ? ['dynamite', 'collision']
              : <String>[];
      for (final show in shows) {
        if (RegExp('\\b$show\\b').hasMatch(lower)) {
          names.add(sportsNormalize('${g.league.shortName} $show'));
          names.add(sportsNormalize(show));
        }
      }
      return names.isEmpty ? const [] : [names.toList()];
    }
    switch (g.league.kind) {
      case SportsKind.team:
        return [_teamPhrases(g.home, g.league), _teamPhrases(g.away, g.league)];
      case SportsKind.fight:
      case SportsKind.tennis:
        return [_fighterPhrases(g.home), _fighterPhrases(g.away)];
      case SportsKind.golf:
      case SportsKind.racing:
        final title = sportsNormalize(g.event?.title ?? g.home.name);
        final out = <String>{if (title.trim().length >= 6) title};
        // Sponsors pad the names ("Singapore Airlines Singapore Grand
        // Prix", "Butterfield Bermuda Championship"); guides use the core.
        final words = title.trim().split(' ');
        final gp = title.indexOf(' grand prix ');
        if (gp > 0) {
          final before = title.substring(0, gp).trim().split(' ').last;
          out.add(' $before grand prix ');
        } else if (g.league.kind == SportsKind.golf && words.length > 2) {
          out.add(' ${words.sublist(words.length - 2).join(' ')} ');
        }
        return [out.toList()];
    }
  }

  static final _womensWords = RegExp(r' (?:womens?|ncaaw|wbb) ');
  static final _mensWords = RegExp(r' (?:mens?|ncaam|mbb) ');

  /// A channel name or guide title ([normalized]) that says it is the other
  /// half of a college doubleheader: "Women's College Basketball: ..." for
  /// the men's game.
  static bool _otherCollegeSide(SportsLeague league, String normalized) {
    final womens = _womensWords.hasMatch(normalized);
    if (womens == _mensWords.hasMatch(normalized)) return false;
    final id = league.id;
    if (id.contains('womens-') || id.contains('ncaa.w.')) return !womens;
    if (id.contains('mens-') || id.contains('ncaa.m.')) return womens;
    return false;
  }

  /// How far the start a channel's [name] states ("@ Jan 16 2:00PM ET") is
  /// from [g]'s, or null when the name gives none or [g] has no set time yet
  /// (ESPN then says midnight Eastern).
  static Duration? _writtenStartGap(SportsGame g, String name) {
    final eastern = g.start.toUtc().add(_easternOffset(g.start.toUtc()));
    if (eastern.hour == 0 && eastern.minute == 0) return null;
    final event = parseChannelNameEvent(name, now: g.start);
    return event?.start.difference(g.start).abs();
  }

  /// Further than this from a college game's start, a channel naming both
  /// schools is their other game of the day.
  static const _collegeStartSlack = Duration(minutes: 90);

  static const _nameSuffixes = {'jr', 'sr', 'ii', 'iii', 'iv'};

  /// Fighters known by a ring name, which channel names use instead of the
  /// legal name the schedule feeds give: full name -> ring name.
  static const _fighterAliases = {
    ' saul alvarez ': ' canelo ',
    ' santos saul alvarez ': ' canelo ',
  };

  static List<String> _fighterPhrases(SportsTeam t) {
    final full = sportsNormalize(t.name);
    final words =
        full.trim().split(' ').where((w) => !_nameSuffixes.contains(w));
    final last = words.isEmpty ? null : words.last;
    return {
      if (full.trim().length >= 4) full,
      if (last != null && last.length >= 4) ' $last ',
      for (final e in _fighterAliases.entries)
        if (full.contains(e.key)) e.value,
      // "Canelo Alvarez" as a listed name: the ring name alone too.
      if (full.contains(' canelo ')) ' canelo ',
    }.toList();
  }

  /// An event-only fight title split at "vs": each fighter is the two
  /// words next to it ("ufc 300 alex pereira", "terence crawford main
  /// card"), plus each side whole and known ring names.
  /// Null when the title is not "A vs B" (shows, cards without a bout).
  static List<List<String>>? _fightTitleSides(String normalized) {
    final parts = normalized.split(RegExp(r' (?:vs|v|x) '));
    if (parts.length != 2) return null;
    List<String> side(String text, {required bool left}) {
      final words = text
          .trim()
          .split(' ')
          .where((w) => w.isNotEmpty && !_nameSuffixes.contains(w))
          .toList();
      if (words.isEmpty) return const [];
      // The two words next to "vs" (first and last name), minus filler.
      final near = (left ? words.reversed : words)
          .where((w) => !_fightFiller.contains(w))
          .take(2);
      final whole = ' ${words.join(' ')} ';
      return {
        for (final w in near)
          if (w.length >= 4) ' $w ',
        if (whole.trim().length >= 4) whole,
        for (final e in _fighterAliases.entries)
          if (whole.contains(e.key)) e.value,
        if (whole.contains(' canelo ')) ' canelo ',
      }.toList();
    }

    final a = side(parts[0], left: true);
    final b = side(parts[1], left: false);
    if (a.isEmpty || b.isEmpty) return null;
    return [a, b];
  }

  static const _fightFiller = {
    'main',
    'card',
    'event',
    'fight',
    'night',
    'boxing',
    'title',
    'ufc',
    'bkfc',
    'bare',
    'knuckle',
    'ppv',
    'live',
    'undisputed',
    'championship',
    'world',
    'prelims',
  };

  /// A channel name that carries fights ("DAZN PPV 1", "Boxing: ...",
  /// "... vs ..."): one fighter's name is enough there.
  static final _fightChannelCue = RegExp(
      r' (?:ppv|boxing|box|fight|fights|fight night|dazn|vs|v|ufc|bkfc|bare knuckle|mma|pbc|main event|undercard|ring) ');

  /// When a guide programme for [g] may start: around a game's start; a
  /// fight card's main event comes hours after the prelims; a golf round
  /// runs all day, so its day (today's, while it's on).
  /// How long before kickoff a guide block that names both teams and is
  /// still on at kickoff may start (the build-up listed with the game).
  static const _coverBefore = Duration(hours: 3);

  /// A Test match ([SportsGame.lastDay]) after its first day's play.
  static bool _laterTestDay(SportsGame g) {
    final last = g.lastDay;
    if (last == null) return false;
    final now = DateTime.now().toUtc();
    return now.isAfter(g.start.add(const Duration(hours: 12))) &&
        now.isBefore(last.add(const Duration(days: 1)));
  }

  static (DateTime, DateTime) _guideWindow(SportsGame g) {
    if (g.end != null) {
      final now = DateTime.now().toUtc();
      final from = now.isAfter(g.start) &&
              now.isBefore(g.end!.add(const Duration(days: 1)))
          ? now.subtract(const Duration(hours: 2))
          : g.start;
      return (from, from.add(const Duration(hours: 24)));
    }
    // A Test from its second day on: today's play and the next one's (its
    // start is still day one's). The block on now may have begun hours ago.
    if (_laterTestDay(g)) {
      final from = DateTime.now().toUtc().subtract(const Duration(hours: 10));
      return (from, from.add(const Duration(hours: 34)));
    }
    // Tennis times are "not before": a match often starts hours late.
    // Darts: TheSportsDB times the tournament day/session, not each match,
    // and a PDC day runs from the afternoon into the evening session.
    final after = g.league.isDarts
        ? const Duration(hours: 12)
        : switch (g.league.kind) {
            SportsKind.fight => const Duration(hours: 5),
            SportsKind.tennis => const Duration(hours: 4),
            _ => const Duration(minutes: 30),
          };
    return (g.start.subtract(const Duration(minutes: 60)), g.start.add(after));
  }

  /// Channel indexes whose name contains one of [phrases] as whole words.
  Set<int> _channelsNaming(List<String> phrases) {
    final hits = <int>{};
    for (final phrase in phrases) {
      final words = phrase.trim().split(' ').where((w) => w.length >= 3);
      if (words.isEmpty) continue;
      // Walk the rarest word's postings, verify the full phrase.
      List<int>? best;
      for (final w in words) {
        final list = _tokenIndex[w];
        if (list == null) {
          best = null;
          break;
        }
        if (best == null || list.length < best.length) best = list;
      }
      if (best == null) continue;
      for (final i in best) {
        if (_names[i].contains(phrase)) hits.add(i);
      }
    }
    return hits;
  }

  /// A date written in an event channel's name ("Oct 13", "13 Oct",
  /// "2026-10-13", or a weekday + day without a month: "Fri 7th"), or
  /// null. Lets yesterday's leftover event channels — and the
  /// next meeting of the same two teams — be told apart from today's.
  static ({int? month, int day})? _dateInName(String norm) {
    // "Sat 8th Nov 3:00 PM" first: "Nov 3" would read the hour as the day
    // (the owner's provider names CFL games that way). An ordinal is a day.
    final ordinal = RegExp(
            r' (\d{1,2})(?:st|nd|rd|th) (jan|feb|mar|apr|may|jun|jul|aug|sept?|oct|nov|dec)[a-z]* ')
        .firstMatch(norm);
    if (ordinal != null) {
      return (
        month: _months[ordinal.group(2)]!,
        day: int.parse(ordinal.group(1)!)
      );
    }
    final m1 = RegExp(
            r' (jan|feb|mar|apr|may|jun|jul|aug|sept?|oct|nov|dec)[a-z]* (\d{1,2})(?:st|nd|rd|th)? ')
        .firstMatch(norm);
    final m2 = RegExp(
            r' (\d{1,2})(?:st|nd|rd|th)? (jan|feb|mar|apr|may|jun|jul|aug|sept?|oct|nov|dec)[a-z]* ')
        .firstMatch(norm);
    // "@ 16 Dec 08:30 PM ET" (owner's NHL event slots, 2026-12-16): "Dec 08"
    // is the month and the HOUR; the day is before the month. The number
    // after the month is a time when two digits (the minutes) follow it and
    // then no digit ("Oct 13 10:00 PM" stays October 13).
    if (m1 != null &&
        !(m2 != null &&
            RegExp(r'^ \d{2} (?!\d)').hasMatch(norm.substring(m1.end - 1)))) {
      return (month: _months[m1.group(1)]!, day: int.parse(m1.group(2)!));
    }
    if (m2 != null) {
      return (month: _months[m2.group(2)]!, day: int.parse(m2.group(1)!));
    }
    // ISO "2026-10-13" (normalized to " 2026 10 13 ").
    final m3 = RegExp(r' 20\d\d (\d{1,2}) (\d{1,2}) ').firstMatch(norm);
    if (m3 != null) {
      final month = int.parse(m3.group(1)!);
      final day = int.parse(m3.group(2)!);
      if (month >= 1 && month <= 12 && day >= 1 && day <= 31) {
        return (month: month, day: day);
      }
    }
    // "| Fri 7th 12:00AM" (QMJHL event channels, owner's provider,
    // 2026-11-09): the day of the month only. The weekday isn't checked —
    // the provider's can be off by one from the calendar.
    final m4 = RegExp(
            r' (?:mon|tue|wed|thu|fri|sat|sun)[a-z]* (\d{1,2})(?:st|nd|rd|th) ')
        .firstMatch(norm);
    if (m4 != null) {
      final day = int.parse(m4.group(1)!);
      if (day >= 1 && day <= 31) return (month: null, day: day);
    }
    return null;
  }

  static bool _dateFits(({int? month, int day}) d, DateTime startUtc) {
    // The name's date may be the provider's local date, Eastern time, or
    // Europe's next day for an evening game — any of start-1d..start+1d.
    for (final offset in const [-1, 0, 1]) {
      final day = startUtc.add(Duration(days: offset));
      if ((d.month == null || day.month == d.month) && day.day == d.day) {
        return true;
      }
    }
    return false;
  }

  /// [_dateFits] for [g]: a Test's channels are named after any of its days.
  static bool _dateFitsGame(({int? month, int day}) d, SportsGame g) {
    final last = g.lastDay;
    for (var day = g.start;; day = day.add(const Duration(days: 1))) {
      if (_dateFits(d, day)) return true;
      if (last == null || !day.isBefore(last)) return false;
    }
  }

  /// Providers carry the same game in many languages; the app's audience
  /// watches North American / English feeds, so those rank first and
  /// obviously foreign ones (country tags in the name) sink. Only reorders —
  /// nothing is dropped except for network matches.
  ///
  /// A league's own country ([SportsLeague.homeTags]: "gr" for the Greek
  /// leagues) ranks its channels first instead (+20, above English), and so
  /// does the viewer's own when the app is in Greek ([_languageTags]: a Greek
  /// viewer's EuroLeague game listed the Croatian feeds above Nova, owner,
  /// 2026-10-20).
  int _regionBias(int index, [SportsLeague? league]) {
    final tokens = _names[index].trim().split(' ');
    final home = league?.homeTags ?? const <String>[];
    final own = _languageTags[L10n.code];
    var bias = 0;
    for (final t in tokens) {
      if (home.contains(t) || t == own) return 20;
    }
    // "PL" is the Premier League in UK names ("UK | PL 02 | Brighton v
    // Everton", "PL 03: Arsenal v Chelsea"), not Poland: beside an English
    // tag, or followed by a number on an English league's game (LOG-HEATF2:
    // such event channels lost 30 points, or were skipped). "PL: Canal+
    // Sport" stays Polish, and Polish leagues rank it first ([homeTags]).
    final english = tokens.any(_englishTags.contains);
    final englishLeague = league?.id.startsWith('eng.') ?? false;
    for (var n = 0; n < tokens.length; n++) {
      final t = tokens[n];
      if (_englishTags.contains(t)) bias = math.max(bias, 10);
      if (t == 'pl' &&
          (english ||
              (englishLeague &&
                  n + 1 < tokens.length &&
                  int.tryParse(tokens[n + 1]) != null))) {
        continue;
      }
      if (_foreignTags.contains(t)) {
        // "AL | Birmingham | ABC 33" is Alabama's.
        if (n == 0 &&
            SportsChannelCountries.isUsLocalStation(_channels[index])) {
          continue;
        }
        return -30;
      }
    }
    return bias;
  }

  /// The last [_fewestTerms] answer, by its terms: the 30 s poll asks for
  /// the same day again, and the drop compares every pair of terms (3,876
  /// on LOG-X7Z2W2).
  static (String, Set<String>)? _lastTerms;

  /// [raw] without the terms that contain a shorter one ("georgia bulldogs"
  /// ⊃ "georgia"): each term is a LIKE over every guide row of the day.
  /// Synchronous unless it has to breathe: two matches started together
  /// must reach [_guideHits] at once to share its scan.
  static FutureOr<Set<String>> _fewestTerms(
      Set<String> raw, _Breather breather) {
    final byLength = raw.toList()
      ..sort((a, b) {
        final c = a.length.compareTo(b.length);
        return c != 0 ? c : a.compareTo(b);
      });
    final key = byLength.join('');
    final last = _lastTerms;
    if (last != null && last.$1 == key) return last.$2;
    final terms = <String>{};
    // Team names match whole words ([isFoldedSportsTerm]): "man u" doesn't
    // cover "man utd". Codes and Greek stems are plain substrings. Only a
    // term of the same kind can make another one unneeded.
    final folded = {for (final t in byLength) t: isFoldedSportsTerm(t)};
    bool covers(String kept, String t) {
      final keptFolded = folded[kept]!;
      if (keptFolded != folded[t]!) return false;
      return keptFolded ? ' $t '.contains(' $kept ') : t.contains(kept);
    }

    Set<String> done() {
      _lastTerms = (key, terms);
      return terms;
    }

    Future<Set<String>> rest(int from) async {
      for (var i = from; i < byLength.length; i++) {
        if (i % 32 == 31 && breather.due) await breather.pause();
        final t = byLength[i];
        if (!terms.any((kept) => covers(kept, t))) terms.add(t);
      }
      return done();
    }

    for (var i = 0; i < byLength.length; i++) {
      if (i % 32 == 31 && breather.due) return rest(i);
      final t = byLength[i];
      if (!terms.any((kept) => covers(kept, t))) terms.add(t);
    }
    return done();
  }

  /// The first index of [sorted] at or after [t] ([sorted.length] if none).
  static int _firstAtOrAfter(List<DateTime> sorted, DateTime t) {
    var lo = 0, hi = sorted.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (sorted[mid].isBefore(t)) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo;
  }

  /// The guide title scan, by its window + terms. It's one SQL `LIKE` per
  /// term over the whole guide — on a busy Saturday (dozens of college
  /// games, hundreds of terms) the Formuler took long enough that the Sports
  /// hub stayed on "Looking…", and every 30 s score refresh ran it again.
  /// The guide barely changes, so a hit is reused until it does
  /// ([EpgService.guideRevision]), and a scan already running is shared
  /// instead of started twice. A scan that found nothing (it may have
  /// failed) counts for 15 minutes, as every one did before: behind another
  /// app, the TV home screen's game rows searched the same guide for the
  /// same games again every 15 minutes, 30-50 s of the box's processor
  /// (Homatics, 2026-12-26).
  ///
  /// The time is until when an entry is good.
  Map<String, (Future<List<EpgProgram>>, DateTime)> _guideCache = {};

  /// Entries kept: a game that ends makes a new set of names, so the last
  /// ones only.
  static const _guideHitsKept = 24;

  /// Tests: the clock [_guideHits] goes by.
  @visibleForTesting
  static DateTime Function() debugNow = DateTime.now;

  Future<List<EpgProgram>> _guideHits(
      DateTime from, DateTime to, Set<String> terms) {
    // Stable outward-rounded hours preserve candidates and cache reuse.
    const hour = Duration.millisecondsPerHour;
    from = DateTime.fromMillisecondsSinceEpoch(
        from.millisecondsSinceEpoch ~/ hour * hour,
        isUtc: true);
    to = DateTime.fromMillisecondsSinceEpoch(
        (to.millisecondsSinceEpoch + hour - 1) ~/ hour * hour,
        isUtc: true);
    // A guide refresh changes lastUpdated: rescan at once, not after 15 min.
    final key = '${_epg.lastUpdated?.millisecondsSinceEpoch}|'
        '${_epg.guideRevision}|'
        '${from.millisecondsSinceEpoch}|${to.millisecondsSinceEpoch}|'
        '${(terms.toList()..sort()).join('\u0001')}';
    final now = debugNow();
    final cache = _guideCache;
    cache.removeWhere((_, v) => now.isAfter(v.$2));
    final hit = cache.remove(key);
    if (hit != null) {
      // Last again: the oldest unused go first.
      cache[key] = hit;
      return hit.$1;
    }
    while (cache.length >= _guideHitsKept) {
      cache.remove(cache.keys.first);
    }
    final future = _epg.findProgrammesByTitle(from, to, terms.toList());
    cache[key] = (future, now.add(const Duration(minutes: 15)));
    unawaited(future.then((rows) {
      if (rows.isNotEmpty && identical(cache[key]?.$1, future)) {
        cache[key] = (future, now.add(const Duration(hours: 6)));
      }
    }, onError: (_) {}));
    return future;
  }

  /// How many channels a game's card lists (their quality copies come after).
  static const cardLimit = 8;

  /// How many a lookup of ONE channel's game reads ([cardsAndConfirmed]).
  static const channelLimit = 80;

  /// Suggestions for every game in [games], keyed by
  /// [SportsChannelPicks.eventKey], best first, at most [limit] each.
  ///
  /// [guide] false: without the guide search, at once (picks, channel names,
  /// team channels and networks only). The search took 53 s on the Homatics
  /// just after a start; a caller then asks again with it.
  Future<Map<String, List<ChannelMatch>>> matchDay(
      List<SportsGame> games, SportsChannelPicks picks,
      {int limit = cardLimit, bool guide = true}) async {
    // prepare() can replace the shared index during a guide query or hidden
    // name normalization. One match uses an immutable snapshot throughout.
    final snapshot = SportsChannelMatcher(_epg)
      .._channels = _channels
      .._names = _names
      .._tokenIndex = _tokenIndex
      .._byCanonical = _byCanonical
      .._byEpgId = _byEpgId
      .._byId = _byId
      .._abbrEvents = _abbrEvents
      .._hidden = _hidden
      .._hiddenNames = _hiddenNames
      .._hiddenByEpgId = _hiddenByEpgId
      .._hiddenHits = _hiddenHits
      .._guideCache = _guideCache;
    final result =
        await snapshot._matchDay(List.of(games), picks, limit, guide);
    // The hidden names the snapshot normalized (to say a game is only on a
    // hidden channel) stay for the next match while the index is the same:
    // they were redone on every match, ~190 ms per 60,000 hidden channels
    // on a PC (2026-11-25).
    if (identical(_hidden, snapshot._hidden) && _hiddenNames == null) {
      _hiddenNames = snapshot._hiddenNames;
    }
    if (guide && identical(_channels, snapshot._channels)) {
      for (final g in games) {
        final key = SportsChannelPicks.eventKey(g);
        final reason = snapshot._noMatch[key];
        if (reason == null) {
          _noMatch.remove(key);
        } else {
          _noMatch[key] = reason;
        }
      }
    }
    return result;
  }

  Future<Map<String, List<ChannelMatch>>> _matchDay(List<SportsGame> games,
      SportsChannelPicks picks, int limit, bool guide) async {
    final out = <String, List<ChannelMatch>>{};
    if (games.isEmpty) return out;
    // A whole day is matched on the UI isolate: hand the remote a turn every
    // few ms. LOG-X7Z2W2 (SHIELD, 32,010 channels, EuroLeague / EuroCup /
    // BCL / boxing / WWE / AEW added): each 30 s poll held it 3.2-3.5 s in
    // one piece, twice in a row = Android's "not responding".
    final breather = _Breather();
    final countries = picks.countryPreferences;
    final preferredPlaylist = picks.preferredPlaylist;
    // Keep the existing capped series/network suggestions, but let a valid
    // preferred-playlist candidate reach the cap before other playlists.
    // With no preference this returns the exact original iteration order.
    Iterable<int> playlistFirst(Iterable<int> hits) {
      if (preferredPlaylist == null) return hits;
      final list = hits.toList();
      return [
        ...list.where((i) => _channels[i].playlistId == preferredPlaylist),
        ...list.where((i) => _channels[i].playlistId != preferredPlaylist),
      ];
    }

    // One guide query for the whole day. A title must name every group
    // (both teams), and the loop below checks that — so SQL only needs one
    // group per game to find every candidate. Terms containing a shorter
    // term are dropped too ("georgia bulldogs" ⊃ "georgia"). Each term is a
    // LIKE over every guide row of the day: fewer terms, faster hub.
    final now = DateTime.now().toUtc();
    // A selected future day still works; mixed My Teams dates may not expand
    // a scan across weeks. Only nearby games contribute SQL candidate terms.
    final ordered = [...games]..sort((a, b) => a.start.compareTo(b.start));
    // A game still on counts too: 30 min after kickoff its window had
    // passed, the anchor moved to a later game and the live game left the
    // guide scan, so only the viewer's pick stayed in its menu (Man City v
    // Fulham at 45', owner 2026-11-21).
    // One still "live" more than a day after its start is a feed that
    // forgot it: it would take every other game's guide days back.
    bool current(SportsGame g) {
      final (from, to) = _guideWindow(g);
      return to.isAfter(now) ||
          (g.state == GameState.live &&
              from.isAfter(now.subtract(const Duration(hours: 24))));
    }

    final anchor = ordered.where(current).firstOrNull ?? ordered.last;
    final lower = _guideWindow(anchor).$1;
    var upper = lower.add(const Duration(hours: 36));
    // A tournament or a Test sorts first by its first day, on every day it
    // is on: tomorrow's evening games must stay in the scan.
    bool severalDays(SportsGame g) => g.end != null || g.lastDay != null;
    if (severalDays(anchor)) {
      final next =
          ordered.where((g) => !severalDays(g) && current(g)).firstOrNull;
      if (next != null) {
        final from = _guideWindow(next).$1;
        final to = from.add(const Duration(hours: 24));
        if (from.difference(lower) < const Duration(hours: 60) &&
            to.isAfter(upper)) {
          upper = to;
        }
      }
    }
    final scanGames = games.where((g) {
      final (from, to) = _guideWindow(g);
      return from.isBefore(upper) && to.isAfter(lower);
    }).toList();
    final raw = <String>{};
    for (final g in scanGames) {
      if (breather.due) await breather.pause();
      final groups = _nameGroups(g);
      if (groups.isNotEmpty) {
        for (final p in groups.first) {
          if (p.trim().isNotEmpty) raw.add(p.trim());
        }
      }
      for (final p in g.league.seriesPhrases) {
        if (p.trim().isNotEmpty) raw.add(p.trim());
      }
      // Guides that write only the team codes ("TOR @ BOS"; GiladG2,
      // 2026-11-18): the usual ways a pair is written, never a bare code
      // ("tor" is in "Doctor").
      raw.addAll(_codePairTerms(g));
      // Greek clubs: the guide may write them in Greek. Both teams, since
      // a Latin term can't find a Greek title for the other one.
      for (final t in [g.home, g.away]) {
        final greek = greekTeamFor(sportsNormalize(t.name)) ??
            greekTeamFor(sportsNormalize(t.shortName));
        if (greek != null) raw.addAll(greek.stems);
      }
    }
    breather.step = 'terms';
    final fewest = _fewestTerms(raw, breather);
    final terms = fewest is Set<String> ? fewest : await fewest;
    // Back far enough for a block already on at kickoff (see [_coverBefore]).
    final earliest = lower.subtract(_coverBefore - const Duration(hours: 1));
    var latest = _guideWindow(anchor).$2;
    for (final g in scanGames) {
      final (_, to) = _guideWindow(g);
      if (to.isAfter(latest)) latest = to;
    }
    if (latest.isAfter(upper)) latest = upper;
    final List<EpgProgram> programmes = !guide || _byEpgId.isEmpty
        ? const []
        : await breather.wait(_guideHits(earliest, latest, terms));
    breather.step = 'guide hits';
    // Send log: once per day, league set and guide update ([_logRun]).
    final logKey = guide ? _logRun(anchor, games) : null;
    final described = <SportsGame>{};
    final noneDetails = <String, String>{};

    // Team leagues with series phrases (EuroLeague): a title naming the
    // series but not this game's teams still counts — Greek guides write
    // foreign clubs in Greek ("Euroleague: Χάποελ Τελ Αβίβ - Βίρτους
    // Μπολόνια", user report 2026-10-20) — unless it names another game.
    final groupsByGame = <SportsGame, List<List<String>>>{};
    final gamesByLeague = <String, List<SportsGame>>{};
    for (final g in games) {
      if (breather.due) await breather.pause();
      groupsByGame[g] = _nameGroups(g);
      (gamesByLeague[g.league.id] ??= []).add(g);
    }
    bool namesOtherGame(SportsGame g, String title) =>
        gamesByLeague[g.league.id]!.any((o) =>
            o != g &&
            (groupsByGame[o]!.every((group) => group.any(title.contains)) ||
                PwhlTeam.namesGame(o, groupsByGame[o]!, title)));
    // "PWHL Hockey" whose description is about another of the day's games.
    bool describesOtherGame(SportsGame g, String text) =>
        !PwhlTeam.describes(g, groupsByGame[g]!, text) &&
        gamesByLeague[g.league.id]!.any(
            (o) => o != g && PwhlTeam.describes(o, groupsByGame[o]!, text));

    // The guide hits by start time: a game reads only those of its own
    // window, and each title is normalized once (it was every hit for every
    // game, the title normalized again each time).
    final byStart = List<int>.generate(programmes.length, (i) => i)
      ..sort((a, b) {
        final c = programmes[a].start.compareTo(programmes[b].start);
        return c != 0 ? c : a.compareTo(b);
      });
    final starts = [for (final i in byStart) programmes[i].start];
    final titles = List<String?>.filled(programmes.length, null);
    final descriptions = List<String?>.filled(programmes.length, null);

    for (final g in games) {
      if (breather.due) await breather.pause();
      breather.step = g.league.id;
      // A guide programme naming the game on a channel the viewer hid.
      String? hiddenInGuide;
      final found = <String, ChannelMatch>{};

      /// The schedule's network on a channel already found ([hits] of the
      /// network pass), see [ChannelMatch.broadcaster].
      void listed(int index, String network, bool alone) {
        final c = _channels[index];
        final m = found[c.id];
        if (m == null || m.broadcaster != null) return;
        final sure = m.reason == MatchReason.guide && m.gameEvidence;
        if (!sure && !(alone && m.reason == MatchReason.network)) return;
        found[c.id] = ChannelMatch(m.channel, m.reason, m.score,
            detail: m.detail,
            gameEvidence: m.gameEvidence,
            broadcaster: network);
      }

      void add(int index, MatchReason reason, int score,
          [String? detail, bool gameEvidence = false]) {
        final c = _channels[index];
        final existing = found[c.id];
        if (existing == null || existing.score < score) {
          found[c.id] = ChannelMatch(c, reason, score,
              detail: detail,
              gameEvidence: gameEvidence || (existing?.gameEvidence ?? false));
        } else if (gameEvidence && !existing.gameEvidence) {
          found[c.id] = ChannelMatch(c, existing.reason, existing.score,
              detail: existing.detail, gameEvidence: true);
        }
      }

      final picked = picks.channelIdFor(g);
      if (picked != null) {
        final i = _byId[picked];
        if (i != null) add(i, MatchReason.pick, 1000);
      }

      // 2. Event channels naming both teams (event sports: the event).
      final groups = groupsByGame[g]!;
      Set<int>? named;
      for (final group in groups) {
        final hits = _channelsNaming(group);
        named = named == null ? hits : named.intersection(hits);
        if (named.isEmpty) break;
      }
      for (final i in named ?? const <int>{}) {
        if (g.league.id == 'racing.motogp' &&
            _isNotMotoGpSession(_names[i], _channels[i].sourceName)) {
          continue;
        }
        final d = _dateInName(_names[i]);
        if (d != null && !_dateFitsGame(d, g)) continue;
        // The same two schools often play twice in two days, men and women,
        // and ESPN+ names both alike ("Rider vs. Manhattan"): 272 games on
        // Jan 16, 2027 listed 124 channels of the other game. The start time
        // in the name tells them apart.
        var onTime = 0;
        if (g.league.isCollege) {
          if (_otherCollegeSide(g.league, _names[i])) continue;
          final gap = _writtenStartGap(g, _channels[i].sourceName);
          if (gap != null && gap > _collegeStartSlack) continue;
          if (gap != null && gap.inMinutes <= 15) onTime = 5;
        }
        add(
            i,
            MatchReason.name,
            (d != null ? 120 : 100) + onTime + _regionBias(i, g.league),
            null,
            true);
      }

      // "PWHL 03: Boston @ Seattle": the cities, where the name also says the
      // league (the NHL and the NBA play in most of them).
      if (PwhlTeam.isPwhl(g.league)) {
        for (final i in _channelsNaming(const [' pwhl ', ' lphf '])) {
          if (!PwhlTeam.namesGame(g, groups, _names[i])) continue;
          final d = _dateInName(_names[i]);
          if (d != null && !_dateFitsGame(d, g)) continue;
          add(i, MatchReason.name,
              (d != null ? 120 : 100) + _regionBias(i, g.league), null, true);
        }
      }

      // 2a. Fights: one fighter's name on a fight channel ("DAZN PPV:
      // Canelo") counts too, below both names (user report, 1.0.51: no
      // stream found though several named Canelo). Names of 5+ letters
      // only, so a short surname can't hit unrelated channels.
      if (g.league.kind == SportsKind.fight && groups.length == 2) {
        for (final group in groups) {
          final distinctive = [
            for (final p in group)
              if (p.trim().length >= 5) p,
          ];
          if (distinctive.isEmpty) continue;
          for (final i in _channelsNaming(distinctive)) {
            if (!_fightChannelCue.hasMatch(_names[i])) continue;
            final d = _dateInName(_names[i]);
            if (d != null && !_dateFitsGame(d, g)) continue;
            add(i, MatchReason.name, 75 + _regionBias(i, g.league), null, true);
          }
        }
      }

      // 2b. A team's own channel: one team's full name plus the league
      // ("US - NBA TEAMS - ATLANTA HAWKS FHD"). Providers carry every
      // team's local broadcast that way, without a guide (NBA user report,
      // 2026-10-21: Hawks-Magic and Jazz-Grizzlies had nothing else). The
      // full name only — "heat" or "magic" alone would hit other channels.
      if (g.league.kind == SportsKind.team) {
        final league = sportsNormalize(g.league.shortName).trim();
        if (league.length >= 2) {
          for (final t in [g.home, g.away]) {
            final full = sportsNormalize(t.name).trim();
            if (full.split(' ').length < 2) continue;
            for (final i in _channelsNaming([full])) {
              if (!_names[i].trim().split(' ').contains(league)) continue;
              // A dated event feed is not a permanent team channel. Apply
              // the same stale-date guard as the both-team event path above.
              final date = _dateInName(_names[i]);
              if (date != null && !_dateFitsGame(date, g)) continue;
              final bias = _regionBias(i, g.league);
              if (bias < 0) continue;
              add(i, MatchReason.teamChannel, 65 + bias, t.shortName);
            }
          }
        }
      }

      // 2c. Event channels in team codes, without a guide ("B01: 7pm CHA @
      // DET", "FB01 : 8:15 DAL @ PHI", user report 2026-10-28). Codes are
      // short and shared across sports (DAL, PHI), so both codes AND the
      // written time must fit: away @ home (either order for "vs"), the
      // start in Eastern time (or the zone the name gives, or the device's).
      // A group naming a sport ("Basketball", "Baseball Playoffs") must be
      // this game's: an NHL and an NBA DET @ TOR can share a 7pm start.
      if (g.league.kind == SportsKind.team &&
          _abbrEvents.isNotEmpty &&
          g.home.abbreviation.isNotEmpty &&
          g.away.abbreviation.isNotEmpty) {
        final home = _canonicalAbbr(g.home.abbreviation.toUpperCase());
        final away = _canonicalAbbr(g.away.abbreviation.toUpperCase());
        int clock(DateTime t) => (t.hour % 12) * 60 + t.minute;
        final eastern = g.start.add(_easternOffset(g.start));
        final local = clock(g.start.toLocal());
        final sport = g.league.espnPath.split('/').first;
        for (var n = 0; n < _abbrEvents.length; n++) {
          if (n % 256 == 255 && breather.due) await breather.pause();
          final e = _abbrEvents[n];
          if (e.sports.isNotEmpty && !e.sports.contains(sport)) continue;
          final fits = e.at
              ? e.first == away && e.second == home
              : (e.first == away && e.second == home) ||
                  (e.first == home && e.second == away);
          if (!fits) continue;
          final zoneShift = switch (e.zone) {
            'c' => 1,
            'm' => 2,
            'p' => 3,
            _ => 0,
          };
          final written = clock(eastern.subtract(Duration(hours: zoneShift)));
          bool near(int a) {
            final d = (a - e.minutes).abs() % 720;
            return math.min(d, 720 - d) <= 10;
          }

          if (!near(written) && !near(local)) continue;
          final date = _dateInName(_names[e.index]);
          if (date != null && !_dateFitsGame(date, g)) continue;
          // The PWHL shares its codes with the NHL (DET @ OTT), and its
          // sport: only a name or group that says so is its, and never
          // another league's.
          if ((PwhlTeam.named(_names[e.index]) ||
                  PwhlTeam.named(sportsNormalize(_channels[e.index].group))) !=
              PwhlTeam.isPwhl(g.league)) {
            continue;
          }
          add(e.index, MatchReason.name, 95 + _regionBias(e.index, g.league),
              null, true);
        }
      }

      // 3. Guide programmes naming both teams near the start time — or,
      // for event sports, the event or its series ("Formula 1: Qualifying",
      // "PGA Tour Golf").
      final (from, to) = _guideWindow(g);
      final awayCode = g.away.abbreviation.trim().toLowerCase();
      final homeCode = g.home.abbreviation.trim().toLowerCase();
      final codes = g.league.kind == SportsKind.team &&
              awayCode.length >= 2 &&
              homeCode.length >= 2 &&
              awayCode != homeCode
          ? (' $awayCode ', ' $homeCode ')
          : null;
      final series = [
        for (final p in g.league.seriesPhrases) sportsNormalize(p)
      ];
      // Starting from the window (or [_coverBefore] before kickoff) until
      // its end, read in the order the guide gave them (ties keep the
      // first, as before).
      final cover = g.start.subtract(_coverBefore);
      final laterDay = _laterTestDay(g);
      final window = <int>[
        for (var k =
                _firstAtOrAfter(starts, from.isBefore(cover) ? from : cover);
            k < byStart.length && starts[k].isBefore(to);
            k++)
          byStart[k],
      ]..sort();
      for (var n = 0; n < window.length; n++) {
        if (n % 64 == 63 && breather.due) await breather.pause();
        final p = programmes[window[n]];
        final start = p.start.toUtc();
        // A block that began before the window but is on at kickoff (UK
        // guides list the build-up: TNT Sports' "Premier League : Manchester
        // City v Fulham" 06:00-10:00 for a 07:30 kickoff, owner 2026-11-21):
        // it counts when it names the teams, checked below.
        final covers = g.end == null &&
            !laterDay &&
            start.isBefore(from) &&
            !start.isBefore(g.start.subtract(_coverBefore)) &&
            p.stop.toUtc().isAfter(g.start.add(const Duration(minutes: 15)));
        if ((start.isBefore(from) && !covers) || !start.isBefore(to)) {
          continue;
        }
        // This morning's play is over: only what is on now or later.
        if (laterDay && !p.stop.toUtc().isAfter(now)) continue;
        final title = titles[window[n]] ??= sportsNormalize(p.title);
        if (g.league.id == 'racing.motogp' &&
            _isNotMotoGpSession(title, p.title)) {
          continue;
        }
        if (g.league.isCollege && _otherCollegeSide(g.league, title)) continue;
        final byName = groups.every((group) => group.any(title.contains)) ||
            PwhlTeam.namesGame(g, groups, title);
        // Both team codes as words ("TOR @ BOS", GiladG2 on Discord,
        // 2026-11-18): some guides write only those.
        final byCode = !byName &&
            codes != null &&
            title.contains(codes.$1) &&
            title.contains(codes.$2) &&
            PwhlTeam.named(title) == PwhlTeam.isPwhl(g.league);
        // UK guides title the strand ("Live Premier League Football",
        // "Super Sunday") and name the teams in the description, which the
        // guide scan keeps for such titles only (EpgDatabase.sportsCues,
        // LOG-HEATF2). It counts when it names both teams and no other game
        // of the league.
        var byDescription = false;
        if (!byName && !byCode && p.description != null) {
          final text =
              descriptions[window[n]] ??= sportsNormalize(p.description!);
          byDescription = groups.every((group) => group.any(text.contains)) &&
              !(g.league.kind == SportsKind.team && namesOtherGame(g, text)) &&
              !(g.league.id == 'racing.motogp' &&
                  _isNotMotoGpSession(text, p.description));
        }
        if (!byName &&
            !byCode &&
            !byDescription &&
            (!series.any(title.contains) ||
                (_isBrazilian(g.league) &&
                    _brazilNotTheSeries.hasMatch(title)))) {
          continue;
        }
        // A series title alone ("Premier League") doesn't make a long block
        // this game's: only the teams do.
        if (covers && !byName && !byCode && !byDescription) continue;
        if (!byName &&
            g.league.kind == SportsKind.team &&
            namesOtherGame(g, title)) {
          continue;
        }
        // "PWHL Hockey" on two channels at once: the arena says which.
        if (!byName &&
            !byCode &&
            !byDescription &&
            p.description != null &&
            PwhlTeam.isPwhl(g.league)) {
          final text =
              descriptions[window[n]] ??= sportsNormalize(p.description!);
          if (describesOtherGame(g, text)) continue;
          byDescription = PwhlTeam.describes(g, groups, text);
        }
        if (byDescription) described.add(g);
        final diff = g.end != null || laterDay || covers
            ? 0 // golf, a Test: all day; a block on at kickoff: right on time
            : start.difference(g.start).inMinutes;
        if ((byName || byCode || byDescription) &&
            !_byEpgId.containsKey(p.channelId)) {
          hiddenInGuide ??= _hiddenByEpgId[p.channelId];
        }
        for (final i in _byEpgId[p.channelId] ?? const <int>[]) {
          add(
              i,
              MatchReason.guide,
              (byName ? 80 : (byDescription ? 78 : (byCode ? 75 : 70))) -
                  math.min(diff.abs(), 60) ~/ 6 +
                  _regionBias(i, g.league),
              p.title,
              true);
        }
      }

      // 3b. Event sports: channels named after the series ("Sky Sports F1",
      // "NASCAR"), a few at most — they carry it, if not always live. Not
      // team leagues: "EuroLeague 03 | ..." channels are one game each.
      if (series.isNotEmpty && g.league.kind != SportsKind.team) {
        var taken = 0;
        for (final i in playlistFirst(_channelsNaming(series))) {
          if (taken >= 3) break;
          if (g.league.id == 'racing.motogp' &&
              _isNotMotoGpSession(_names[i], _channels[i].sourceName)) {
            continue;
          }
          if (_regionBias(i, g.league) < 0) continue;
          add(i, MatchReason.name, 60 + _regionBias(i, g.league));
          taken++;
        }
      }

      // 4. National networks, exact channel name only — or, for regional
      // networks and local stations, the names they go by
      // ([_networkAliases], [_callSign]).
      for (final network in g.broadcasts) {
        final upper = network.toUpperCase().trim();
        if (_streamingOnly.contains(upper)) continue;
        final key = canonicalChannelKey(network);
        var hits = _byCanonical[key] ?? const <int>[];
        final usNames = _usNetworkNames[upper];
        if (hits.isEmpty && usNames != null) {
          final identities = usNames.map(canonicalChannelKey).toSet();
          hits = (_channelsNaming(usNames).where((i) {
            final n = _names[i];
            if (!n.contains(' us ') ||
                n.contains(' plus ') ||
                n.contains(' alternate ')) {
              return false;
            }
            // "(D)" is one provider's decoration on its channel names.
            final name = _channels[i]
                .name
                .replaceAll(RegExp(r'\s*\(D\)\s*', caseSensitive: false), ' ');
            return identities.contains(canonicalChannelKey(name));
          }).toList()
                ..sort((a, b) => _names[a].length.compareTo(_names[b].length)))
              .toList();
        } else if (hits.isEmpty) {
          final call = _callSign.firstMatch(upper)?.group(1);
          final phrases = _networkAliases[upper] ??
              (call != null ? [call.toLowerCase()] : const <String>[]);
          if (phrases.isNotEmpty) {
            hits = (_channelsNaming(phrases).toList()
                  ..sort(
                      (a, b) => _names[a].length.compareTo(_names[b].length)))
                .toList();
          }
        }
        if (picks.preferQuality) {
          hits = preferSportsSources([
            for (final index in hits)
              ChannelMatch(_channels[index], MatchReason.network, 0)
          ]).map((m) => _byId[m.channel.id]!).toList();
        }
        var taken = 0;
        for (final i in playlistFirst(hits)) {
          if (taken >= 3) break;
          // Same name, different country's channel ("RU: TNT" is not TNT).
          final bias = _regionBias(i, g.league);
          if (bias < 0) continue;
          add(i, MatchReason.network, 50 + bias, network);
          taken++;
        }
        if (hits.isNotEmpty && countries.selected.contains('US')) {
          final alone = _listedAlone(g, upper, games);
          for (final i in hits) {
            listed(i, network, alone);
          }
        }
      }

      final list = found.values.toList()
        ..sort((x, y) {
          final s = y.score.compareTo(x.score);
          return s != 0
              ? s
              : x.channel.sourceName.length
                  .compareTo(y.channel.sourceName.length);
        });
      final key = SportsChannelPicks.eventKey(g);
      out[key] = distinctCopiesFirst(
          picks.orderMatches(list, countries: countries), limit);
      if (list.isNotEmpty) {
        _noMatch.remove(key);
        continue;
      }
      if (!guide) continue; // Why there is none: the full pass says.
      var hiddenChannel = hiddenInGuide;
      if (hiddenChannel == null && _hidden.isNotEmpty && groups.isNotEmpty) {
        final known = _hiddenHits[key];
        if (known != null) {
          hiddenChannel = known.isEmpty ? null : known;
        } else {
          final hits = _hiddenHits;
          final names = await breather.wait(_hiddenNormalized());
          final hidden = _hidden;
          for (var i = 0; i < names.length && i < hidden.length; i++) {
            if (i % 5000 == 4999) {
              await breather.wait(Future<void>.delayed(Duration.zero));
            }
            if (groups.every((group) => group.any(names[i].contains))) {
              hiddenChannel = hidden[i].sourceName;
              break;
            }
          }
          hits[key] = hiddenChannel ?? '';
        }
      }
      if (hiddenChannel != null) {
        _noMatch[key] = NoMatch(NoMatchCause.hiddenChannel, hiddenChannel);
        continue;
      }
      // Under half the channels listed at kickoff: the guide hasn't
      // reached the game yet, whatever a few week-long listings say. Only
      // for games still to come: ended programmes are deleted, so every
      // past kickoff would look uncovered.
      final coverage = g.start.isAfter(DateTime.now())
          ? await breather.wait(_epg.guideCoverageAt(g.start))
          : null;
      _noMatch[key] = NoMatch(coverage != null && coverage < 0.5
          ? NoMatchCause.guideNotReaching
          : NoMatchCause.notFound);
      if (logKey != null &&
          noneDetails.length < _noneLinesPerRun &&
          _loggedNone.add('$key|${_epg.lastUpdated?.millisecondsSinceEpoch}')) {
        noneDetails[key] = await _noneDetail(
            g, groups, [for (final i in window) programmes[i]], breather);
      }
    }
    _dropStationsShowingOtherGames(games, out);
    if (logKey != null) {
      _logSummary(logKey, games, out, described, noneDetails, terms.length,
          programmes.length, countries.selected);
    }
    breather.report(games.length);
    return out;
  }

  // --------------------------------------------------------------- Send log

  /// Runs already summed up in Send log (day, leagues, games, guide update,
  /// channels): the 30 s poll asks the same again and logs nothing.
  static final _loggedRuns = <String>{};

  /// Games whose "none for" line was written (with the guide update).
  static final _loggedNone = <String>{};

  static const _noneLinesPerRun = 10;

  /// Tests: forget what was logged.
  static void debugResetLog() {
    _loggedRuns.clear();
    _loggedNone.clear();
  }

  /// The Send-log key of this run, or null when it was logged already.
  String? _logRun(SportsGame anchor, List<SportsGame> games) {
    final day = anchor.start.toUtc().toIso8601String().substring(0, 10);
    final leagues = {for (final g in games) g.league.id}.toList()..sort();
    final key = '$day|${leagues.join(',')}|${games.length}|'
        '${_epg.lastUpdated?.millisecondsSinceEpoch}|${_channels.length}';
    if (_loggedRuns.contains(key)) return null;
    if (_loggedRuns.length >= 64) _loggedRuns.remove(_loggedRuns.first);
    _loggedRuns.add(key);
    return '$day ${leagues.join(',')}';
  }

  void _logSummary(
      String run,
      List<SportsGame> games,
      Map<String, List<ChannelMatch>> out,
      Set<SportsGame> described,
      Map<String, String> noneDetails,
      int terms,
      int rows,
      Set<String> countries) {
    final by = <MatchReason, int>{};
    final causes = <NoMatchCause, int>{};
    var found = 0;
    for (final g in games) {
      final key = SportsChannelPicks.eventKey(g);
      final list = out[key] ?? const <ChannelMatch>[];
      if (list.isNotEmpty) {
        found++;
        for (final r in {for (final m in list) m.reason}) {
          by.update(r, (n) => n + 1, ifAbsent: () => 1);
        }
      } else if (_noMatch[key] case final why?) {
        causes.update(why.cause, (n) => n + 1, ifAbsent: () => 1);
      }
    }
    // Per reason: the games with at least one channel found that way.
    debugPrint('SportsMatch: $run ${games.length} games, $found with '
        'channels (${[
      for (final r in MatchReason.values) '${r.name} ${by[r] ?? 0}'
    ].join(', ')}; description ${described.length}), '
        '${games.length - found} none [${[
      for (final c in NoMatchCause.values) '${c.name} ${causes[c] ?? 0}'
    ].join(', ')}]; guide $rows rows over $terms terms, '
        '${_channels.length} channels'
        '${countries.isEmpty ? '' : '; prefers ${countries.join(', ')}'}');
    for (final g in games) {
      final detail = noneDetails[SportsChannelPicks.eventKey(g)];
      if (detail == null) continue;
      debugPrint('SportsMatch: none for ${g.home.name} v ${g.away.name} '
          '${g.start.toUtc().toIso8601String().substring(11, 16)}Z '
          '${g.league.id}: $detail');
    }
  }

  /// What was near a game left without a channel: channel names with one
  /// team, and the guide rows of its window the day's scan found (they name
  /// the home team in the title, or in a cue title's description), with
  /// ESPN's broadcasters. Says at once whether it's team spellings, guide
  /// data or broadcasters. No guide read of its own.
  Future<String> _noneDetail(SportsGame g, List<List<String>> groups,
      List<EpgProgram> window, _Breather breather) async {
    String quote(String s) =>
        '"${s.length > 60 ? '${s.substring(0, 60)}...' : s}"';
    final named = <int>{};
    for (final group in groups) {
      named.addAll(_channelsNaming(group));
    }
    final home = groups.isEmpty ? const <String>[] : groups.first;
    var inGuide = 0;
    String? guideExample;
    for (var n = 0; n < window.length; n++) {
      if (n % 64 == 63 && breather.due) await breather.pause();
      final p = window[n];
      final text = '${sportsNormalize(p.title)}'
          '${sportsNormalize(p.description ?? '')}';
      if (!home.any(text.contains)) continue;
      inGuide++;
      final i = _byEpgId[p.channelId]?.firstOrNull;
      guideExample ??= '${quote(p.title)} on '
          '${i == null ? 'a channel not in the list' : _channels[i].name}';
    }
    final example =
        named.isEmpty ? '' : ' (${quote(_channels[named.first].name)})';
    return 'channel names with one team ${named.length}$example, '
        'guide rows naming ${g.home.name} $inGuide'
        '${guideExample == null ? '' : ' ($guideExample)'}, '
        'broadcasts ${g.broadcasts.isEmpty ? 'none' : g.broadcasts.join(', ')}';
  }

  /// Whether [network] (upper case) can only be showing [g]: a national
  /// network without regional windows for this league, and no other of the
  /// [games] on it starts within two hours.
  static bool _listedAlone(
          SportsGame g, String network, List<SportsGame> games) =>
      _usNational.contains(network) &&
      !(_regionalWindows.contains(network) &&
          _regionalWindowLeagues.contains(g.league.id)) &&
      !games.any((other) =>
          !identical(other, g) &&
          other.id != g.id &&
          other.start.difference(g.start).abs() < const Duration(hours: 2) &&
          other.broadcasts.any((name) => name.toUpperCase().trim() == network));

  /// Games at the same time must not all point to one station: a channel
  /// the guide confirms is showing game A is dropped from an overlapping
  /// game B where it is only a guess (network/series/team fallback), with
  /// all its quality copies. Saved picks and B's own confirmed matches stay
  /// (user report 2026-11-05: simultaneous games all sent to one 4K
  /// station).
  void _dropStationsShowingOtherGames(
      List<SportsGame> games, Map<String, List<ChannelMatch>> out) {
    String station(Channel c) {
      final key = channelCopyKey(c.sourceName);
      return key.isEmpty ? c.id : key;
    }

    final confirmed = <SportsGame, Set<String>>{};
    for (final g in games) {
      final list = out[SportsChannelPicks.eventKey(g)];
      if (list == null) continue;
      final stations = {
        for (final m in list)
          if (isConfirmedMatch(m)) station(m.channel)
      };
      if (stations.isNotEmpty) confirmed[g] = stations;
    }
    if (confirmed.isEmpty) return;
    for (final g in games) {
      final key = SportsChannelPicks.eventKey(g);
      final list = out[key];
      if (list == null || list.isEmpty) continue;
      final taken = <String>{
        for (final e in confirmed.entries)
          if (e.key != g && gamesOverlap(e.key, g)) ...e.value
      };
      if (taken.isEmpty) continue;
      final own = confirmed[g] ?? const <String>{};
      final kept = [
        for (final m in list)
          if (m.reason == MatchReason.pick ||
              isConfirmedMatch(m) ||
              own.contains(station(m.channel)) ||
              !taken.contains(station(m.channel)))
            m
      ];
      if (kept.length == list.length) continue;
      out[key] = kept;
      if (kept.isEmpty) _noMatch[key] = const NoMatch(NoMatchCause.notFound);
    }
  }

  /// Channels whose name contains every word of [query] — the manual
  /// "Pick channel" search. Empty query = nothing.
  List<Channel> search(String query, {int limit = 200}) {
    final words = sportsNormalize(query)
        .trim()
        .split(' ')
        .where((w) => w.isNotEmpty)
        .toList();
    if (words.isEmpty) return const [];
    final out = <Channel>[];
    for (var i = 0; i < _names.length && out.length < limit; i++) {
      final n = _names[i];
      if (words.every((w) => n.contains(w))) out.add(_channels[i]);
    }
    return out;
  }
}

/// The guide (or an event channel naming the game) says this channel is
/// showing the game, or the viewer chose it - not just a network, series or
/// team guess.
bool isConfirmedMatch(ChannelMatch m) =>
    m.gameEvidence ||
    m.reason == MatchReason.guide ||
    m.reason == MatchReason.pick;

/// Whether two games are on at the same time (kickoff to end, or a
/// three-hour estimate when the feed gives no end).
bool gamesOverlap(SportsGame a, SportsGame b) {
  DateTime end(SportsGame g) => g.end ?? g.start.add(const Duration(hours: 3));
  return a.start.isBefore(end(b)) && b.start.isBefore(end(a));
}

final _uhdName = RegExp(r'\b(4K|UHD|2160P?)\b');
final _fhdName = RegExp(r'\b(FHD|1080P?)\b');
final _hdName = RegExp(r'\bHD\b');
final _sdName = RegExp(r'\bSD\b');

int _sportsQuality(Channel c) {
  if (Real4kChannels.contains(c.id)) return 5;
  final name = c.sourceName.toUpperCase();
  if (_uhdName.hasMatch(name)) return 4;
  if (_fhdName.hasMatch(name)) return 3;
  if (_hdName.hasMatch(name)) return 2;
  if (_sdName.hasMatch(name)) return 0;
  return 1;
}

/// Saved choices first, then 4K sources confirmed to show the game, across
/// all broadcasters. A 4K channel that is only a network/series guess no
/// longer jumps ahead of the channel the guide says is showing the game.
/// Among the other confirmed sources the higher quality goes first; the
/// remaining fallbacks keep the existing copy/score ordering.
List<ChannelMatch> preferSportsSources(List<ChannelMatch> matches) {
  // Read off each channel's name once: the sorts ask for it over and over.
  final known = Map<Channel, int>.identity();
  int qualityOf(Channel c) => known[c] ??= _sportsQuality(c);
  final groups = <String, List<ChannelMatch>>{};
  for (final m in matches) {
    final key = channelCopyKey(m.channel.sourceName);
    (groups[key.isEmpty ? m.channel.id : key] ??= []).add(m);
  }
  for (final group in groups.values) {
    group.sort((a, b) {
      if (a.reason == MatchReason.pick || b.reason == MatchReason.pick) {
        return b.score.compareTo(a.score);
      }
      final quality = qualityOf(b.channel).compareTo(qualityOf(a.channel));
      return quality != 0 ? quality : b.score.compareTo(a.score);
    });
  }
  final ordered = [for (final group in groups.values) ...group];
  final previousOrder = {for (final (i, m) in ordered.indexed) m: i};
  int priority(ChannelMatch m) =>
      m.reason == MatchReason.pick && m.score >= 1000
          ? 3
          : qualityOf(m.channel) >= 4 && isConfirmedMatch(m)
              ? 2
              : m.reason == MatchReason.pick
                  ? 1
                  : 0;
  ordered.sort((a, b) {
    final rank = priority(b).compareTo(priority(a));
    if (rank != 0) return rank;
    if (priority(a) == 3 || priority(a) == 1) {
      final pick = b.score.compareTo(a.score);
      if (pick != 0) return pick;
    } else if (priority(a) == 2) {
      final quality = qualityOf(b.channel).compareTo(qualityOf(a.channel));
      if (quality != 0) return quality;
      final evidence = b.score.compareTo(a.score);
      if (evidence != 0) return evidence;
    }
    return previousOrder[a]!.compareTo(previousOrder[b]!);
  });
  // The other confirmed sources: best quality first, in the slots they
  // already hold (guesses keep their places around them).
  final slots = [
    for (final (i, m) in ordered.indexed)
      if (priority(m) == 0 && isConfirmedMatch(m)) i
  ];
  final byQuality = [...slots]..sort((x, y) {
      final quality = qualityOf(ordered[y].channel)
          .compareTo(qualityOf(ordered[x].channel));
      return quality != 0 ? quality : x.compareTo(y);
    });
  final moved = [for (final i in byQuality) ordered[i]];
  for (final (n, i) in slots.indexed) {
    ordered[i] = moved[n];
  }
  return ordered;
}

/// Hands the event loop a turn once [slice] of work went by, so a long match
/// never holds the remote ([SportsChannelMatcher.matchDay]).
class _Breather {
  _Breather();

  static const slice = Duration(milliseconds: 8);
  final _watch = Stopwatch()..start();

  bool get due => _watch.elapsed >= slice;

  Future<void> pause() async {
    await wait(Future<void>.delayed(Duration.zero));
    _watch.reset();
  }

  /// Send log only: the longest piece without a wait, and what it was doing.
  String step = 'names';
  final _piece = Stopwatch()..start();
  int _longestMs = 0;
  String _longestStep = '';

  void _endPiece() {
    final ms = _piece.elapsedMilliseconds;
    if (ms <= _longestMs) return;
    _longestMs = ms;
    _longestStep = step;
  }

  /// Awaits [work]: the piece before it is over, the next one starts after.
  Future<T> wait<T>(Future<T> work) async {
    _endPiece();
    final out = await work;
    _piece.reset();
    return out;
  }

  void report(int games) {
    _endPiece();
    if (_longestMs < 100) return;
    debugPrint('SportsMatch: longest piece without a pause ${_longestMs}ms '
        '($_longestStep), $games games');
  }
}
