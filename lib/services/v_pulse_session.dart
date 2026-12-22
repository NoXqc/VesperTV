// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../models/channel.dart';
import '../models/sports.dart';
import '../models/v_pulse.dart';
import 'app_log.dart';
import 'held_key_swallow.dart';
import 'multiview_sports.dart';
import 'v_pulse_games.dart';

/// V-Pulse while it is on (dev-notes/v-pulse-plan.md): which games, the card
/// the viewer is moving to, the rest before the channel changes, a channel
/// that fails. Both players (Android's and media_kit's) use this one; they
/// only play what [play] hands them and report back ([channelFailed],
/// [channelPlays]).
class VPulseSession extends ChangeNotifier implements PulseController {
  VPulseSession({
    required this.feed,
    this.quickFeed,
    required this.play,
    this.onWatched,
    this.onLeave,
    this.onStats,
    this.onMultiview,
    this.onChannelChosen,
    bool Function()? hideScores,
    bool Function()? alwaysShow,
    bool Function()? switchOnClick,
    String? initialLeagueId,
    Set<FollowedTeam> Function()? followedTeams,
    DateTime Function()? now,
  })  : _hideScores = hideScores ?? _no,
        _alwaysShow = alwaysShow ?? _no,
        _switchOnClick = switchOnClick ?? _no,
        _leagueId = initialLeagueId,
        _followedTeams = followedTeams ?? _none,
        _now = now ?? DateTime.now;

  static bool _no() => false;
  static Set<FollowedTeam> _none() => const {};

  /// Today's games with their channels ([MultiviewSports.todaysGames]): the
  /// live-only list leaves finished games out, so FINAL would never show.
  final Future<List<LiveGameChannel>> Function() feed;

  /// The games whose channels are known without the guide search, shown while
  /// the first [feed] is under way: 55 s on the Homatics just after a start,
  /// and V-Pulse looked empty until then (owner, 2026-12-21).
  final Future<List<LiveGameChannel>> Function()? quickFeed;

  /// Plays [Channel] in the full-screen player, without adding it to Recent.
  final void Function(Channel channel) play;

  /// The viewer stayed [watchedAfter] on it: now it belongs in Recent.
  final void Function(Channel channel)? onWatched;
  final VoidCallback? onLeave;
  final void Function(PulseGame game)? onStats;
  final void Function(List<Channel> channels)? onMultiview;

  /// The viewer's choice for a game played ([settledAfter]): remembered for
  /// next time. Never one that doesn't open (the owner's NHL Game Pass 01 and
  /// DAZN UK 10, 2026-12-21).
  final void Function(PulseGame game, Channel channel)? onChannelChosen;

  final bool Function() _hideScores;
  final bool Function() _alwaysShow;
  final bool Function() _switchOnClick;
  final Set<FollowedTeam> Function() _followedTeams;
  final DateTime Function() _now;

  /// Same wait as the side panel's "switch while moving": one stream per
  /// stop, not one per card.
  static const restTime = Duration(milliseconds: 700);
  static const _restTick = Duration(milliseconds: 70);
  static const hideAfter = Duration(seconds: 5);
  static const pollEvery = Duration(seconds: 30);
  static const watchedAfter = Duration(seconds: 30);

  /// A channel that plays this long works. Not at once: while a channel
  /// opens, the player still says "playing" of the one before it.
  static const settledAfter = Duration(seconds: 3);

  /// Games that haven't started, shown beside a single live one.
  static const maxUpcoming = 3;

  /// Close finishes and red cards the cards already came back for.
  final Set<String> _told = {};

  /// The session on screen.
  static VPulseSession? _current;

  /// Whether a score in [game] already shows on V-Pulse's cards: the goal
  /// alert would say it twice.
  static bool shows(SportsGame game) =>
      _current != null &&
      !_current!.hideScores &&
      _current!._games.any(
          (g) => g.game.id == game.id && g.game.league.id == game.league.id);

  var _builder = VPulseGames();
  final _hidden = <String>{};
  final _noSignal = <String>{};

  /// The channel of a game that plays when its first one failed.
  final _channelFor = <String, Channel>{};
  final _rest = ValueNotifier<double>(0);

  /// Every channel this session played, the one it started on included.
  final _asked = <String>{};

