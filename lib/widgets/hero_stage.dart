// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';

import '../services/startup_jobs.dart';
import '../utils/hero_look.dart';
import '../utils/refined_finish.dart' show GlassBlur;
import 'filament_light.dart' show FilamentStage;
import 'hero_box.dart';

/// A hero's own short animation over a page (utils/hero_look.dart): once the
/// remote has rested on something, and then now and again, it comes down the
/// page from the open tab to that box:
/// - ink: a wet strand creeps along the lines and floods the box, a web snaps
///   onto its corner;
/// - armour: pulses of light run to it and three gold plates close over it;
/// - thunder: a bolt strikes it, sparks crawl round it;
/// - rage: two heavy steps, the box slams down and the rock around it cracks.
///
/// When it may run is Filament's rule ([FilamentStage.rest], `gap`,
/// `afterStart`): nothing while the remote moves, it goes out in the press's
/// own frame; never over full-screen video, under another page, over
/// Multiview, or with animations off. Between runs only a Timer waits.
class HeroStage extends StatefulWidget {
  const HeroStage({
    super.key,
    required this.look,
    this.barKey,
    this.dividerKey,
    this.hoursKey,
    this.calm = false,
    required this.child,
  });

  /// Null = the look is off here, or its animation may not run on this page.
  final HeroLook? look;

  /// The tabs' bar (null or not on screen = none), the line beside the
  /// groups, the one under the guide's hours.
  final GlobalKey? barKey, dividerKey, hoursKey;

  /// 30 steady frames a second: a channel plays beside it.
  final bool calm;
  final Widget child;

  @override
  State<HeroStage> createState() => _HeroStageState();
}

