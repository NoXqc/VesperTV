// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../services/startup_jobs.dart';
import '../utils/eclipse_glow.dart';
import '../utils/filament.dart';
import '../utils/filament_digits.dart';
import '../utils/refined_finish.dart' show GlassBlur;
import 'baked_backdrop.dart';
import 'guide_fade.dart';

/// Filament's ground (utils/filament.dart), painted once into a small image
/// (CLAUDE.md §10 rule 19); plain black needs none.
class FilamentBackdrop extends StatelessWidget {
  const FilamentBackdrop(this.ground, {super.key});
  final FilamentGround ground;

  @override
  Widget build(BuildContext context) => ground.glow == ground.edge
      ? ColoredBox(color: ground.edge)
      : BakedBackdrop(layers: [
          BoxDecoration(
            color: ground.edge,
            gradient: RadialGradient(
              center: const Alignment(-0.45, -0.55),
              radius: 1.35,
              colors: [ground.glow, ground.middle, ground.edge],
              stops: const [0, 0.55, 1],
            ),
          ),
        ]);
}

/// Filament's lines as a box decoration: a [fill] and thin lines at some of
/// its edges. No padding (a border's would move the text as focus comes and
/// goes) and drawn on whole pixels, so a line is never a blurred two.
class FilamentLines extends Decoration {
  const FilamentLines(
      {this.fill,
      this.color,
      this.left = false,
      this.top = false,
      this.bottom = false,
      this.all = false,
      this.width = 0.75});

  final Color? fill;

  /// Null = no line (Borderless).
  final Color? color;
  final bool left, top, bottom, all;
  final double width;

  @override
  BoxPainter createBoxPainter([VoidCallback? onChanged]) => _LinesPainter(this);

  @override
  Path getClipPath(Rect rect, TextDirection textDirection) =>
      Path()..addRect(rect);

  @override
  bool operator ==(Object other) =>
      other is FilamentLines &&
      other.fill == fill &&
      other.color == color &&
      other.left == left &&
      other.top == top &&
      other.bottom == bottom &&
      other.all == all &&
      other.width == width;

  @override
  int get hashCode => Object.hash(fill, color, left, top, bottom, all, width);
}

class _LinesPainter extends BoxPainter {
  _LinesPainter(this.look);
  final FilamentLines look;

  @override
  void paint(Canvas canvas, Offset offset, ImageConfiguration configuration) {
    final size = configuration.size;
    if (size == null || size.isEmpty) return;
    final r = offset & size;
    if (look.fill case final fill?) canvas.drawRect(r, Paint()..color = fill);
    final color = look.color;
    if (color == null || color.a == 0) return;
    final dpr = configuration.devicePixelRatio ?? 1;
    double snap(double v) => (v * dpr).roundToDouble() / dpr;
    final w = math.max(1.0, (look.width * dpr).roundToDouble()) / dpr;
    final p = Paint()
      ..color = color
      ..isAntiAlias = false;
    final l = snap(r.left), t = snap(r.top);
    final right = snap(r.right), b = snap(r.bottom);
    if (look.left || look.all) {
      canvas.drawRect(Rect.fromLTRB(l, t, l + w, b), p);
    }
    if (look.top || look.all) {
      canvas.drawRect(Rect.fromLTRB(l, t, right, t + w), p);
    }
    if (look.bottom || look.all) {
      canvas.drawRect(Rect.fromLTRB(l, b - w, right, b), p);
    }
    if (look.all) canvas.drawRect(Rect.fromLTRB(right - w, t, right, b), p);
  }
}

/// The light's run: [at] seconds into it (0 = none), the spark on its way
/// for the first [travel] of them. Drives [FilamentTime] and the spark.
class FilamentRun extends ChangeNotifier {
  double at = 0, travel = 0;

  /// Seconds after the spark arrived (negative = on its way).
  double get since => at - travel;
  bool get on => at > 0;

  /// The start time is written, then cools, this long after the spark.
  static const written = 0.75, cooled = 1.4;

  void _show(double at) {
    this.at = at;
    notifyListeners();
  }
}

