// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:video_player_hdr/video_player_hdr.dart';

import '../l10n/l10n.dart';
import '../models/channel.dart';
import '../models/game_highlight.dart';
import '../models/sports.dart';
import '../screens/desktop_player_screen.dart';
import '../screens/player_screen.dart';
import '../services/desktop_mini_player.dart';
import '../services/game_highlights.dart';
import '../services/playback_service.dart';
import '../utils/desktop_platform.dart';
import 'glass_menu.dart';
import 'top_notice_overlay.dart';
import 'tv_menu_tile.dart';

/// A highlight as the players take it: a one-off video (no history,
/// resume or Trakt), no playlist behind it.
const highlightRawPrefix = 'arc_vod_hl_';

bool isHighlightChannel(Channel? c) =>
    c != null && c.rawId.startsWith(highlightRawPrefix);

Channel highlightChannel(SportsGame game, GameHighlight h, String url) {
  final raw = '$highlightRawPrefix${h.id.hashCode.toUnsigned(32)}';
  return Channel(
      id: 'highlight::$raw',
      rawId: raw,
      playlistId: 'highlight',
      name: h.title,
      group: game.title,
      url: url,
      logoUrl: h.thumbnail,
      onDemand: true,
      transientPlayback: true);
}

/// [list] as channels to play from [index]: every video's link at once
/// (NHL's are signed: asked for now). Null when [index]'s didn't come.
Future<(List<Channel>, int)?> highlightChannels(
    SportsGame game, List<GameHighlight> list, int index) async {
  final service = GameHighlights.instance;
  final urls = await Future.wait([
    for (final h in list) service.resolve(h).catchError((Object _) => null),
  ]);
  final channels = <Channel>[];
  int? start;
  for (var i = 0; i < list.length; i++) {
    final url = urls[i];
    if (url == null) continue;
    if (i == index) start = channels.length;
    channels.add(highlightChannel(game, list[i], url));
  }
  return start == null ? null : (channels, start);
}

/// Sports Trak > a finished game > Highlights (owner, 2026-12-04, from
/// Nuvio One's list): the game's videos; OK plays one and the ones after it
/// follow, in the full-screen player. A game on now ([GameHighlights
/// .offeredLive]): the newest is first in the list, the newer ones follow
/// the picked one, then the player closes by itself, back to the game.
/// Answers whether a video played.
Future<bool> showGameHighlights(BuildContext context, SportsGame game) async {
  final picked = await showGlassMenu<(List<Channel>, int)>(
    context: context,
    builder: (_) => _HighlightsMenu(game: game),
  );
  if (picked == null || !context.mounted) return false;
  final play = debugPlayHighlights;
  if (play != null) {
    await play(context, picked.$1, picked.$2);
  } else {
    await playHighlightChannels(context, picked.$1, picked.$2,
        closeAtEnd: GameHighlights.offeredLive(game));
  }
  return true;
}

/// Tests: what OK on a video does instead of opening a player.
@visibleForTesting
Future<void> Function(BuildContext context, List<Channel> channels, int start)?
    debugPlayHighlights;

/// [closeAtEnd] (Android's player): the player closes when the last video
/// is over.
Future<void> playHighlightChannels(
    BuildContext context, List<Channel> channels, int start,
    {bool closeAtEnd = false}) async {
  final channel = channels[start];
  final queue = channels.length > 1 ? channels : null;
  if (usesMediaKitTarget) {
    DesktopMiniPlayer.instance.clear();
    await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => DesktopPlayerScreen(channel: channel, queue: queue)));
    return;
  }
  final playback = context.read<PlaybackService>();
  playback.setUpNextQueue(queue);
  await playback.play(channel, recordHistory: false);
  if (!context.mounted) return;
  final navigator = Navigator.of(context);
  final route =
      PlayerPageRoute<void>(builder: (_) => PlayerScreen(channel: channel));
  final stopWatching = closeAtEnd
      ? _onLastEnd(playback, channels.last, () {
          // pop, not maybePop: the player's PopScope may only hide its bars.
          if (route.isCurrent) navigator.pop();
        })
      : null;
  await navigator.push(route);
  stopWatching?.call();
  // Back on Sports Trak: no highlight left playing behind it.
  if (isHighlightChannel(playback.currentChannel)) await playback.stop();
  playback.setUpNextQueue(null);
}

