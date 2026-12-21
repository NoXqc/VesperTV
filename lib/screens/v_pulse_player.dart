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
import '../services/multiview_sports.dart';
import '../services/playlist_manager.dart';
import '../services/sports_channel_matcher.dart';
import '../services/sports_follows.dart';
import '../services/storage_service.dart';
import '../services/v_pulse_session.dart';
import '../utils/app_store.dart';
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

  /// The screen's light hasn't reached the cards' place yet.
  Timer? _light;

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
      onMultiview: (channels) => unawaited(_multiview(channels)),
      hideScores: storage.getSportsHideScores,
      alwaysShow: storage.getVPulseAlwaysShow,
      followedTeams: () => SportsFollows.load(storage).teams.toSet(),
    );
    setState(() {
      _session = session;
      _keys = VPulseKeys(session: session, onMenu: () => unawaited(_menu()));
    });
    _light?.cancel();
    _light = Timer(PulseScreenLight.lead, () {});
    pulseFocus.requestFocus();
    unawaited(session.start(on ?? pulseChannel));
  }

  void endPulse() {
    final session = _session;
    if (session == null) return;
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
    if (session == null) return;
    if (session.stripVisible &&
        !context.read<StorageService>().getVPulseAlwaysShow()) {
      session.hideStrip();
    } else {
      session.leave();
    }
  }

  /// What the player shows now. A channel V-Pulse didn't ask for (CH+, the
  /// number keys, an AI app) ends it: the viewer went somewhere else.
  void pulseSaw(Channel? channel,
      {required bool failed, required bool picture}) {
    final session = _session;
    if (session == null || channel == null || _covered) return;
    if (failed) {
      session.channelFailed(channel.id);
    } else if (picture) {
      if (!session.owns(channel.id)) {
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
      Positioned.fill(child: PulseScreenLight(key: ObjectKey(session))),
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
        return PulseStrip(
          controller: session,
          noSignalIds: session.noSignalIds,
          nextGameStart: session.nextStart,
          entranceDelay:
              _light?.isActive ?? false ? PulseScreenLight.lead : Duration.zero,
        );
      },
    );
  }

  /// Runs [open] with the keys left to what it opens.
  Future<void> _over(Future<void> Function() open) async {
    _covered = true;
    try {
      await open();
    } finally {
      _covered = false;
      if (mounted) pulseFocus.requestFocus();
    }
  }

  Future<void> _menu() async {
    final session = _session;
    if (session == null || _covered) return;
    final id = session.targetId ?? session.playingId;
    final game = session.games.where((g) => g.id == id).firstOrNull ??
        session.games.firstOrNull;
    if (game == null) {
      session.showStrip();
      return;
    }
    // What the choice opens runs after the menu closed.
    PulseGame? highlights;
    await _over(() => showPulseMenu(
          context,
          controller: session,
          game: game,
          onHighlights: kAppStoreBinary
              ? null
              : (id) => highlights =
                  session.games.where((g) => g.id == id).firstOrNull,
          filterChoices: [
            PulseFilterChoice(id: '', label: tr('All my leagues')),
            for (final l in session.leagues)
              PulseFilterChoice(id: l.id, label: l.name),
          ],
          selectedFilterId: session.leagueId ?? '',
          onFilter: (id) => session.showLeague(id.isEmpty ? null : id),
        ));
    final ended = highlights;
    if (ended == null || !mounted || _session != session) return;
    await _over(() => showGameHighlights(context, ended.game));
    // The videos played in this player's place.
    if (mounted && _session == session) session.playAgain();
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
    unawaited(
        SportsChannelPicks.load(storage).pickForGame(game.game, channel.id));
    session.pickChannel(game.id, channel);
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
