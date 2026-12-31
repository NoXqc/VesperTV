// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

/// Media Hub look "Slices" (owner, 2026-12-21): a row is the titles' own wide
/// pictures cut into tall slices side by side; the one the remote stops on
/// opens to 16:9 with its logo, facts and progress, and plays its trailer.
///
/// Cheap on a weak box on purpose: a picture is always drawn at the same
/// scale (the slice's height), so opening only uncovers more of a picture
/// already in memory; the cards aren't rebuilt while a slice opens, only the
/// row's layout runs ([HubSliceRow]); no blur, no zoom, no glow.
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:provider/provider.dart';

import '../models/cyberpunk_palette.dart';
import '../utils/eclipse_glow.dart';
import '../l10n/l10n.dart';
import '../models/archive_models.dart';
import '../models/hub_collection.dart';
import '../services/app_preferences.dart';
import '../utils/desktop_platform.dart';
import '../utils/focus_look.dart';
import '../utils/hub_look.dart';
import '../utils/image_urls.dart';
import 'fanned_poster_cover.dart';
import 'hd_network_image.dart';
import 'hold_to_activate.dart';
import 'ink_layer.dart';
import 'trimmed_logo.dart';
import 'wide_card_art.dart';

/// The Media Hub look on this screen: a phone or a small window has Classic.
HubLook hubLookOn(BuildContext context) => hubLooksFit(context)
    ? context.read<AppPreferences?>()?.hubLook ?? HubLook.classic
    : HubLook.classic;

/// Slices and Full picture have the room they need.
bool hubLooksFit(BuildContext context) =>
    hubLooksFitIn(MediaQuery.sizeOf(context));
bool hubLooksFitIn(Size size) => size.width >= 700 && size.height >= 520;

/// The sizes of a row on one screen, and where it scrolls to. Two shapes: the
/// row the remote is on is tall slices; every other row is small 16:9 cards
/// that fit whole (owner, 2026-12-21: "I don't like the half cut second
/// row").
@immutable
class HubSliceMetrics {
  const HubSliceMetrics({
    required this.height,
    required this.closed,
    required this.open,
    required this.gap,
    required this.viewport,
    this.compact = false,
  });

  /// The row in use. One grid of slots: an open slice is exactly five slots
  /// wide and a video's shape, so whatever is open, whole slices fill the
  /// row from margin to margin.
  factory HubSliceMetrics.of(Size screen) {
    const gap = 5.0;
    final room = screen.width - 2 * side + gap;
    var slot = room / 9;
    for (var n = 10; (5 * slot - gap) * 9 / 16 > screen.height * 0.53; n++) {
      slot = room / n;
    }
    final open = 5 * slot - gap;
    return HubSliceMetrics(
        height: open * 9 / 16,
        closed: slot - gap,
        open: open,
        gap: gap,
        viewport: screen.width);
  }

  /// A row the remote is not on: whole 16:9 cards from margin to margin, at
  /// most [maxHeight] high.
  factory HubSliceMetrics.compactFor(Size screen, double maxHeight) {
    const gap = 10.0;
    final room = screen.width - 2 * side + gap;
    final wanted = math.max(60.0, maxHeight) * 16 / 9 + gap;
    final card = room / (room / wanted).ceil() - gap;
    return HubSliceMetrics(
        height: card * 9 / 16,
        closed: card,
        open: card,
        gap: gap,
        viewport: screen.width,
        compact: true);
  }

  /// Look "Full picture" (hub_full.dart): one row of 16:9 cards, the title in
  /// use a third larger. One large card and whole small ones fill the row
  /// from margin to margin, wherever the large one is.
  factory HubSliceMetrics.full(Size screen) {
    const gap = 10.0, grow = 4 / 3;
    final room = screen.width - 2 * side;
    var n = room < 760 ? 3 : 4;
    double small() => (room - n * gap) / (n + grow);
    while (small() * grow * 9 / 16 > screen.height * 0.22) {
      n++;
    }
    return HubSliceMetrics(
        height: small() * grow * 9 / 16,
        closed: small(),
        open: small() * grow,
        gap: gap,
        viewport: screen.width);
  }

  static const side = 48.0;
  static const radius = 9.0;

  final double height;
  final double closed;

  /// Exactly a video's shape: the trailer fills it, nothing is cut.
  final double open;
  final double gap;
  final double viewport;
  final bool compact;

  double get slot => closed + gap;

  /// How far behind the remote the row may slide. A held Right / Left outruns
  /// it: Full picture's card in use stays on the screen, and the next one is
  /// always built and can take the remote.
  double get behind => open < 2 * slot ? slot : open + slot;

  double _start(int i, int? openAt) =>
      side + i * slot + (openAt != null && openAt < i ? open - closed : 0);

  double _max(int count, int? openAt) => math.max(
      0,
      2 * side +
          count * slot -
          gap +
          (openAt == null ? 0 : open - closed) -
          viewport);

