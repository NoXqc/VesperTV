// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

/// What Dunes (utils/dunes.dart) draws: its ground, the slab of sand
/// under what the remote is on, the gust that takes the slab's loose end, the
/// dune's crest under the open tab and the mouth in the empty preview.
///
/// Sizes in the drawing code are the demo's: two to a logical pixel, a TV's
/// own at 1080p.
library;

import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../services/startup_jobs.dart';
import '../utils/refined_finish.dart' show GlassBlur;
import '../utils/dunes.dart';
import '../utils/theme_light.dart';

/// The desert under a page: one picture. [moons]: the guide with its preview,
/// whose moons (or black sun) sit in the free corner at the top right.
class DunesBackdrop extends StatelessWidget {
  const DunesBackdrop(this.look,
      {super.key, this.moons = false, this.dim = 0});
  final DunesLook look;
  final bool moons;

  /// How much black over it (Settings pages: small text all over). Part of
  /// drawing the picture, not a layer of its own.
  final double dim;

  @override
  Widget build(BuildContext context) {
    final light = ThemeLight.filter(look.lightKey, dim: dim);
    return ColoredBox(
      color: Colors.black,
      child: Image.asset(
        moons ? look.ground : look.calm,
        fit: BoxFit.cover,
        width: double.infinity,
        height: double.infinity,
        filterQuality: FilterQuality.low,
        gaplessPlayback: true,
        excludeFromSemantics: true,
        color: light?.color,
        colorBlendMode: light?.mode,
      ),
    );
  }
}

/// The sand pictures: only the chosen one is in memory (1.4 MB), outside the
/// image cache, which a guide full of logos empties.
class DunesSand {
  DunesSand._();

  static ui.Image? _image;
  static String? _have, _asked;
  static final _changes = _Changes();

  /// The picture of [look], or null while it loads (a flat block then).
  static ui.Image? of(DunesLook look) {
    if (_asked != look.sand) {
      _asked = look.sand;
      unawaited(_load(look.sand));
    }
    return _have == look.sand ? _image : null;
  }

  static Future<void> _load(String name) async {
    try {
      final data = await rootBundle.load('assets/dunes/sand_$name.jpg');
      final codec = await ui.instantiateImageCodec(data.buffer
          .asUint8List(data.offsetInBytes, data.lengthInBytes));
      final image = (await codec.getNextFrame()).image;
      codec.dispose();
      if (_asked != name) {
        image.dispose();
        return;
      }
      _image?.dispose();
      _image = image;
      _have = name;
      _changes.tell();
    } catch (e) {
      debugPrint('Dunes: no sand ($e)');
    }
  }
}

class _Changes extends ChangeNotifier {
  void tell() => notifyListeners();
}

/// The gust: [at] seconds into it, 0 = calm. One for the app: one box has
/// the remote. The grains in the air and the mouth follow it frame by frame;
/// the slab only asks [blowing].
class DunesWind extends ChangeNotifier {
  DunesWind._();
  static final instance = DunesWind._();

  /// How long a gust lasts, in seconds.
  static const length = 3.0;

  /// Its loose grains are in the air: the slab leaves them out.
  final blowing = ValueNotifier<bool>(false);

  double _at = 0;
  double get at => _at;

  void _show(double at) {
    if (at == _at) return;
    _at = at;
    blowing.value = at > 0;
    notifyListeners();
  }
}

/// The loose grains of a slab this high whose end is this wide, from where
/// the end begins. The same ones each time.
class _Grains {
  _Grains._(double tail, double h) {
    final rnd = math.Random(4);
    final xs = <double>[], ys = <double>[], ss = <double>[], ts = <double>[];
    final own = <double>[];
    final lie = <int, List<double>>{};
    for (var i = 0; i < tail * h * .24; i++) {
      final t = math.pow(rnd.nextDouble(), 1.35).toDouble();
      if (rnd.nextDouble() >= math.pow(1 - t, 1.25)) continue;
      final s = const [2.0, 2.0, 3.0, 3.0, 4.0][rnd.nextInt(5)] * (1 - .35 * t);
      final x = -3 + tail * t, y = s / 2 + rnd.nextDouble() * (h - s);
      final a = rnd.nextDouble(), b = rnd.nextDouble(), c = rnd.nextDouble();
      // Some never leave: the block keeps its end in the wind.
      if (t < .30 && a < .55) {
        (lie[(s * 2).round()] ??= [])
          ..add(x)
          ..add(y);
        continue;
      }
      xs.add(x);
      ys.add(y);
      ss.add(s);
      ts.add(t);
      own
        ..add(a)
        ..add(b)
        ..add(c);
    }
    n = xs.length;
    x = Float32List.fromList(xs);
    y = Float32List.fromList(ys);
    s = Float32List.fromList(ss);
    t = Float32List.fromList(ts);
    abc = Float32List.fromList(own);
    staying = {
      for (final e in lie.entries) e.key: Float32List.fromList(e.value)
    };
    final still = <int, List<double>>{};
    for (var i = 0; i < n; i++) {
      (still[(s[i] * 2).round()] ??= [])
        ..add(x[i])
        ..add(y[i]);
    }
    loose = {
      for (final e in still.entries) e.key: Float32List.fromList(e.value)
    };
  }