/// The light's run over the TV home: [rest] after the remote last moved,
/// then every [gap], a spark runs along the lines from the clock to what
/// the remote is on, which flares, and [FilamentTime] is drawn in light.
///
/// Nothing moves while the remote does (a spark to each press was 11 full
/// frames a press on a TV box; one now), none over full-screen video, under
/// another page, over Multiview, with animations off or in the first
/// [afterStart] of a launch. Between runs only a Timer waits.
class FilamentStage extends StatefulWidget {
  const FilamentStage({
    super.key,
    required this.on,
    required this.light,
    required this.barKey,
    required this.barShown,
    required this.dividerKey,
    required this.hoursKey,
    this.calm = false,
    required this.child,
  });

  /// The look is on, and the light may run on this page.
  final bool on;
  final Color light;

  /// The bar whose lower edge is the line under the tabs: the spark leaves
  /// from its end, the clock. Not [barShown] = slid away; it leaves from the
  /// end of the line under the guide's hours then ([hoursKey]). Until 1401
  /// it ran where the bar would have been, across the title and the picture
  /// (owner: "I don't see the filament reaching the channel").
  final GlobalKey barKey, hoursKey;
  final bool barShown;

  /// The line beside the groups: down it to the row.
  final GlobalKey dividerKey;

  /// 30 steady frames a second instead of 60: a channel plays, and each
  /// frame is drawn beside its picture.
  final bool calm;
  final Widget child;

  /// How long the remote rests first. 450 ms lit it between the presses of
  /// anyone reading along (owner, 1401: "it's filamenting all the time").
  static const rest = Duration(seconds: 2);
  static const gap = Duration(seconds: 30);

  /// The first moments of a launch are the box's busiest. Not the whole
  /// launch (`StartupJobs.settled`, 3 min and more): that long without its
  /// light the look seemed broken (owner, 1402: "still no effects").
  static const afterStart = Duration(seconds: 10);

  /// The spark's pace, logical pixels a second: slow enough to follow, as
  /// the mock-up's.
  static const pace = 760.0;

  /// The run above [context], for [FilamentTime].
  static FilamentRun? runOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_StageScope>()?.run;

  @override
  State<FilamentStage> createState() => _FilamentStageState();
}

class _StageScope extends InheritedWidget {
  const _StageScope({required this.run, required super.child});
  final FilamentRun run;
  @override
  bool updateShouldNotify(_StageScope old) => old.run != run;
}