  /// Slice [i], [width] wide, with a neighbour in view on both sides, moving
  /// the row as little as possible.
  double _reveal(double offset, int i, int count, int? openAt, double width) {
    final start = _start(i, openAt);
    final lead = i > 0 ? slot : 0.0;
    final trail = i < count - 1 ? slot : 0.0;
    final most = start - lead - side;
    final least = start + width + trail + side - viewport;
    var to = offset;
    if (to < least) to = least;
    if (to > most) to = most;
    return to.clamp(0.0, _max(count, openAt));
  }

  /// While the remote moves: the frame is on [i], [openAt] is still open.
  double revealMoving(double offset, int i, int count, int? openAt) =>
      _reveal(offset, i, count, openAt, i == openAt ? open : closed);

  /// Once [i] is the open one.
  double revealOpen(double offset, int i, int count) =>
      _reveal(offset, i, count, i, open);

  @override
  bool operator ==(Object other) =>
      other is HubSliceMetrics &&
      other.height == height &&
      other.closed == closed &&
      other.compact == compact &&
      other.viewport == viewport;

  @override
  int get hashCode => Object.hash(height, closed, compact, viewport);
}

/// One row of slices: a lazy horizontal list whose item [open] is wide.
class HubSliceRow extends StatefulWidget {
  const HubSliceRow({
    super.key,
    required this.metrics,
    required this.controller,
    required this.itemCount,
    required this.open,
    required this.at,
    required this.itemBuilder,
  });

  final HubSliceMetrics metrics;
  final ScrollController controller;
  final int itemCount;
  final int? open;

  /// The title the remote is on, or was on last.
  final int at;
  final IndexedWidgetBuilder itemBuilder;

  /// How long a slice takes to open.
  static const openFor = Duration(milliseconds: 220);

  @override
  State<HubSliceRow> createState() => _HubSliceRowState();
}

/// How long the remote rests on a slice before it opens: soon after one
/// press, later than the viewer's own pace while they move along a row.
///
/// Cards that opened on every press of a normal pace (~0.5 s) were too
/// restless, and the 700 ms that stopped it felt slow for one press (owner,
/// 2026-12-17 and 2026-12-27).
class SliceRest {
  static const quick = Duration(milliseconds: 400);
  static const most = Duration(milliseconds: 650);

  /// A press this long after the one before isn't part of a run.
  static const _pause = Duration(seconds: 1);

  @visibleForTesting
  static DateTime Function() now = DateTime.now;

  DateTime? _last;

  /// The run's last gaps: nobody presses evenly, so the longest counts.
  final List<Duration> _gaps = [];

  /// When its pictures are asked for: sooner after one press, or a slice
  /// that opens sooner would open without them; as every wide card's while
  /// the remote moves along ([WideCardArt.warmAfter]).
  Duration get warm =>
      _gaps.isEmpty ? const Duration(milliseconds: 150) : WideCardArt.warmAfter;

  /// The rest for a press made now.
  Duration step() {
    final at = now();
    final gap = at.difference(_last ?? at.subtract(_pause));
    _last = at;
    if (gap >= _pause || gap.isNegative) {
      _gaps.clear();
      return quick;
    }
    if (_gaps.length == 3) _gaps.removeAt(0);
    _gaps.add(gap);
    final rest = _gaps.reduce((a, b) => a > b ? a : b) * 1.25;
    return rest < quick
        ? quick
        : rest > most
            ? most
            : rest;
  }
}

