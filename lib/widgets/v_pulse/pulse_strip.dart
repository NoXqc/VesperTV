// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../../models/sports.dart';
import '../../models/v_pulse.dart';
import '../../utils/time_format.dart';
import '../team_match_card.dart' show TeamCardSweep;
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
    this.entranceDelay = Duration.zero,
    this.padding = const EdgeInsets.fromLTRB(24, 0, 24, 18),
  });

  final PulseController controller;

  /// Game IDs whose channel(s) failed to play; their cards show "No signal".
  final Set<String> noSignalIds;

  /// Optional start time of the next upcoming game when [controller.games] is
  /// empty, shown as a compact pill at the bottom.
  final DateTime? nextGameStart;

  /// The cards wait this long before they rise: the screen's light
  /// (PulseScreenLight) is still on its way down to them.
  final Duration entranceDelay;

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

  /// V-Pulse was just turned on: the cards make their entrance (owner,
  /// 2026-12-21: an animation "when it get activated"). Once: a strip that
  /// comes back later is simply there.
  bool _entered = false;
  Timer? _entrance;
  Duration _wait = Duration.zero;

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
    _entrance?.cancel();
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
    // Hidden, not removed: the cards keep their last state, so a strip that
    // comes back because of a goal still flashes the card that scored.
    return Offstage(
      offstage: !widget.controller.stripVisible,
      child: _content(),
    );
  }

  Widget _content() {
    final c = widget.controller;
    final games = c.games;
    if (games.isNotEmpty && !_entered && _entrance == null) {
      _wait = widget.entranceDelay;
      _entrance = Timer(_wait + PulseEntrance.total, () {
        if (mounted) setState(() => _entered = true);
      });
    }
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

                final cards = SizedBox(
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
                      return PulseEntrance(
                        key: ValueKey('pulse-card-${item.id}'),
                        turn: _entered
                            ? null
                            : _wait +
                                PulseEntrance.stagger *
                                    math.min(index, maxInView),
                        // The card the viewer is on, or moving to.
                        lit: item.id == (targetId ?? playingId),
                        child: _IsolatedPulseCard(spec: spec),
                      );
                    },
                  ),
                );
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (!_entered)
                      _PulseTitle(time: _wait + PulseEntrance.total),
                    cards,
                  ],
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
  const _IsolatedPulseCard({required this.spec});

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

/// A card's entrance when V-Pulse is turned on, and its light.
///
/// The cards rise one after the other, then Sports Trak's light
/// ([TeamCardSweep]) runs once round the viewer's own; later round each card
/// they land on. Nothing repeats; in Quiet focus style or with reduced motion
/// the cards are simply there.
class PulseEntrance extends StatefulWidget {
  const PulseEntrance({
    super.key,
    required this.turn,
    required this.lit,
    required this.child,
  });

  /// When it rises, from the left; null = the entrance is over.
  final Duration? turn;
  final bool lit;
  final Widget child;

  static const stagger = Duration(milliseconds: 110);
  static const rise = Duration(milliseconds: 320);

  /// The last card in view has risen, and the title had time to be read.
  static final total = stagger * PulseStrip.maxVisibleCards +
      rise +
      const Duration(milliseconds: 700);

  @override
  State<PulseEntrance> createState() => _PulseEntranceState();
}

class _PulseEntranceState extends State<PulseEntrance>
    with SingleTickerProviderStateMixin {
  AnimationController? _rise;
  Timer? _turn;

  /// Not before its turn: the light would run round a card still below.
  late bool _up = widget.turn == null;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final turn = widget.turn;
    if (turn == null || _rise != null) return;
    final rise =
        _rise = AnimationController(vsync: this, duration: PulseEntrance.rise);
    if (!TeamCardSweep.enabled(context)) {
      rise.value = 1;
      _up = true;
      return;
    }
    _turn = Timer(turn, () {
      if (!mounted) return;
      rise.forward();
      setState(() => _up = true);
    });
  }

  @override
  void dispose() {
    _turn?.cancel();
    _rise?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final rise = _rise;
    final card = TeamCardSweep(
      focused: widget.lit && _up,
      radius: PulseCard.cornerRadius,
      child: widget.child,
    );
    // The same widgets above the card for its whole life: taking them away
    // after the entrance would build the card (and its light) again.
    return SlideTransition(
      position: Tween(begin: const Offset(0, 1), end: Offset.zero).animate(
          CurvedAnimation(
              parent: rise ?? kAlwaysCompleteAnimation,
              curve: Curves.easeOutCubic)),
      // Not drawn before its turn: it showed under the screen's edge.
      child: Opacity(opacity: _up ? 1 : 0, child: card),
    );
  }
}

/// "V-PULSE" over the cards while they come in.
class _PulseTitle extends StatefulWidget {
  const _PulseTitle({required this.time});
  final Duration time;

  @override
  State<_PulseTitle> createState() => _PulseTitleState();
}

class _PulseTitleState extends State<_PulseTitle>
    with SingleTickerProviderStateMixin {
  late final _show = AnimationController(
      vsync: this, duration: widget.time - const Duration(milliseconds: 100));

  @override
  void initState() {
    super.initState();
    _show.forward();
  }

  @override
  void dispose() {
    _show.dispose();
    super.dispose();
  }

  static final _fade = TweenSequence<double>([
    TweenSequenceItem(tween: Tween(begin: 0, end: 1), weight: 12),
    TweenSequenceItem(tween: ConstantTween(1), weight: 68),
    TweenSequenceItem(tween: Tween(begin: 1, end: 0), weight: 20),
  ]);

  @override
  Widget build(BuildContext context) => FadeTransition(
        opacity: _fade.animate(_show),
        child: Container(
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.fromLTRB(10, 5, 14, 5),
          decoration: BoxDecoration(
            color: const Color(0xCC0B0E14),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: PulseCard.goldEdge),
          ),
          child: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.bolt, size: 18, color: PulseCard.goldEdge),
              SizedBox(width: 4),
              Text(
                'V-PULSE',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 2,
                  color: Colors.white,
                ),
              ),
            ],
          ),
        ),
      );
}
