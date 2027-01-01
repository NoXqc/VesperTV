// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/perf_diagnostics.dart';
import '../services/startup_jobs.dart';
import '../utils/refined_finish.dart' show GlassBlur;
import '../utils/theme_light.dart';
import '../utils/vesper_sky.dart';
import 'filament_light.dart' show FilamentStage;

/// How much of the light stays at a point of the page (0..1 both ways):
/// where words lie over it, it steps back.
typedef HoleVeil = double Function(double x, double y);

double _ease(double a, double b, double v) {
  final t = ((v - a) / (b - a)).clamp(0.0, 1.0);
  return t * t * (3 - 2 * t);
}

/// The Timeline guide with its preview above it: the programme's details left
/// of the hole, the hours and the rows over its lower half (owner,
/// 2026-12-30: "expand a bit into the guide while keeping it visible").
double holeGuideVeil(double x, double y) =>
    (1 - 0.40 * _ease(0.46, 0.58, y)) *
    (1 - 0.35 * _ease(0.47, 0.26, x) * _ease(0.36, 0.44, y)) *
    (1 -
        0.55 *
            _ease(0.62, 0.50, x) *
            _ease(0.12, 0.16, y) *
            _ease(0.47, 0.40, y));

/// Any other page: posters, lists and small words all over it.
double holePageVeil(double x, double y) => 0.5;

/// Cosmos' black hole. The picture is one we rendered (tools/black_hole);
/// here its gas is set moving: a mesh over it that knows, at each point,
/// where the gas there was a little earlier and later on its way round the
/// hole, and how near it is. Two copies of the picture, one fading in as the
/// other fades out, and stars of its own behind it.
class BlackHole {
  BlackHole(this.picture, ByteData d)
      : width = d.getInt32(0, Endian.little).toDouble(),
        height = d.getInt32(4, Endian.little).toDouble(),
        _cols = d.getInt32(8, Endian.little),
        _rows = d.getInt32(12, Endian.little),
        _keys = d.getInt32(16, Endian.little) {
    final n = _cols * _rows;
    var at = 24;
    _ways = Float32List(n * _keys * 2);
    for (var i = 0; i < _ways.length; i++, at += 2) {
      _ways[i] = d.getInt16(at, Endian.little) / 16;
    }
    _near = Float32List(n);
    for (var i = 0; i < n; i++, at++) {
      _near[i] = d.getInt8(at) / 127;
    }
    _stars = Float32List(d.getInt32(20, Endian.little) * 4);
    for (var i = 0; i < _stars.length; i++, at += 4) {
      _stars[i] = d.getFloat32(at, Endian.little);
    }
    _index = Uint16List((_cols - 1) * (_rows - 1) * 6);
    var k = 0;
    for (var r = 0; r < _rows - 1; r++) {
      for (var c = 0; c < _cols - 1; c++) {
        final a = r * _cols + c;
        _index[k++] = a;
        _index[k++] = a + 1;
        _index[k++] = a + _cols;
        _index[k++] = a + 1;
        _index[k++] = a + _cols + 1;
        _index[k++] = a + _cols;
      }
    }
    _xy = Float32List(n * 2);
    _late = Float32List(n);
    // Neighbours turn over at different moments: no beat to be seen.
    final rnd = math.Random(4);
    final waves = [
      for (var i = 0; i < 5; i++)
        (
          rnd.nextDouble() * 9 + 2,
          rnd.nextDouble() * 7 + 2,
          rnd.nextDouble() * 6
        )
    ];
    for (var i = 0; i < n; i++) {
      final x = (i % _cols) / (_cols - 1), y = (i ~/ _cols) / (_rows - 1);
      _xy[2 * i] = x * width;
      _xy[2 * i + 1] = y * height;
      var s = 0.0;
      for (final (a, b, c) in waves) {
        s += math.sin(a * x + b * y + c);
      }
      _late[i] = s * 0.11;
    }
    _uv = Float32List(n * 2);
    _lights = Int32List(n);
    _veil = Float32List(n);
  }

  final ui.Image picture;

  /// The picture's size: the 1920 x 1080 it is made for and a margin, so
  /// that the view can drift.
  final double width, height;
  final int _cols, _rows, _keys;
  late final Float32List _ways, _near, _late, _stars, _xy, _uv, _veil;
  late final Uint16List _index;
  late final Int32List _lights;

  /// What [_veil] was worked out for.
  (Size, HoleVeil?, double)? _veilFor;

  /// Where the hole is, of 1920 x 1080.
  static const heart = Offset(0.785, 0.425);

  /// How long one copy travels before the other has taken over.
  static const span = 8.0;

  static Future<BlackHole>? _loading;
  static BlackHole? _held;
  static int _users = 0;
  static Timer? _drop;