class _HubSliceRowState extends State<HubSliceRow>
    with SingleTickerProviderStateMixin {
  late final _move =
      AnimationController(vsync: this, duration: HubSliceRow.openFor, value: 1)
        ..addListener(_follow);

  /// Slices whose width is changing: the width each one started from.
  Map<int, double> _from = const {};
  double? _offsetFrom, _offsetTo;
  final _measured = ValueNotifier<int>(0);

  late SliverChildBuilderDelegate _delegate = _cards();
  SliverChildBuilderDelegate _cards() =>
      SliverChildBuilderDelegate(widget.itemBuilder,
          childCount: widget.itemCount, addAutomaticKeepAlives: false);

  double get _t => Curves.easeOutCubic.transform(_move.value);

  double _target(int i) =>
      i == widget.open ? widget.metrics.open : widget.metrics.closed;

  double _width(int i) {
    final from = _from[i];
    final to = _target(i);
    return from == null || _move.value >= 1 ? to : from + (to - from) * _t;
  }

  @override
  void didUpdateWidget(HubSliceRow old) {
    super.didUpdateWidget(old);
    if (old.itemBuilder != widget.itemBuilder ||
        old.itemCount != widget.itemCount) {
      _delegate = _cards();
    }
    final c = widget.controller;
    if (old.metrics != widget.metrics) {
      // The row changes shape (the remote came or went): in this same frame
      // it also stands where its title is, without telling listeners in the
      // middle of a build.
      if (c.hasClients && c.positions.length == 1) {
        final m = widget.metrics;
        c.position.correctPixels(widget.open == widget.at
            ? m.revealOpen(0, widget.at, widget.itemCount)
            : m.revealMoving(0, widget.at, widget.itemCount, widget.open));
      }
      _from = const {};
      _offsetFrom = _offsetTo = null;
      _move.value = 1;
      return;
    }
    if (old.open == widget.open) return;
    // The remote left the row: it folds without a show.
    if (widget.open == null) {
      _from = const {};
      _offsetFrom = _offsetTo = null;
      _move.value = 1;
      return;
    }
    double was(int i) {
      final to = i == old.open ? old.metrics.open : old.metrics.closed;
      final from = _from[i];
      return from == null || _move.value >= 1 ? to : from + (to - from) * _t;
    }

    _from = {
      for (final i in {
        ..._from.keys,
        if (old.open != null) old.open!,
        widget.open!
      })
        i: was(i)
    };
    if (c.hasClients) {
      final m = widget.metrics;
      final to = m.revealOpen(c.offset, widget.open!, widget.itemCount);
      final behind = m.behind;
      _offsetTo = to;
      _offsetFrom = c.offset.clamp(to - behind, to + behind);
    }
    _move.forward(from: 0);
  }

  void _follow() {
    final from = _offsetFrom, to = _offsetTo;
    final c = widget.controller;
    if (from == null || to == null || from == to || !c.hasClients) return;
    // After this frame's layout: the row must already be as wide as the
    // place it scrolls to.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !c.hasClients) return;
      final max = c.position.maxScrollExtent;
      c.jumpTo((from + (to - from) * _t).clamp(0.0, max));
    });
  }

  @override
  void dispose() {
    _move.dispose();
    _measured.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // The same delegate for the whole animation, and while only [open]
    // changes under one [itemBuilder] (Full picture): the cards aren't
    // rebuilt, the list only lays them out again.
    final delegate = _delegate;
    final gap = widget.metrics.gap;
    final list = SizedBox(
      height: widget.metrics.height,
      child: CustomScrollView(
        controller: widget.controller,
        scrollDirection: Axis.horizontal,
        scrollCacheExtent: ScrollCacheExtent.pixels(widget.metrics.slot * 4),
        slivers: [
          SliverPadding(
            padding: EdgeInsets.only(
                left: HubSliceMetrics.side, right: HubSliceMetrics.side - gap),
            sliver: AnimatedBuilder(
              animation: _move,
              builder: (_, __) => SliverVariedExtentList(
                delegate: delegate,
                itemExtentBuilder: (i, _) =>
                    i < widget.itemCount ? _width(i) + gap : null,
              ),
            ),
          ),
        ],
      ),
    );
    return Stack(children: [
      ClipRect(
          clipper: const HubMarginClip(),
          // The row gets longer when a slice opens, without scrolling: the
          // marks look again.
          child: NotificationListener<ScrollMetricsNotification>(
              onNotification: (_) {
                _measured.value++;
                return false;
              },
              child: list)),
      Positioned.fill(
        child: IgnorePointer(
          child: _MoreMarks(
              controller: widget.controller,
              measured: _measured,
              size: widget.metrics.compact ? 22 : 30),
        ),
      ),
    ]);
  }
}

/// Nothing shows in the margins: whole slices only.
class HubMarginClip extends CustomClipper<Rect> {
  const HubMarginClip();

  @override
  Rect getClip(Size size) => Rect.fromLTRB(
      HubSliceMetrics.side,
      0,
      math.max(HubSliceMetrics.side, size.width - HubSliceMetrics.side),
      size.height);

  @override
  bool shouldReclip(HubMarginClip oldClipper) => false;
}

/// A small arrow in a margin when the row goes on on that side.
class _MoreMarks extends StatefulWidget {
  const _MoreMarks(
      {required this.controller, required this.measured, required this.size});
  final ScrollController controller;
  final Listenable measured;
  final double size;

  @override
  State<_MoreMarks> createState() => _MoreMarksState();
}

class _MoreMarksState extends State<_MoreMarks> {
  bool _before = false, _after = false;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_look);
    widget.measured.addListener(_lookSoon);
    _lookSoon();
  }

  @override
  void didUpdateWidget(_MoreMarks old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller.removeListener(_look);
      widget.controller.addListener(_look);
    }
    _lookSoon();
  }

  void _lookSoon() => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _look();
      });

  void _look() {
    final c = widget.controller;
    if (!mounted || !c.hasClients || c.positions.length != 1) return;
    if (!c.position.hasContentDimensions) return;
    final before = c.offset > 1;
    final after = c.offset < c.position.maxScrollExtent - 1;
    if (before != _before || after != _after) {
      setState(() {
        _before = before;
        _after = after;
      });
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_look);
    widget.measured.removeListener(_lookSoon);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          for (final (on, icon) in [
            (_before, Icons.chevron_left_rounded),
            (_after, Icons.chevron_right_rounded)
          ])
            SizedBox(
                width: HubSliceMetrics.side,
                child: on
                    ? Icon(icon,
                        size: widget.size, color: const Color(0xFFA8A193))
                    : null),
        ],
      );
}

