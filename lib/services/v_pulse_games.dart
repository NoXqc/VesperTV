// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import '../models/sports.dart';
import '../models/v_pulse.dart';
import 'multiview_sports.dart';
import 'sports_channel_matcher.dart' show SportsChannelPicks;

/// Builds and maintains the V-Pulse strip's card list (`List<PulseGame>`) from
/// successive snapshots of matched live games (`dev-notes/v-pulse-plan.md`).
///
/// Pure Dart: the clock [now] is always passed in, with no network, storage,
/// or widget dependencies.
class VPulseGames {
  /// How long a score increase keeps [PulseBadge.scored].
  static const Duration scoredDuration = Duration(minutes: 3);

  /// How long a soccer red card keeps [PulseBadge.redCard] (in match minutes).
  static const int redCardMinutes = 5;

  /// How long an ended or temporarily missing game stays on the strip before
  /// leaving (never removed while `holdEnded` is true).
  static const Duration retentionDuration = Duration(minutes: 3);

  final List<_TrackedGame> _order = [];
  final Map<String, _ScoreHistory> _scores = {};
  final Set<String> _retiredEnded = {};
  String? _lastLeagueId;

  /// Updates the card list from the latest [liveGames] snapshot at [now].
  ///
  /// - [homeId]: the viewer's home / pinned game id (`PulseGame.id`). Sorts
  ///   first on entry and sets [PulseGame.pinned].
  /// - [followedTeams]: the viewer's My Teams, sorted after [homeId] on entry.
  /// - [leagueId]: when non-null, keeps only games in that league.
  /// - [hiddenIds]: game ids the viewer hid; removed at once.
  /// - [holdEnded]: true while the strip has the remote — ended and missing
  ///   games stay until this is false.
  List<PulseGame> update(
    List<LiveGameChannel> liveGames, {
    required DateTime now,
    String? homeId,
    Set<FollowedTeam> followedTeams = const {},
    String? leagueId,
    Set<String> hiddenIds = const {},
    bool holdEnded = false,
  }) {
    if (leagueId != _lastLeagueId) {
      _lastLeagueId = leagueId;
      if (leagueId != null) {
        _order.removeWhere((e) => e.live.game.league.id != leagueId);
      }
    }

    final incoming = <String, LiveGameChannel>{};
    for (final item in liveGames) {
      if (item.matches.isEmpty) continue;
      if (leagueId != null && item.game.league.id != leagueId) continue;
      final id = SportsChannelPicks.eventKey(item.game);
      if (hiddenIds.contains(id)) continue;
      if (_retiredEnded.contains(id) && item.game.state == GameState.post) {
        continue;
      }
      if (item.game.state != GameState.post) {
        _retiredEnded.remove(id);
      }
      incoming[id] = item;
    }

    final kept = <_TrackedGame>[];
    final seen = <String>{};
    for (final entry in _order) {
      if (hiddenIds.contains(entry.id)) continue;
      final fresh = incoming[entry.id];
      if (fresh != null) {
        seen.add(entry.id);
        entry.live = fresh;
        entry.missingSince = null;
        _recordScore(entry.id, fresh.game, now);
        if (fresh.game.state == GameState.post) {
          entry.endedAt ??= now;
          if (!holdEnded && now.difference(entry.endedAt!) >= retentionDuration) {
            _retiredEnded.add(entry.id);
            continue;
          }
        } else {
          entry.endedAt = null;
        }
        kept.add(entry);
      } else if (entry.endedAt != null) {
        if (!holdEnded && now.difference(entry.endedAt!) >= retentionDuration) {
          _retiredEnded.add(entry.id);
          continue;
        }
        kept.add(entry);
      } else {
        // Missing is not ended: a game can disappear when its channel stops
        // matching. Keep its card and last score with no badge for 3 minutes,
        // and keep its slot if it returns.
        entry.missingSince ??= now;
        if (!holdEnded &&
            now.difference(entry.missingSince!) >= retentionDuration) {
          continue;
        }
        kept.add(entry);
      }
    }

    final added = <MapEntry<String, LiveGameChannel>>[
      for (final e in incoming.entries)
        if (!seen.contains(e.key)) e,
    ];
    if (added.length > 1) {
      added.sort((a, b) => _compareInitial(
            a.key,
            a.value.game,
            b.key,
            b.value.game,
            homeId: homeId,
            followedTeams: followedTeams,
          ));
    }
    for (final e in added) {
      _recordScore(e.key, e.value.game, now);
      kept.add(_TrackedGame(
        id: e.key,
        live: e.value,
        endedAt: e.value.game.state == GameState.post ? now : null,
      ));
    }

    _order
      ..clear()
      ..addAll(kept);

    return [
      for (final entry in _order)
        PulseGame(
          live: entry.live,
          badge: _badgeForEntry(entry, now),
          pinned: entry.id == homeId,
        ),
    ];
  }