class _HeroStageState extends State<HeroStage>
    with SingleTickerProviderStateMixin {
  final _run = HeroRun.instance;
  late final Ticker _ticker = createTicker(_tick);
  Timer? _next, _steps, _early;
  FocusNode? _last;
  HeroTrip? _trip;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_onFocus);
    _early = Timer(FilamentStage.afterStart, () {
      _early = null;
      if (widget.look != null && StartupJobs.launching && _trip == null) {
        _arm(FilamentStage.rest);
      }
    });
    if (widget.look != null) _arm(FilamentStage.rest);
  }

  @override
  void didUpdateWidget(HeroStage old) {
    super.didUpdateWidget(old);
    if (old.look == widget.look) return;
    _douse();
    if (widget.look != null) {
      // Picked just now: show what it does soon.
      _arm(FilamentStage.rest);
    } else {
      _next?.cancel();
    }
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_onFocus);
    _next?.cancel();
    _steps?.cancel();
    _early?.cancel();
    if (_trip != null) {
      // Its listeners may be going too: not in the middle of that.
      scheduleMicrotask(() => _run.show(0));
    }
    _ticker.dispose();
    super.dispose();
  }

  void _onFocus() {
    final node = FocusManager.instance.primaryFocus;
    if (identical(node, _last)) return;
    _last = node;
    if (widget.look == null) return;
    _douse();
    _arm(FilamentStage.rest);
  }

  void _tick(Duration elapsed) {
    final look = widget.look;
    final at = elapsed.inMicroseconds / 1e6;
    if (look == null || at - _run.travel >= HeroRun.after(look)) {
      _douse();
    } else {
      _run.show(math.max(at, 0.001));
    }
  }

  void _douse() {
    _steps?.cancel();
    _steps = null;
    if (_ticker.isActive) _ticker.stop();
    if (_trip == null) return;
    _trip = null;
    _run.show(0);
  }

  void _start(HeroTrip trip) {
    _trip = trip;
    _run.travel = trip.travel;
    if (widget.calm) {
      const step = Duration(microseconds: 1000000 ~/ 30);
      _steps = Timer.periodic(step, (t) => _tick(step * t.tick));
    } else {
      unawaited(_ticker.start());
    }
  }

  void _arm(Duration wait) {
    _next?.cancel();
    _next = Timer(wait, () {
      final look = widget.look;
      if (!mounted || look == null) return;
      if (_early != null && StartupJobs.launching) return;
      final shown = TickerMode.valuesOf(context).enabled &&
          (ModalRoute.of(context)?.isCurrent ?? true) &&
          GlassBlur.live &&
          !(MediaQuery.maybeDisableAnimationsOf(context) ?? false);
      if (shown && _trip == null) {
        if (_find(look) case final trip?) _start(trip);
      }
      _arm(FilamentStage.gap);
    });
  }

  static RenderBox? _box(BuildContext? c) {
    if (c == null || !c.mounted) return null;
    final o = c.findRenderObject();
    return o is RenderBox && o.attached && o.hasSize && !o.size.isEmpty
        ? o
        : null;
  }

  static Rect _on(RenderBox stage, RenderBox box) => MatrixUtils.transformRect(
      box.getTransformTo(stage), Offset.zero & box.size);

  Rect? _place(RenderBox stage, GlobalKey? key) {
    final box = _box(key?.currentContext);
    return box == null ? null : _on(stage, box);
  }

  /// The [part] drawn at or under [from]; the first one.
  static (RenderBox, HeroBox)? _drawn(RenderObject from, HeroPart part) {
    (RenderBox, HeroBox)? found;
    void look(RenderObject o) {
      if (found != null) return;
      if (o is RenderDecoratedBox) {
        if (o.decoration case final HeroBox box
            when box.part == part && o.hasSize) {
          found = (o, box);
          return;
        }
      }
      o.visitChildren(look);
    }

    look(from);
    return found;
  }

  /// What the remote is on, as much of it as its lists show, and the way
  /// there. Null = it is on another page, on nothing to be seen, or on
  /// something that isn't one of this look's plates.
  HeroTrip? _find(HeroLook look) {
    final stage = _box(context);
    final c = FocusManager.instance.primaryFocus?.context;
    final from = _box(c);
    if (stage == null || c == null || from == null) return null;
    if (c.findAncestorStateOfType<_HeroStageState>() != this) return null;
    // Under it (a programme), or around it (a row, a tab).
    var plate = _drawn(from, HeroPart.plate);
    RenderObject? up = from;
    for (var i = 0; plate == null && i < 14; i++) {
      up = up?.parent;
      if (up == null || up == stage) break;
      if (up is RenderDecoratedBox) {
        if (up.decoration case final HeroBox box
            when box.part == HeroPart.plate) {
          plate = (up, box);
        }
      }
    }
    if (plate == null) return null;
    final whole = plate.$2.inset.deflateRect(_on(stage, plate.$1));
    var seen = whole.intersect(Offset.zero & stage.size);
    for (var s = c.findAncestorStateOfType<ScrollableState>();
        s != null;
        s = s.context.findAncestorStateOfType<ScrollableState>()) {
      if (_box(s.context) case final view?) {
        seen = seen.intersect(_on(stage, view).inflate(3));
      }
    }
    if (seen.width < 12 || seen.height < 10) return null;
    final bar = _place(stage, widget.barKey);
    // From the open tab, when the tabs are along the top.
    Rect? tab;
    if (_box(widget.barKey?.currentContext) case final b?) {
      if (_drawn(b, HeroPart.tab) case final found?) {
        tab = _on(stage, found.$1);
      }
    }
    return HeroTrip.of(look,
        size: stage.size,
        focus: seen,
        bar: bar,
        tab: tab,
        divider: _place(stage, widget.dividerKey),
        hours: _place(stage, widget.hoursKey));
  }

  @override
  Widget build(BuildContext context) =>
      Stack(fit: StackFit.passthrough, children: [
        widget.child,
        Positioned.fill(
          child: IgnorePointer(
            child: RepaintBoundary(
              child: widget.look != null
                  ? CustomPaint(
                      key: const ValueKey('hero-stage'),
                      painter: _HeroStagePainter(this, _run))
                  : const SizedBox.expand(),
            ),
          ),
        ),
      ]);
}

/// One run: the box, the way to it and how long that takes.
class HeroTrip {
  HeroTrip._(this.look, this.focus, this.points, this.from, this.travel);

  final HeroLook look;
  final Rect focus;

  /// The way, in the look's own manner.
  final List<Offset> points;

  /// Where a bolt comes from.
  final Offset from;
  final double travel;

  late final double length = _lengthOf(points);

  /// Logical pixels a second.
  static const _pace = {HeroLook.ink: 410.0, HeroLook.armour: 575.0};