  late final int n;

  /// The loose ones: place, size, how far out (0-1), three numbers of their
  /// own for the flight.
  late final Float32List x, y, s, t, abc;

  /// By twice their size, ready to draw: those that never leave, and the
  /// loose ones where they lie.
  late final Map<int, Float32List> staying, loose;

  static final _made = <(int, int), _Grains>{};

  static _Grains of(double tail, double h) {
    final key = (tail.round(), h.round());
    final found = _made.remove(key);
    // Newest last; a guide has a handful of widths.
    if (found != null) return _made[key] = found;
    if (_made.length >= 24) _made.remove(_made.keys.first);
    return _made[key] = _Grains._(key.$1.toDouble(), key.$2.toDouble());
  }
}

/// A box as a slab of rippled sand, its right end already loose. No padding
/// and no border: text keeps its place as focus comes and goes.
class SandDecoration extends Decoration {
  const SandDecoration(this.look, {this.maxTail = 75});
  final DunesLook look;

  /// The widest the loose end gets.
  final double maxTail;

  /// How much of a box this wide is loose.
  double tailOf(double width) => math.min(maxTail, width * .26);

  /// The room text leaves at the right: it may run over the first grains.
  double clearOf(double width) => math.max(0, tailOf(width) - 7);

  @override
  BoxPainter createBoxPainter([VoidCallback? onChanged]) =>
      _SandPainter(this, onChanged);

  @override
  Path getClipPath(Rect rect, TextDirection textDirection) =>
      Path()..addRect(rect);

  @override
  bool operator ==(Object other) =>
      other is SandDecoration &&
      other.look == look &&
      other.maxTail == maxTail;

  @override
  int get hashCode => Object.hash(look, maxTail);
}

class _SandPainter extends BoxPainter {
  _SandPainter(this.sand, super.onChanged) {
    if (onChanged case final changed?) {
      DunesSand._changes.addListener(changed);
      DunesWind.instance.blowing.addListener(changed);
    }
  }
  final SandDecoration sand;

  @override
  void dispose() {
    if (onChanged case final changed?) {
      DunesSand._changes.removeListener(changed);
      DunesWind.instance.blowing.removeListener(changed);
    }
    super.dispose();
  }

  @override
  void paint(Canvas canvas, Offset offset, ImageConfiguration configuration) {
    final size = configuration.size;
    if (size == null || size.isEmpty) return;
    final tail = sand.tailOf(size.width);
    final solid = size.width - tail;
    final box = Rect.fromLTWH(offset.dx, offset.dy, solid, size.height);
    final picture = DunesSand.of(sand.look);
    final paint = Paint()..color = sand.look.grain;
    if (picture == null) {
      canvas.drawRect(box, paint);
    } else {
      // Two of its pixels to one of ours, stretched only past its edges.
      final k = math.min(
          2.0,
          math.min(picture.width / math.max(1, solid),
              picture.height / size.height));
      canvas.drawImageRect(
          picture,
          Rect.fromLTWH(0, 0, solid * k, size.height * k),
          box,
          Paint()..filterQuality = FilterQuality.low);
    }
    final grains = _Grains.of(tail * 2, size.height * 2);
    canvas.save();
    canvas.translate(offset.dx + solid, offset.dy);
    canvas.scale(.5);
    paint.strokeCap = StrokeCap.square;
    void lie(Map<int, Float32List> some) => some.forEach((s, at) =>
        canvas.drawRawPoints(
            ui.PointMode.points, at, paint..strokeWidth = s / 2));
    lie(grains.staying);
    if (!DunesWind.instance.blowing.value) lie(grains.loose);
    canvas.restore();
  }
}