  PulseBadge? _badgeForEntry(_TrackedGame entry, DateTime now) {
    if (entry.endedAt != null) return PulseBadge.ended;
    if (entry.missingSince != null) return null;
    return badgeFor(
      entry.live.game,
      now: now,
      scoredAt: _scores[entry.id]?.scoredAt,
    );
  }

  void _recordScore(String id, SportsGame game, DateTime now) {
    final home = _parseScore(game.home.score);
    final away = _parseScore(game.away.score);
    if (home == null || away == null) return;
    final prev = _scores[id];
    if (prev == null) {
      // First sight is not a goal.
      _scores[id] = _ScoreHistory(home: home, away: away);
      return;
    }
    if (home < prev.home || away < prev.away) {
      // Disallowed goal / score correction downwards: clear badge at once.
      prev.scoredAt = null;
    } else if (home > prev.home || away > prev.away) {
      prev.scoredAt = now;
    }
    prev.home = home;
    prev.away = away;
  }

  /// The highest-priority [PulseBadge] for [game] at [now], or null when none
  /// applies (`dev-notes/v-pulse-plan.md` section 3b).
  static PulseBadge? badgeFor(
    SportsGame game, {
    required DateTime now,
    DateTime? scoredAt,
  }) {
    if (game.state == GameState.post) return PulseBadge.ended;
    if (game.state != GameState.live) return null;

    final sport = _sportOf(game.league);

    // 1. penalties (soccer / hockey only; never inferred from period alone)
    if ((sport == _PulseSport.soccer || sport == _PulseSport.hockey) &&
        _isShootout(game, soccer: sport == _PulseSport.soccer)) {
      return PulseBadge.penalties;
    }

    // 2. scored (3 min after score went up; never basketball)
    if (sport != _PulseSport.basketball && scoredAt != null) {
      final elapsed = now.difference(scoredAt);
      if (elapsed >= Duration.zero && elapsed <= scoredDuration) {
        return PulseBadge.scored;
      }
    }

    // 3. overtime (soccer / football / hockey / basketball)
    if (sport != _PulseSport.other && _isOvertime(game, sport)) {
      return PulseBadge.overtime;
    }

    // Intermission / halftime: prevents 0:00 break clocks or frozen halves
    // from firing finalMinutes / redZone / redCard / close.
    if (_isHalftime(game, sport)) {
      return PulseBadge.halftime;
    }

    if (sport == _PulseSport.other) return null;

    final diff = _scoreDiff(game);

    // 4. finalMinutes
    if (_isFinalMinutes(game, sport, diff)) {
      return PulseBadge.finalMinutes;
    }

    // 5. redZone (football only)
    if (sport == _PulseSport.football && (game.situation?.redZone ?? false)) {
      return PulseBadge.redZone;
    }

    // 6. redCard (soccer only, 5 match minutes after a red card)
    if (sport == _PulseSport.soccer && _hasRecentRedCard(game)) {
      return PulseBadge.redCard;
    }

    // 7. close
    if (_isClose(game, sport, diff)) {
      return PulseBadge.close;
    }

    return null;
  }

  static int _compareInitial(
    String idA,
    SportsGame a,
    String idB,
    SportsGame b, {
    String? homeId,
    required Set<FollowedTeam> followedTeams,
  }) {
    final homeCmp = (idA == homeId ? 0 : 1).compareTo(idB == homeId ? 0 : 1);
    if (homeCmp != 0) return homeCmp;

    final followCmp = (_isFollowed(a, followedTeams) ? 0 : 1)
        .compareTo(_isFollowed(b, followedTeams) ? 0 : 1);
    if (followCmp != 0) return followCmp;

    final liveCmp = (a.state == GameState.live ? 0 : 1)
        .compareTo(b.state == GameState.live ? 0 : 1);
    if (liveCmp != 0) return liveCmp;

    final diffCmp =
        (_scoreDiff(a) ?? (1 << 20)).compareTo(_scoreDiff(b) ?? (1 << 20));
    if (diffCmp != 0) return diffCmp;

    final progressCmp = _progressOf(b).compareTo(_progressOf(a));
    if (progressCmp != 0) return progressCmp;

    final startCmp = a.start.compareTo(b.start);
    if (startCmp != 0) return startCmp;

    return idA.compareTo(idB);
  }

