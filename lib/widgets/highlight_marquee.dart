// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter/material.dart';

/// A line of text that slides past when it is cut off, only while its card
/// is the highlighted one (Discord, AlaskanAxeman, 2026-12-24: "Premier
/// Lea..."; owner: "Only the highlighted item should auto scroll").
///
/// Not [active], or short enough: the plain [Text] with an ellipsis, as
/// before. Highlighted and cut: after [dwell] the whole text slides by on
/// one line, followed by a second copy that lands where the first one
/// started, rests [rest] and goes again, for about [visit]. Then the plain
/// text is back until the next highlight: every moving frame costs a weak
/// box a redraw, so nothing moves for good.
class HighlightMarquee extends StatefulWidget {
  const HighlightMarquee(
    this.text, {
    super.key,
    required this.active,
    this.style,
    this.maxLines = 1,
  });

  /// Before the first slide: moving quickly along a row starts nothing.
  static const Duration dwell = Duration(milliseconds: 800);

  /// Between two slides, with the start of the text in view.
  static const Duration rest = Duration(milliseconds: 1500);

  /// No new slide once this long has passed on one highlight.
  static const Duration visit = Duration(seconds: 30);

  /// Font sizes per second (about 8 letters).
  static const double speed = 4;

  /// Between the text and its second copy, in font sizes.
  static const double gap = 3;

  final String text;

  /// The card is the highlighted one.
  final bool active;
  final TextStyle? style;

  /// Lines of the text at rest; it always slides on one.
  final int maxLines;

  @override
  State<HighlightMarquee> createState() => _HighlightMarqueeState();
}

class _HighlightMarqueeState extends State<HighlightMarquee>
    with SingleTickerProviderStateMixin {
  AnimationController? _slide;
  Timer? _wait;

  /// The text's room, while it slides (null = the plain text shows).
  Size? _box;

  /// One slide: the text's width and the gap after it.
  double _lap = 0;
  double _gap = 0;
  Duration _spent = Duration.zero;

  @override
  void initState() {
    super.initState();
    if (widget.active) _highlighted();
  }

  @override
  void didUpdateWidget(HighlightMarquee old) {
    super.didUpdateWidget(old);
    if (old.active == widget.active &&
        old.text == widget.text &&
        old.style == widget.style &&
        old.maxLines == widget.maxLines) {
      return;
    }
    _stop();
    if (widget.active) _highlighted();
  }

  @override
  void dispose() {
    _wait?.cancel();
    _slide?.dispose();
    super.dispose();
  }

  void _highlighted() {
    _spent = Duration.zero;
    _wait = Timer(HighlightMarquee.dwell, _begin);
  }

  void _stop() {
    _wait?.cancel();
    _wait = null;
    _slide?.stop();
    _box = null;
  }

  /// The text on one line: a title may hold line breaks.
  String get _line => widget.text.replaceAll(RegExp(r'\s+'), ' ').trim();

  /// Measured once per highlight, when the text has its place on screen.
  void _begin() {
    if (!mounted) return;
    final room = context.findRenderObject();
    if (room is! RenderBox || !room.hasSize) return;
    final width = room.constraints.maxWidth;
    if (!width.isFinite || width <= 0) return;
    var style = DefaultTextStyle.of(context).style.merge(widget.style);
    if (MediaQuery.boldTextOf(context)) {
      style = style.merge(const TextStyle(fontWeight: FontWeight.bold));
    }
    final scaler = MediaQuery.textScalerOf(context);
    TextPainter measure(String text, {int? maxLines, double? maxWidth}) =>
        TextPainter(
          text: TextSpan(text: text, style: style),
          textDirection: Directionality.of(context),
          textScaler: scaler,
          locale: Localizations.maybeLocaleOf(context),
          maxLines: maxLines,
          ellipsis: maxLines == null ? null : '\u2026',
        )..layout(maxWidth: maxWidth ?? double.infinity);
    final shown =
        measure(widget.text, maxLines: widget.maxLines, maxWidth: width);
    final cut = shown.didExceedMaxLines;
    shown.dispose();
    if (!cut) return;
    final whole = measure(_line);
    final length = whole.width;
    whole.dispose();
    final fontSize = scaler.scale(style.fontSize ?? 14);
    final slide = _slide ??= AnimationController(
      vsync: this,
      // Reading a name, not decoration: with the box's animations turned
      // off Flutter would run it 20 times faster, not skip it.
      animationBehavior: AnimationBehavior.preserve,
    )..addStatusListener((status) {
        if (status == AnimationStatus.completed) _slid();
      });
    setState(() {
      _gap = fontSize * HighlightMarquee.gap;
      _lap = length + _gap;
      _box = Size(width, room.size.height);
      slide.duration = Duration(
          milliseconds:
              (_lap / (fontSize * HighlightMarquee.speed) * 1000).round());
    });
    slide.forward(from: 0);
  }

  void _slid() {
    if (!mounted || _box == null) return;
    _spent += _slide!.duration! + HighlightMarquee.rest;
    if (_spent >= HighlightMarquee.visit) {
      setState(() => _box = null);
      return;
    }
    // The second copy now sits where the first one started: going back to
    // 0 looks the same, and nothing is drawn while it rests.
    _wait = Timer(HighlightMarquee.rest, () => _slide?.forward(from: 0));
  }

  @override
  Widget build(BuildContext context) {
    final box = _box;
    final slide = _slide;
    if (box == null || slide == null) {
      return Text(
        widget.text,
        maxLines: widget.maxLines,
        overflow: TextOverflow.ellipsis,
        style: widget.style,
      );
    }
    final line = Text(_line, maxLines: 1, softWrap: false, style: widget.style);
    // Its own layer: a slide redraws this line, not the card.
    return RepaintBoundary(
      child: SizedBox.fromSize(
        size: box,
        child: ClipRect(
          child: OverflowBox(
            alignment: Alignment.topLeft,
            minWidth: 0,
            maxWidth: double.infinity,
            minHeight: 0,
            maxHeight: double.infinity,
            child: AnimatedBuilder(
              animation: slide,
              builder: (_, child) => Transform.translate(
                offset: Offset(-slide.value * _lap, 0),
                child: child,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  line,
                  SizedBox(width: _gap),
                  ExcludeSemantics(child: line),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