/// The gust over the TV home: [rest] after the remote last moved, then every
/// [gap], what the remote is on loses its loose grains to the wind and fills
/// up again.
///
/// Nothing moves while the remote does: a press ends the gust in its own
/// frame. None under another page, over Multiview, with animations off or in
/// the first [afterStart] of a launch. Between gusts only a Timer waits.
///
/// On top of the page, no parent of it: turning the look on or off doesn't
/// build the page again.
class DunesGust extends StatefulWidget {
  const DunesGust(this.look, {super.key, this.on = true, this.calm = false});
  final DunesLook look;

  /// False over full-screen video and with the Quiet focus style.
  final bool on;

  /// 30 steady frames a second instead of 60: a channel plays, and each frame
  /// is drawn beside its picture.
  final bool calm;

  static const rest = Duration(milliseconds: 500);
  static const gap = Duration(seconds: 15);

  /// A button is down and has not come up: not in the middle of a hold.
  static const held = Duration(milliseconds: 1500);

  /// As `FilamentStage.afterStart`.
  static const afterStart = Duration(seconds: 10);

  @override
  State<DunesGust> createState() => _DunesGustState();
}

class _DunesGustState extends State<DunesGust>
    with SingleTickerProviderStateMixin {
  final _wind = DunesWind.instance;
  late final Ticker _ticker = createTicker(_tick);
  Timer? _next, _steps, _early;
  FocusNode? _last;
  _Slab? _slab;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_onFocus);
    HardwareKeyboard.instance.addHandler(_onKey);
    _early = Timer(DunesGust.afterStart, () {
      _early = null;
      if (widget.on && StartupJobs.launching && !_ticker.isActive) {
        _arm(DunesGust.rest);
      }
    });
    if (widget.on) _arm(DunesGust.rest);
  }

  @override
  void didUpdateWidget(DunesGust old) {
    super.didUpdateWidget(old);
    if (old.look != widget.look || (old.on && !widget.on)) {
      // Not while the page is being built: the slab listens.
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (mounted) _still();
      });
    }
    if (old.on == widget.on) return;
    if (widget.on) {
      _arm(DunesGust.rest);
    } else {
      _next?.cancel();
    }
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_onFocus);
    HardwareKeyboard.instance.removeHandler(_onKey);
    _next?.cancel();
    _early?.cancel();
    _steps?.cancel();
    _ticker.dispose();
    // The page may outlive this (the look was turned off): its slab, if any,
    // is told after the frame.
    if (_wind.at > 0) {
      SchedulerBinding.instance.addPostFrameCallback((_) => _wind._show(0));
    }
    super.dispose();
  }

  void _onFocus() {
    final node = FocusManager.instance.primaryFocus;
    if (identical(node, _last)) return;
    _last = node;
    if (!widget.on) return;
    _still();
    _arm(DunesGust.rest);
  }

  /// Any press: in a long programme the guide moves without the focus.
  bool _onKey(KeyEvent event) {
    if (widget.on) {
      _still();
      _arm(event is KeyUpEvent ? DunesGust.rest : DunesGust.held);
    }
    return false;
  }

  void _tick(Duration elapsed) {
    final at = elapsed.inMicroseconds / 1e6;
    final slab = _slab;
    if (at >= DunesWind.length ||
        slab == null ||
        !slab.box.attached ||
        _placeOf(slab.box) != slab.at) {
      _still();
    } else {
      _wind._show(math.max(at, 0.001));
    }
  }

  void _still() {
    _steps?.cancel();
    _steps = null;
    if (_ticker.isActive) _ticker.stop();
    _slab = null;
    _wind._show(0);
  }

  void _blow(_Slab slab) {
    _slab = slab;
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
      if (shown && _slab == null) {
        if (_find() case final slab?) _blow(slab);
      }
      _arm(DunesGust.gap);
    });
  }

  /// Where [box] is in here.
  Rect? _placeOf(RenderBox box) {
    final here = context.findRenderObject();
    if (here is! RenderBox || !here.attached || !here.hasSize) return null;
    return here.globalToLocal(box.localToGlobal(Offset.zero)) & box.size;
  }

  /// The slab under the remote, all of it in sight.
  _Slab? _find() {
    final c = FocusManager.instance.primaryFocus?.context;
    if (c is! Element || !c.mounted) return null;
    final box = _sandAt(c);
    if (box == null || !box.attached || !box.hasSize) return null;
    final at = _placeOf(box);
    if (at == null) return null;
    final sand = box.decoration as SandDecoration;
    // Its loose end is in sight: a list may show the box in part.
    var end = Rect.fromLTRB(
        at.right - sand.tailOf(at.width), at.top, at.right, at.bottom);
    for (var s = c.findAncestorStateOfType<ScrollableState>();
        s != null;
        s = s.context.findAncestorStateOfType<ScrollableState>()) {
      final view = s.context.findRenderObject();
      if (view is! RenderBox || !view.hasSize) continue;
      final seen = end.intersect(_placeOf(view) ?? end);
      if (seen.height < end.height - 2 || seen.width < end.width * .7) {
        return null;
      }
      end = seen;
    }
    return _Slab(box, at, sand);
  }

  /// The sand the focused widget [c] stands on: around it (a group's row) or
  /// inside it (a programme).
  static RenderDecoratedBox? _sandAt(Element c) {
    RenderDecoratedBox? found;
    bool sand(Element e) {
      if (e is! RenderObjectElement) return false;
      final box = e.renderObject;
      if (box is! RenderDecoratedBox || box.decoration is! SandDecoration) {
        return false;
      }
      found = box;
      return true;
    }

    var left = 24;
    c.visitAncestorElements((e) => !sand(e) && --left > 0);
    if (found != null) return found;
    var seen = 0;
    void down(Element e) {
      if (found != null || ++seen > 120 || sand(e)) return;
      e.visitChildElements(down);
    }

    down(c);
    return found;
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: RepaintBoundary(
          child: CustomPaint(
            key: const ValueKey('dunes-gust'),
            size: Size.infinite,
            painter: _BlowPainter(this, _wind),
          ),
        ),
      );
}

