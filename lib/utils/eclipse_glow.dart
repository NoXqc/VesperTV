// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

/// The Eclipse theme colour's light (owner, 2026-12-22, on the Eclipse
/// mock-up: "that could be an accent color", then "I like how eclipse glow
/// too so add this part also"). What the remote is on goes dark and is lit
/// from behind: a ring of copper with a bright spot, a soft halo around it,
/// and once the remote rests a glint runs one turn along the ring.
/// [EclipseSign] is the eclipse in the empty preview box. Ivory has the same
/// in white, with silver around the bright spot (owner, 2026-12-29: "Same
/// pattern as Eclipse but in bright white shades", "white with silver
/// effects"): the colours are the palette's [RimLight].
///
/// Cost (CLAUDE.md §10): the halo is painted once per size into a small
/// image and drawn in three slices, never a live blur (so Apple TV shows it
/// too); the glint is one pass of [EclipseGlow.glint] at 30 fps after
/// [EclipseGlow.rest], then nothing ticks. On the Homatics every moving
/// frame draws the whole screen, so it never repeats, and it doesn't run
/// over full-screen video, Multiview or with animations off.
library;

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../models/cyberpunk_palette.dart' show RimLight;
import 'focus_look.dart';
import 'refined_finish.dart';

class EclipseGlow {
  EclipseGlow._();

  /// The remote rests this long before the glint runs.
  static const rest = Duration(milliseconds: 380);
  static const glint = Duration(milliseconds: 900);
  static const _tick = Duration(milliseconds: 33);

  /// [box] lit as the focused one, or [box] itself when the theme colour
  /// has no rim light or it isn't [focused]. [artwork]: a poster or card
  /// (its fill stays); [ringWidth] for a box whose ring a child draws.
  static BoxDecoration over(BuildContext context, BoxDecoration box,
      {bool focused = true, bool artwork = false, double ringWidth = 2.5}) {
    if (!focused) return box;
    final look = Theme.of(context).extension<FocusLook>();
    final scheme = Theme.of(context).colorScheme;
    if (look?.line ?? false) {
      // Filament: a square outline in its light, a breath of it inside, the
      // halo; its spark is FilamentStage's. A poster keeps its corners.
      final light = scheme.primary;
      return EclipseDecoration(
        BoxDecoration(
            color: artwork ? box.color : light.withValues(alpha: 0.11),
            image: box.image,
            border: switch (box.border) {
              // Its width stays (the text's place), its colour goes.
              final Border b when b.top.width > 0 =>
                Border.all(color: Colors.transparent, width: b.top.width),
              _ => null,
            },
            gradient: artwork ? box.gradient : null,
            borderRadius: artwork ? box.borderRadius : null,
            shape: box.shape),
        light: RimLight(ring: light, spot: light, near: light, far: light),
        ringWidth: artwork ? 2 : 1,
        flat: true,
      );
    }
    final rim = look?.rim;
    if (rim == null) return box;
    return EclipseDecoration(
      artwork ? _plain(box) : _dark(box, scheme),
      light: rim,
      ringWidth: switch (box.border) {
        final Border b when b.top.width > 0 => b.top.width,
        _ => ringWidth,
      },
      glint: GlassBlur.live &&
          !RefinedFinishBackdrop.of(context) &&
          !(MediaQuery.maybeDisableAnimationsOf(context) ?? false),
    );
  }

  static BoxDecoration _plain(BoxDecoration box) =>
      box.boxShadow == null ? box : _copy(box, gradient: box.gradient);