/// Rebuilds its row only when that row's own shape changes, not on every
/// step of the remote between other rows.
class HubRowShape<T> extends StatefulWidget {
  const HubRowShape(
      {super.key,
      required this.listenable,
      required this.shape,
      required this.builder});
  final Listenable listenable;
  final T Function() shape;
  final Widget Function(BuildContext context, T shape) builder;

  @override
  State<HubRowShape<T>> createState() => _HubRowShapeState<T>();
}

class _HubRowShapeState<T> extends State<HubRowShape<T>> {
  late T _shape = widget.shape();

  @override
  void initState() {
    super.initState();
    widget.listenable.addListener(_check);
  }

  @override
  void didUpdateWidget(HubRowShape<T> old) {
    super.didUpdateWidget(old);
    if (old.listenable != widget.listenable) {
      old.listenable.removeListener(_check);
      widget.listenable.addListener(_check);
    }
    _shape = widget.shape();
  }

  void _check() {
    final now = widget.shape();
    if (mounted && now != _shape) setState(() => _shape = now);
  }

  @override
  void dispose() {
    widget.listenable.removeListener(_check);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _shape);
}

/// One title, closed (a strip of its picture with its name) or open.
class HubSliceCard extends StatefulWidget {
  const HubSliceCard({
    super.key,
    required this.metrics,
    required this.meta,
    required this.open,
    required this.focusNode,
    required this.onTap,
    required this.onFocusGained,
    this.onHold,
    this.onSelect,
    this.selectFirst = false,
    this.openArt,
    this.video,
    this.trailerPlaying,
    this.progress,
    this.closedLabel,
    this.actionLabel,
    this.tag,
    this.tagStrong = false,
    this.favorite = false,
  });

  final HubSliceMetrics metrics;
  final ArchiveMeta meta;
  final bool open;
  final FocusNode focusNode;
  final VoidCallback onTap;
  final VoidCallback onFocusGained;
  final VoidCallback? onHold;

  /// Mouse and touch: the first press picks the slice (it opens at once),
  /// the second one opens the title.
  final bool selectFirst;
  final VoidCallback? onSelect;

  /// The open slice's backdrop, once it is in memory.
  final String? openArt;
  final Widget? video;
  final ValueNotifier<bool>? trailerPlaying;

  /// 0..1, Continue watching.
  final double? progress;

  /// Under the name while closed: a year, "S02E05", a release day.
  final String? closedLabel;

  /// Continue watching's open slice: "Resume", "Next episode"...
  final String? actionLabel;
  final String? tag;
  final bool tagStrong;
  final bool favorite;

  @override
  State<HubSliceCard> createState() => _HubSliceCardState();
}

class _HubSliceCardState extends State<HubSliceCard> {
  bool _focused = false;

  void _press() {
    if (!widget.selectFirst || _focused) {
      widget.onTap();
      return;
    }
    widget.onSelect?.call();
    widget.focusNode.requestFocus();
  }

  /// Decoded once at the slice's own scale, whatever its width.
  int _decode(BuildContext context) => HdNetworkImage.cardDecodeWidth(
          context, HubSliceMetrics.of(MediaQuery.sizeOf(context)).open,
          oversample: 1)
      .clamp(1, 780);