  List<LiveGameChannel> _latest = const [];
  List<PulseGame> _games = const [];
  String? _playing, _target, _home, _leagueId;
  Channel? _channel;

  /// The last game (or channel) whose picture came up: a game with no signal
  /// goes back to it.
  String? _goodId;
  Channel? _goodChannel;
  int _tries = 0;
  bool _visible = true;
  bool _loaded = false;

  /// The viewer moved along the cards: their order stays from here on.
  bool _moved = false;
  bool _loading = false;
  bool _closed = false;
  Timer? _poll, _restTimer, _hideTimer, _watched;

  @override
  List<PulseGame> get games => _games;
  @override
  String? get playingId => _playing;
  @override
  String? get targetId => _target;
  @override
  ValueListenable<double> get rest => _rest;
  @override
  bool get stripVisible => _visible;
  @override
  bool get hideScores => _hideScores();

  /// Games whose channels all failed.
  Set<String> get noSignalIds => Set.of(_noSignal);

  /// The first answer of the feed is in (before: "Looking for games").
  bool get loaded => _loaded;

  /// The league shown (null = all of the viewer's).
  String? get leagueId => _leagueId;

  /// The leagues with a live game, for the menu's Leagues picker.
  List<SportsLeague> get leagues => {
        for (final l in _latest)
          if (l.game.state == GameState.live && l.matches.isNotEmpty)
            l.game.league.id: l.game.league,
      }.values.toList();

  /// When the next game of today starts, for a strip with nothing live.
  DateTime? get nextStart {
    DateTime? next;
    for (final l in _latest) {
      if (l.game.state != GameState.pre) continue;
      if (_leagueId != null && l.game.league.id != _leagueId) continue;
      if (next == null || l.game.start.isBefore(next)) next = l.game.start;
    }
    return next;
  }

  /// Starts on the channel that plays: its game is the main game.
  Future<void> start(Channel? current) async {
    _current = this;
    _channel = _goodChannel = current;
    _settled = current != null;
    if (current != null) _asked.add(current.id);
    showStrip();
    _poll = Timer.periodic(pollEvery, (_) => unawaited(refresh()));
    final wait = Stopwatch()..start();
    unawaited(_quick(wait));
    await refresh();
    if (_closed) return;
    debugPrint('VPulse: ${_games.length} game(s) with a channel, '
        '${wait.elapsedMilliseconds} ms');
  }

  Future<void> _quick(Stopwatch wait) async {
    try {
      final found = await quickFeed?.call();
      if (found == null || _closed || _loaded) return;
      _latest = found;
      _rebuild();
      if (_games.isEmpty) return;
      debugPrint('VPulse: ${_games.length} game(s) by name, '
          '${wait.elapsedMilliseconds} ms');
      showStrip();
    } catch (e) {
      debugPrint('VPulse: no games by name (${e.runtimeType})');
    }
  }

  Future<void> refresh() async {
    if (_loading || _closed) return;
    _loading = true;
    try {
      final all = await feed();
      if (_closed) return;
      _latest = all;
      final first = !_loaded, before = _games.length;
      _loaded = true;
      // The guide found more: sorted once more, unless the viewer is already
      // on the move.
      if (first && !_moved) _builder = VPulseGames();
      _rebuild();
      if (first && (before == 0 || _games.length != before)) showStrip();
    } catch (e) {
      // The cards stay as they are; the next poll tries again.
      AppLog.add('VPulse: games not read (${e.runtimeType})');
    } finally {
      _loading = false;
    }
  }

  /// The next games, soonest first, while only one is live: something to move
  /// to, and when it starts.
  List<LiveGameChannel> get _upcoming {
    bool shown(LiveGameChannel l, GameState state) =>
        l.game.state == state &&
        l.matches.isNotEmpty &&
        (_leagueId == null || l.game.league.id == _leagueId) &&
        !_hidden.contains(_idOf(l));
    if (_latest.where((l) => shown(l, GameState.live)).length != 1) return [];
    return (_latest.where((l) => shown(l, GameState.pre)).toList()
          ..sort((a, b) => a.game.start.compareTo(b.game.start)))
        .take(maxUpcoming)
        .toList();
  }