  /// Dark, with a breath of the ring's light from its top edge.
  static BoxDecoration _dark(BoxDecoration box, ColorScheme scheme) =>
      _copy(box,
          gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Color.lerp(Colors.black, scheme.primary, 0.17)!,
                Color.lerp(Colors.black, scheme.primary, 0.04)!,
              ]));

  /// [box] without its own glow (copyWith can't clear a shadow).
  static BoxDecoration _copy(BoxDecoration box, {Gradient? gradient}) =>
      BoxDecoration(
          color: box.color,
          image: box.image,
          border: box.border,
          borderRadius: box.borderRadius,
          gradient: gradient,
          backgroundBlendMode: box.backgroundBlendMode,
          shape: box.shape);

  // ---- the halo's images

  /// Room for the halo around the box, logical pixels.
  static const margin = 30.0;
  static final _halos = <(int, int, int, int, int), ui.Image>{};

  @visibleForTesting
  static int get halosKept => _halos.length;

  /// The halo of a [w] x [h] box with corners [r]: only outside the box.
  static ui.Image _halo(int w, int h, int r, Color near, Color far) {
    final key = (w, h, r, near.toARGB32(), far.toARGB32());
    final kept = _halos.remove(key);
    if (kept != null) return _halos[key] = kept;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    final box = RRect.fromRectAndRadius(
        Rect.fromLTWH(margin, margin, w.toDouble(), h.toDouble()),
        Radius.circular(r.toDouble()));
    // The far light starts inside the ends of a wide row: it reaches up and
    // down, and is gone where a column cuts its rows off at the sides.
    final inset = math.min(18.0, w / 5);
    canvas.drawRRect(
        RRect.fromRectAndRadius(
            Rect.fromLTRB(
                box.left + inset, box.top, box.right - inset, box.bottom),
            box.blRadius),
        Paint()
          ..color = far.withValues(alpha: 0.34)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 10));
    canvas.drawRRect(
        box,
        Paint()
          ..color = near.withValues(alpha: 0.62)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3.6));
    // Outside only: a see-through box shows no glow through itself.
    canvas.drawRRect(box.deflate(0.75), Paint()..blendMode = BlendMode.clear);
    final picture = recorder.endRecording();
    final image =
        picture.toImageSync(w + 2 * margin.toInt(), h + 2 * margin.toInt());
    picture.dispose();
    while (_halos.length >= 24) {
      _halos.remove(_halos.keys.first)?.dispose();
    }
    return _halos[key] = image;
  }

  static final _paint = Paint()..filterQuality = FilterQuality.low;

  /// Draws the halo around [rect]; wide boxes share one image per height,
  /// its middle stretched.
  static void paintHalo(Canvas canvas, Rect rect, double radius,
      {double strength = 1, required Color near, required Color far}) {
    if (rect.isEmpty || strength <= 0) return;
    final h = rect.height.round().clamp(1, 1200);
    final r = math.min(radius, rect.shortestSide / 2).round();
    final cap = math.max(r, 24) + 24;
    final sliced = rect.width > 2 * cap + 2;
    final w = sliced ? 2 * cap + 2 : rect.width.round().clamp(1, 1200);
    final image = _halo(w, h, r, near, far);
    final paint = strength >= 1
        ? _paint
        : (Paint()
          ..filterQuality = FilterQuality.low
          ..color = Color.fromRGBO(0, 0, 0, strength));
    final out = rect.inflate(margin);
    final ih = image.height.toDouble(), iw = image.width.toDouble();
    if (!sliced) {
      canvas.drawImageRect(image, Rect.fromLTWH(0, 0, iw, ih), out, paint);
      return;
    }
    final side = margin + cap;
    canvas.drawImageRect(image, Rect.fromLTWH(0, 0, side, ih),
        Rect.fromLTWH(out.left, out.top, side, out.height), paint);
    canvas.drawImageRect(
        image,
        Rect.fromLTWH(side, 0, 2, ih),
        Rect.fromLTRB(out.left + side, out.top, out.right - side, out.bottom),
        paint);
    canvas.drawImageRect(image, Rect.fromLTWH(iw - side, 0, side, ih),
        Rect.fromLTWH(out.right - side, out.top, side, out.height), paint);
  }
}

/// [base] with the halo behind it and the lit ring over it. The base's
/// border keeps its place in the layout.
class EclipseDecoration extends BoxDecoration {
  EclipseDecoration(this.base,
      {required this.light,
      required this.ringWidth,
      this.glint = false,
      this.strength = 1,
      this.flat = false})
      : super(
            color: base.color,
            image: base.image,
            border: base.border,
            borderRadius: base.borderRadius,
            gradient: base.gradient,
            backgroundBlendMode: base.backgroundBlendMode,
            shape: base.shape);

  final BoxDecoration base;
  final RimLight light;
  final double ringWidth;
  final bool glint;

  /// A ring without the bright spot (Filament).
  final bool flat;

  /// The light's share while an animated card fades it in (leaving, it goes
  /// out at once: the next box is already lit).
  final double strength;

