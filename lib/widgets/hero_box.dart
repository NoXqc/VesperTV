// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../utils/hero_look.dart';
import '../utils/theme_light.dart';

/// What a [HeroBox] is.
enum HeroPart {
  /// A programme later on.
  cell,

  /// One that is on now.
  live,

  /// What the remote is on.
  plate,

  /// The open group, the playing channel in a list.
  open,

  /// The open tab in the bar.
  tab,

  /// The tabs' bar, and a menu hung under it.
  bar,

  /// Behind the preview, cut to its shape.
  frame,

  /// The line around it, over the picture.
  rim,

  /// The playing channel in the guide's channel column: comes in from the
  /// left.
  row,
}

/// The run of a hero's light over what the remote is on ([HeroStage]): [at]
/// seconds into it, 0 = still. One for the app: one box has the remote. The
/// plate's painter follows it by itself.
class HeroRun extends ChangeNotifier {
  HeroRun._();
  static final instance = HeroRun._();

  double _at = 0, travel = 0;
  double get at => _at;
  bool get on => _at > 0;

  /// Seconds since it reached the box; negative = on its way, or still.
  double get since => on ? _at - travel : -1;

  void show(double at) {
    if (at == _at) return;
    _at = at;
    notifyListeners();
  }

  /// How long the box is at it once reached, before the last sparks go.
  static double after(HeroLook look) => switch (look) {
        HeroLook.ink => 1.5,
        HeroLook.armour => 1.15,
        HeroLook.thunder => 1.8,
        HeroLook.rage => 1.75,
      };
}

/// A hero's box as a decoration ([HeroLook.box]'s corners). No padding: text
/// never moves as the remote comes and goes.
class HeroBox extends Decoration {
  HeroBox(this.look, this.part,
      {this.fine = false,
      this.fill,
      this.line,
      this.inset = EdgeInsets.zero,
      this.still = false})
      : light = ThemeLight.percentOf(look.lightKey);

  final HeroLook look;
  final HeroPart part;

  /// A row or a tab: the plate's detail small, clear of a number at the end.
  final bool fine;

  /// In place of its own fill (over the video).
  final Color? fill;

  /// In place of its own outline (Settings > Column lines); clear = none.
  final Color? line;

  /// The box is this much smaller than its place, or bigger when negative.
  final EdgeInsets inset;

  /// A picture of it: never moves.
  final bool still;

  /// This device's Theme brightness when it was made: another one = another
  /// box to paint.
  final int light;

  @override
  EdgeInsetsGeometry get padding =>
      part == HeroPart.frame ? const EdgeInsets.all(1.5) : EdgeInsets.zero;

  Path _shape(Rect r) => part == HeroPart.frame || part == HeroPart.rim
      ? look.frame(r)
      : look.box(r, big: part == HeroPart.bar);

  @override
  Path getClipPath(Rect rect, TextDirection textDirection) =>
      _shape(rect);

  @override
  BoxPainter createBoxPainter([VoidCallback? onChanged]) =>
      _HeroPainter(this, onChanged);

  @override
  bool operator ==(Object other) =>
      other is HeroBox &&
      other.look == look &&
      other.part == part &&
      other.fine == fine &&
      other.fill == fill &&
      other.line == line &&
      other.inset == inset &&
      other.still == still &&
      other.light == light;

  @override
  int get hashCode =>
      Object.hash(look, part, fine, fill, line, inset, still, light);
}

/// Boxes of the same size share one path: a guide shows some forty.
class _Paths {
  static final _made = <(HeroLook, int, double, double), Path>{};

  static Path of(HeroBox box, Size size) {
    final shape = switch (box.part) {
      HeroPart.frame || HeroPart.rim => 2,
      HeroPart.bar => 1,
      _ => 0,
    };
    final key = (box.look, shape, size.width, size.height);
    final kept = _made.remove(key);
    if (kept != null) return _made[key] = kept;
    while (_made.length >= 120) {
      _made.remove(_made.keys.first);
    }
    return _made[key] = box._shape(Offset.zero & size);
  }
}