class _FilamentStageState extends State<FilamentStage>
    with SingleTickerProviderStateMixin {
  final _run = FilamentRun();
  late final Ticker _ticker = createTicker(_tick);
  Timer? _next, _steps;

  /// Runs during [FilamentStage.afterStart]; only a launch heeds it.
  Timer? _early;
  FocusNode? _last;
  _Way? _way;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_onFocus);
    _early = Timer(FilamentStage.afterStart, () {
      _early = null;
      if (widget.on && StartupJobs.launching && !_run.on) {
        _arm(FilamentStage.rest);
      }
    });
    if (widget.on) _arm(FilamentStage.rest);
  }

  @override
  void didUpdateWidget(FilamentStage old) {
    super.didUpdateWidget(old);
    // The tabs slid away or back: the way it was on is gone.
    if (old.barShown != widget.barShown) _douse();
    if (old.on == widget.on) return;
    if (widget.on) {
      _arm(FilamentStage.rest);
    } else {
      _next?.cancel();
      _douse();
    }
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_onFocus);
    _next?.cancel();
    _steps?.cancel();
    _early?.cancel();
    _ticker.dispose();
    _run.dispose();
    super.dispose();
  }

  void _onFocus() {
    final node = FocusManager.instance.primaryFocus;
    if (identical(node, _last)) return;
    _last = node;
    if (!widget.on) return;
    _douse();
    _arm(FilamentStage.rest);
  }

  void _tick(Duration elapsed) {
    final at = elapsed.inMicroseconds / 1e6;
    if (at - _run.travel >= FilamentRun.cooled) {
      _douse();
    } else {
      _run._show(math.max(at, 0.001));
    }
  }

  /// The light goes out with the press: in its own frame, nothing after it.
  void _douse() {
    _way = null;
    _steps?.cancel();
    _steps = null;
    if (_ticker.isActive) _ticker.stop();
    if (_run.on) _run._show(0);
  }

  void _light(_Way way) {
    _way = way;
    _run.travel = way.line == null
        ? 0.1
        : (way.line!.length / FilamentStage.pace).clamp(0.6, 2.2);
    if (widget.calm) {
      const step = Duration(microseconds: 1000000 ~/ 30);
      // Ticks count periods gone by, also when one fires late.
      _steps = Timer.periodic(step, (t) => _tick(step * t.tick));
    } else {
      unawaited(_ticker.start());
    }
  }

  void _arm(Duration wait) {
    _next?.cancel();
    _next = Timer(wait, () {
      if (!mounted || !widget.on) return;
      // [_early] asks again when it's over.
      if (_early != null && StartupJobs.launching) return;
      final shown = TickerMode.valuesOf(context).enabled &&
          (ModalRoute.of(context)?.isCurrent ?? true) &&
          GlassBlur.live &&
          !(MediaQuery.maybeDisableAnimationsOf(context) ?? false);
      if (shown && !_run.on) {
        if (_find() case final way?) _light(way);
      }
      _arm(FilamentStage.gap);
    });
  }

  RenderBox? _box(BuildContext? c) {
    final o = c?.findRenderObject();
    return o is RenderBox && o.attached && o.hasSize ? o : null;
  }

  Rect _on(RenderBox stage, RenderBox box) => MatrixUtils.transformRect(
      box.getTransformTo(stage), Offset.zero & box.size);

  Rect? _place(RenderBox stage, GlobalKey key) {
    final box = _box(key.currentContext);
    return box == null || box.size.isEmpty ? null : _on(stage, box);
  }

  /// What the remote is on, as much of it as its lists show, and the way
  /// there. Null = it is on another page, or on nothing to be seen.
  _Way? _find() {
    final stage = _box(context);
    final c = FocusManager.instance.primaryFocus?.context;
    if (stage == null || c == null || !c.mounted) return null;
    if (c.findAncestorStateOfType<_FilamentStageState>() != this) return null;
    final box = _box(c);
    if (box == null) return null;
    var focus = _on(stage, box).intersect(Offset.zero & stage.size);
    for (var s = c.findAncestorStateOfType<ScrollableState>();
        s != null;
        s = s.context.findAncestorStateOfType<ScrollableState>()) {
      final view = _box(s.context);
      if (view != null) focus = focus.intersect(_on(stage, view));
    }
    if (focus.width < 6 || focus.height < 6) return null;
    return _Way(
        filamentWay(
          size: stage.size,
          focus: focus,
          bar: widget.barShown ? _place(stage, widget.barKey) : null,
          hours: _place(stage, widget.hoursKey),
          divider: _place(stage, widget.dividerKey),
        ).computeMetrics().firstOrNull,
        focus,
        fades: FadingRow.of(c));
  }

  @override
  Widget build(BuildContext context) => _StageScope(
        run: _run,
        child: Stack(fit: StackFit.passthrough, children: [
          widget.child,
          Positioned.fill(
            child: IgnorePointer(
              child: RepaintBoundary(
                child: widget.on
                    ? CustomPaint(
                        key: const ValueKey('filament-light'),
                        painter: _RunPainter(this, _run, widget.light))
                    : const SizedBox.expand(),
              ),
            ),
          ),
        ]),
      );
}

/// The spark's way to [focus], along lines that are really there: from the
/// right end of the tabs' line ([bar], null = slid away) or of the line
/// under the guide's hours ([hours]), to the line beside the groups
/// ([divider]; hidden with them, the guide's left edge), down or up it, and
/// under the row: past the channel to the programme, or under the group.
@visibleForTesting
Path filamentWay({
  required Size size,
  required Rect focus,
  Rect? bar,
  Rect? hours,
  Rect? divider,
}) {
  final way = Path();
  if (bar != null && focus.center.dy <= bar.bottom) {
    // A tab: along its line to under it.
    return way
      ..moveTo(bar.right, bar.bottom)
      ..lineTo(focus.left, bar.bottom);
  }
  final down = divider?.center.dx ?? hours?.left;
  final (from, right) = bar != null
      ? (bar.bottom, bar.right)
      : hours != null
          ? (hours.center.dy, hours.right)
          : (null, 0.0);
  final under = focus.bottom - 0.5;
  // Under the group it's on, or up to the programme and a little along it.
  double end(double x) => x >= focus.right - 1
      ? focus.left
      : focus.left + math.min(focus.width, 70);
  if (down != null) {
    if (from != null) {
      way
        ..moveTo(right, from)
        ..lineTo(down, from);
    } else {
      way.moveTo(down, divider?.top ?? 0);
    }
    return way
      ..lineTo(down, under)
      ..lineTo(end(down), under);
  }
  if (from != null) {
    return way
      ..moveTo(right, from)
      ..lineTo(focus.center.dx, from);
  }
  // No line but its own: from the farther side of the screen.
  final fromLeft = focus.left > size.width - focus.right;
  return way
    ..moveTo(fromLeft ? 0 : size.width, under)
    ..lineTo(fromLeft ? end(0) : focus.right, under);
}