  EclipseDecoration _at(BoxDecoration other, double t) =>
      EclipseDecoration(BoxDecoration.lerp(other, base, t)!,
          light: light,
          ringWidth: ringWidth,
          flat: flat,
          strength: strength * t);

  @override
  BoxDecoration? lerpFrom(Decoration? a, double t) => t >= 1
      ? this
      : a is BoxDecoration && a is! EclipseDecoration
          ? _at(a, t)
          : super.lerpFrom(a, t);

  @override
  BoxPainter createBoxPainter([VoidCallback? onChanged]) =>
      _EclipsePainter(this, onChanged);

  @override
  bool operator ==(Object other) =>
      other is EclipseDecoration &&
      super == other &&
      other.base == base &&
      other.light == light &&
      other.ringWidth == ringWidth &&
      other.glint == glint &&
      other.flat == flat &&
      other.strength == strength;

  @override
  int get hashCode => Object.hash(
      super.hashCode, base, light, ringWidth, glint, flat, strength);
}

class _EclipsePainter extends BoxPainter {
  _EclipsePainter(this.look, VoidCallback? onChanged)
      : _base = look.base.createBoxPainter(onChanged),
        super(onChanged) {
    if (look.glint && onChanged != null) {
      _timer = Timer(EclipseGlow.rest, _run);
    }
  }

  final EclipseDecoration look;
  final BoxPainter _base;
  Timer? _timer;

  /// Where the bright spot sits at rest (share of the width).
  static const _home = 0.2;
  double _spot = _home;

  /// How far its light reaches to each side (share of the width).
  double get _half => look.light.sheen == null ? 0.24 : 0.42;

  void _run() {
    final last =
        EclipseGlow.glint.inMilliseconds ~/ EclipseGlow._tick.inMilliseconds;
    _timer = Timer.periodic(EclipseGlow._tick, (timer) {
      if (timer.tick >= last) {
        timer.cancel();
        _spot = _home;
      } else {
        // One turn: off the right end, in again from the left, home.
        final turn = 1 + 2 * _half;
        final v = Curves.easeInOut.transform(timer.tick / last);
        _spot = (_home + _half + v * turn) % turn - _half;
      }
      onChanged?.call();
    });
  }

  @override
  void paint(Canvas canvas, Offset offset, ImageConfiguration configuration) {
    final size = configuration.size;
    if (size == null || size.shortestSide < 5) {
      _base.paint(canvas, offset, configuration);
      return;
    }
    final rect = offset & size;
    final circle = look.shape == BoxShape.circle;
    final corners = circle
        ? BorderRadius.circular(size.shortestSide / 2)
        : look.borderRadius
                ?.resolve(configuration.textDirection ?? TextDirection.ltr) ??
            BorderRadius.zero;
    final box = circle
        ? Rect.fromCircle(center: rect.center, radius: size.shortestSide / 2)
        : rect;
    EclipseGlow.paintHalo(canvas, box, corners.topLeft.x,
        strength: look.flat ? look.strength * 0.62 : look.strength,
        near: look.light.near,
        far: look.light.far);
    _base.paint(canvas, offset, configuration);
    if (look.flat) {
      canvas.drawRRect(
          corners.toRRect(box).deflate(look.ringWidth / 2),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = look.ringWidth
            ..color = look.light.ring.withValues(alpha: look.strength));
      return;
    }
    final at = box.left + _spot * box.width;
    final reach = _half * box.width;
    final ring = look.light.ring.withValues(alpha: look.strength);
    final spot = look.light.spot.withValues(alpha: look.strength);
    final sheen = look.light.sheen?.withValues(alpha: look.strength);
    canvas.drawRRect(
        corners.toRRect(box).deflate(look.ringWidth / 2),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = look.ringWidth
          ..shader = ui.Gradient.linear(
              Offset(at - reach, box.top),
              Offset(at + reach, box.top + box.height * 0.18),
              sheen == null
                  ? [ring, spot, ring]
                  : [ring, sheen, spot, sheen, ring],
              sheen == null ? const [0, 0.5, 1] : const [0, 0.3, 0.5, 0.7, 1]));
  }

  @override
  void dispose() {
    _timer?.cancel();
    _base.dispose();
    super.dispose();
  }
}