class _HeroPainter extends BoxPainter {
  _HeroPainter(this.box, VoidCallback? onChanged) : super(onChanged) {
    if (box.part == HeroPart.plate && !box.still && onChanged != null) {
      HeroRun.instance.addListener(onChanged);
      _heard = onChanged;
    }
  }

  final HeroBox box;
  VoidCallback? _heard;

  @override
  void dispose() {
    if (_heard case final heard?) HeroRun.instance.removeListener(heard);
    super.dispose();
  }

  static final _p = Paint();
  static Paint _fill(Color c) => _p
    ..shader = null
    ..style = PaintingStyle.fill
    ..color = c;
  static Paint _stroke(Color c, double w) => _p
    ..shader = null
    ..style = PaintingStyle.stroke
    ..strokeJoin = StrokeJoin.round
    ..strokeCap = StrokeCap.round
    ..strokeWidth = w
    ..color = c;

  @override
  void paint(Canvas canvas, Offset offset, ImageConfiguration configuration) {
    final whole = configuration.size;
    if (whole == null) return;
    final r = box.inset.deflateRect(offset & whole);
    if (r.width < 2 || r.height < 2) return;
    final look = box.look;
    canvas
      ..save()
      ..translate(r.left, r.top);
    final size = r.size;
    final path = _Paths.of(box, size);
    void outline(double alpha, double w) {
      final own = box.line;
      if (own != null && own.a == 0) return;
      canvas.drawPath(
          path, _stroke((own ?? look.line).withValues(alpha: alpha), w));
    }

    switch (box.part) {
      case HeroPart.cell:
        canvas.drawPath(path, _fill(box.fill ?? look.cell));
        outline(.24, .75);
      case HeroPart.live:
        canvas.drawPath(path, _fill(box.fill ?? look.live));
        outline(.75, 1);
      case HeroPart.open:
        canvas.drawPath(path, _fill(box.fill ?? look.live));
        outline(.75, 1);
        final bar = math.min(9.0, size.height / 4);
        canvas.drawRect(Rect.fromLTRB(0, bar, 2.5, size.height - bar),
            _fill(look.rail));
      case HeroPart.row:
        final all = Offset.zero & size;
        canvas.drawRect(
            all,
            Paint()
              ..shader = ui.Gradient.linear(all.centerLeft, all.centerRight,
                  [look.live.withValues(alpha: 0), look.live]));
      case HeroPart.tab:
        final all = Offset.zero & size;
        canvas.drawRect(
            all,
            Paint()
              ..shader = ui.Gradient.linear(
                  all.topCenter, all.bottomCenter, look.tab));
        canvas.drawRect(
            Rect.fromLTRB(0, size.height - 2.5, size.width, size.height),
            _fill(look.rail));
      case HeroPart.bar:
        canvas.drawPath(path, _fill(box.fill ?? look.glass));
        outline(.6, 1);
      case HeroPart.frame:
        canvas.drawPath(path, _fill(const Color(0x66000000)));
      case HeroPart.rim:
        outline(.8, 1.5);
      case HeroPart.plate:
        _plate(canvas, size, path);
    }
    canvas.restore();
  }