  Widget _poster(BuildContext context) {
    final url = widget.meta.posterUrl;
    if (url == null || url.isEmpty) return const HubNoPicture();
    return HdNetworkImage(
      url: url,
      kind: ImageKind.poster,
      fit: BoxFit.cover,
      alignment: widget.metrics.compact
          ? const Alignment(0, -0.5)
          : Alignment.topCenter,
      decodeWidth: HdNetworkImage.cardDecodeWidth(context,
          HubSliceMetrics.of(MediaQuery.sizeOf(context)).height * 2 / 3,
          oversample: 1),
      fadeInDuration: const Duration(milliseconds: 200),
      errorWidget: (_) => const HubNoPicture(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.metrics;
    final meta = widget.meta;
    final scheme = Theme.of(context).colorScheme;
    final radius = BorderRadius.circular(HubSliceMetrics.radius);
    final wide = HubBackdrops.pick(meta);
    final art = widget.open ? widget.openArt : null;
    // Open with no wide picture anywhere: its whole poster at the right.
    final posterWhole = widget.open && wide == null && art == null;
    final playing = widget.trailerPlaying;

    final card = Padding(
      padding: EdgeInsets.only(right: m.gap),
      child: InkLayer(
        child: InkWell(
          focusNode: widget.focusNode,
          borderRadius: radius,
          focusColor: Colors.transparent,
          hoverColor: Colors.white10,
          onTap: _press,
          onFocusChange: (f) {
            setState(() => _focused = f);
            if (f) widget.onFocusGained();
          },
          child: Container(
            foregroundDecoration: _focused
                ? EclipseGlow.over(
                    context,
                    artwork: true,
                    BoxDecoration(
                        borderRadius: radius,
                        border: Border.all(
                            color: FocusLook.of(context)
                                ? Colors.white
                                : scheme.primary,
                            width: 3)))
                : null,
            decoration: BoxDecoration(
                color: const Color(0xFF17140F), borderRadius: radius),
            clipBehavior: Clip.antiAlias,
            child: Stack(fit: StackFit.expand, children: [
              if (posterWhole)
                _PosterAtRight(
                    url: meta.posterUrl, metrics: m, poster: _poster(context))
              else if (wide != null)
                HdNetworkImage(
                  key: ValueKey(wide),
                  url: wide,
                  kind: ImageKind.backdrop,
                  fit: BoxFit.cover,
                  decodeWidth: _decode(context),
                  fadeInDuration: const Duration(milliseconds: 200),
                  errorWidget: (_) {
                    HubBackdrops.failed(wide);
                    return _poster(context);
                  },
                )
              else
                _poster(context),
              if (art != null)
                Positioned.fill(
                  child: HdNetworkImage(
                    key: ValueKey('open-$art'),
                    url: art,
                    kind: ImageKind.backdrop,
                    fit: BoxFit.cover,
                    decodeWidth:
                        HdNetworkImage.screenDecodeWidth(context, m.open),
                    fadeInDuration: const Duration(milliseconds: 150),
                    errorWidget: (_) => const SizedBox.shrink(),
                  ),
                ),
              if (widget.video != null)
                Positioned.fill(
                    key: const ValueKey('slice-video'), child: widget.video!),
              if (!widget.open)
                _Closed(card: widget, scheme: scheme)
              else if (playing == null)
                _Open(card: widget, scheme: scheme, playing: false)
              else
                ValueListenableBuilder<bool>(
                    valueListenable: playing,
                    builder: (_, on, __) =>
                        _Open(card: widget, scheme: scheme, playing: on)),
              if (widget.tag != null)
                Positioned(
                    left: 7,
                    top: 7,
                    // A closed slice is narrow: the tag wraps inside it.
                    width: m.closed - 14,
                    child: Align(
                        alignment: Alignment.topLeft,
                        child: HubTag(
                            text: widget.tag!,
                            strong: widget.tagStrong,
                            scheme: scheme)))
              else if (widget.favorite)
                const Positioned(
                    left: 9,
                    top: 9,
                    child: Icon(Icons.star, color: vesperGold, size: 17)),
            ]),
          ),
        ),
      ),
    );
    return Semantics(
      label: meta.name,
      button: true,
      child: widget.onHold == null
          ? card
          : HoldToActivate(
              onTap: widget.onTap, onHold: widget.onHold, child: card),
    );
  }
}

/// The name at the bottom of a closed slice, over a dark foot.
class _Closed extends StatelessWidget {
  const _Closed({required this.card, required this.scheme});
  final HubSliceCard card;
  final ColorScheme scheme;

  /// A long word that would break in the middle of a slice gets smaller
  /// letters, down to the smallest that reads from a couch.
  static double nameSize(String name, double width) {
    // Capitals are a fifth wider (TIMBERLAKE).
    final longest = name.split(RegExp(r'\s+')).fold(
        1.0,
        (n, w) => math.max(
            n,
            w.length +
                0.2 * RegExp(r'\p{Lu}', unicode: true).allMatches(w).length));
    return (width / longest / 0.56).clamp(11.0, 14.0);
  }

  @override
  Widget build(BuildContext context) {
    final compact = card.metrics.compact;
    final width = card.metrics.closed - (compact ? 20 : 15);
    final progress = card.progress;
    final label = card.closedLabel;
    return Stack(children: [
      Positioned.fill(
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.bottomCenter,
              end: Alignment.topCenter,
              colors: const [
                Color(0xF508070A),
                Color(0xCC08070A),
                Color(0x3D08070A)
              ],
              stops: compact ? const [0, .34, .8] : const [0, .28, .58],
            ),
          ),
        ),
      ),
      Positioned(
        left: compact ? 10 : 8,
        bottom: compact ? 8 : 9,
        width: width,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(card.meta.name,
                maxLines: compact ? 2 : 4,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    color: Colors.white,
                    fontSize: nameSize(card.meta.name, width),
                    height: 1.15,
                    letterSpacing: -0.1,
                    fontWeight: FontWeight.w600)),
            if (label != null && !compact) ...[
              const SizedBox(height: 3),
              Text(label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      color: Color(0xFFC9C1B1),
                      fontSize: 12,
                      fontWeight: FontWeight.w500)),
            ],
            if (progress != null) ...[
              const SizedBox(height: 5),
              HubProgressBar(value: progress, color: scheme.primary, height: 3),
            ],
          ],
        ),
      ),
    ]);
  }
}

