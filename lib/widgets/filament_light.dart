// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../utils/eclipse_glow.dart';
import '../utils/filament.dart';
import '../utils/filament_digits.dart';
import '../utils/refined_finish.dart' show GlassBlur;
import 'baked_backdrop.dart';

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

/// The light's run over the TV home: [rest] after the remote last moved,
/// then every [gap], a spark runs along the lines from the clock to what
/// the remote is on, which flares, and [FilamentTime] is drawn in light.
///
/// Nothing moves while the remote does (a spark to each press was 11 full
/// frames a press on a TV box; one now), none over full-screen video, under
/// another page, over Multiview or with animations off. A run is one
/// one-shot controller; between runs only a Timer waits.
class FilamentStage extends StatefulWidget {
  const FilamentStage({
    super.key,
    required this.on,
    required this.light,
    required this.ruleKey,
    required this.dividerKey,
    required this.child,
  });

  /// The look is on, and the light may run on this page.
  final bool on;
  final Color light;

  /// The bar whose lower edge is the line under the tabs, and the line
  /// beside the groups: the spark's way. Either may be missing.
  final GlobalKey ruleKey, dividerKey;
  final Widget child;

  static const length = Duration(milliseconds: 2000);
  static const rest = Duration(milliseconds: 450);
  static const gap = Duration(seconds: 20);

  /// The run above [context] (0 to 1; 0 = none), for [FilamentTime].
  static Animation<double>? runOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_StageScope>()?.run;

  @override
  State<FilamentStage> createState() => _FilamentStageState();
}

class _StageScope extends InheritedWidget {
  const _StageScope({required this.run, required super.child});
  final Animation<double> run;
  @override
  bool updateShouldNotify(_StageScope old) => old.run != run;
}