class _Slab {
  _Slab(this.box, this.at, this.sand);
  final RenderDecoratedBox box;
  final Rect at;
  final SandDecoration sand;
}

/// The loose grains: where they lie, then the gust takes them, the far end
/// first, and new ones run out of the block to fill the place.
class _BlowPainter extends CustomPainter {
  _BlowPainter(this.state, this.wind) : super(repaint: wind);
  final _DunesGustState state;
  final DunesWind wind;

  static const _levels = 5, _sizes = 9;

  // Kept between frames: no garbage while it blows.
  static Float32List _px = Float32List(0),
      _py = Float32List(0),
      _points = Float32List(0);
  static Uint8List _of = Uint8List(0);

  @override
  void paint(Canvas canvas, Size size) {
    final slab = state._slab;
    final now = wind.at;
    if (slab == null || now <= 0) return;
    final tail = slab.sand.tailOf(slab.at.width);
    final g = _Grains.of(tail * 2, slab.at.height * 2);
    if (_of.length < g.n * 2) {
      _px = Float32List(g.n * 2);
      _py = Float32List(g.n * 2);
      _of = Uint8List(g.n * 2);
      _points = Float32List(g.n * 4);
    }
    // By brightness and size: a few dozen draws, however many grains.
    // Brightness 0 = lying still, in the block's own colour.
    final count = Uint32List((_levels + 1) * _sizes);
    var n = 0;
    void put(double x, double y, double s, double a, {bool still = false}) {
      final level = still ? 0 : math.min((a * _levels).ceil(), _levels);
      if (!still && level <= 0) return;
      final k = level * _sizes + (s * 2).round().clamp(0, _sizes - 1);
      _px[n] = x;
      _py[n] = y;
      _of[n++] = k;
      count[k]++;
    }

    for (var i = 0; i < g.n; i++) {
      final x = g.x[i], y = g.y[i], s = g.s[i], t = g.t[i];
      final a = g.abc[i * 3], b = g.abc[i * 3 + 1], c = g.abc[i * 3 + 2];
      // The far end goes first.
      final v = (now - (1 - t) * .75 - a * .35) / (.9 + b * .7);
      if (v <= 0) {
        put(x, y, s, 1, still: true);
        continue;
      }
      if (v < 1) {
        final e = v * v * (1.6 - .6 * v);
        put(
            x + (120 + 330 * c) * e,
            y - (14 + 60 * b) * e + math.sin(v * 7 + a * 6) * 5 * v,
            s * (1 - .3 * v),
            1 - v * v);
      }
      final u = ((now - 1.75 - t * .55 - b * .25) / .45).clamp(0.0, 1.0);
      if (u > 0) {
        put(x - 26 * (1 - Curves.easeOut.transform(u)), y, s, u,
            still: u >= 1);
      }
    }
    // One run of points per draw.
    final from = Uint32List(count.length);
    for (var k = 1; k < count.length; k++) {
      from[k] = from[k - 1] + count[k - 1];
    }
    final next = Uint32List.fromList(from);
    for (var i = 0; i < n; i++) {
      final p = next[_of[i]]++ * 2;
      _points[p] = _px[i];
      _points[p + 1] = _py[i];
    }
    final look = slab.sand.look;
    final paint = Paint()..strokeCap = StrokeCap.square;
    canvas.translate(slab.at.right - tail, slab.at.top);
    canvas.scale(.5);
    for (var k = 0; k < count.length; k++) {
      if (count[k] == 0) continue;
      final level = k ~/ _sizes;
      canvas.drawRawPoints(
          ui.PointMode.points,
          Float32List.sublistView(
              _points, from[k] * 2, (from[k] + count[k]) * 2),
          paint
            ..strokeWidth = (k % _sizes) / 2
            ..color = level == 0
                ? look.grain
                : look.flying.withValues(alpha: level / _levels));
    }
  }