  static bool _isFollowed(SportsGame game, Set<FollowedTeam> followed) {
    if (followed.isEmpty) return false;
    return followed.contains(FollowedTeam(game.league.id, game.home.id)) ||
        followed.contains(FollowedTeam(game.league.id, game.away.id));
  }

  static _PulseSport _sportOf(SportsLeague league) {
    if (league.soccer || league.sport == 'soccer') return _PulseSport.soccer;
    return switch (league.sport) {
      'football' => _PulseSport.football,
      'hockey' => _PulseSport.hockey,
      'basketball' => _PulseSport.basketball,
      _ => _PulseSport.other,
    };
  }

  /// Men's college basketball plays two 20-minute halves; women's college
  /// basketball, NBA, WNBA and international leagues play four quarters.
  static bool _isMensCollegeBasketball(SportsLeague league) =>
      league.espnPath == 'basketball/mens-college-basketball';

  static int? _parseScore(String? raw) {
    if (raw == null) return null;
    return int.tryParse(raw.trim());
  }

  static int? _scoreDiff(SportsGame game) {
    final first = _parseScore(game.first.score);
    final second = _parseScore(game.second.score);
    if (first == null || second == null) return null;
    return (first - second).abs();
  }

  static bool _isShootout(SportsGame game, {required bool soccer}) {
    if (game.shootout) return true;
    final text = game.statusText;
    if (text.isEmpty) return false;
    if (_shootoutWordRe.hasMatch(text) || _shootoutSoRe.hasMatch(text)) {
      return true;
    }
    if (soccer && _shootoutPenaltiesRe.hasMatch(text)) {
      return true;
    }
    return false;
  }

  static bool _isOvertime(SportsGame game, _PulseSport sport) {
    final period = _periodOf(game);
    final text = game.statusText;
    switch (sport) {
      case _PulseSport.soccer:
        if (period != null && period >= 3) return true;
        final clock = _soccerClockOf(game);
        if (clock != null && clock.base > 90) return true;
        if (_extraTimeWordRe.hasMatch(text)) return true;
        if (_extraTimeAbbrRe.hasMatch(text) && !_amPmEtRe.hasMatch(text)) {
          return true;
        }
        return false;
      case _PulseSport.football:
        return (period != null && period >= 5) || _overtimeRe.hasMatch(text);
      case _PulseSport.hockey:
        return (period != null && period >= 4) || _overtimeRe.hasMatch(text);
      case _PulseSport.basketball:
        final otStart = _isMensCollegeBasketball(game.league) ? 3 : 5;
        return (period != null && period >= otStart) ||
            _overtimeRe.hasMatch(text);
      case _PulseSport.other:
        return false;
    }
  }

  static bool _isHalftime(SportsGame game, _PulseSport sport) {
    final text = game.statusText;
    if (text.isEmpty) return false;
    if (_halftimeRe.hasMatch(text) || _htAbbrRe.hasMatch(text)) return true;
    if (sport == _PulseSport.hockey && _hockeyEndOfPeriodRe.hasMatch(text)) {
      return true;
    }
    return false;
  }

  static bool _isFinalMinutes(SportsGame game, _PulseSport sport, int? diff) {
    if (diff == null) return false;
    switch (sport) {
      case _PulseSport.soccer:
        final clock = _soccerClockOf(game);
        return clock != null && clock.base >= 80 && diff <= 1;
      case _PulseSport.football:
        final period = _periodOf(game);
        final secs = _countdownSecondsOf(game);
        return period == 4 && secs != null && secs <= 300 && diff <= 8;
      case _PulseSport.hockey:
        final period = _periodOf(game);
        final secs = _countdownSecondsOf(game);
        return period == 3 && secs != null && secs <= 300 && diff <= 1;
      case _PulseSport.basketball:
        final finalPeriod = _isMensCollegeBasketball(game.league) ? 2 : 4;
        final period = _periodOf(game);
        final secs = _countdownSecondsOf(game);
        return period == finalPeriod &&
            secs != null &&
            secs <= 180 &&
            diff <= 6;
      case _PulseSport.other:
        return false;
    }
  }

