// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

import '../utils/vesper_sky.dart';

/// The three skies of Cosmos, the supporters' theme (owner, 2026-12-30:
/// "Gold dust and Nebula ... both in the same theme with just a switch", then
/// "all three are nice"): the galaxy's arm in gold dust, a violet and rose
/// nebula, northern lights. Painted once by `VesperBackdrop`, like the Vesper
/// theme's night sky; Theme brightness is part of drawing the picture.
void paintCosmos(Canvas canvas, Size size, VesperGround ground) {
  // Clouds have no fine lines: a third of the size is enough, and their wide
  // blurs cost a weak box a ninth.
  final recorder = ui.PictureRecorder();
  final small = Canvas(recorder)..scale(1 / 3);
  switch (ground) {
    case VesperGround.goldDust:
      _galaxy(small);
    case VesperGround.nebula:
      _nebula(small);
    default:
      _aurora(small);
  }
  final picture = recorder.endRecording();
  final clouds = picture.toImageSync(_sky.width ~/ 3, _sky.height ~/ 3);
  picture.dispose();

  // Over the whole page, whatever its shape: a phone held upright gets the
  // part around the sky's heart.
  final scale = math.max(size.width / _sky.width, size.height / _sky.height);
  final heart = switch (ground) {
    VesperGround.goldDust => 0.56,
    VesperGround.nebula => 0.68,
    _ => 0.4,
  };
  final left = (size.width / 2 - _sky.width * scale * heart)
      .clamp(size.width - _sky.width * scale, 0.0);
  final top = (size.height - _sky.height * scale) / 2;
  canvas
    ..save()
    ..translate(left, top)
    ..scale(scale)
    ..drawImageRect(
        clouds,
        Rect.fromLTWH(0, 0, clouds.width.toDouble(), clouds.height.toDouble()),
        Offset.zero & _sky,
        Paint()..filterQuality = FilterQuality.medium);
  if (ground == VesperGround.goldDust) _dust(canvas);
  canvas.restore();
  clouds.dispose();

  switch (ground) {
    case VesperGround.goldDust:
      _stars(canvas, size, const [VesperSky.paleGold, VesperSky.gold],
          VesperSky.gold);
    case VesperGround.nebula:
      _stars(
          canvas,
          size,
          const [Color(0xFFFFFFFF), Color(0xFFFFD9F0), Color(0xFFFFE9C4)],
          const Color(0xFFFF9AD5));
    default:
      _stars(
          canvas,
          size,
          const [Color(0xFFE8F4FF), VesperSky.paleGold, Color(0xFFBFE9FF)],
          const Color(0xFF7BFFD8));
  }
}

/// The logo's star: four points of [s] around [c].
Path fourPointStar(Offset c, double s) => Path()
  ..moveTo(c.dx, c.dy - s)
  ..quadraticBezierTo(c.dx, c.dy, c.dx + s, c.dy)
  ..quadraticBezierTo(c.dx, c.dy, c.dx, c.dy + s)
  ..quadraticBezierTo(c.dx, c.dy, c.dx - s, c.dy)
  ..quadraticBezierTo(c.dx, c.dy, c.dx, c.dy - s)
  ..close();

/// What the clouds are painted on.
const _sky = Size(960, 540);

/// -1..1, most of it near 0.
double _near0(math.Random r) =>
    (r.nextDouble() + r.nextDouble() + r.nextDouble() + r.nextDouble() - 2) / 2;

/// Small stars and a few of the logo's with a soft [halo], at their own size
/// on every screen.
void _stars(Canvas canvas, Size size, List<Color> colours, Color halo) {
  final random = math.Random(1760);
  final count = (size.width * size.height / 3400).round().clamp(40, 420);
  final paint = Paint();
  for (var i = 0; i < count; i++) {
    final p = Offset(
        random.nextDouble() * size.width, random.nextDouble() * size.height);
    paint.color = colours[random.nextInt(colours.length)]
        .withValues(alpha: 0.25 + random.nextDouble() * 0.5);
    canvas.drawCircle(p, 0.4 + random.nextDouble() * 0.75, paint);
  }
  final glow = Paint()
    ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5)
    ..color = halo.withValues(alpha: 0.4);
  paint.color = colours.first.withValues(alpha: 0.9);
  final sparkles = (count / 20).round().clamp(4, 14);
  for (var i = 0; i < sparkles; i++) {
    final c = Offset(random.nextDouble() * size.width,
        random.nextDouble() * size.height * 0.85);
    final s = 3.0 + random.nextDouble() * 3.5;
    canvas
      ..drawCircle(c, s, glow)
      ..drawPath(fourPointStar(c, s), paint);
  }
}