  /// The one there is, or its loading; [release] when done with it. The
  /// picture (9 MB) goes a little after the last page with it.
  static Future<BlackHole> hold() {
    _users++;
    _drop?.cancel();
    return _loading ??= () async {
      final bytes = await rootBundle.load('assets/black_hole/ways.bin');
      final codec = await ui.instantiateImageCodecFromBuffer(
          await rootBundle.loadBuffer('assets/black_hole/gas.webp'));
      final picture = (await codec.getNextFrame()).image;
      codec.dispose();
      return _held = BlackHole(picture, bytes);
    }();
  }

  static BlackHole? get held => _held;

  static void release() {
    if (--_users > 0) return;
    _drop?.cancel();
    _drop = Timer(const Duration(seconds: 6), () {
      if (_users > 0) return;
      _held?.picture.dispose();
      _held = null;
      _loading = null;
    });
  }

  /// The view's own slow drift, at [seconds]: aside, up, and in.
  static (double, double, double) _view(double seconds) {
    final w = 2 * math.pi * seconds / 48;
    return (math.sin(w), math.sin(w * 2 + 0.8) * 0.6, 0.5 - 0.5 * math.cos(w));
  }

  /// The height the picture is made for: the line under the guide's hours,
  /// with the tabs along the top.
  static const hoursLine = 0.528;

  /// Fills [size] with the moment [seconds]. The picture covers a page of
  /// any shape, the hole kept in it. [hours]: where that line is on this
  /// page; the gas goes up or down with it ([veil] too), so that the bright
  /// part is always just above the hours.
  void paint(Canvas canvas, Size size,
      {required double seconds, HoleVeil? veil, double hours = hoursLine}) {
    final (sx, sy, sz) = _view(seconds);
    final scale = math.max(size.width / 1920, size.height / 1080);
    double place(double room, double whole, double at) =>
        (room / 2 - whole * scale * at).clamp(room - whole * scale, 0.0);
    final left = place(size.width, 1920, heart.dx);
    final top = place(size.height, 1080, heart.dy);
    final mx = (width - 1920) / 2, my = (height - 1080) / 2;
    final hx = 1920 * heart.dx + mx, hy = 1080 * heart.dy + my;
    final up = (hoursLine - hours).clamp(-0.1, 0.16) * 1080;
    // A little bigger when it has to reach further down or up.
    final zoom = [
      1.0,
      (1080 * (1 - heart.dy) + up) / (height - hy),
      (1080 * heart.dy - up) / hy,
    ].reduce(math.max);
    double light(double x, double y) =>
        veil?.call(
            ((x - hx) * zoom + hx - mx) * scale / size.width +
                left / size.width,
            (((y - hy) * zoom + hy - my) * scale + top) / size.height) ??
        1;
    if ((size, veil, up) != _veilFor) {
      _veilFor = (size, veil, up);
      for (var i = 0; i < _veil.length; i++) {
        _veil[i] = light(_xy[2 * i], _xy[2 * i + 1]);
      }
    }
    canvas
      ..save()
      ..clipRect(Offset.zero & size)
      ..translate(left, top)
      ..scale(scale)
      ..translate(-mx, -my)
      ..translate(hx, hy - up)
      ..scale(zoom * (1 + 0.035 * sz))
      ..translate(-hx, -hy);
    // A small picture of it (Settings): not a few pixels out of many.
    final sampling = scale < 0.45 ? FilterQuality.medium : FilterQuality.low;
    _copy(canvas, seconds, false, sx * 15, sy * 8, sampling);
    _copy(canvas, seconds, true, sx * 15, sy * 8, sampling);
    // The stars, far behind: the other way than the gas in front.
    final star = Paint();
    for (var i = 0; i < _stars.length; i += 4) {
      final s = _stars[i + 2];
      final x = _stars[i] - sx * 9, y = _stars[i + 1] - sy * 5;
      final lit = light(x, y);
      star.color = Color.lerp(
              const Color(0xFFCFE6FF), const Color(0xFFFFDCC8), _stars[i + 3])!
          .withValues(alpha: (0.16 + 0.62 * s) * lit.clamp(0.0, 1.0));
      canvas.drawCircle(Offset(x, y), 0.75 + 1.25 * s, star);
    }
    canvas.restore();
  }