/// "132 min", "2h 12min", "2 h 12 min" -> minutes.
int? hubMinutesOf(String? runtime) {
  if (runtime == null) return null;
  final hours = RegExp(r'(\d+)\s*h').firstMatch(runtime)?.group(1);
  final rest = RegExp(r'(\d+)\s*(?:m|$)').firstMatch(runtime)?.group(1);
  if (hours == null && rest == null) return null;
  return (int.tryParse(hours ?? '') ?? 0) * 60 +
      (int.tryParse(rest ?? '') ?? 0);
}

/// Minutes left of a [runtime] at [progress] (0..1), at least 1.
int? hubMinutesLeft(String? runtime, double? progress) {
  final total = hubMinutesOf(runtime);
  return progress == null || total == null || total == 0
      ? null
      : math.max(1, (total * (1 - progress)).round());
}

/// The open slice: logo, facts, and Resume + progress or the description.
/// While the trailer plays only a small logo and the Trailer mark stay.
class _Open extends StatelessWidget {
  const _Open(
      {required this.card, required this.scheme, required this.playing});
  final HubSliceCard card;
  final ColorScheme scheme;
  final bool playing;

  @override
  Widget build(BuildContext context) {
    final m = card.metrics;
    final meta = card.meta;
    final width = m.open * 0.62;
    final logo = meta.logo;
    final logoHeight = playing ? m.height * 0.16 : m.height * 0.27;
    final name = Align(
      alignment: Alignment.bottomLeft,
      child: Text(meta.name,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
              color: Colors.white,
              fontSize: playing ? 18 : 30,
              height: 1.02,
              fontWeight: FontWeight.w800)),
    );
    final title = SizedBox(
      height: logoHeight,
      width: width,
      child: logo == null || logo.isEmpty
          ? name
          : Align(
              alignment: Alignment.bottomLeft,
              child: TrimmedLogo(
                  key: ValueKey(logo),
                  url: logo,
                  height: logoHeight,
                  maxWidth: playing ? m.open * 0.3 : m.open * 0.46,
                  avoidDark: true,
                  loading: const SizedBox.shrink(),
                  fallback: name)),
    );
    final facts = [
      if (meta.year != null) meta.year!,
      if (meta.runtime != null) meta.runtime!,
      if (meta.genres.isNotEmpty) meta.genres.first,
    ];
    const factStyle = TextStyle(
        color: Colors.white, fontSize: 15, fontWeight: FontWeight.w500);

    return Stack(children: [
      // Two still shades: the text side and the foot. The side one goes
      // while the trailer plays, so its picture is clear.
      if (!playing)
        const Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(colors: [
                Color(0xD608070A),
                Color(0xA808070A),
                Color(0x4D08070A),
                Color(0x0008070A),
              ], stops: [
                0,
                .30,
                .50,
                .70
              ]),
            ),
          ),
        ),
      Positioned.fill(
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.bottomCenter,
              end: Alignment.topCenter,
              colors: const [Color(0xE608070A), Color(0x0008070A)],
              stops: [0, playing ? .34 : .55],
            ),
          ),
        ),
      ),
      Positioned(
        left: 22,
        bottom: 19,
        width: width,
        child: _FadeIn(
          key: ValueKey(playing),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              title,
              if (!playing) ...[
                const SizedBox(height: 10),
                Row(children: [
                  Flexible(
                      child: Text(facts.join('  ·  '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: factStyle)),
                  if (meta.rating case final rating?) ...[
                    if (facts.isNotEmpty) const SizedBox(width: 12),
                    Icon(Icons.star_rounded, color: scheme.primary, size: 18),
                    const SizedBox(width: 3),
                    Text(rating, style: factStyle),
                  ],
                ]),
                if (card.actionLabel != null)
                  _resume(meta)
                else if (meta.description case final text?
                    when text.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(text,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          color: Color(0xFFE4DDCF),
                          fontSize: 13.5,
                          height: 1.4)),
                ],
              ],
            ],
          ),
        ),
      ),
      if (playing)
        Positioned(
          right: 22,
          bottom: 19,
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.volume_up_rounded, color: scheme.primary, size: 17),
            const SizedBox(width: 6),
            Text(tr('Trailer'),
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.w600)),
          ]),
        ),
    ]);
  }

  Widget _resume(ArchiveMeta meta) {
    final progress = card.progress;
    final left = hubMinutesLeft(meta.runtime, progress);
    final more = [
      if (card.closedLabel != null && meta.type == ArchiveType.series)
        card.closedLabel!,
      if (progress != null) '${(progress * 100).round()} %',
      if (left != null && meta.type == ArchiveType.movie)
        tr('{minutes} min left', {'minutes': left}),
    ];
    return Padding(
      padding: const EdgeInsets.only(top: 11),
      child: Row(children: [
        Container(
          width: 30,
          height: 30,
          decoration:
              BoxDecoration(color: scheme.primary, shape: BoxShape.circle),
          child:
              Icon(Icons.play_arrow_rounded, color: scheme.onPrimary, size: 22),
        ),
        const SizedBox(width: 11),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text.rich(
                  TextSpan(
                      text: card.actionLabel,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                      children: [
                        for (final part in more)
                          TextSpan(
                              text: '  ·  $part',
                              style: const TextStyle(
                                  color: Color(0xFFC9C1B1),
                                  fontWeight: FontWeight.w500)),
                      ]),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 14.5)),
              if (progress != null) ...[
                const SizedBox(height: 5),
                HubProgressBar(
                    value: progress, color: scheme.primary, height: 4),
              ],
            ],
          ),
        ),
      ]),
    );
  }
}