  static bool _isClose(SportsGame game, _PulseSport sport, int? diff) {
    if (diff == null) return false;
    switch (sport) {
      case _PulseSport.soccer:
        final clock = _soccerClockOf(game);
        return clock != null && clock.base >= 60 && diff <= 1;
      case _PulseSport.football:
        return _periodOf(game) == 4 && diff <= 8;
      case _PulseSport.hockey:
        return _periodOf(game) == 3 && diff <= 1;
      case _PulseSport.basketball:
        final finalPeriod = _isMensCollegeBasketball(game.league) ? 2 : 4;
        return _periodOf(game) == finalPeriod && diff <= 8;
      case _PulseSport.other:
        return false;
    }
  }

  static bool _hasRecentRedCard(SportsGame game) {
    if (game.redCards.isEmpty) return false;
    final nowClock = _soccerClockOf(game);
    if (nowClock == null) return false;
    for (final card in game.redCards) {
      final cardClock = _parseSoccerClock(card.minute, allowBareInt: true);
      if (cardClock == null) continue;
      final elapsed = _soccerMinutesSince(cardClock, nowClock);
      if (elapsed >= 0 && elapsed <= redCardMinutes) return true;
    }
    return false;
  }

  /// Match minutes elapsed from [card] to [now].
  ///
  /// When a red card happens in stoppage time (e.g. `45'+4'`) and play has
  /// moved into the next half (`46'`), the clock resets to the half boundary
  /// (`45`), so elapsed play time counts from `card.base` (`46 - 45 = 1`).
  static int _soccerMinutesSince(_SoccerClock card, _SoccerClock now) {
    if (card.added > 0 && now.base > card.base) {
      return (now.base + now.added) - card.base;
    }
    return (now.base + now.added) - (card.base + card.added);
  }

  static double _progressOf(SportsGame game) {
    final sport = _sportOf(game.league);
    switch (sport) {
      case _PulseSport.soccer:
        final clock = _soccerClockOf(game);
        if (clock != null) return (clock.base + clock.added) / 90.0;
        final period = _periodOf(game) ?? 0;
        return period * 0.5;
      case _PulseSport.football:
        return _periodProgress(game, periods: 4, periodSeconds: 900);
      case _PulseSport.hockey:
        return _periodProgress(game, periods: 3, periodSeconds: 1200);
      case _PulseSport.basketball:
        return _isMensCollegeBasketball(game.league)
            ? _periodProgress(game, periods: 2, periodSeconds: 1200)
            : _periodProgress(game, periods: 4, periodSeconds: 720);
      case _PulseSport.other:
        return (_periodOf(game) ?? 0) / 10.0;
    }
  }

  static double _periodProgress(
    SportsGame game, {
    required int periods,
    required double periodSeconds,
  }) {
    final period = _periodOf(game);
    if (period == null) return 0;
    final secs = _countdownSecondsOf(game);
    final within = secs == null
        ? 0.5
        : ((periodSeconds - secs).clamp(0.0, periodSeconds) / periodSeconds);
    return ((period - 1) + within) / periods;
  }

  static int? _periodOf(SportsGame game) {
    final p = game.period;
    if (p != null && p > 0) return p;
    final text = game.statusText;
    if (text.isEmpty) return null;
    if (_p1Re.hasMatch(text)) return 1;
    if (_p2Re.hasMatch(text)) return 2;
    if (_p3Re.hasMatch(text)) return 3;
    if (_p4Re.hasMatch(text)) return 4;
    return null;
  }

  static _SoccerClock? _soccerClockOf(SportsGame game) =>
      _parseSoccerClock(game.clock, allowBareInt: true) ??
      _parseSoccerClock(game.statusText);