  void _copy(Canvas canvas, double seconds, bool second, double ax, double ay,
      FilterQuality sampling) {
    final n = _cols * _rows;
    for (var i = 0; i < n; i++) {
      var p = (seconds / span + _late[i] + (second ? 0.5 : 0)) % 1.0;
      final weight = 1 - (2 * p - 1).abs();
      p *= _keys - 1;
      final k = math.min(p.floor(), _keys - 2), f = p - k;
      final a = (i * _keys + k) * 2;
      final d = _near[i];
      _uv[2 * i] =
          _xy[2 * i] + _ways[a] + (_ways[a + 2] - _ways[a]) * f - ax * d;
      _uv[2 * i + 1] = _xy[2 * i + 1] +
          _ways[a + 1] +
          (_ways[a + 3] - _ways[a + 1]) * f -
          ay * d;
      final g = (255 * weight * _veil[i]).round().clamp(0, 255);
      _lights[i] = 0xFF000000 | g << 16 | g << 8 | g;
    }
    final mesh = ui.Vertices.raw(ui.VertexMode.triangles, _xy,
        textureCoordinates: _uv, colors: _lights, indices: _index);
    canvas.drawVertices(
        mesh,
        BlendMode.modulate,
        Paint()
          ..blendMode = second ? BlendMode.plus : BlendMode.src
          ..shader = ui.ImageShader(picture, TileMode.clamp, TileMode.clamp,
              Matrix4.identity().storage,
              filterQuality: sampling));
    mesh.dispose();
  }
}

/// [BlackHole] behind a page: still, and with [alive] it drifts once the
/// remote has rested, [perSecond] pictures a second. Any press or touch stops
/// it where it is, in its own frame: a page is never drawn over moving gas
/// while the viewer goes through it. Each moment is made once into a picture
/// and shown as is, so a still one costs a page no more than any other
/// ground. Every page goes on from the same moment.
class BlackHoleSky extends StatefulWidget {
  const BlackHoleSky(
      {super.key,
      this.alive = false,
      this.dim = 0,
      this.veil,
      this.hours,
      this.covered});

  final bool alive;

  /// How much black over it, with [ThemeLight].
  final double dim;
  final HoleVeil? veil;

  /// Where the guide's hours are ([BlackHole.paint]); null = no guide here.
  final ValueListenable<double>? hours;

  /// True = a picture lies over it just now (Home): no drift.
  final bool Function()? covered;

  static const perSecond = 12;

  /// Then it comes to rest too, until the next press: a box left on its
  /// guide all day has nothing to draw.
  static Duration get awake => debugAwake ?? const Duration(minutes: 3);
  @visibleForTesting
  static Duration? debugAwake;

  /// Pictures are made at most this big (1600 x 900): soft gas, and the
  /// Homatics' GPU pays by the pixel.
  static const _pixels = 1600.0 * 900;

  @override
  State<BlackHoleSky> createState() => _BlackHoleSkyState();
}

class _BlackHoleSkyState extends State<BlackHoleSky> {
  /// The moment every page shows.
  static double _seconds = 1.5;

  final ValueNotifier<ui.Image?> _shown = ValueNotifier(null);
  BlackHole? _hole;
  Timer? _wait, _run;
  int _ticks = 0;
  Size? _size;
  double _ratio = 1;
  final DateTime _born = DateTime.now();

  @override
  void initState() {
    super.initState();
    _hole = BlackHole.held;
    unawaited(BlackHole.hold().then((hole) {
      if (!mounted) return;
      final first = _hole == null;
      _hole = hole;
      if (first) _make();
    }, onError: (Object e) => debugPrint('BlackHole: not loaded ($e)')));
    if (widget.alive) _listen();
    widget.hours?.addListener(_make);
  }

  bool _listening = false;