class _FilamentStageState extends State<FilamentStage>
    with SingleTickerProviderStateMixin {
  late final AnimationController _run =
      AnimationController(vsync: this, duration: FilamentStage.length);
  Timer? _next;
  FocusNode? _last;
  _Way? _way;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_onFocus);
    if (widget.on) _arm(FilamentStage.rest);
  }

  @override
  void didUpdateWidget(FilamentStage old) {
    super.didUpdateWidget(old);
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

  /// The light goes out with the press: in its own frame, nothing after it.
  void _douse() {
    _way = null;
    if (_run.value != 0) _run.value = 0;
  }

  void _arm(Duration wait) {
    _next?.cancel();
    _next = Timer(wait, () {
      if (!mounted || !widget.on) return;
      final shown = TickerMode.valuesOf(context).enabled &&
          (ModalRoute.of(context)?.isCurrent ?? true) &&
          GlassBlur.live &&
          !(MediaQuery.maybeDisableAnimationsOf(context) ?? false);
      if (shown) {
        _way = _find();
        if (_way != null) {
          _run.forward(from: 0).whenCompleteOrCancel(() {
            if (mounted && _run.isCompleted) _douse();
          });
        }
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
    final bar = _box(widget.ruleKey.currentContext);
    final rule = bar == null ? null : _on(stage, bar);
    final line = _box(widget.dividerKey.currentContext);
    final divider = line == null || line.size.width == 0
        ? null
        : _on(stage, line).center.dx;
    final way = Path();
    final y = rule?.bottom;
    final started = y != null;
    if (y != null) way.moveTo(rule!.right, y);
    if (y != null && focus.center.dy <= y) {
      // A tab: along the line to under it.
      way.lineTo(focus.center.dx, y);
    } else if (divider != null) {
      if (started) {
        way.lineTo(divider, y);
      } else {
        way.moveTo(divider, 0);
      }
      way
        ..lineTo(divider, focus.bottom)
        ..lineTo(
            divider <= focus.left ? focus.left : focus.right, focus.bottom);
    } else if (started) {
      way.lineTo(focus.center.dx, y);
    }
    if (!started && divider == null) {
      // Neither (tabs in the left column, the guide open): along its own
      // row, from the farther side of the screen.
      final fromLeft = focus.left > stage.size.width - focus.right;
      way
        ..moveTo(fromLeft ? 0 : stage.size.width, focus.bottom)
        ..lineTo(fromLeft ? focus.left : focus.right, focus.bottom);
    }
    final metrics = way.computeMetrics().toList();
    return _Way(metrics.isEmpty ? null : metrics.first, focus);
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

class _Way {
  const _Way(this.line, this.focus);
  final ui.PathMetric? line;
  final Rect focus;
}

/// The run's parts, seconds into it.
const _sparkEnd = 0.7, _flareFrom = 0.62, _flareEnd = 1.5;
const _writeFrom = 0.7, _writeEnd = 1.4, _coolEnd = 2.0;

class _RunPainter extends CustomPainter {
  _RunPainter(this.stage, this.run, this.light) : super(repaint: run);
  final _FilamentStageState stage;
  final Animation<double> run;
  final Color light;

  static const _tail = 120.0, _parts = 9;

  @override
  void paint(Canvas canvas, Size size) {
    final way = stage._way;
    final x = run.value * 2;
    if (way == null || x <= 0) return;
    if (x > _flareFrom && x < _flareEnd) {
      final v = math.sin((x - _flareFrom) / (_flareEnd - _flareFrom) * math.pi);
      EclipseGlow.paintHalo(canvas, way.focus, 0,
          near: light, far: light, strength: 0.85 * v);
    }
    final line = way.line;
    if (line == null || x >= _sparkEnd) return;
    final head =
        Curves.easeInOut.transform(x / _sparkEnd) * (line.length + _tail);
    final p = Paint()..style = PaintingStyle.stroke;
    for (var i = 0; i < _parts; i++) {
      final from = head - _tail * (i + 1) / _parts;
      final to = head - _tail * i / _parts;
      if (to <= 0 || from >= line.length) continue;
      final part =
          line.extractPath(math.max(0, from), math.min(line.length, to));
      final k = 1 - i / _parts;
      canvas.drawPath(
          part,
          p
            ..strokeWidth = 6
            ..color = light.withValues(alpha: 0.20 * k));
      canvas.drawPath(
          part,
          p
            ..strokeWidth = 1.5
            ..color =
                Color.lerp(light, Colors.white, k * k)!.withValues(alpha: k));
    }
  }

  @override
  bool shouldRepaint(_RunPainter old) => old.light != light;
}

/// A programme's start time in big outlined digits behind its details; in a
/// run the outline is drawn in light, glows and cools.
///
/// Stroking wide lines along the digits three times a frame was the run's
/// heavy part (13-16 ms a frame on the Homatics): the glow is painted once
/// into an image now and one thin stroke is drawn over it.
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
        painter: _TimePainter(
            time.replaceAll(RegExp('[^0-9:]'), ''),
            light,
            run ?? kAlwaysDismissedAnimation,
            MediaQuery.devicePixelRatioOf(context).clamp(1.0, 2.0)),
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
  ui.Image? glow;
  int? glowColor;

  void dispose() => glow?.dispose();

  static const pad = 16.0;

  /// The lit outline with its glow, made once per colour.
  ui.Image glowOf(Color light, double dpr, double height) {
    final argb = light.toARGB32();
    if (glow case final made? when glowColor == argb) return made;
    glow?.dispose();
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)
      ..scale(dpr)
      ..translate(pad, pad);
    final p = Paint()..style = PaintingStyle.stroke;
    canvas.drawPath(
        path,
        p
          ..strokeWidth = 5
          ..color = light.withValues(alpha: 0.34)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 7));
    canvas.drawPath(
        path,
        p
          ..strokeWidth = 2
          ..color = light.withValues(alpha: 0.6)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.6));
    final picture = recorder.endRecording();
    glowColor = argb;
    final made = picture.toImageSync(
        ((width + 2 * pad) * dpr).ceil(), ((height + 2 * pad) * dpr).ceil());
    picture.dispose();
    return glow = made;
  }
}

class _TimePainter extends CustomPainter {
  _TimePainter(this.time, this.light, this.run, this.dpr) : super(repaint: run);
  final String time;
  final Color light;
  final Animation<double> run;
  final double dpr;

  /// The last few times shown (one per row the remote was on).
  static final _made = <(String, int), _Digits>{};

  static _Digits _digits(String time, double height) {
    final key = (time, height.round());
    final kept = _made.remove(key);
    if (kept != null) return _made[key] = kept;
    while (_made.length >= 4) {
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
    final p = Paint()..style = PaintingStyle.stroke;
    canvas.drawPath(
        d.path,
        p
          ..strokeWidth = 1
          ..color = Filament.dim(0.16));
    final x = run.value * 2;
    if (x <= 0 || x >= _coolEnd) return;
    // Made while the spark still runs, before it's needed.
    final glow = d.glowOf(light, dpr, height);
    if (x <= _writeFrom) return;
    final written = math.min(1.0, (x - _writeFrom) / (_writeEnd - _writeFrom));
    final heat =
        x < _writeEnd ? 1.0 : 1 - (x - _writeEnd) / (_coolEnd - _writeEnd);
    canvas.drawImageRect(
        glow,
        Offset.zero & Size(glow.width.toDouble(), glow.height.toDouble()),
        Rect.fromLTWH(
            -_Digits.pad, -_Digits.pad, glow.width / dpr, glow.height / dpr),
        Paint()
          ..filterQuality = FilterQuality.low
          ..color = Color.fromRGBO(0, 0, 0, heat * written * written));
    p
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