  factory HeroTrip.of(
    HeroLook look, {
    required Size size,
    required Rect focus,
    Rect? bar,
    Rect? tab,
    Rect? divider,
    Rect? hours,
  }) {
    var way = heroWay(
        size: size,
        focus: focus,
        bar: bar,
        tab: tab,
        divider: divider,
        hours: hours);
    final from = tab != null && focus.top > tab.bottom
        ? tab.bottomCenter
        : Offset(
            (focus.left + math.min(focus.width, 190) / 2 + 60)
                .clamp(0.0, size.width),
            focus.top < 80 ? size.height : 0);
    way = switch (look) {
      HeroLook.ink => _crept(way),
      HeroLook.armour => _cut(way),
      _ => way,
    };
    final length = _lengthOf(way);
    final travel = switch (look) {
      HeroLook.thunder => 0.06,
      HeroLook.rage => 0.6,
      _ => (length / _pace[look]!).clamp(0.45, 2.1),
    };
    return HeroTrip._(look, focus, way, from, travel);
  }

  static double _lengthOf(List<Offset> pts) {
    var l = 0.0;
    for (var i = 1; i < pts.length; i++) {
      l += (pts[i] - pts[i - 1]).distance;
    }
    return l;
  }

  /// [pts] from [a] to [b] along them.
  static List<Offset> part(List<Offset> pts, double a, double b) {
    final out = <Offset>[];
    var s = 0.0;
    for (var i = 1; i < pts.length; i++) {
      final p = pts[i - 1], q = pts[i];
      final n = (q - p).distance;
      if (n > 0 && s + n >= a && s <= b) {
        if (out.isEmpty) {
          out.add(Offset.lerp(p, q, ((a - s) / n).clamp(0.0, 1.0))!);
        }
        out.add(Offset.lerp(p, q, ((b - s) / n).clamp(0.0, 1.0))!);
      }
      s += n;
      if (s > b) break;
    }
    return out;
  }

  static Offset? at(List<Offset> pts, double s) =>
      part(pts, s, s + .01).firstOrNull;

  /// Ink: no corner, never quite straight.
  static List<Offset> _crept(List<Offset> way) {
    final l = _lengthOf(way);
    final n = math.max(4, (l / 3.5).round());
    var p = [
      for (var i = 0; i <= n; i++)
        at(way, math.min(l - .02, l * i / n)) ?? way.last
    ];
    for (var k = 0; k < 5; k++) {
      p = [
        for (var i = 0; i < p.length; i++)
          i == 0 || i == p.length - 1
              ? p[i]
              : (p[i - 1] + p[i] * 2 + p[i + 1]) / 4
      ];
    }
    return [
      for (var i = 0; i < p.length; i++)
        () {
          final e = math.min(1.0, math.min(i / 8, (p.length - 1 - i) / 8));
          return p[i] +
              Offset(2 * math.sin(i * .21) + math.sin(i * .57),
                      2 * math.sin(i * .19 + 2) + math.sin(i * .5)) *
                  e;
        }()
    ];
  }

  /// Armour: every corner cut.
  static List<Offset> _cut(List<Offset> way) {
    Offset to(Offset q, Offset o) {
      final n = (o - q).distance;
      return n == 0 ? q : q + (o - q) / n * math.min(8, n / 2);
    }

    return [
      for (var i = 0; i < way.length; i++)
        if (i == 0 || i == way.length - 1)
          way[i]
        else ...[
          to(way[i], way[i - 1]),
          to(way[i], way[i + 1]),
        ]
    ];
  }
}

/// The way from the open [tab] (or the end of a line) to [focus], along what
/// is there: under the tabs' [bar], down the line beside the groups
/// ([divider]; hidden with them, the left end of [hours]), in over the box's
/// left end.
@visibleForTesting
List<Offset> heroWay({
  required Size size,
  required Rect focus,
  Rect? bar,
  Rect? tab,
  Rect? divider,
  Rect? hours,
}) {
  final into = Offset(focus.left + math.min(12, focus.width / 3), focus.top + 1);
  // On the bar itself: along under it.
  if (bar != null && focus.center.dy <= bar.bottom) {
    final y = math.min(bar.bottom + 4, size.height - 1);
    final from = tab != null && (tab.center.dx - focus.center.dx).abs() > 30
        ? tab.center.dx
        : focus.center.dx < size.width / 2
            ? bar.right
            : bar.left;
    return [
      Offset(from, y),
      Offset(focus.center.dx, y),
      Offset(focus.center.dx, focus.bottom - 1),
    ];
  }
  final above = focus.top - 2;
  final down = divider?.center.dx ?? hours?.left ?? math.max(6, focus.left - 14);
  final start = tab != null
      ? [tab.bottomCenter, Offset(tab.center.dx, tab.bottom + 4)]
      : bar != null
          ? [Offset(bar.right, bar.bottom + 4)]
          : hours != null
              ? [Offset(hours.right, hours.center.dy)]
              : [Offset(size.width, math.max(4, focus.top - 60))];
  // A row left of the line (a group): in from its right end.
  if (down >= focus.right - 1) {
    final y = focus.center.dy;
    return [
      ...start,
      Offset(down, start.last.dy),
      Offset(down, y),
      Offset(focus.right - 1, y),
    ];
  }
  return [
    ...start,
    Offset(down, start.last.dy),
    Offset(down, above),
    Offset(into.dx, above),
    into,
  ];
}

