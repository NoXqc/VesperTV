// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../../models/sports.dart';
import '../../models/v_pulse.dart';
import '../../utils/time_format.dart';
import 'pulse_card.dart';

/// Bottom floating strip of live game cards for V-Pulse.
///
/// Draws only: wrapped in [ExcludeFocus] and [IgnorePointer], catching no keys
/// (the full-screen player owns all remote input). Shows at most
/// [maxVisibleCards] (5) cards in view at once and follows
/// [PulseController.targetId] (or [PulseController.playingId]) via
/// [ScrollController.jumpTo] (never `animateTo`, CLAUDE.md §10).
class PulseStrip extends StatefulWidget {
  const PulseStrip({
    super.key,
    required this.controller,
    this.noSignalIds = const {},
    this.nextGameStart,
    this.padding = const EdgeInsets.fromLTRB(24, 0, 24, 18),
  });

  final PulseController controller;

  /// Game IDs whose channel(s) failed to play; their cards show "No signal".
  final Set<String> noSignalIds;

  /// Optional start time of the next upcoming game when [controller.games] is
  /// empty, shown as a compact pill at the bottom.
  final DateTime? nextGameStart;

  final EdgeInsetsGeometry padding;

  /// Maximum number of cards visible at once in the strip viewport.
  static const int maxVisibleCards = 5;
  static const double cardGap = 10;
  static const double cardHeight = PulseCard.defaultHeight;
  static const double minCardWidth = 140;
  static const double maxCardWidth = 216;

  @override
  State<PulseStrip> createState() => _PulseStripState();
}

class _PulseStripState extends State<PulseStrip> {
  final ScrollController _scroll = ScrollController();

