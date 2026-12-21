// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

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
/// width follows the screen's height.
///
/// Frame cost (CLAUDE.md section 10): the light is drawn ONCE into a small
/// picture; a frame only puts that picture on the edge (at most three plain
/// pieces). Box build 1375 drew blurred-looking lines anew each frame: "very
/// laggy" on the owner's Homatics. Send log `VPulse: light` says how it ran.
class PulseScreenLight extends StatefulWidget {
  const PulseScreenLight({super.key, this.onDone});

  /// The lap is over (at once without a light): the cards come up.
  final VoidCallback? onDone;

  /// As long as the card's own lap.
  static const duration = TeamCardSweep.duration;

  /// One slow frame moves the light no further than this: on a busy box the
  /// lap takes longer, but it always goes all the way round (on 1375 the time
  /// was up before the light was).
  static const maxStep = Duration(milliseconds: 34);

  /// Past [patience] it takes bigger steps: just after a start it crawled
  /// for 8.5 s (1378).
  static const patience = Duration(milliseconds: 2200);
  static const hurriedStep = Duration(milliseconds: 110);

  @override
  State<PulseScreenLight> createState() => _PulseScreenLightState();
}

class _PulseScreenLightState extends State<PulseScreenLight>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_tick);
  final _progress = ValueNotifier<double>(0);
  Duration _last = Duration.zero;
  double _time = 0;
  ui.Image? _light;
  bool _done = false;
  int _frames = 0, _slowest = 0;

  void _tick(Duration elapsed) {
    final step = elapsed - _last;
    _last = elapsed;
    if (_frames++ > 0) _slowest = math.max(_slowest, step.inMilliseconds);
    final most = elapsed > PulseScreenLight.patience
        ? PulseScreenLight.hurriedStep
        : PulseScreenLight.maxStep;
    _time += math.min(step.inMicroseconds, most.inMicroseconds) /
        PulseScreenLight.duration.inMicroseconds;
    if (_time >= 1) {
      _ticker.stop();
      debugPrint('VPulse: light $_frames frames in '
          '${elapsed.inMilliseconds} ms, slowest $_slowest ms');
      setState(() => _done = true);
      widget.onDone?.call();
      return;
    }
    _progress.value = Curves.easeInOut.transform(_time);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Quiet focus style, reduced motion: no light.
    if (_done || _ticker.isActive) return;
    if (!TeamCardSweep.enabled(context)) {
      _done = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onDone?.call();
      });
      return;
    }
    _light = PulseScreenLightPainter.drawLight();
    _ticker.start();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _progress.dispose();
    _light?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final light = _light;
    if (_done || light == null) return const SizedBox.shrink();
    return IgnorePointer(
      child: RepaintBoundary(
        child: CustomPaint(
            size: Size.infinite,
            painter:
                PulseScreenLightPainter(progress: _progress, light: light)),
      ),
    );
  }
}

/// A straight side of the lap: where it starts, which way it goes.
typedef PulseEdge = ({Offset start, double angle, double length});

@visibleForTesting
class PulseScreenLightPainter extends CustomPainter {
  PulseScreenLightPainter({required this.progress, required this.light})
      : super(repaint: progress);

  final ValueNotifier<double> progress;

  /// The light with its tail, lying flat: tail left, head right.
  final ui.Image light;

  static const _w = 512.0, _h = 64.0;

  /// The light's length, as a part of the lap.
  static const _length = 0.24;

  static ui.Image drawLight() {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    const y = _h / 2;
    void line(double width, double blur, Color color, double strength) {
      canvas.drawLine(
          const Offset(-20, y),
          const Offset(_w - 22, y),
          Paint()
            ..strokeWidth = width
            ..strokeCap = StrokeCap.round
            ..maskFilter =
                blur > 0 ? MaskFilter.blur(BlurStyle.normal, blur) : null
            ..shader = ui.Gradient.linear(Offset.zero, const Offset(_w, 0), [
              color.withValues(alpha: 0),
              color.withValues(alpha: strength * 0.35),
              color.withValues(alpha: strength),
            ], const [
              0,
              0.6,
              1
            ]));
    }

    line(26, 9, PulseCard.goldEdge, 0.55);
    line(12, 4, Color.lerp(PulseCard.goldEdge, Colors.white, 0.35)!, 0.8);
    line(5, 0.6, Colors.white, 1);
    final picture = recorder.endRecording();
    final image = picture.toImageSync(_w.toInt(), _h.toInt());
    picture.dispose();
    return image;
  }

  /// The lap: from the bottom centre, clockwise, back to it.
  static List<PulseEdge> edgesOf(Size size) {
    // A little in from the edge: many TVs cut a few pixels off.
    final inset = size.shortestSide * 0.008;
    final w = size.width - 2 * inset, h = size.height - 2 * inset;
    final bottom = size.height - inset, right = size.width - inset;
    return [
      (start: Offset(size.width / 2, bottom), angle: math.pi, length: w / 2),
      (start: Offset(inset, bottom), angle: -math.pi / 2, length: h),
      (start: Offset(inset, inset), angle: 0, length: w),
      (start: Offset(right, inset), angle: math.pi / 2, length: h),
      (start: Offset(right, bottom), angle: math.pi, length: w / 2),
    ];
  }

  @override
  void paint(Canvas canvas, Size size) {
    final v = progress.value;
    if (v <= 0 || v >= 1 || size.isEmpty) return;
    final edges = edgesOf(size);
    final lap = edges.fold(0.0, (sum, e) => sum + e.length);
    final long = lap * _length;
    // The head reaches the end before the tail: the light runs out there.
    final tail = v * (lap + long) - long;
    final high = size.shortestSide / 540 * 26;
    final paint = Paint()..filterQuality = FilterQuality.low;
    var from = 0.0;
    for (final e in edges) {
      final a = math.max(tail, from),
          b = math.min(tail + long, from + e.length);
      if (b > a) {
        canvas
          ..save()
          ..translate(e.start.dx, e.start.dy)
          ..rotate(e.angle)
          ..drawImageRect(
              light,
              Rect.fromLTRB(
                  (a - tail) / long * _w, 0, (b - tail) / long * _w, _h),
              Rect.fromLTRB(a - from, -high / 2, b - from, high / 2),
              paint)
          ..restore();
      }
      from += e.length;
    }
  }

  @override
  bool shouldRepaint(PulseScreenLightPainter old) =>
      old.progress != progress || old.light != light;
}