class _HeroStagePainter extends CustomPainter {
  _HeroStagePainter(this.stage, this.run) : super(repaint: run);
  final _HeroStageState stage;
  final HeroRun run;

  static final _p = Paint();
  static Paint _fill(Color c, [double o = 1]) => _p
    ..style = PaintingStyle.fill
    ..color = c.withValues(alpha: c.a * o.clamp(0.0, 1.0));
  static Paint _line(Color c, double w, [double o = 1]) => _p
    ..style = PaintingStyle.stroke
    ..strokeJoin = StrokeJoin.round
    ..strokeCap = StrokeCap.round
    ..strokeWidth = w
    ..color = c.withValues(alpha: c.a * o.clamp(0.0, 1.0));

  @override
  void paint(Canvas canvas, Size size) {
    final trip = stage._trip;
    if (trip == null || !run.on) return;
    final t = run.at, e = run.since;
    switch (trip.look) {
      case HeroLook.ink:
        _ink(canvas, trip, t, e);
      case HeroLook.armour:
        _armour(canvas, trip, t, e);
      case HeroLook.thunder:
        _thunder(canvas, size, trip, t, e);
      case HeroLook.rage:
        _rage(canvas, trip, t, e);
    }
  }

  void _ink(Canvas canvas, HeroTrip trip, double t, double e) {
    final l = trip.length, p = trip.points;
    final head = math.min(1.0, t / trip.travel) * l;
    final tail = ((e - .25) / .7).clamp(0.0, 1.0) * l;
    if (head - tail < 6) return;
    double wide(double s) =>
        (2.7 + 1.1 * math.sin(s * .09 + 1) + .65 * math.sin(s * .22)) *
        math.min(1, (head - s) / 45 + .3) *
        math.min(1, (s - tail) / 30 + .15);
    final left = <Offset>[], right = <Offset>[], shine = <Offset>[];
    var s = 0.0;
    for (var i = 0; i < p.length; i++) {
      if (i > 0) s += (p[i] - p[i - 1]).distance;
      if (s < tail || s > head) continue;
      final a = p[math.max(0, i - 1)], b = p[math.min(p.length - 1, i + 1)];
      final d = b - a, n = d.distance == 0 ? 1.0 : d.distance;
      final w = math.max(.2, wide(s));
      final out = Offset(-d.dy, d.dx) / n;
      left.add(p[i] + out * w);
      right.add(p[i] - out * w);
      if (s > tail + 7 && s < head - 7) shine.add(p[i] - out * w * .35);
    }
    if (left.length < 2) return;
    final body = Path()
      ..addPolygon([...left, ...right.reversed], true);
    if (e < 0) {
      if (HeroTrip.at(p, math.min(head, l - .02)) case final at?) {
        body.addOval(
            Rect.fromCircle(center: at, radius: 4.5 + math.sin(t * 19)));
      }
    }
    canvas
      ..drawPath(body, _fill(const Color(0xFF020203)))
      ..drawPath(body, _line(const Color(0xFFB9BFDC), .9, .85));
    if (shine.length > 1) {
      canvas.drawPath(
          Path()..addPolygon(shine, false), _line(Colors.white, .9, .9));
    }
  }

  void _armour(Canvas canvas, HeroTrip trip, double t, double e) {
    final l = trip.length, p = trip.points;
    final head = t * 575;
    // The way it takes stays lit for a moment.
    canvas.drawPath(
        Path()..addPolygon(HeroTrip.part(p, 0, math.min(l, head)), false),
        _line(trip.look.rail, 1, .8 * (1 - ((e - .5) / .5).clamp(0.0, 1.0))));
    final pulses = Path();
    for (final back in const [0.0, 37.0, 74.0]) {
      final to = head - back;
      if (to <= 0 || to - 20 >= l) continue;
      pulses.addPolygon(
          HeroTrip.part(p, math.max(0, to - 20), math.min(l, to)), false);
    }
    canvas
      ..drawPath(pulses, _line(const Color(0xFF8FE8FF), 8, .3))
      ..drawPath(pulses, _line(const Color(0xFFF2FDFF), 2.5));
    // A glint over the closed plates.
    final v = (e - .52) / .5;
    if (v > 0 && v < 1) {
      final b = trip.focus;
      final x = b.left - 30 + v * (b.width + 45);
      canvas
        ..save()
        ..clipPath(trip.look.box(b))
        ..drawPath(
            Path()
              ..addPolygon([
                Offset(x + 8, b.top),
                Offset(x + 25, b.top),
                Offset(x + 12, b.bottom),
                Offset(x - 5, b.bottom),
              ], true),
            _fill(Colors.white, .62))
        ..restore();
    }
  }