  double _lastCardWidth = PulseCard.defaultWidth;
  double _lastViewportWidth = 0;
  bool _pendingSync = false;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onControllerChanged);
    _scheduleScrollSync();
  }

  @override
  void didUpdateWidget(covariant PulseStrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onControllerChanged);
      widget.controller.addListener(_onControllerChanged);
    }
    _scheduleScrollSync();
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    _scroll.dispose();
    super.dispose();
  }

  void _onControllerChanged() {
    if (!mounted) return;
    setState(() {});
    _scheduleScrollSync();
  }

  void _scheduleScrollSync() {
    if (_pendingSync) return;
    _pendingSync = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _pendingSync = false;
      if (!mounted) return;
      _syncScrollToTarget();
    });
  }

  void _syncScrollToTarget() {
    if (!widget.controller.stripVisible || !_scroll.hasClients) return;
    final games = widget.controller.games;
    if (games.isEmpty) return;

    final focusId = widget.controller.targetId ?? widget.controller.playingId;
    if (focusId == null) return;
    final index = games.indexWhere((g) => g.id == focusId);
    if (index < 0) return;

    final cardWidth = _lastCardWidth;
    final viewport = _lastViewportWidth > 0
        ? _lastViewportWidth
        : _scroll.position.viewportDimension;
    if (viewport <= 0) return;

    final step = cardWidth + PulseStrip.cardGap;
    final itemStart = index * step;
    final itemEnd = itemStart + cardWidth;
    final current = _scroll.offset;
    final maxScroll = _scroll.position.maxScrollExtent;

    double? nextOffset;
    if (itemStart < current) {
      nextOffset = itemStart;
    } else if (itemEnd > current + viewport) {
      nextOffset = itemEnd - viewport;
    }

    if (nextOffset != null) {
      final clamped = nextOffset.clamp(0.0, maxScroll);
      if ((clamped - current).abs() > 0.5) {
        _scroll.jumpTo(clamped);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    if (!c.stripVisible) return const SizedBox.shrink();

    final games = c.games;
    if (games.isEmpty) {
      final next = widget.nextGameStart;
      if (next == null) return const SizedBox.shrink();
      return ExcludeFocus(
        child: IgnorePointer(
          child: Align(
            alignment: Alignment.bottomCenter,
            child: Padding(
              padding: widget.padding,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  color: const Color(0xCC0B0E14),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: const Color(0x33FFFFFF)),
                ),
                child: Text(
                  tr(
                    'Next game starts at {time}',
                    {'time': TimeFormat.hm.format(next.toLocal())},
                  ),
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return ExcludeFocus(
      child: IgnorePointer(
        child: Align(
          alignment: Alignment.bottomCenter,
          child: Padding(
            padding: widget.padding,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final avail = constraints.maxWidth.isFinite
                    ? constraints.maxWidth
                    : PulseStrip.maxVisibleCards * PulseCard.defaultWidth +
                        (PulseStrip.maxVisibleCards - 1) * PulseStrip.cardGap;

                // Pick card width so at most 5 cards fit side-by-side. On narrow
                // screens, keep cards readable (>= minCardWidth) with fewer in view.
                final rawFive = (avail -
                        PulseStrip.cardGap * (PulseStrip.maxVisibleCards - 1)) /
                    PulseStrip.maxVisibleCards;
                final double cardWidth;
                final int maxInView;
                if (rawFive >= PulseStrip.minCardWidth) {
                  cardWidth = rawFive
                      .floorToDouble()
                      .clamp(PulseStrip.minCardWidth, PulseStrip.maxCardWidth);
                  maxInView = PulseStrip.maxVisibleCards;
                } else {
                  maxInView = math.max(
                    1,
                    ((avail + PulseStrip.cardGap) /
                            (PulseStrip.minCardWidth + PulseStrip.cardGap))
                        .floor(),
                  );
                  cardWidth = ((avail - PulseStrip.cardGap * (maxInView - 1)) /
                          maxInView)
                      .floorToDouble()
                      .clamp(112.0, PulseStrip.maxCardWidth);
                }

                final shownCount = math.min(games.length, maxInView);
                final viewportWidth = shownCount * cardWidth +
                    math.max(0, shownCount - 1) * PulseStrip.cardGap;

                final geometryChanged =
                    (cardWidth - _lastCardWidth).abs() > 0.5 ||
                        (viewportWidth - _lastViewportWidth).abs() > 0.5;
                _lastCardWidth = cardWidth;
                _lastViewportWidth = viewportWidth;
                if (geometryChanged) _scheduleScrollSync();

                final playingId = c.playingId;
                final targetId = c.targetId;
                final hideScores = c.hideScores;

                return SizedBox(
                  width: viewportWidth,
                  height: PulseStrip.cardHeight,
                  child: ListView.separated(
                    controller: _scroll,
                    scrollDirection: Axis.horizontal,
                    physics: const NeverScrollableScrollPhysics(),
                    padding: EdgeInsets.zero,
                    itemCount: games.length,
                    separatorBuilder: (_, __) =>
                        const SizedBox(width: PulseStrip.cardGap),
                    itemBuilder: (context, index) {
                      final item = games[index];
                      final isPlaying = item.id == playingId;
                      final isTarget = item.id == targetId;
                      final spec = _PulseCardSpec(
                        game: item,
                        isPlaying: isPlaying,
                        isTarget: isTarget,
                        hideScores: hideScores,
                        noSignal: widget.noSignalIds.contains(item.id),
                        width: cardWidth,
                        height: PulseStrip.cardHeight,
                        rest: isTarget && !isPlaying ? c.rest : null,
                      );
                      return _IsolatedPulseCard(
                        key: ValueKey('pulse-card-${item.id}'),
                        spec: spec,
                      );
                    },
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

/// Immutable value snapshot of every display input for one [PulseCard].
/// Allows [_IsolatedPulseCard] to skip rebuilding and repainting untouched cards
/// whenever another card in the strip updates.
@immutable
class _PulseCardSpec {
  const _PulseCardSpec({
    required this.game,
    required this.isPlaying,
    required this.isTarget,
    required this.hideScores,
    required this.noSignal,
    required this.width,
    required this.height,
    required this.rest,
  });

  final PulseGame game;
  final bool isPlaying;
  final bool isTarget;
  final bool hideScores;
  final bool noSignal;
  final double width;
  final double height;
  final ValueListenable<double>? rest;

  static bool _teamEq(SportsTeam a, SportsTeam b) =>
      a.id == b.id &&
      a.shortName == b.shortName &&
      a.abbreviation == b.abbreviation &&
      a.logoUrl == b.logoUrl &&
      a.color == b.color &&
      a.altColor == b.altColor &&
      a.score == b.score;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! _PulseCardSpec) return false;
    final a = game.game;
    final b = other.game.game;
    return game.id == other.game.id &&
        game.badge == other.game.badge &&
        game.pinned == other.game.pinned &&
        isPlaying == other.isPlaying &&
        isTarget == other.isTarget &&
        hideScores == other.hideScores &&
        noSignal == other.noSignal &&
        width == other.width &&
        height == other.height &&
        identical(rest, other.rest) &&
        a.state == b.state &&
        a.statusText == b.statusText &&
        a.start == b.start &&
        a.league.id == b.league.id &&
        _teamEq(a.first, b.first) &&
        _teamEq(a.second, b.second);
  }

  @override
  int get hashCode => Object.hash(
        game.id,
        game.badge,
        game.pinned,
        isPlaying,
        isTarget,
        hideScores,
        noSignal,
        width,
        height,
        identityHashCode(rest),
        game.game.state,
        game.game.statusText,
        game.game.first.score,
        game.game.second.score,
      );
}

/// Gives each card its own [RepaintBoundary] and caches the built subtree while
/// [spec] compares equal, so only cards whose data actually changed redraw.
class _IsolatedPulseCard extends StatefulWidget {
  const _IsolatedPulseCard({super.key, required this.spec});

  final _PulseCardSpec spec;

  @override
  State<_IsolatedPulseCard> createState() => _IsolatedPulseCardState();
}

class _IsolatedPulseCardState extends State<_IsolatedPulseCard> {
  Widget? _cached;

  @override
  void didUpdateWidget(covariant _IsolatedPulseCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.spec != widget.spec) {
      _cached = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    return _cached ??= RepaintBoundary(
      child: PulseCard(
        game: widget.spec.game,
        isPlaying: widget.spec.isPlaying,
        isTarget: widget.spec.isTarget,
        hideScores: widget.spec.hideScores,
        rest: widget.spec.rest,
        noSignal: widget.spec.noSignal,
        width: widget.spec.width,
        height: widget.spec.height,
      ),
    );
  }
}