  @override
  bool shouldRepaint(_BlowPainter old) => old.state != state;
}

/// The dune's crest under the open tab.
class DunesCrest extends CustomPainter {
  const DunesCrest(this.color, {this.drop = 0});

  /// Null = none.
  final Color? color;

  /// How far under the painted box it stands.
  final double drop;

  @override
  void paint(Canvas canvas, Size size) {
    if (color == null) return;
    canvas.scale(.5);
    final x = size.width - 31, y = (size.height + drop) * 2 - 10;
    canvas.drawPath(
        Path()
          ..moveTo(x + 1, y + 9)
          ..cubicTo(x + 16, y + 8, x + 27, y + 5, x + 35, y + 1.5)
          ..cubicTo(x + 41, y + 5, x + 48, y + 8, x + 57, y + 9),
        Paint()
          ..color = color!
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.4);
  }

  @override
  bool shouldRepaint(DunesCrest old) =>
      old.color != color || old.drop != drop;
}

/// The mouth in the empty preview: rings of teeth, one breath a gust.
class DunesMouth extends StatelessWidget {
  const DunesMouth(this.look, {super.key, this.size = 107});
  final DunesLook look;
  final double size;

  @override
  Widget build(BuildContext context) => RepaintBoundary(
        child: CustomPaint(
            size: Size.square(size),
            painter: _MouthPainter(look, DunesWind.instance)),
      );
}

class _MouthPainter extends CustomPainter {
  _MouthPainter(this.look, this.wind) : super(repaint: wind);
  final DunesLook look;
  final DunesWind wind;

  static const _teeth = [
    (46, 99.0, 50.0, .95),
    (36, 76.0, 34.0, .55),
    (28, 54.0, 22.0, .30),
  ];
  static final _rings = <(int, Color), ui.Image>{};

  /// A ring of teeth, drawn once into a picture.
  ui.Image _ring(int i) => _rings[(i, look.tooth)] ??= () {
        final (n, r0, r1, a) = _teeth[i];
        final rnd = math.Random(i + 3);
        final path = Path();
        Offset p(double angle, double r) => Offset(
            214 + 2 * r * math.cos(angle), 214 + 2 * r * math.sin(angle));
        for (var k = 0; k < n; k++) {
          final at = 2 * math.pi * (k + .5 * (i % 2)) / n;
          final w = math.pi / n * .74, tip = r1 + rnd.nextDouble() * 13 - 7;
          path.addPolygon([p(at - w, r0), p(at, tip), p(at + w, r0)], true);
        }
        final recorder = ui.PictureRecorder();
        Canvas(recorder)
            .drawPath(path, Paint()..color = look.tooth.withValues(alpha: a));
        final picture = recorder.endRecording();
        final image = picture.toImageSync(428, 428);
        picture.dispose();
        return image;
      }();

  @override
  void paint(Canvas canvas, Size size) {
    final x = wind.at / DunesWind.length;
    final q = Paint()..filterQuality = FilterQuality.medium;
    canvas.scale(size.width / 214);
    canvas.translate(107, 107);
    for (var i = 2; i >= 0; i--) {
      // In and out again, the inner rings a little later.
      final e = math.sin(((x - i * .08) / .84).clamp(0.0, 1.0) * math.pi);
      canvas.save();
      canvas.rotate(e * (.05 + .05 * i) * (i.isOdd ? -1 : 1));
      canvas.scale(.5 * (1 - e * (.05 + .06 * i)));
      canvas.drawImage(_ring(i), const Offset(-214, -214), q);
      canvas.restore();
    }
    canvas.drawCircle(
        Offset.zero,
        102,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.7
          ..color = look.gum);
  }

  @override
  bool shouldRepaint(_MouthPainter old) => old.look != look;
}