/// The eclipse in the empty preview box: a black disc in front of its
/// light, a star of light on its edge, which flares now and then as Deep
/// blue's shooting star crosses (same pace, same length, one timer).
class EclipseSign extends StatefulWidget {
  const EclipseSign({super.key, required this.light, this.size = 62});

  final RimLight light;

  /// The disc's width.
  final double size;

  static const flare = Duration(milliseconds: 800);
  static const minGap = Duration(seconds: 10);
  static const maxGap = Duration(seconds: 20);

  @override
  State<EclipseSign> createState() => _EclipseSignState();
}

class _EclipseSignState extends State<EclipseSign>
    with SingleTickerProviderStateMixin {
  late final AnimationController _flare =
      AnimationController(vsync: this, duration: EclipseSign.flare);
  final _random = math.Random();
  Timer? _next;

  @override
  void initState() {
    super.initState();
    _schedule();
  }

  @override
  void dispose() {
    _next?.cancel();
    _flare.dispose();
    super.dispose();
  }

  void _schedule() {
    final span = EclipseSign.maxGap - EclipseSign.minGap;
    _next = Timer(
        EclipseSign.minGap +
            Duration(milliseconds: _random.nextInt(span.inMilliseconds + 1)),
        () {
      if (!mounted) return;
      final shown = TickerMode.valuesOf(context).enabled &&
          (ModalRoute.of(context)?.isCurrent ?? true) &&
          !(MediaQuery.maybeDisableAnimationsOf(context) ?? false);
      if (shown) _flare.forward(from: 0);
      _schedule();
    });
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
        child: CustomPaint(
          size: Size.square(widget.size),
          painter: _SignPainter(_flare, widget.light),
        ),
      );
}

class _SignPainter extends CustomPainter {
  _SignPainter(this.flare, this.light) : super(repaint: flare);
  final Animation<double> flare;
  final RimLight light;

  static final _corona = <(int, RimLight), ui.Image>{};

  /// The light around the disc, painted once per size at twice the size.
  static ui.Image _lit(double d, RimLight light) =>
      _corona[(d.round(), light)] ??= () {
        final recorder = ui.PictureRecorder();
        final side = d * 2.8;
        final canvas = Canvas(recorder)..scale(2);
        final c = Offset(side / 2, side / 2);
        void glow(double r, double sigma, Color color) => canvas.drawCircle(
            c,
            r,
            Paint()
              ..color = color
              ..maskFilter = MaskFilter.blur(BlurStyle.normal, sigma));
        glow(d * 0.60, d * 0.26, light.far.withValues(alpha: 0.42));
        glow(d * 0.53, d * 0.09, light.near.withValues(alpha: 0.75));
        canvas.drawCircle(c, d / 2 + 1, Paint()..color = light.spot);
        canvas.drawCircle(c, d / 2, Paint()..color = Colors.black);
        final picture = recorder.endRecording();
        final px = (side * 2).ceil();
        final image = picture.toImageSync(px, px);
        picture.dispose();
        return image;
      }();

  @override
  void paint(Canvas canvas, Size size) {
    final d = size.shortestSide;
    final c = size.center(Offset.zero);
    final image = _lit(d, light);
    canvas.drawImageRect(
        image,
        Offset.zero & Size(image.width.toDouble(), image.height.toDouble()),
        Rect.fromCircle(center: c, radius: d * 1.4),
        Paint()..filterQuality = FilterQuality.low);
    // The last light on the rim, upper right: up to 2.4 times its size in
    // a flare.
    final v = math.sin(flare.value * math.pi);
    final at = c + Offset.fromDirection(-math.pi / 4, d / 2);
    final s = d * 0.17 * (1 + 1.4 * v);
    canvas.drawPath(
        Path()
          ..moveTo(at.dx, at.dy - s)
          ..quadraticBezierTo(at.dx, at.dy, at.dx + s, at.dy)
          ..quadraticBezierTo(at.dx, at.dy, at.dx, at.dy + s)
          ..quadraticBezierTo(at.dx, at.dy, at.dx - s, at.dy)
          ..quadraticBezierTo(at.dx, at.dy, at.dx, at.dy - s)
          ..close(),
        Paint()..color = Colors.white);
  }

  @override
  bool shouldRepaint(_SignPainter old) => light != old.light;
}