  void _plate(Canvas canvas, Size size, Path path) {
    final look = box.look;
    final run = box.still ? null : HeroRun.instance;
    final e = run?.since ?? -1.0;
    final moving = run != null && run.on && e >= -0.12;
    if (moving && look == HeroLook.rage) {
      // It lifts, comes down hard and shakes.
      final lift = Curves.easeOut.transform(((e + .12) / .12).clamp(0.0, 1.0));
      final down = Curves.easeIn.transform((e / .1).clamp(0.0, 1.0));
      final k = 1 + .34 * lift * (1 - down);
      // A wide box grows by as much as a small one, not to the next screen.
      final kx = 1 + (k - 1) * math.min(1, 70 / size.width);
      final shake =
          e < .1 ? 0.0 : math.exp(-(e - .1) * 11) * 3.5 * math.sin((e - .1) * 62);
      canvas
        ..translate(size.width / 2, size.height / 2 + shake)
        ..scale(kx, k)
        ..translate(-size.width / 2, -size.height / 2);
    }
    // The light around it: brighter for a moment when it's reached.
    final flash = moving && e > 0 ? math.exp(-e * 3.4) : 0.0;
    canvas.drawPath(path,
        _stroke(look.halo.withValues(alpha: .34 + .4 * flash), 7 + 2 * flash));
    final all = Offset.zero & size;
    final metal = Paint()
      ..shader = ui.Gradient.linear(
          all.topCenter, all.bottomCenter, look.plate, const [0, .48, 1]);
    if (moving && look == HeroLook.armour && e >= 0 && e < .46) {
      // Three plates close over it, one after the other.
      canvas
        ..drawPath(path, _fill(look.cell.withValues(alpha: 1)))
        ..save()
        ..clipPath(path)
        ..drawPath(_plates(size, e / .46), metal)
        ..restore();
    } else {
      canvas.drawPath(path, metal);
    }
    _detail(canvas, size, path, e, moving);
    canvas.drawPath(path,
        _stroke(look.edge, look == HeroLook.rage ? 1.5 : 1.25));
  }

  /// Armour: where one plate meets the next, clear of a short name.
  static List<double> _seams(double width) =>
      width < 320 ? const [.62, .84] : const [.42, .72];

  static Path _plates(Size size, double g) {
    final path = Path();
    final cuts = [0.0, ..._seams(size.width), 1.0];
    for (var i = 0; i < 3; i++) {
      final v = ((g * .46 - i * .09) / .26).clamp(0.0, 1.0);
      if (v == 0) continue;
      final away = math.pow(1 - v, 3) * (size.height + 13) * (i.isOdd ? 1 : -1);
      final l = size.width * cuts[i], r = size.width * cuts[i + 1];
      path.addPolygon([
        Offset(i == 0 ? l : l + 6.5, away),
        Offset(i == 2 ? r : r + 6.5, away),
        Offset(i == 2 ? r : r - 6.5, away + size.height),
        Offset(i == 0 ? l : l - 6.5, away + size.height),
      ], true);
    }
    return path;
  }

  void _detail(
      Canvas canvas, Size size, Path path, double e, bool moving) {
    final look = box.look;
    final small = box.fine || size.width < 130;
    switch (look) {
      case HeroLook.ink:
        final flooded = moving && e > 0 && e < .86;
        // The web is wiped, then snaps back.
        final z = !moving || e < 0
            ? 1.0
            : e < .86
                ? 0.0
                : math.min(1.0, (e - .86) / .24);
        if (z > 0) {
          final k = z >= 1 ? 1.0 : 1 + 2.2 * math.pow(z - 1, 3) + 1.2 * math.pow(z - 1, 2);
          final r = (small ? 13.0 : math.min(37.0, size.height * 1.02)) * k;
          canvas
            ..save()
            ..clipPath(path)
            ..drawPath(_web(size.width + .5, -.5, r),
                _stroke(look.on, small ? .6 : .85))
            ..restore();
        }
        if (flooded) _flood(canvas, size, path, e);
      case HeroLook.armour:
        if (moving && e >= 0 && e < .46) return;
        final seams = Path();
        // None in a box too narrow for them.
        if (!small) {
          for (final v in _seams(size.width)) {
            seams
              ..moveTo(size.width * v + 6.5, 0)
              ..lineTo(size.width * v - 6.5, size.height);
          }
        }
        canvas.drawPath(
            seams, _stroke(const Color(0xFF7A4710).withValues(alpha: .6), 1.2));
        final rivet = _fill(const Color(0xFF5C3208).withValues(alpha: .6));
        if (size.width > 24) {
          canvas
            ..drawCircle(const Offset(4.5, 4.5), 1.2, rivet)
            ..drawCircle(
                Offset(size.width - 4.5, size.height - 4.5), 1.2, rivet);
        }
      case HeroLook.thunder:
        break;
      case HeroLook.rage:
        canvas
          ..save()
          ..clipPath(path)
          ..drawPath(
              _inside(size, small),
              _stroke(const Color(0xFF1D4A08).withValues(alpha: .85),
                  small ? .8 : 1.2))
          ..restore();
    }
  }