  void _rebuild() {
    final before = {for (final g in _games) g.id: g.badge};
    final upcoming = {for (final l in _upcoming) _idOf(l)};
    final live = [
      for (final l in _latest)
        if (l.game.state == GameState.live ||
            upcoming.contains(_idOf(l)) ||
            // Finished: only a game that was on the strip says FINAL. One
            // waiting to start keeps its place.
            before.containsKey(_idOf(l)))
          l,
    ];
    if (_playing == null && _channel != null) {
      // The game on the channel V-Pulse was opened from.
      final here = live
          .where((l) =>
              l.game.state == GameState.live &&
              l.matches.any((m) => m.channel.id == _channel!.id))
          .firstOrNull;
      if (here != null) {
        _playing = _goodId = _idOf(here);
        _home ??= _playing;
        _channelFor[_playing!] = _channel!;
      }
    }
    _games = _builder.update(
      live,
      now: _now(),
      homeId: _home,
      followedTeams: _followedTeams(),
      leagueId: _leagueId,
      hiddenIds: _hidden,
      holdEnded: _target != null,
    );
    if (_target != null && !_games.any((g) => g.id == _target)) _dropTarget();
    // Something happened in another game: the strip comes back for a moment.
    if (!hideScores &&
        _games.any((g) =>
            g.id != _playing &&
            before.containsKey(g.id) &&
            before[g.id] != g.badge &&
            _isNews(g))) {
      showStrip();
      return;
    }
    notifyListeners();
  }

  /// Whether [g]'s new badge is worth bringing the cards back for. A close
  /// finish and a red card are said once per game: the score of a basketball
  /// game goes in and out of "close" all the time. Red zone, close and
  /// half-time never: with ten games on, the cards would never leave.
  bool _isNews(PulseGame g) => switch (g.badge) {
        PulseBadge.scored ||
        PulseBadge.penalties ||
        PulseBadge.overtime =>
          true,
        PulseBadge.finalMinutes ||
        PulseBadge.redCard =>
          _told.add('${g.id} ${g.badge!.name}'),
        _ => false,
      };

  static String _idOf(LiveGameChannel l) => PulseGame(live: l).id;

  PulseGame? _game(String? id) => _games.where((g) => g.id == id).firstOrNull;

  // --- the strip -----------------------------------------------------------

  @override
  void showStrip() {
    _visible = true;
    _hideSoon();
    notifyListeners();
  }

  @override
  void hideStrip() {
    _hideTimer?.cancel();
    _dropTarget();
    _visible = false;
    notifyListeners();
  }

  void _hideSoon() {
    _hideTimer?.cancel();
    if (_alwaysShow()) return;
    _hideTimer = Timer(hideAfter, () {
      // "Looking for live games" stays until there is an answer.
      if (_games.isEmpty && !_loaded) return;
      // Never hide mid-rest while auto-switching; in click mode, hide after
      // inactivity and drop the browsed target.
      if (_restTimer == null) hideStrip();
    });
  }

  // --- moving --------------------------------------------------------------

  @override
  void step(int by) {
    if (_games.isEmpty) {
      showStrip();
      return;
    }
    _moved = true;
    final from = _games.indexWhere((g) => g.id == (_target ?? _playing));
    final to = from < 0
        ? (by > 0 ? 0 : _games.length - 1)
        : (from + by) % _games.length;
    _dropTarget();
    final id = _games[to].id;
    if (id != _playing) {
      _target = id;
      if (!_switchOnClick()) {
        final clock = Stopwatch()..start();
        var ticks = 0;
        _restTimer = Timer.periodic(_restTick, (_) {
          ticks++;
          final done = ticks * _restTick.inMilliseconds;
          _rest.value =
              (done / restTime.inMilliseconds).clamp(0.0, 1.0).toDouble();
          // A box too busy for its timers still waits the real time.
          if (done >= restTime.inMilliseconds || clock.elapsed >= restTime) {
            goNow();
          }
        });
      }
    }
    showStrip();
  }

  void _dropTarget() {
    _restTimer?.cancel();
    _restTimer = null;
    _rest.value = 0;
    _target = null;
  }

  /// OK: the card being moved to plays now. On the game on screen it shows /
  /// hides the strip.
  @override
  void goNow() {
    final id = _target;
    if (id == null) {
      _visible ? hideStrip() : showStrip();
      return;
    }
    _dropTarget();
    _goTo(id);
    showStrip();
  }