class _Way {
  const _Way(this.line, this.focus, {this.fades = false});
  final ui.PathMetric? line;
  final Rect focus;

  /// Its box has no right end ([FadingRow]).
  final bool fades;
}

class _RunPainter extends CustomPainter {
  _RunPainter(this.stage, this.run, this.light) : super(repaint: run);
  final _FilamentStageState stage;
  final FilamentRun run;
  final Color light;

  static const _tail = 150.0, _parts = 15;

  @override
  void paint(Canvas canvas, Size size) {
    final way = stage._way;
    if (way == null || !run.on) return;
    // What it reached flares.
    const early = 0.08, flare = 0.95;
    final lit = run.since + early;
    if (lit > 0 && lit < flare) {
      final around = way.focus.inflate(EclipseGlow.margin);
      if (way.fades) canvas.saveLayer(around, Paint());
      EclipseGlow.paintHalo(canvas, way.focus, 0,
          near: light,
          far: light,
          strength: 0.9 * math.sin(lit / flare * math.pi));
      if (way.fades) {
        canvas
          ..drawRect(
              around,
              Paint()
                ..blendMode = BlendMode.dstIn
                ..shader = ui.Gradient.linear(
                    way.focus.centerLeft,
                    way.focus.centerRight - const Offset(60, 0),
                    const [Colors.white, Color(0x00FFFFFF)]))
          ..restore();
      }
    }
    final line = way.line;
    if (line == null) return;
    // The head arrives with [FilamentRun.travel]; the tail runs in after it.
    final head = run.at / run.travel * line.length;
    if (head - _tail >= line.length) return;
    final p = Paint()..style = PaintingStyle.stroke;
    for (var i = _parts - 1; i >= 0; i--) {
      final from = head - _tail * (i + 1) / _parts;
      final to = head - _tail * i / _parts;
      if (to <= 0 || from >= line.length) continue;
      final part =
          line.extractPath(math.max(0, from), math.min(line.length, to));
      final k = 1 - i / _parts;
      canvas.drawPath(
          part,
          p
            ..strokeWidth = 8
            ..color = light.withValues(alpha: 0.24 * k * k));
      canvas.drawPath(
          part,
          p
            ..strokeWidth = 2
            ..color =
                Color.lerp(light, Colors.white, k * k)!.withValues(alpha: k));
    }
    if (head < line.length) {
      final at = line.getTangentForOffset(head)?.position;
      if (at == null) return;
      final dot = Paint()..color = light.withValues(alpha: 0.30);
      canvas.drawCircle(at, 7, dot);
      canvas.drawCircle(at, 2.6, dot..color = Colors.white);
    }
  }

  @override
  bool shouldRepaint(_RunPainter old) => old.light != light;
}

/// A programme's start time in big outlined digits behind its details; in a
/// run the outline is drawn in light, glows and cools.
///
/// Stroking wide lines along the digits three times a frame was the run's
/// heavy part (13-16 ms a frame on the Homatics), and painting their glow at
/// full size a 100-190 ms frame each time a new start time lit up (1401).
/// The outline is one image, the glow another at half size, and a run draws
/// one thin stroke over them.
class FilamentTime extends StatelessWidget {
  const FilamentTime(this.time, {super.key, required this.light});

  /// "14:00"; anything but digits and colons is left out ("2:00 PM").
  final String time;
  final Color light;

  @override
  Widget build(BuildContext context) {
    final run = FilamentStage.runOf(context);
    return RepaintBoundary(
      child: CustomPaint(
        size: Size.infinite,
        painter: _TimePainter(time.replaceAll(RegExp('[^0-9:]'), ''), light,
            run, MediaQuery.devicePixelRatioOf(context).clamp(1.0, 2.0)),
      ),
    );
  }
}