  /// A spider's web in the corner at ([x], [y]), [r] big.
  static Path _web(double x, double y, double r) {
    final path = Path();
    if (r <= .5) return path;
    const angles = [90.0, 113.0, 134.0, 156.0, 180.0];
    const reach = [.86, 1.05, 1.12, 1.2, 1.25];
    Offset at(int i, double q) {
      final a = angles[i] * math.pi / 180;
      return Offset(
          x + math.cos(a) * r * reach[i] * q, y + math.sin(a) * r * reach[i] * q);
    }

    for (var i = 0; i < 5; i++) {
      final end = at(i, 1);
      path
        ..moveTo(x, y)
        ..lineTo(end.dx, end.dy);
    }
    for (final q in const [.3, .52, .74, .95]) {
      for (var i = 0; i < 4; i++) {
        final m = at(i, q), n = at(i + 1, q);
        path
          ..moveTo(m.dx, m.dy)
          ..quadraticBezierTo((m.dx + n.dx) / 2 * .84 + x * .16,
              (m.dy + n.dy) / 2 * .84 + y * .16, n.dx, n.dy);
      }
    }
    return path;
  }

  /// Ink runs over the box from the left and off it again: the words are as
  /// black as it is.
  void _flood(Canvas canvas, Size size, Path path, double e) {
    final came = Curves.easeInOut.transform((e / .36).clamp(0.0, 1.0));
    final gone = Curves.easeInOut.transform(((e - .42) / .44).clamp(0.0, 1.0));
    final head = _front(size, came, e, 0), tail = _front(size, gone, e, 40);
    final ink = Path()..moveTo(head.first.dx, head.first.dy);
    void along(List<Offset> pts) {
      for (var i = 1; i < pts.length; i++) {
        final a = pts[i - 1], b = pts[i];
        ink.quadraticBezierTo(
            a.dx, a.dy, (a.dx + b.dx) / 2, (a.dy + b.dy) / 2);
      }
      ink.lineTo(pts.last.dx, pts.last.dy);
    }

    along(head);
    final back = tail.reversed.toList();
    ink.lineTo(back.first.dx, back.first.dy);
    along(back);
    ink.close();
    canvas
      ..save()
      ..clipPath(path)
      ..drawPath(ink, _fill(const Color(0xFF050507)))
      ..drawPath(ink, _stroke(const Color(0xFFB9BFDC), 1.1))
      ..restore();
  }

  static List<Offset> _front(Size size, double g, double t, int seed) {
    const n = 8;
    final x = -24 + g * (size.width + 60);
    return [
      for (var i = 0; i <= n; i++)
        Offset(
            x -
                13 +
                29 * math.sin(math.pi * g) * (heroNoise(i + 4 + seed) - .35) +
                3.5 * math.sin(i * 1.9 + t * 9),
            size.height * i / n)
    ];
  }

  /// Cracks from where it was hit, at its right edge.
  static Path _inside(Size size, bool small) {
    final path = Path();
    final k = small ? .42 : math.min(1.0, size.height / 34);
    for (var i = 0; i < 6; i++) {
      heroCrack(
          path,
          Offset(size.width, size.height * .6),
          2.05 + i * .42,
          ((i.isOdd ? 31.0 : 48.0) + heroNoise(i + 64) * 11) * k,
          640 + i * 17,
          k);
    }
    return path;
  }
}

/// The same "chance" every time.
double heroNoise(num n) {
  final v = math.sin(n * 127.1 + 11.7) * 43758.5453;
  return v - v.floorToDouble();
}

/// One crack, [length] long from [from] towards [angle]: a crooked line that
/// can fork.
void heroCrack(Path path, Offset from, double angle, double length, int seed,
    [double k = 1]) {
  var at = from;
  final points = <Offset>[at];
  for (var i = 0, s = 0.0; s < length; i++) {
    final n =
        math.min(length - s + .1, (4.5 + heroNoise(seed + i * 3) * 8) * k);
    final v = angle + (heroNoise(seed + i * 7 + 1) - .5) * 1.5;
    at += Offset(math.cos(v) * n, math.sin(v) * n);
    s += n;
    points.add(at);
    if (i == 1 && length > 23) {
      heroCrack(path, at, angle + (heroNoise(seed + 5) > .5 ? .8 : -.8),
          (length - s) * .55, seed + 40, k);
    }
  }
  path.addPolygon(points, false);
}

