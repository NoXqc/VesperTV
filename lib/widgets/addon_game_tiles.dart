// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only
import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../services/addon_games.dart';
import '../utils/reveal_on_screen.dart';
import 'tv_menu_tile.dart';

/// A game menu's rows from the viewer's TV add-ons ([AddonGames]), after its
/// playlist channels. The first row is there from the start and says the
/// add-ons are being asked: it becomes the first stream, so the remote never
/// loses its place and nothing above it moves.
class AddonGameTiles extends StatefulWidget {
  const AddonGameTiles({
    super.key,
    required this.look,
    required this.onPlay,
    this.autofocus = false,
  });

  /// [AddonGames.lookup] for the menu's game.
  final AddonGameLookup Function({bool again}) look;
  final void Function(AddonGameStream stream) onPlay;
  final bool autofocus;

  @override
  State<AddonGameTiles> createState() => _AddonGameTilesState();
}

class _AddonGameTilesState extends State<AddonGameTiles> {
  final _first = FocusNode(debugLabel: 'addon-games-first');
  late AddonGameLookup _lookup;
  int _shown = 0;

  @override
  void initState() {
    super.initState();
    _look();
  }

  void _look({bool again = false}) {
    _lookup = widget.look(again: again)..addListener(_arrived);
    _shown = _lookup.streams.length;
  }

  /// The first row got taller, and rows came under it: with the remote on
  /// it, all of it stays in view, and the top of the next one.
  void _arrived() {
    final before = _shown;
    _shown = _lookup.streams.length;
    final context = _first.context;
    if (before > 1 || _shown == 0 || context == null || !context.mounted) {
      return;
    }
    revealOnScreenSoon(context,
        whileFocused: _first, margin: _shown > 1 ? 40 : 12);
  }

  @override
  void dispose() {
    _lookup.removeListener(_arrived);
    _first.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _lookup,
        builder: (context, _) {
          final streams = _lookup.streams;
          final status = AddonGameStatus.of(_lookup);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 10, 4, 4),
                child: Text(
                    [
                      tr('From your TV add-ons'),
                      if (streams.isNotEmpty && _lookup.looking) tr('Looking…'),
                    ].join(' · '),
                    style: const TextStyle(
                        fontSize: 12, letterSpacing: 1, color: Colors.white54)),
              ),
              TvMenuTile(
                key: const ValueKey('addon-games-first'),
                focusNode: _first,
                autofocus: widget.autofocus,
                titleMaxLines: 2,
                icon: streams.isEmpty ? Icons.travel_explore : Icons.live_tv,
                title: streams.firstOrNull?.title ?? status.title,
                subtitle: streams.firstOrNull?.subtitle ?? status.detail,
                onTap: () {
                  if (streams.isNotEmpty) {
                    widget.onPlay(streams.first);
                  } else if (!_lookup.looking) {
                    setState(() {
                      _lookup.removeListener(_arrived);
                      _look(again: true);
                    });
                  }
                },
              ),
              for (final s in streams.skip(1))
                TvMenuTile(
                  key: ValueKey(s.channel.id),
                  titleMaxLines: 2,
                  icon: Icons.live_tv,
                  title: s.title,
                  subtitle: s.subtitle,
                  onTap: () => widget.onPlay(s),
                ),
            ],
          );
        },
      );
}

/// What the row says before there is a stream: shared by the game menu and
/// the player's This game tab.
class AddonGameStatus {
  const AddonGameStatus._(this.title, this.detail);

  factory AddonGameStatus.of(AddonGameLookup lookup) => lookup.looking
      ? AddonGameStatus._(tr('Looking in your TV add-ons…'), null)
      : AddonGameStatus._(
          tr('Nothing in your TV add-ons'), tr('OK to look again'));

  final String title;
  final String? detail;
}