  void _thunder(Canvas canvas, Size size, HeroTrip trip, double t, double e) {
    final b = trip.focus;
    final v = t / .44;
    final beat = (t * 17).floor();
    if (v < 1) {
      final to = trip.from.dy > b.top
          ? Offset(b.left + math.min(b.width * .5, 95), b.bottom)
          : Offset(b.left + math.min(b.width * .5, 95), b.top);
      final bolt = _bolt(trip.from, to, beat);
      final o = (.55 + .45 * heroNoise(beat + 3)) * (v > .7 ? (1 - v) / .3 : 1);
      // One soft flash of the sky.
      canvas
        ..drawRect(Offset.zero & size,
            _fill(const Color(0xFFBFDCFF), .13 * (1 - v * 2.4).clamp(0.0, 1.0)))
        ..drawPath(bolt, _line(trip.look.halo, 10, .3 * o))
        ..drawPath(bolt, _line(const Color(0xFFA9D4FF), 3, o))
        ..drawPath(bolt, _line(Colors.white, 1.3, o))
        ..drawPath(trip.look.box(b),
            _fill(Colors.white, .75 * (1 - v * 1.8).clamp(0.0, 1.0)));
    }
    if (e <= 0 || e >= 1.7) return;
    // Sparks go on crawling round it.
    final round = 2 * (b.width + b.height);
    final sparks = Path();
    for (var i = 0; i < 4; i++) {
      var s = (heroNoise(i + 5) + e * (i.isOdd ? .22 : -.19) + 2) * round;
      final n = 9 + (heroNoise(i + beat) * 7).floor();
      final points = <Offset>[];
      for (var j = 0; j <= n; j++, s += 5.5) {
        final m = s % round;
        final k = j == 0 || j == n
            ? 0.0
            : (heroNoise(j * 3.1 + i * 17 + beat) - .5) * 8.5;
        points.add(m < b.width
            ? Offset(b.left + m, b.top - k)
            : m < b.width + b.height
                ? Offset(b.right + k, b.top + m - b.width)
                : m < 2 * b.width + b.height
                    ? Offset(
                        b.right - (m - b.width - b.height), b.bottom + k)
                    : Offset(b.left - k, b.top + round - m));
      }
      sparks.addPolygon(points, false);
    }
    canvas.drawPath(
        sparks,
        _line(const Color(0xFFE6F3FF), 1.2,
            (1 - e / 1.7) * (.6 + .4 * heroNoise(beat))));
  }

  static Path _bolt(Offset from, Offset to, int seed) {
    List<Offset> fork(Offset a, Offset z, int k, int n, double wild) {
      var p = [a, z];
      for (var i = 0; i < n; i++) {
        final next = [p.first];
        for (var j = 1; j < p.length; j++) {
          final o = p[j - 1], q = p[j], d = q - o;
          final v = (heroNoise(seed * 7.3 + k + i * 31 + j) - .5) * wild;
          next
            ..add((o + q) / 2 + Offset(-d.dy, d.dx) * v)
            ..add(q);
        }
        p = next;
      }
      return p;
    }

    final main = fork(from, to, 1, 6, .42);
    final path = Path()..addPolygon(main, false);
    final d = to - from;
    for (var i = 0; i < 4; i++) {
      final s = main[10 + (heroNoise(seed + i * 9) * 40).floor()];
      final a = d.direction +
          (i.isOdd ? 1 : -1) * (.4 + heroNoise(seed + i) * .6);
      final l = d.distance * (.12 + heroNoise(seed * 2 + i) * .2);
      path.addPolygon(
          fork(s, s + Offset.fromDirection(a, l), 40 + i * 13, 4, .5), false);
    }
    return path;
  }

