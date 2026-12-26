// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../l10n/l10n.dart';
import '../models/channel.dart';
import '../models/v_pulse.dart';
import '../services/app_log.dart';
import '../services/epg_service.dart';
import '../services/game_highlights.dart';
import '../services/multiview_sports.dart';
import '../services/playlist_manager.dart';
import '../services/sports_channel_matcher.dart';
import '../services/sports_follows.dart';
import '../services/sports_service.dart';
import '../services/storage_service.dart';
import '../services/v_pulse_session.dart';
import '../utils/app_store.dart';
import '../utils/desktop_platform.dart';
import '../utils/playback_modal_back_guard.dart';
import '../widgets/bottom_taken.dart';
import '../widgets/game_highlights_sheet.dart';
import '../widgets/v_pulse/pulse_menu.dart';
import '../widgets/v_pulse/pulse_screen_light.dart';
import '../widgets/v_pulse/pulse_strip.dart';
import 'sports_live_list_screen.dart' show showFullScreenGameStats;

/// V-Pulse in a full-screen player (dev-notes/v-pulse-plan.md). Both players
/// use it: Android's `PlayerScreen` and media_kit's `DesktopPlayerScreen`
/// (Apple TV, iPhone, computers). The player gives the hooks below, sends its
/// keys to [pulseKey] first, asks [pulseBack] on Back and draws [pulseLayer]
/// over the picture.
mixin VPulsePlayer<T extends StatefulWidget> on State<T> {
  /// The channel in the player.
  Channel? get pulseChannel;

  /// Plays [channel] here, not added to Recent yet.
  void pulsePlay(Channel channel);

  /// [channel] was watched long enough for Recent.
  void pulseWatched(Channel channel);

  /// Opens Multiview with [channels]; the first is the one playing here when
  /// the viewer ticked it.
  Future<void> pulseMultiview(List<Channel> channels);

  /// V-Pulse starts: the player's own bars and cards go away.
  void pulseHideBars();

  /// Where the player takes its keys.
  FocusNode get pulseFocus;

  VPulseSession? _session;
  VPulseKeys? _keys;

  /// The order things come in (owner, 2026-12-21, box build 1378: the cards
  /// "took over the wrap around light"): the games are found, then the light
  /// goes round the screen, then the cards rise.
  bool _lit = false;
  bool _lightOver = false;
  bool _cardsUp = false;

  /// The cards come anyway, whatever happens to the light.
  Timer? _light;

  /// One press of Back can arrive twice (a key and Android's own Back): it
  /// closed the menu and left V-Pulse too (1378).
  final _backGuard = PlaybackModalBackGuard(onChanged: () {});

  /// The menu or one of its windows is over the player.
  bool _covered = false;

  bool get pulsing => _session != null;

  @visibleForTesting
  VPulseSession? get pulseSession => _session;

  /// [on]: the channel this player was just asked for (it may not be open
  /// yet); else the one playing.
  void startPulse({Channel? on}) {
    if (pulsing) return;
    final storage = context.read<StorageService>();
    final playlist = context.read<PlaylistManager>();
    final epg = context.read<EpgService>();
    final fav = favoriteSportsLeague(storage);
    pulseHideBars();
    final session = VPulseSession(
      feed: () => MultiviewSports.todaysGames(
          storage: storage, playlist: playlist, epg: epg),
      quickFeed: () => MultiviewSports.todaysGames(
          storage: storage, playlist: playlist, epg: epg, guide: false),
      play: pulsePlay,
      onWatched: pulseWatched,
      onLeave: endPulse,
      onStats: (game) => unawaited(_stats(game)),
      onChannelChosen: (game, channel) => unawaited(
          SportsChannelPicks.load(storage).pickForGame(game.game, channel.id)),
      onMultiview: (channels) => unawaited(_multiview(channels)),
      hideScores: storage.getSportsHideScores,
      alwaysShow: storage.getVPulseAlwaysShow,
      switchOnClick: storage.getVPulseSwitchOnClick,
      initialLeagueId: storage.getVPulseFavoriteLeagueOnly() ? fav?.id : null,
      followedTeams: () => SportsFollows.load(storage).teams.toSet(),
    );
    setState(() {
      _session = session;
      _keys = VPulseKeys(session: session, onMenu: () => unawaited(_menu()));
    });
    _light?.cancel();
    _lit = _lightOver = _cardsUp = false;
    session.addListener(_onPulse);
    pulseFocus.requestFocus();
    unawaited(session.start(on ?? pulseChannel));
  }

  void _onPulse() {
    final session = _session;
    if (session == null || _cardsUp || session.games.isEmpty) return;
    // The viewer is already moving: no waiting for a light.
    if (session.targetId != null) {
      _raiseCards();
    } else if (!_lit) {
      setState(() => _lit = true);
      _light = Timer(const Duration(seconds: 5), _raiseCards);
    }
  }

  void _endLight() {
    if (mounted) setState(() => _lightOver = true);
    _raiseCards();
  }

  void _raiseCards() {
    if (_cardsUp || !mounted || _session == null) return;
    _light?.cancel();
    setState(() => _cardsUp = true);
    _session!.showStrip();
  }

  void endPulse() {
    final session = _session;
    if (session == null) return;
    session.removeListener(_onPulse);
    _light?.cancel();
    _keys?.dispose();
    if (mounted) {
      setState(() {
        _session = null;
        _keys = null;
      });
      // After the frame that takes the strip off its listeners.
      WidgetsBinding.instance.addPostFrameCallback((_) => session.dispose());
    } else {
      _session = null;
      _keys = null;
      session.dispose();
    }
  }

  /// The player's dispose.
  void disposePulse() {
    _light?.cancel();
    _backGuard.dispose();
    _keys?.dispose();
    _session?.dispose();
    _keys = null;
    _session = null;
  }

  /// True: V-Pulse took the key.
  bool pulseKey(KeyEvent event) =>
      !_covered &&
      pulseFocus.hasPrimaryFocus &&
      (_keys?.handle(event) ?? false);

  /// Back: the strip goes first, then V-Pulse.
  void pulseBack() {
    final session = _session;
    if (session == null || _backGuard.blocksBack) return;
    if (session.stripVisible &&
        !context.read<StorageService>().getVPulseAlwaysShow()) {
      session.hideStrip();
    } else {
      session.leave();
    }
  }

  /// Whether a picture on since [since] is the asked channel's, not the one
  /// before it.
  bool pulsePictureIsNew(DateTime? since) {
    final asked = _session?.askedAt;
    return asked == null || (since != null && !since.isBefore(asked));
  }

  /// The player goes to [channel] now, whoever asked: one V-Pulse didn't
  /// ask for ends it.
  void pulseChannelChanged(Channel channel) {
    final session = _session;
    if (session == null || _covered || session.owns(channel.id)) return;
    AppLog.add('VPulse: another channel was opened');
    endPulse();
  }

  /// What the player shows now. A channel V-Pulse didn't ask for (CH+, the
  /// number keys, an AI app) ends it: the viewer went somewhere else.
  void pulseSaw(Channel? channel,
      {required bool failed, required bool picture}) {
    final session = _session;
    if (session == null || channel == null) return;
    if (failed) {
      session.channelFailed(channel.id);
    } else if (picture) {
      if (!session.owns(channel.id)) {
        // Highlights over the player are no channel change.
        if (_covered) return;
        AppLog.add('VPulse: another channel was opened');
        endPulse();
        return;
      }
      session.channelPlays(channel.id);
    }
  }

  /// Draws the cards over the picture; takes no taps and no focus.
  Widget pulseLayer() {
    final session = _session;
    if (session == null) return const SizedBox.shrink();
    return Stack(children: [
      if (_lit && !_lightOver)
        Positioned.fill(
            child:
                PulseScreenLight(key: ObjectKey(session), onDone: _endLight)),
      Positioned.fill(child: _pulseCards(session)),
    ]);
  }

  Widget _pulseCards(VPulseSession session) {
    return ListenableBuilder(
      listenable: session,
      builder: (context, _) {
        if (session.games.isEmpty &&
            session.stripVisible &&
            (!session.loaded || session.nextStart == null)) {
          return IgnorePointer(
            child: Align(
              alignment: Alignment.bottomCenter,
              child: Padding(
                padding: const EdgeInsets.only(bottom: 24),
                child: _PulseNote(session.loaded
                    ? tr('No live games on your channels right now')
                    : tr('Looking for live games…')),
              ),
            ),
          );
        }
        if (session.games.isNotEmpty && !_cardsUp) {
          return const SizedBox.shrink();
        }
        return Stack(children: [
          Positioned(
              left: 0,
              bottom: 0,
              child: BottomTaken(
                  session.stripVisible ? PulseStrip.cardHeight + 18 : 0)),
          Positioned.fill(
            child: PulseStrip(
              controller: session,
              noSignalIds: session.noSignalIds,
              nextGameStart: session.nextStart,
            ),
          ),
        ]);
      },
    );
  }

  /// Runs [open] with the keys left to what it opens.
  Future<void> _over(Future<void> Function() open) async {
    _covered = true;
    _backGuard.opened();
    try {
      await open();
    } finally {
      _covered = false;
      _backGuard.closed();
      if (mounted) pulseFocus.requestFocus();
    }
  }

  /// Never in an App Store build. Android's player only: media_kit's opens a
  /// second player over this one, with the game still playing under it.
  static bool get _highlights => !kAppStoreBinary && !usesMediaKitTarget;

  Future<void> _menu() async {
    final session = _session;
    if (session == null || _covered) return;
    final storage = context.read<StorageService>();
    final fav = favoriteSportsLeague(storage);
    final filterChoices = [
      PulseFilterChoice(id: '', label: tr('All leagues')),
      if (fav != null)
        PulseFilterChoice(
          id: fav.id,
          label: tr('Favourite league'),
          subtitle: fav.shortName,
          starred: true,
        ),
      for (final l in session.leagues)
        if (l.id != fav?.id) PulseFilterChoice(id: l.id, label: l.shortName),
    ];
    void onFilter(String id) {
      final next = id.isEmpty ? null : id;
      session.showLeague(next);
      if (session.games.isNotEmpty) _raiseCards();
      if (next == null) {
        unawaited(storage.setVPulseFavoriteLeagueOnly(false));
      } else if (fav != null && next == fav.id) {
        unawaited(storage.setVPulseFavoriteLeagueOnly(true));
      }
    }

    final id = session.targetId ?? session.playingId;
    final game = session.games.where((g) => g.id == id).firstOrNull ??
        session.games.firstOrNull;
    if (game == null) {
      // Filtered to a league with no live games right now: still let Hold Down
      // open the Leagues picker so the viewer can switch back to All leagues.
      if (session.leagueId != null || filterChoices.length > 1) {
        await _over(() => showPulseMenu(
              context,
              controller: session,
              game: null,
              filterChoices: filterChoices,
              selectedFilterId: session.leagueId ?? '',
              onFilter: onFilter,
            ));
      } else {
        session.showStrip();
      }
      return;
    }
    // What the choice opens runs after the menu closed.
    PulseGame? highlights;
    // Clips of a game on now: only when there are some, never with Hide
    // scores (their titles give the game away).
    final clips = _highlights &&
            !session.hideScores &&
            GameHighlights.offeredLive(game.game)
        ? GameHighlights.instance
            .forGame(game.game)
            .then((list) => list.isNotEmpty, onError: (Object _) => false)
        : null;
    await _over(() => showPulseMenu(
          context,
          controller: session,
          game: game,
          liveHighlights: clips,
          onHighlights: !_highlights
              ? null
              : (id) => highlights =
                  session.games.where((g) => g.id == id).firstOrNull,
          filterChoices: filterChoices,
          selectedFilterId: session.leagueId ?? '',
          onFilter: onFilter,
        ));
    final ended = highlights;
    if (ended == null || !mounted || _session != session) return;
    var played = false;
    await _over(
        () async => played = await showGameHighlights(context, ended.game));
    // The videos played in this player's place.
    if (played && mounted && _session == session) session.playAgain();
  }

  Future<void> _stats(PulseGame game) async {
    final session = _session;
    if (session == null) return;
    // The menu is still closing: its own [_over] ends first.
    await Future<void>.delayed(Duration.zero);
    if (!mounted || _session != session) return;
    final storage = context.read<StorageService>();
    Channel? picked;
    await _over(() async => picked = await showFullScreenGameStats(context,
        game: game.game,
        sources: game.live.matches,
        hideScores: storage.getSportsHideScores()));
    final channel = picked;
    if (channel == null || !mounted || _session != session) return;
    session.chooseChannel(game.id, channel);
  }

  Future<void> _multiview(List<Channel> channels) async {
    if (channels.isEmpty) return;
    final here = pulseChannel?.id;
    final first = channels.where((c) => c.id == here).toList();
    endPulse();
    await Future<void>.delayed(Duration.zero);
    if (!mounted) return;
    await pulseMultiview([...first, ...channels.where((c) => c.id != here)]);
  }
}

class _PulseNote extends StatelessWidget {
  const _PulseNote(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: const Color(0xCC0B0E14),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: const Color(0x33FFFFFF)),
        ),
        child: Text(text,
            style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: Colors.white)),
      );
}