  void _goTo(String id) {
    final game = _game(id);
    if (game == null || id == _playing) return;
    if (_settled && _playing != null) {
      _goodId = _playing;
      _goodChannel = _channel;
    }
    _noSignal.remove(id);
    _tries = 0;
    _playing = id;
    _open(_channelFor[id] ?? game.live.matches.first.channel);
  }

  /// The channel on now has played [settledAfter]: the one to come back to
  /// when the next game's channel fails.
  bool _settled = false;
  Timer? _settle;

  /// When [_channel] was asked for: a picture from before is the one of the
  /// channel before. Null for the channel V-Pulse started on.
  DateTime? get askedAt => _askedAt;
  DateTime? _askedAt;
  Stopwatch? _swap;

  /// Chosen by the viewer, not seen playing yet.
  (PulseGame, Channel)? _chosen;

  void _remember() {
    final chosen = _chosen;
    if (chosen == null || chosen.$2.id != _channel?.id) return;
    _chosen = null;
    onChannelChosen?.call(chosen.$1, chosen.$2);
  }

  void _open(Channel channel) {
    _channel = channel;
    _settled = false;
    _settle?.cancel();
    _settle = null;
    _askedAt = DateTime.now();
    _swap = Stopwatch()..start();
    _asked.add(channel.id);
    _watched?.cancel();
    _watched = Timer(watchedAfter, () => onWatched?.call(channel));
    play(channel);
  }

  /// The player: [channelId] shows a picture.
  void channelPlays(String channelId) {
    if (_channel?.id != channelId || _closed) return;
    if (_swap case final swap?) {
      _swap = null;
      debugPrint('VPulse: picture after ${swap.elapsedMilliseconds} ms');
    }
    if (_settled) return;
    _settle ??= Timer(settledAfter, () {
      _settled = true;
      _remember();
      if (_playing case final id?) _channelFor[id] = _channel!;
    });
  }

  /// The player: [channelId] can't be played. The game's next channel once,
  /// then the card says No signal and the last good game comes back.
  void channelFailed(String channelId) {
    final id = _playing;
    if (_channel?.id != channelId || id == null || _closed) return;
    _settle?.cancel();
    _settled = false;
    if (_swap case final swap?) {
      debugPrint('VPulse: no picture, given up after '
          '${swap.elapsedMilliseconds} ms');
    }
    if (_chosen?.$2.id == channelId) _chosen = null;
    final others = [
      for (final m in _game(id)?.live.matches ?? const [])
        if (m.channel.id != channelId) m.channel as Channel,
    ];
    if (_tries == 0 && others.isNotEmpty) {
      _tries++;
      _open(others.first);
      return;
    }
    // The channel it started on failed: nothing to go back to, the player's
    // own error screen stays.
    if (_goodId == id || _goodChannel == null) return;
    _channelFor.remove(id);
    _noSignal.add(id);
    _playing = _goodId;
    _open(_goodChannel!);
    AppLog.add('VPulse: no signal on a game, back to the one before');
    showStrip();
  }

  /// [channelId] is one V-Pulse was on. Not only the current one: while a
  /// channel opens, the player still reports the one before it.
  bool owns(String channelId) => _asked.isEmpty || _asked.contains(channelId);

  /// The current game's channel again (Highlights played in its place).
  void playAgain() {
    if (_channel case final c?) _open(c);
  }

  /// The viewer chose [channel] for a game (the stats window's Watch on).
  void pickChannel(String id, Channel channel) {
    _channelFor[id] = channel;
    if (id != _playing) {
      _goTo(id);
    } else if (_channel?.id != channel.id) {
      _tries = 0;
      _open(channel);
    }
    showStrip();
  }

  // --- the menu and holds --------------------------------------------------

  @override
  Channel? channelOf(String id) =>
      _channelFor[id] ?? _game(id)?.live.matches.firstOrNull?.channel;

  @override
  void chooseChannel(String id, Channel channel) {
    if (_game(id) case final game?) _chosen = (game, channel);
    pickChannel(id, channel);
    if (_settled) _remember();
  }

  @override
  void goHome() {
    final id = _home;
    if (id == null || _game(id) == null) {
      showStrip();
      return;
    }
    _dropTarget();
    _goTo(id);
    showStrip();
  }

  @override
  void pin(String id) {
    _home = id;
    _rebuild();
  }