/// The line of the time now over the guide, with a head of its own.
class HeroNow extends CustomPainter {
  const HeroNow(this.look);
  final HeroLook look;

  @override
  void paint(Canvas canvas, Size size) {
    final x = size.width / 2;
    final paint = Paint()..color = look.now;
    canvas.drawRect(Rect.fromLTRB(x - .75, 0, x + .75, size.height), paint);
    if (look == HeroLook.ink) {
      canvas.drawCircle(Offset(x, 2.5), 3, paint);
    } else {
      canvas.drawPath(
          Path()
            ..addPolygon(
                [Offset(x - 4.5, 0), Offset(x + 4.5, 0), Offset(x, 6.5)], true),
          paint);
    }
  }

  @override
  bool shouldRepaint(HeroNow old) => old.look != look;
}

/// The line under the page's top part, in each hero's own hand: ink drips
/// from it, armour has it stepped and riveted, thunder waves, rock cracks.
class HeroTrim extends CustomPainter {
  HeroTrim(this.look);
  final HeroLook look;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    if (w < 40) return;
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = look.line.withValues(alpha: .8);
    final path = Path();
    switch (look) {
      case HeroLook.ink:
        canvas.drawLine(Offset.zero, Offset(w, 0), line);
        var x = 15.0;
        for (var i = 1; x < w - 10; i++) {
          final l = 2.5 + math.pow(heroNoise(i + 50), 2) * 11;
          final r = 1.25 + heroNoise(i + 90) * 1.25;
          path
            ..moveTo(x - r * 2.4, 0)
            ..quadraticBezierTo(x - r, 0, x - r, l * .6)
            ..lineTo(x - r, l)
            ..arcToPoint(Offset(x + r, l),
                radius: Radius.circular(r), clockwise: false)
            ..lineTo(x + r, l * .6)
            ..quadraticBezierTo(x + r, 0, x + r * 2.4, 0)
            ..close();
          x += 17 + heroNoise(i) * 48;
        }
        canvas.drawPath(path, Paint()..color = look.line);
      case HeroLook.armour:
        final a = math.min(235.0, w * .3), b = w - math.min(210.0, w * .25);
        canvas.drawPath(
            path
              ..moveTo(0, -2)
              ..lineTo(a, -2)
              ..lineTo(a + 4, 2)
              ..lineTo(b, 2)
              ..lineTo(b + 4, -2)
              ..lineTo(w, -2),
            line);
        final rivet = Paint()..color = look.rail;
        for (var x = 30.0; x < w; x += 116) {
          canvas.drawCircle(Offset(x, 0), 1.75, rivet);
        }
      case HeroLook.thunder:
        for (final from in const [0.0, math.pi]) {
          path.moveTo(0, 2.5 * math.sin(from));
          for (var x = 0.0; x <= w; x += 3) {
            path.lineTo(x, 2.5 * math.sin(x / 14 * math.pi + from));
          }
        }
        canvas.drawPath(path, line);
      case HeroLook.rage:
        path.moveTo(0, 0);
        var x = 0.0;
        for (var i = 1; x < w; i++) {
          x = math.min(w, x + 7 + heroNoise(i) * 22);
          final y = (heroNoise(i + 70) - .5) * 5.5;
          path.lineTo(x, y);
          if (heroNoise(i + 31) > .72 && x < w - 20) {
            final up = heroNoise(i + 9) > .5 ? 1 : -1;
            path
              ..lineTo(x + 4.5 + heroNoise(i) * 4.5,
                  y + up * (4 + heroNoise(i + 2) * 5))
              ..moveTo(x, y);
          }
        }
        canvas.drawPath(path, line);
    }
  }

  @override
  bool shouldRepaint(HeroTrim old) => old.look != look;
}