// ---------------------------------------------------------------- gold dust

/// Along the galaxy's arm, x = along it.
void _alongArm(Canvas canvas) => canvas
  ..translate(_sky.width * 0.56, _sky.height * 0.46)
  ..rotate(-0.42);

const _arm = 690.0;

void _galaxy(Canvas canvas) {
  canvas
    ..drawRect(Offset.zero & _sky, Paint()..color = const Color(0xFF030202))
    ..save();
  _alongArm(canvas);
  final random = math.Random(9);
  void cloud(int n, double spread, double min, double max, List<Color> colours,
      double alpha, double blur) {
    final paint = Paint()
      ..blendMode = BlendMode.plus
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, blur);
    for (var i = 0; i < n; i++) {
      final x = (random.nextDouble() * 2 - 1) * _arm;
      final taper = 1 - 0.45 * (x.abs() / _arm);
      final y = _near0(random) * _sky.height * spread * taper;
      canvas.drawOval(
          Rect.fromCenter(
              center: Offset(x, y),
              width: (min + random.nextDouble() * (max - min)) * 2.2,
              height: min + random.nextDouble() * (max - min)),
          paint
            ..color = colours[random.nextInt(colours.length)]
                .withValues(alpha: alpha * taper));
    }
  }

  cloud(46, 0.42, 60, 130, const [Color(0xFF6B3A10), Color(0xFF4A2408)], 0.13,
      34);
  cloud(60, 0.2, 26, 70,
      const [Color(0xFFC57A22), VesperSky.gold, Color(0xFF8F4B17)], 0.10, 18);
  cloud(
      40, 0.09, 12, 34, const [Color(0xFFFFE3B0), Color(0xFFFFC46B)], 0.10, 11);
  // Dark lanes through it.
  final lane = Paint()
    ..color = const Color(0xFF060302).withValues(alpha: 0.5)
    ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 9);
  for (var i = 0; i < 26; i++) {
    final x = (random.nextDouble() * 2 - 1) * _arm * 0.8;
    canvas.drawOval(
        Rect.fromCenter(
            center: Offset(x, _sky.height * (0.015 + _near0(random) * 0.05)),
            width: 60 + random.nextDouble() * 120,
            height: 6 + random.nextDouble() * 14),
        lane);
  }
  canvas.restore();
}

/// The arm's own stars, too fine for the clouds' small picture.
void _dust(Canvas canvas) {
  canvas.save();
  _alongArm(canvas);
  final random = math.Random(10);
  // By brightness: a few draws instead of one per star.
  const steps = 6;
  final points = [
    for (var i = 0; i < steps * 2; i++) <Offset>[],
  ];
  for (var i = 0; i < 1500; i++) {
    points[random.nextInt(steps * 2)].add(Offset(
        (random.nextDouble() * 2 - 1) * _arm,
        _near0(random) * _sky.height * 0.3));
  }
  for (final (i, at) in points.indexed) {
    canvas.drawPoints(
        ui.PointMode.points,
        at,
        Paint()
          ..strokeCap = StrokeCap.round
          ..strokeWidth = 0.7 + 0.18 * (i ~/ 2)
          ..color =
              (i.isEven ? const Color(0xFFFFE9C4) : const Color(0xFFFFB95C))
                  .withValues(alpha: 0.55 - 0.07 * (i ~/ 2)));
  }
  canvas.restore();
}

// ------------------------------------------------------------------- nebula