/// The text of a slice that just opened comes in once, softly.
class _FadeIn extends StatelessWidget {
  const _FadeIn({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 200),
      builder: (_, t, child) => Opacity(opacity: t, child: child),
      child: child);
}

class HubProgressBar extends StatelessWidget {
  const HubProgressBar(
      {super.key,
      required this.value,
      required this.color,
      required this.height});
  final double value;
  final Color color;
  final double height;

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(height / 2),
        child: SizedBox(
          height: height,
          child: Stack(fit: StackFit.expand, children: [
            const ColoredBox(color: Color(0x47F5F0E6)),
            FractionallySizedBox(
                alignment: Alignment.centerLeft,
                widthFactor: value.clamp(0.0, 1.0),
                child: ColoredBox(color: color)),
          ]),
        ),
      );
}

class HubTag extends StatelessWidget {
  const HubTag(
      {super.key,
      required this.text,
      required this.strong,
      required this.scheme});
  final String text;
  final bool strong;
  final ColorScheme scheme;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
            color: strong ? scheme.primary : const Color(0xD9000000),
            borderRadius: BorderRadius.circular(4)),
        child: Text(text,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
                color: strong ? scheme.onPrimary : scheme.primary,
                fontSize: 12,
                height: 1.1,
                fontWeight: FontWeight.w700)),
      );
}

/// No wide picture: the whole poster at the right, over a dim soft copy of
/// itself. Soft because it is decoded 24 px wide and stretched, once: no
/// live blur.
class _PosterAtRight extends StatelessWidget {
  const _PosterAtRight(
      {required this.url, required this.metrics, required this.poster});
  final String? url;
  final HubSliceMetrics metrics;
  final Widget poster;

  @override
  Widget build(BuildContext context) {
    final url = this.url;
    if (url == null || url.isEmpty) return const HubNoPicture();
    return Stack(fit: StackFit.expand, children: [
      HdNetworkImage(
        url: url,
        kind: ImageKind.poster,
        fit: BoxFit.cover,
        decodeWidth: 24,
        fadeInDuration: Duration.zero,
        errorWidget: (_) => const SizedBox.shrink(),
      ),
      const ColoredBox(color: Color(0x99000000)),
      Positioned(
          right: 0,
          top: 0,
          bottom: 0,
          width: metrics.height * 2 / 3,
          child: poster),
    ]);
  }
}

/// A collection tile's picture, [width] wide, with its name unless the cover
/// says it.
class HubTileCover extends StatelessWidget {
  const HubTileCover(
      {super.key,
      required this.folder,
      required this.width,
      this.previewPosters = const []});
  final HubFolder folder;
  final double width;
  final List<String> previewPosters;

  @override
  Widget build(BuildContext context) {
    final cover = folder.coverUrl;
    final name = Align(
      alignment: Alignment.bottomLeft,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
        child: Text(folder.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
                color: Colors.white,
                fontSize: 14,
                height: 1.15,
                fontWeight: FontWeight.w600)),
      ),
    );
    final hasCover = cover != null && cover.isNotEmpty;
    return ColoredBox(
      color: const Color(0xFF221C12),
      child: Stack(fit: StackFit.expand, children: [
        if (!hasCover && previewPosters.isNotEmpty)
          FannedPosterCover(
              title: folder.title,
              posters: previewPosters,
              showTitleOverlay: false),
        if (hasCover)
          HdNetworkImage(
            url: cover,
            kind: ImageKind.poster,
            // A tall or square cover is usually a logo: whole.
            fit: folder.shape == HubTileShape.landscape
                ? BoxFit.cover
                : BoxFit.contain,
            decodeWidth:
                HdNetworkImage.cardDecodeWidth(context, width, oversample: 1),
            fadeInDuration: const Duration(milliseconds: 200),
            errorWidget: (_) =>
                folder.hideTitle ? name : const SizedBox.shrink(),
          ),
        if (!folder.hideTitle || !hasCover) ...[
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.bottomCenter,
                end: Alignment.topCenter,
                colors: [Color(0xE608070A), Color(0x0008070A)],
                stops: [0, .7],
              ),
            ),
          ),
          name,
        ],
      ]),
    );
  }
}