  void _rage(Canvas canvas, HeroTrip trip, double t, double e) {
    final b = trip.focus, look = trip.look;
    final cracks = Path(), rings = Path();
    var lit = 1.0;
    // [e] counts from where the box starts to come down; the blow lands .1
    // later.
    final hit = e - .1;
    if (hit < 0) {
      for (var n = 0; n < 2; n++) {
        final a = t - n * .25;
        final k = (a / .1).clamp(0.0, 1.0);
        final f = 1 - ((a - .16) / .3).clamp(0.0, 1.0);
        final at =
            HeroTrip.at(trip.points, trip.length * const [.30, .72][n]);
        if (a < 0 || f == 0 || at == null) continue;
        _split(cracks, at, 5 + n, (15 + n * 7) * k * f, n + 2);
        rings.addOval(Rect.fromCenter(
            center: at,
            width: 2 * (10 + a * 75),
            height: 2 * (10 + a * 75) * .42));
      }
    } else {
      final k = (hit / .16).clamp(0.0, 1.0) *
          (1 - .25 * ((hit - .9) / .7).clamp(0.0, 1.0));
      _around(cracks, b, k);
      if (hit < .55) {
        final r = b.width * .5 + 10 + hit * 150;
        rings.addOval(Rect.fromCenter(
            center: b.center, width: 2 * r, height: 2 * r * .30));
      }
      lit = 1 - ((hit - .55) / 1.05).clamp(0.0, 1.0);
    }
    canvas
      ..drawPath(cracks, _line(const Color(0xFF76FF2E), 5.5, .34 * lit))
      ..drawPath(cracks, _line(const Color(0xFFE2FFB6), 1.3, lit))
      ..drawPath(
          rings,
          _line(look.now, 1.5,
              .85 * (hit < 0 ? .8 : 1 - (hit / .5).clamp(0.0, 1.0))));
    if (hit < 0) return;
    if (hit < .16) {
      canvas.drawPath(look.box(b), _fill(Colors.white, .7 * (1 - hit / .16)));
    }
    if (hit < .85) {
      final chips = Path();
      for (var i = 0; i < 18; i++) {
        final a = i / 18 * 2 * math.pi;
        final v = 95 + heroNoise(i + 3) * 130;
        final x = b.center.dx +
            math.cos(a) * (b.width * .5 + v * hit);
        final y = b.center.dy +
            math.sin(a) * b.height * .5 +
            (math.sin(a) * v * .8 - 45) * hit +
            310 * hit * hit;
        final z = 2 + heroNoise(i + 8) * 4.5;
        final turn = hit * (8 + i % 5) + i;
        chips.addPolygon([
          for (final (q, k) in const [(0.0, 1.0), (2.2, .6), (4.0, 1.0)])
            Offset(x + math.cos(turn + q) * z * k, y + math.sin(turn + q) * z)
        ], true);
      }
      final o = 1 - ((hit - .4) / .45).clamp(0.0, 1.0);
      canvas
        ..drawPath(chips, _fill(const Color(0xFF7E8F76), o))
        ..drawPath(chips, _line(const Color(0xFF0A1206), .5, o));
    }
  }

  static void _split(Path path, Offset at, int n, double l, int seed) {
    if (l <= 0) return;
    for (var i = 0; i < n; i++) {
      heroCrack(
          path,
          at,
          (i + heroNoise(seed * 9 + i) * .6) / n * 2 * math.pi,
          l * (.6 + .6 * heroNoise(seed * 5 + i)),
          seed * 100 + i * 11,
          .7);
    }
  }

  /// Cracks out of the box's edges.
  static void _around(Path path, Rect b, double k) {
    if (k <= 0) return;
    final round = 2 * (b.width + b.height);
    for (var i = 0; i < 13; i++) {
      final m = (i + heroNoise(i + 2) * .7) / 13 * round;
      final (at, a) = m < b.width
          ? (Offset(b.left + m, b.top), -1.57)
          : m < b.width + b.height
              ? (Offset(b.right, b.top + m - b.width), 0.0)
              : m < 2 * b.width + b.height
                  ? (Offset(b.right - (m - b.width - b.height), b.bottom), 1.57)
                  : (Offset(b.left, b.top + round - m), 3.14);
      heroCrack(path, at, a + (heroNoise(i + 21) - .5) * 1.1,
          (22 + heroNoise(i + 12) * 52) * k, 300 + i * 13, .8);
    }
  }

  @override
  bool shouldRepaint(_HeroStagePainter old) => old.stage != stage;
}