/// Violet and rose clouds around a warm heart.
void _nebula(Canvas canvas) {
  final rect = Offset.zero & _sky;
  canvas.drawRect(
      rect,
      Paint()
        ..shader = const RadialGradient(
          center: Alignment(0.35, -0.3),
          radius: 1.3,
          colors: [Color(0xFF1C0A2E), Color(0xFF0B0518), Color(0xFF020108)],
          stops: [0, 0.55, 1],
        ).createShader(rect));
  final random = math.Random(31);
  void puffs(Offset at, double spread, int n, Color colour, double alpha,
      double radius, double blur) {
    final paint = Paint()
      ..color = colour.withValues(alpha: alpha)
      ..blendMode = BlendMode.plus
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, blur);
    for (var i = 0; i < n; i++) {
      final c =
          at + Offset(_near0(random) * spread * 1.7, _near0(random) * spread);
      canvas.drawCircle(c, radius * (0.5 + random.nextDouble()), paint);
    }
  }

  final heart = Offset(_sky.width * 0.66, _sky.height * 0.34);
  puffs(heart, 330, 60, const Color(0xFF5B1FA8), 0.05, 80, 38);
  puffs(heart + const Offset(-240, 90), 240, 36, const Color(0xFF1E3FA8), 0.055,
      70, 34);
  puffs(heart + const Offset(70, 40), 190, 40, const Color(0xFFC02A7A), 0.036,
      52, 26);
  puffs(heart + const Offset(40, 14), 120, 24, const Color(0xFFFF8A4A), 0.03,
      28, 18);
  puffs(heart + const Offset(40, 14), 60, 12, const Color(0xFFFFE2B8), 0.035,
      12, 10);
  // Dark dust in front.
  final dust = Paint()
    ..color = const Color(0xFF05020C).withValues(alpha: 0.3)
    ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 12);
  for (var i = 0; i < 22; i++) {
    canvas.drawOval(
        Rect.fromCenter(
            center:
                heart + Offset(_near0(random) * 420, 30 + _near0(random) * 170),
            width: 40 + random.nextDouble() * 110,
            height: 10 + random.nextDouble() * 26),
        dust);
  }
}

// ------------------------------------------------------------------- aurora

/// Curtains of northern lights over a deep night.
void _aurora(Canvas canvas) {
  final rect = Offset.zero & _sky;
  canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF071A2C), Color(0xFF04101D), Color(0xFF01050B)],
        ).createShader(rect));
  canvas.saveLayer(
      rect,
      Paint()
        ..blendMode = BlendMode.plus
        ..imageFilter = ui.ImageFilter.blur(sigmaX: 5, sigmaY: 9));
  void curtain(double y, double lean, double height, Color low, Color high,
      double strength, double phase) {
    const step = 3.0;
    for (var x = -20.0; x < _sky.width + 20; x += step) {
      final u = x / _sky.width;
      final foot = _sky.height *
          (y +
              lean * u +
              0.07 * math.sin(u * 7 + phase) +
              0.03 * math.sin(u * 17 + phase * 2));
      final h = _sky.height *
          height *
          (0.65 +
              0.35 * math.sin(u * 23 + phase * 3) * math.sin(u * 5 + phase));
      final a = strength *
          (0.45 + 0.55 * math.pow(math.sin(u * 4.2 + phase), 2)) *
          (0.75 + 0.25 * math.sin(u * 90 + phase));
      final r = Rect.fromLTRB(x, foot - h, x + step + 1, foot + h * 0.12);
      canvas.drawRect(
          r,
          Paint()
            ..shader = LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                high.withValues(alpha: 0),
                high.withValues(alpha: a * 0.55),
                low.withValues(alpha: a),
                low.withValues(alpha: 0),
              ],
              stops: const [0, 0.45, 0.88, 1],
            ).createShader(r));
    }
  }

  curtain(0.62, -0.18, 0.55, const Color(0xFF17E0A1), const Color(0xFF6A3BFF),
      0.42, 0.6);
  curtain(0.44, 0.16, 0.42, const Color(0xFF23C9D6), const Color(0xFFB23BFF),
      0.30, 2.4);
  curtain(0.95, -0.10, 0.34, const Color(0xFF0FAF86), const Color(0xFF2C66FF),
      0.22, 4.1);
  canvas.restore();
}