/// One time at one height: its outline and the images made of it.
class _Digits {
  _Digits(String time, double height) {
    final k = height / kFilamentUnits;
    var x = 0.0;
    for (final ch in time.split('')) {
      final glyph = kFilamentDigits[ch];
      if (glyph == null) continue;
      path.addPath(
          glyph.$2.transform((Matrix4.identity()
                ..translateByDouble(x, height * 0.92, 0, 1)
                ..scaleByDouble(k, k, 1, 1))
              .storage),
          Offset.zero);
      x += glyph.$1 * k;
    }
    width = x;
  }

  final Path path = Path();
  late final double width;
  late final List<ui.PathMetric> strokes = path.computeMetrics().toList();
  ui.Image? _outline, _glow;
  int? _glowColor;

  void dispose() {
    _outline?.dispose();
    _glow?.dispose();
  }

  static const pad = 16.0;

  ui.Image _bake(double scale, double height, void Function(Canvas) draw) {
    final recorder = ui.PictureRecorder();
    draw(Canvas(recorder)
      ..scale(scale)
      ..translate(pad, pad));
    final picture = recorder.endRecording();
    final image = picture.toImageSync(((width + 2 * pad) * scale).ceil(),
        ((height + 2 * pad) * scale).ceil());
    picture.dispose();
    return image;
  }

  /// The quiet outline.
  ui.Image outlineAt(double dpr, double height) => _outline ??= _bake(
      dpr,
      height,
      (canvas) => canvas.drawPath(
          path,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1
            ..color = Filament.dim(0.16)));

  /// Its glow, soft anyway: half size, one blur.
  ui.Image glowOf(Color light, double height) {
    final argb = light.toARGB32();
    if (_glow case final made? when _glowColor == argb) return made;
    _glow?.dispose();
    _glowColor = argb;
    return _glow = _bake(
        0.5,
        height,
        (canvas) => canvas.drawPath(
            path,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 5
              ..color = light.withValues(alpha: 0.5)
              ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5)));
  }

  /// Draws an image made by [_bake] at [scale] in its place.
  static void put(Canvas canvas, ui.Image image, double scale, Paint paint) =>
      canvas.drawImageRect(
          image,
          Offset.zero & Size(image.width.toDouble(), image.height.toDouble()),
          Rect.fromLTWH(-pad, -pad, image.width / scale, image.height / scale),
          paint..filterQuality = FilterQuality.low);
}

class _TimePainter extends CustomPainter {
  _TimePainter(this.time, this.light, this.run, this.dpr) : super(repaint: run);
  final String time;
  final Color light;
  final FilamentRun? run;
  final double dpr;

  /// The last few times shown (one per row the remote was on).
  static final _made = <(String, int), _Digits>{};

  static _Digits _digits(String time, double height) {
    final key = (time, height.round());
    final kept = _made.remove(key);
    if (kept != null) return _made[key] = kept;
    while (_made.length >= 6) {
      _made.remove(_made.keys.first)?.dispose();
    }
    return _made[key] = _Digits(time, height);
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (time.isEmpty || size.height < 40 || size.width < 80) return;
    // The digits fill the height; narrower panes make them smaller. They
    // stand from 4.5 % to 92 % of the type's own height.
    var height = size.height * 1.08;
    var d = _digits(time, height);
    if (d.width > size.width) {
      height *= size.width / d.width;
      d = _digits(time, height);
    }
    canvas.translate(size.width - d.width,
        (size.height - height * 0.875) / 2 - height * 0.045);
    _Digits.put(canvas, d.outlineAt(dpr, height), dpr, Paint());
    final run = this.run;
    if (run == null || !run.on) return;
    // Made while the spark is still on its way, before it's needed.
    final glow = d.glowOf(light, height);
    final x = run.since;
    if (x <= 0 || x >= FilamentRun.cooled) return;
    final written = math.min(1.0, x / FilamentRun.written);
    final heat = x < FilamentRun.written
        ? 1.0
        : 1 -
            (x - FilamentRun.written) /
                (FilamentRun.cooled - FilamentRun.written);
    _Digits.put(canvas, glow, 0.5,
        Paint()..color = Color.fromRGBO(0, 0, 0, heat * written * written));
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.25
      ..color = light.withValues(alpha: heat);
    if (written >= 1) {
      canvas.drawPath(d.path, p);
      return;
    }
    final lit = Path();
    for (final m in d.strokes) {
      lit.addPath(m.extractPath(0, m.length * written), Offset.zero);
    }
    canvas.drawPath(lit, p);
  }

  @override
  bool shouldRepaint(_TimePainter old) =>
      old.time != time || old.light != light || old.run != run;
}