/// Calls [done] once, when [last] has played to its end. Answers how to stop
/// watching.
VoidCallback _onLastEnd(
    PlaybackService playback, Channel last, VoidCallback done) {
  VideoPlayerHdrController? on;
  var over = false;
  void check() {
    if (over ||
        playback.currentChannel?.id != last.id ||
        !(playback.controller?.value.isCompleted ?? false)) {
      return;
    }
    over = true;
    done();
  }

  void follow() {
    final now = playback.controller;
    if (now != on) {
      on?.removeListener(check);
      on = now?..addListener(check);
    }
    check();
  }

  playback.addListener(follow);
  follow();
  return () {
    over = true;
    playback.removeListener(follow);
    on?.removeListener(check);
  };
}

class _HighlightsMenu extends StatefulWidget {
  const _HighlightsMenu({required this.game});

  final SportsGame game;

  @override
  State<_HighlightsMenu> createState() => _HighlightsMenuState();
}

class _HighlightsMenuState extends State<_HighlightsMenu> {
  late final Future<List<GameHighlight>> _list =
      GameHighlights.instance.forGame(widget.game);

  /// The video being opened (its links asked for).
  int? _opening;

  /// Thumbnails only for the first ones: an MLB game has ~60 clips.
  static const _thumbnails = 24;

  Future<void> _open(List<GameHighlight> list, int index) async {
    if (_opening != null) return;
    setState(() => _opening = index);
    // A game on now: the picked clip, then the newer ones of its source (the
    // league's and ESPN's show the same plays).
    final queue = GameHighlights.offeredLive(widget.game)
        ? [
            for (final h in list.take(index + 1).toList().reversed)
              if (h.source == list[index].source) h
          ]
        : list;
    final picked = await highlightChannels(
        widget.game, queue, identical(queue, list) ? index : 0);
    if (!mounted) return;
    if (picked == null) {
      setState(() => _opening = null);
      TopNotice.show(tr('This video could not be opened.'));
      return;
    }
    Navigator.of(context).pop(picked);
  }

  static String _length(Duration d) {
    final m = d.inMinutes;
    final s = (d.inSeconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  static String _subtitle(GameHighlight h) => [
        switch (h.kind) {
          HighlightKind.condensed => tr('Condensed game'),
          HighlightKind.recap => tr('Recap'),
          HighlightKind.play => '',
        },
        if (h.duration case final d?) _length(d),
        h.source,
      ].where((s) => s.isNotEmpty).join(' · ');

  static IconData _icon(HighlightKind kind) => switch (kind) {
        HighlightKind.condensed => Icons.movie_filter_outlined,
        HighlightKind.recap => Icons.slow_motion_video,
        HighlightKind.play => Icons.sports_score,
      };

  Widget _leading(GameHighlight h, int i) {
    final icon = Icon(_icon(h.kind), color: Colors.white70);
    final thumb = h.thumbnail;
    if (thumb == null || i >= _thumbnails) return icon;
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: Image.network(thumb,
          width: 96,
          height: 54,
          fit: BoxFit.cover,
          cacheWidth: 192,
          errorBuilder: (_, __, ___) =>
              SizedBox(width: 96, height: 54, child: Center(child: icon))),
    );
  }

  @override
  Widget build(BuildContext context) {
    return GlassMenuDialog(
      maxWidth: 680,
      title: Text('${tr('Highlights')} · ${widget.game.title}',
          maxLines: 1, overflow: TextOverflow.ellipsis),
      content: FutureBuilder<List<GameHighlight>>(
        future: _list,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return Padding(
              padding: const EdgeInsets.all(20),
              child: Row(children: [
                const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2)),
                const SizedBox(width: 14),
                Expanded(child: Text(tr('Looking for highlights…'))),
              ]),
            );
          }
          final list = snap.data ?? const <GameHighlight>[];
          if (list.isEmpty) {
            return Column(mainAxisSize: MainAxisSize.min, children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 8, 14, 12),
                child: Text(
                    tr('No highlights yet. The leagues usually post them within a few hours after the game.'),
                    style: const TextStyle(color: Colors.white70)),
              ),
              TvMenuTile(
                  autofocus: true,
                  icon: Icons.close,
                  title: tr('Close'),
                  onTap: () => Navigator.of(context).pop()),
            ]);
          }
          return Column(mainAxisSize: MainAxisSize.min, children: [
            for (final (i, h) in list.indexed)
              TvMenuTile(
                autofocus: i == 0,
                leading: _leading(h, i),
                title: h.title,
                titleMaxLines: 2,
                subtitle: _subtitle(h),
                trailing: _opening == i
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : null,
                onTap: () => _open(list, i),
              ),
          ]);
        },
      ),
    );
  }
}