  void _listen() {
    if (_listening) return;
    _listening = true;
    HardwareKeyboard.instance.addHandler(_onKey);
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointer);
    _arm();
  }

  void _unlisten() {
    _wait?.cancel();
    _run?.cancel();
    if (!_listening) return;
    _listening = false;
    HardwareKeyboard.instance.removeHandler(_onKey);
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_onPointer);
  }

  @override
  void didUpdateWidget(BlackHoleSky old) {
    super.didUpdateWidget(old);
    if (old.alive != widget.alive) widget.alive ? _listen() : _unlisten();
    if (old.hours != widget.hours) {
      old.hours?.removeListener(_make);
      widget.hours?.addListener(_make);
    }
    if (old.veil != widget.veil || old.hours != widget.hours) _make();
  }

  @override
  void dispose() {
    _unlisten();
    widget.hours?.removeListener(_make);
    BlackHole.release();
    _shown.value?.dispose();
    _shown.dispose();
    super.dispose();
  }

  bool _onKey(KeyEvent event) {
    if (event is! KeyUpEvent) _arm();
    return false;
  }

  void _onPointer(PointerEvent event) {
    if (event is PointerDownEvent ||
        event is PointerSignalEvent ||
        event is PointerMoveEvent ||
        event is PointerPanZoomUpdateEvent) {
      _arm();
    }
  }

  /// Still now; on again once the remote has rested.
  void _arm() {
    _run?.cancel();
    _run = null;
    _wait?.cancel();
    _wait = Timer(FilamentStage.rest, _start);
  }

  bool get _seen {
    final state = WidgetsBinding.instance.lifecycleState;
    return (state == null || state == AppLifecycleState.resumed) &&
        TickerMode.valuesOf(context).enabled &&
        (ModalRoute.of(context)?.isCurrent ?? true) &&
        GlassBlur.live &&
        !(widget.covered?.call() ?? false) &&
        !(MediaQuery.maybeDisableAnimationsOf(context) ?? false);
  }

  void _start() {
    if (!mounted) return;
    // A launch has better things to do first.
    if (_hole == null ||
        !_seen ||
        (StartupJobs.launching &&
            DateTime.now().difference(_born) < FilamentStage.afterStart)) {
      _wait = Timer(FilamentStage.rest, _start);
      return;
    }
    _ticks = 0;
    _run = Timer.periodic(
        const Duration(microseconds: 1000000 ~/ BlackHoleSky.perSecond),
        (_) => _tick());
  }

  void _tick() {
    if (!mounted) return;
    if (!_seen) return _arm();
    _ticks++;
    final at = _ticks / BlackHoleSky.perSecond;
    final left = BlackHoleSky.awake.inSeconds - at;
    if (left <= 0) {
      _run?.cancel();
      _run = null;
      return;
    }
    // Set going and brought to rest gently.
    final pace = _ease(0, 1.6, at) * _ease(0, 3, left);
    _seconds += pace / BlackHoleSky.perSecond;
    PerfDiagnostics.skyFrames++;
    _make();
  }

  void _make() {
    final hole = _hole, size = _size;
    if (hole == null || size == null || size.isEmpty) return;
    final real = size * _ratio;
    final shrink = math.min(
        1.0, math.sqrt(BlackHoleSky._pixels / (real.width * real.height)));
    final w = math.max(1, (real.width * shrink).round());
    final h = math.max(1, (real.height * shrink).round());
    final recorder = ui.PictureRecorder();
    hole.paint(Canvas(recorder), Size(w.toDouble(), h.toDouble()),
        seconds: _seconds,
        veil: widget.veil,
        hours: widget.hours?.value ?? BlackHole.hoursLine);
    final picture = recorder.endRecording();
    final old = _shown.value;
    _shown.value = picture.toImageSync(w, h);
    picture.dispose();
    old?.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ratio = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1;
    final light =
        ThemeLight.filter(VesperGround.blackHole.lightKey, dim: widget.dim);
    return LayoutBuilder(builder: (context, constraints) {
      final size = constraints.biggest;
      if (!size.isFinite || size.isEmpty) return const SizedBox.shrink();
      if (size != _size || ratio != _ratio || _shown.value == null) {
        _size = size;
        _ratio = ratio;
        // The notifier's listener is below, not built yet or about to be.
        _make();
      }
      return ColoredBox(
        color: VesperGround.blackHole.edge,
        child: ValueListenableBuilder<ui.Image?>(
          valueListenable: _shown,
          builder: (context, image, _) => RawImage(
            key: const ValueKey('black-hole'),
            image: image,
            width: size.width,
            height: size.height,
            fit: BoxFit.fill,
            filterQuality: FilterQuality.low,
            color: light?.color,
            colorBlendMode: light?.mode,
          ),
        ),
      );
    });
  }
}

/// Words beside the black hole: a programme's details over the guide. With
/// room left of the ring they stay there; else (the groups are open, a
/// computer's wide preview) a shade goes under them, open to the right.
class BesideBlackHole extends StatelessWidget {
  const BesideBlackHole({super.key, required this.child});

  final Widget child;

  /// Where the ring's light begins, of the page's width.
  static const _ring = 0.635;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final page = MediaQuery.sizeOf(context).width;
        // The panel ends at the page's right end.
        final left = page - box.maxWidth;
        final room = page * _ring - left;
        if (room >= 230 && room < box.maxWidth) {
          return Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
                key: const ValueKey('beside-black-hole'),
                width: room,
                height: box.maxHeight.isFinite ? box.maxHeight : null,
                child: child),
          );
        }
        return Padding(
          padding: const EdgeInsets.only(left: 8),
          child: DecoratedBox(
            key: const ValueKey('over-black-hole'),
            decoration: BoxDecoration(
              gradient: const LinearGradient(colors: [
                Color(0xBF050810),
                Color(0x99050810),
                Color(0x26050810)
              ], stops: [
                0,
                0.6,
                1
              ]),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Padding(
                padding: EdgeInsets.only(right: box.maxWidth * 0.14),
                child: child),
          ),
        );
      });
}

/// Small words straight over the gas (the hours, the day).
const overGasShadows = [
  Shadow(color: Color(0xE6000000), blurRadius: 3),
  Shadow(color: Color(0xB3000000), blurRadius: 9),
];