  static _SoccerClock? _parseSoccerClock(String? raw,
      {bool allowBareInt = false}) {
    if (raw == null) return null;
    final s = raw.trim();
    if (s.isEmpty || s.contains(':')) return null;
    final match =
        _soccerMarkRe.firstMatch(s) ?? _soccerPlusRe.firstMatch(s);
    if (match != null) {
      return (
        base: int.parse(match.group(1)!),
        added: int.tryParse(match.group(2) ?? '') ?? 0,
      );
    }
    if (allowBareInt) {
      final bare = _bareIntRe.firstMatch(s);
      if (bare != null) {
        return (base: int.parse(bare.group(1)!), added: 0);
      }
    }
    return null;
  }

  static double? _countdownSecondsOf(SportsGame game) =>
      _parseClockField(game.clock) ?? _parseStatusClock(game.statusText);

  static double? _parseClockField(String? raw) {
    if (raw == null) return null;
    final s = raw.trim();
    if (s.isEmpty) return null;
    final mmss = _clockMmSsRe.firstMatch(s);
    if (mmss != null) {
      final mins = int.parse(mmss.group(1)!);
      final secs = double.parse(mmss.group(2)!);
      if (secs >= 60) return null;
      return mins * 60 + secs;
    }
    final sub = _clockSubMinRe.firstMatch(s);
    if (sub != null) {
      final secs = double.parse(sub.group(1)!);
      if (secs >= 60) return null;
      return secs;
    }
    return null;
  }

  static double? _parseStatusClock(String raw) {
    if (raw.isEmpty) return null;
    final m = _statusMmSsRe.firstMatch(raw);
    if (m == null) return null;
    final mins = int.parse(m.group(1)!);
    final secs = double.parse(m.group(2)!);
    if (secs >= 60) return null;
    return mins * 60 + secs;
  }

  static final _shootoutWordRe = RegExp(r'\bshootout\b', caseSensitive: false);
  static final _shootoutSoRe = RegExp(r'\bSO\b');
  static final _shootoutPenaltiesRe =
      RegExp(r'\b(penalties|pens|pen)\b', caseSensitive: false);
  static final _overtimeRe =
      RegExp(r'\b(\d*OT|overtime)\b', caseSensitive: false);
  static final _extraTimeWordRe =
      RegExp(r'\b(extra\s+time|aet)\b', caseSensitive: false);
  static final _extraTimeAbbrRe = RegExp(r'\bET\b');
  static final _amPmEtRe =
      RegExp(r'(?:AM|PM)\s+ET\b', caseSensitive: false);
  static final _halftimeRe =
      RegExp(r'\b(half[\s-]?time|intermission)\b', caseSensitive: false);
  static final _htAbbrRe = RegExp(r'\bHT\b');
  static final _hockeyEndOfPeriodRe = RegExp(
    r'\bend\s+of\s+(?:1st|2nd|3rd|ot|\d+(?:st|nd|rd|th))\b',
    caseSensitive: false,
  );
  static final _p1Re = RegExp(r'\b(1st|Q1|P1)\b', caseSensitive: false);
  static final _p2Re = RegExp(r'\b(2nd|Q2|P2)\b', caseSensitive: false);
  static final _p3Re = RegExp(r'\b(3rd|Q3|P3)\b', caseSensitive: false);
  static final _p4Re = RegExp(r'\b(4th|Q4|P4)\b', caseSensitive: false);
  static final _soccerMarkRe = RegExp(r"^(\d{1,3})'(?:\s*\+\s*(\d{1,2})'?)?$");
  static final _soccerPlusRe = RegExp(r"^(\d{1,3})\s*\+\s*(\d{1,2})'?$");
  static final _bareIntRe = RegExp(r'^(\d{1,3})$');
  static final _clockMmSsRe = RegExp(r'^(\d{1,2}):(\d{2}(?:\.\d+)?)$');
  static final _clockSubMinRe = RegExp(r'^:?(\d{1,2}\.\d+)$');
  static final _statusMmSsRe = RegExp(
    r'\b(\d{1,2}):(\d{2}(?:\.\d+)?)\b(?!\s*(?:AM|PM)\b)',
    caseSensitive: false,
  );
}

enum _PulseSport { soccer, football, hockey, basketball, other }

typedef _SoccerClock = ({int base, int added});

class _TrackedGame {
  _TrackedGame({
    required this.id,
    required this.live,
    this.endedAt,
  });

  final String id;
  LiveGameChannel live;
  DateTime? endedAt;
  DateTime? missingSince;
}

class _ScoreHistory {
  _ScoreHistory({required this.home, required this.away});

  int home;
  int away;
  DateTime? scoredAt;
}