  @override
  void hide(String id) {
    _hidden.add(id);
    if (_home == id) _home = null;
    _rebuild();
  }

  /// Leagues filter: one league, or all (null).
  void showLeague(String? id) {
    _leagueId = id;
    _dropTarget();
    _rebuild();
    showStrip();
  }

  @override
  void openStats(String id) {
    if (_game(id) case final game?) onStats?.call(game);
  }

  @override
  void openInMultiview(List<String> ids) {
    onMultiview?.call([
      for (final id in ids)
        if (id == _playing && _channel != null)
          _channel!
        else if (_game(id) case final g?)
          _channelFor[id] ?? g.live.matches.first.channel,
    ]);
  }

  @override
  void leave() {
    if (_closed) return;
    AppLog.add('VPulse: off');
    onLeave?.call();
  }

  @override
  void dispose() {
    _closed = true;
    if (_current == this) _current = null;
    _settle?.cancel();
    _poll?.cancel();
    _restTimer?.cancel();
    _hideTimer?.cancel();
    _watched?.cancel();
    _rest.dispose();
    super.dispose();
  }
}

/// The remote while V-Pulse is on: Left / Right = the next card, a tap on
/// Up / Down = the strip, hold Up = leave, hold Down = the menu, OK = go now,
/// hold OK = the main game. The player calls it before its own keys; Back is
/// the player's PopScope.
///
/// Some remotes send a held key as new presses (see [HeldKeySwallow]): a
/// press within its gap of a release is still the same hold.
class VPulseKeys {
  VPulseKeys({required this.session, required this.onMenu});

  final VPulseSession session;
  final VoidCallback onMenu;

  static const holdTime = Duration(milliseconds: 600);

  /// A held Left / Right walks on, but not at the remote's full speed.
  static const _stepGap = Duration(milliseconds: 160);

  static final _ok = {
    LogicalKeyboardKey.select,
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.numpadEnter,
    LogicalKeyboardKey.gameButtonA,
  };

  LogicalKeyboardKey? _key;
  bool _down = false, _done = false, _due = false;
  Timer? _hold, _gap, _stepWait;

  /// True: V-Pulse took the key.
  bool handle(KeyEvent event) {
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowRight) {
      if (event is! KeyUpEvent && !(_stepWait?.isActive ?? false)) {
        _stepWait = Timer(_stepGap, () {});
        session.step(key == LogicalKeyboardKey.arrowRight ? 1 : -1);
      }
      return true;
    }
    final up = key == LogicalKeyboardKey.arrowUp;
    final down = key == LogicalKeyboardKey.arrowDown;
    if (!up && !down && !_ok.contains(key)) return false;
    if (event is KeyUpEvent) {
      if (key == _key) {
        _down = false;
        _gap?.cancel();
        _gap = Timer(HeldKeySwallow.repeatGap, _letGo);
      }
      return true;
    }
    if (key == _key && (_down || (_gap?.isActive ?? false))) {
      _gap?.cancel();
      _down = true;
      if (_due) _held();
      return true;
    }
    // A repeat of a press that began before V-Pulse was on (the OK held on
    // its own button) starts nothing.
    if (event is KeyRepeatEvent) return true;
    _end();
    _key = key;
    _down = true;
    if (up || down) session.showStrip();
    _hold = Timer(holdTime, () => _down ? _held() : _due = true);
    return true;
  }

  void _held() {
    final key = _key;
    if (key == null || _done) return;
    _due = false;
    _done = true;
    HeldKeySwallow.restOfPress(key);
    if (key == LogicalKeyboardKey.arrowUp) {
      session.leave();
    } else if (key == LogicalKeyboardKey.arrowDown) {
      // The menu takes the keys, the release of this press too: kept as held,
      // the next Hold Down did nothing (1378-1381). [HeldKeySwallow] has the
      // rest of the press.
      _end();
      onMenu();
    } else {
      session.goHome();
    }
  }

  void _letGo() {
    final tapped = !_done && _key != null && _ok.contains(_key);
    _end();
    if (tapped) session.goNow();
  }

  void _end() {
    _hold?.cancel();
    _gap?.cancel();
    _key = null;
    _down = _done = _due = false;
  }

  void dispose() {
    _end();
    _stepWait?.cancel();
  }
}