class HubNoPicture extends StatelessWidget {
  const HubNoPicture({super.key});

  @override
  Widget build(BuildContext context) => const ColoredBox(
        color: Color(0xFF221C12),
        child: Center(
            child: Icon(Icons.movie_creation_outlined,
                color: Colors.white24, size: 34)),
      );
}

/// The top bar's frame: its two ends on one line whatever the language, all
/// of it a little smaller when it would run past the edge (Greek).
class HubBarFrame extends StatelessWidget {
  const HubBarFrame({super.key, required this.left, required this.right});
  final List<Widget> left, right;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(
            HubSliceMetrics.side - 12, 22, HubSliceMetrics.side - 12, 10),
        child: SizedBox(
          height: 34,
          width: double.infinity,
          child: LayoutBuilder(
            builder: (_, box) => FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: ConstrainedBox(
                constraints: BoxConstraints(minWidth: box.maxWidth),
                child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(mainAxisSize: MainAxisSize.min, children: left),
                      Row(mainAxisSize: MainAxisSize.min, children: right),
                    ]),
              ),
            ),
          ),
        ),
      );
}

/// The bar's back arrow (computers, tablets, iPhone), as high as its words: a
/// usual [IconButton] is 48 high, and [HubBarFrame] made the whole bar smaller
/// to fit it, so it stopped well short of the right edge.
class HubBarBack extends StatelessWidget {
  const HubBarBack({super.key, required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ExcludeFocus(
        child: IconButton(
          tooltip: tr('Back'),
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints.tightFor(width: 44, height: 34),
          style: IconButton.styleFrom(
              tapTargetSize: MaterialTapTargetSize.shrinkWrap),
          icon: const Icon(Icons.arrow_back),
          onPressed: onTap,
        ),
      );
}

/// A word of the top bar (Movies, What's New, Genres...): plain text, the
/// page it stands for underlined, a gold frame under the remote.
class HubBarItem extends StatefulWidget {
  const HubBarItem({
    super.key,
    required this.focusNode,
    required this.label,
    required this.onTap,
    this.icon,
    this.active = false,
    this.lit = false,
    this.onPicture = false,
  });

  final FocusNode focusNode;
  final String label;
  final VoidCallback onTap;
  final IconData? icon;

  /// The page shown now: underlined.
  final bool active;

  /// A filter that is on (a genre, a search): in the accent colour.
  final bool lit;

  /// The bar is over a picture (What's New): brighter words.
  final bool onPicture;

  @override
  State<HubBarItem> createState() => _HubBarItemState();
}

class _HubBarItemState extends State<HubBarItem> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = _focused || widget.active
        ? Colors.white
        : widget.lit
            ? scheme.primary
            : widget.onPicture
                ? const Color(0xF2FFFFFF)
                : const Color(0xFFB4AC9D);
    return InkWell(
      focusNode: widget.focusNode,
      focusColor: Colors.transparent,
      borderRadius: BorderRadius.circular(18),
      onFocusChange: (f) => setState(() => _focused = f),
      onTap: widget.onTap,
      child: Container(
        height: 34,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(17),
          color: _focused ? FocusLook.tint : null,
          border: Border.all(
              width: 2,
              color: !_focused
                  ? Colors.transparent
                  : FocusLook.of(context)
                      ? Colors.white
                      : scheme.primary),
        ),
        child: Stack(alignment: Alignment.center, children: [
          Row(mainAxisSize: MainAxisSize.min, children: [
            if (widget.icon != null) ...[
              Icon(widget.icon, size: 18, color: color),
              const SizedBox(width: 6),
            ],
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 170),
              child: Text(widget.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      color: color,
                      fontSize: 15,
                      fontWeight:
                          widget.active ? FontWeight.w700 : FontWeight.w500)),
            ),
          ]),
          if (widget.active)
            Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: Container(
                    height: 2,
                    decoration: BoxDecoration(
                        color: scheme.primary,
                        borderRadius: BorderRadius.circular(1)))),
        ]),
      ),
    );
  }
}

/// Mouse or touch: the first press picks a slice instead of opening its
/// title (a remote's OK always opens it).
bool hubSliceSelectFirst(BuildContext context, {required bool television}) =>
    isDesktopTarget ||
    (Theme.of(context).platform == TargetPlatform.android && !television) ||
    isIosTarget;
