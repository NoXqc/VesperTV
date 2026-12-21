// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../team_match_card.dart' show TeamCardSweep;
import 'pulse_card.dart';

/// V-Pulse is turned on: Sports Trak's light, round the whole screen (owner,
/// 2026-12-21: "the same light that runs along the edge of the whole
/// screen", "when it's done it's full wrap around it stops. Just a cue that a
/// user entered pulse mode"). One lap from the bottom centre, clockwise, back
/// to where the cards rise; it takes no taps.
///
/// It fits any screen: the light moves by distance along the edge (a sweep by
/// angle, as on the small cards, races along a wide screen's top), and its
/// width follows the screen's height. No blur: soft wide lines under a thin
/// bright one, only where the light is (weak boxes, CLAUDE.md section 10).
class PulseScreenLight extends StatefulWidget {
  const PulseScreenLight({super.key});

  /// As long as the card's own lap.
  static const duration = TeamCardSweep.duration;

  /// The cards start to rise as the light comes down the last side.
  static const lead = Duration(milliseconds: 950);

  @override
  State<PulseScreenLight> createState() => _PulseScreenLightState();
}

class _PulseScreenLightState extends State<PulseScreenLight>
    with SingleTickerProviderStateMixin {
  late final _run =
      AnimationController(vsync: this, duration: PulseScreenLight.duration)
        ..addStatusListener((s) {
          if (s == AnimationStatus.completed && mounted) setState(() {});
        });
  late final _eased = CurvedAnimation(parent: _run, curve: Curves.easeInOut);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Quiet focus style, reduced motion: no light.
    if (_run.isDismissed && TeamCardSweep.enabled(context)) _run.forward();
  }

  @override
  void dispose() {
    _eased.dispose();
    _run.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _run.isAnimating
      ? IgnorePointer(
          child: RepaintBoundary(
            child: CustomPaint(
                size: Size.infinite,
                painter: PulseScreenLightPainter(progress: _eased)),
          ),
        )
      : const SizedBox.shrink();
}

@visibleForTesting
class PulseScreenLightPainter extends CustomPainter {
  PulseScreenLightPainter({required this.progress}) : super(repaint: progress);

  final Animation<double> progress;

  /// The light's length, as a part of the lap.
  static const _length = 0.22;
  static const _layers = 14;

  /// The lap: from the bottom centre, clockwise, back to it.
  static Path wayOf(Size size) {
    // A little in from the edge: many TVs cut a few pixels off.
    final inset = size.shortestSide * 0.008;
    final r = size.shortestSide * 0.03;
    final right = size.width - inset, bottom = size.height - inset;
    return Path()
      ..moveTo(size.width / 2, bottom)
      ..lineTo(inset + r, bottom)
      ..arcToPoint(Offset(inset, bottom - r), radius: Radius.circular(r))
      ..lineTo(inset, inset + r)
      ..arcToPoint(Offset(inset + r, inset), radius: Radius.circular(r))
      ..lineTo(right - r, inset)
      ..arcToPoint(Offset(right, inset + r), radius: Radius.circular(r))
      ..lineTo(right, bottom - r)
      ..arcToPoint(Offset(right - r, bottom), radius: Radius.circular(r))
      ..lineTo(size.width / 2, bottom);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final v = progress.value;
    if (v <= 0 || v >= 1 || size.isEmpty) return;
    final ui.PathMetric way = wayOf(size).computeMetrics().first;
    // The head reaches the end before the tail: the light runs out there.
    final head = v * (1 + _length);
    final fade = v < 0.1 ? v / 0.1 : 1.0;
    final unit = size.shortestSide / 540;
    final glow = Color.lerp(PulseCard.goldEdge, Colors.white, 0.25)!;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    // Layers that all end at the head, each starting a little later: they add
    // up to a light that grows towards the head. (Short pieces end to end
    // showed their seams as dashes.)
    for (var i = 0; i < _layers; i++) {
      final from = head - _length * math.pow(1 - i / _layers, 1.5);
      if (from >= 1 || head <= 0) continue;
      final layer = way.extractPath(
          math.max(0, from) * way.length, math.min(1, head) * way.length);
      for (final (width, color, alpha) in [
        (32.0, glow, 0.010),
        (22.0, glow, 0.016),
        (14.0, glow, 0.028),
        (7.0, glow, 0.07),
        (3.0, Colors.white, 0.20),
      ]) {
        paint
          ..strokeWidth = width * unit
          ..color = color.withValues(alpha: alpha * fade);
        canvas.drawPath(layer, paint);
      }
    }
  }

  @override
  bool shouldRepaint(PulseScreenLightPainter old) => old.progress != progress;
}
