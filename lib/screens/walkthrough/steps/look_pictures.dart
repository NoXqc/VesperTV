// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../models/cyberpunk_palette.dart';
import '../../../utils/dunes.dart';
import '../../../utils/filament.dart';
import '../../../utils/frost_look.dart';
import '../../../utils/hero_look.dart';
import '../../../utils/looks.dart';
import '../../../utils/theme_light.dart';
import '../../../utils/vesper_sky.dart';
import '../../../widgets/baked_backdrop.dart';
import '../../../widgets/filament_light.dart';
import '../../../widgets/frost_glass.dart';
import '../../../widgets/hero_ground.dart';
import '../../../widgets/vesper_backdrop.dart';

/// A small TV home drawn in one of the app's looks: the tabs, the groups, the
/// picture and the guide. The ground is the look's own, the rest is drawn
/// (never a screenshot, so never out of date with the colours).
///
/// Where things are is the app's own (owner, 2026-12-25: "the player isn't in
/// the top right corner"): the small picture stands left, over the channels'
/// names, the programme's details right of it.
///
/// The guide page draws the same screen with short rows ([compact]) or with
/// the picture behind the guide ([fullVideo]: the details are then a card in
/// the top right corner).
class LookPicture extends StatelessWidget {
  const LookPicture({
    super.key,
    required this.look,
    this.version = '',
    required this.palette,
    this.compact = false,
    this.fullVideo = false,
    this.oled = true,
  });

  /// The standard look on pure black; false = its soft dark boxes.
  final bool oled;

  final AppLook look;
  final String version;
  final CyberpunkPalette palette;
  final bool compact;
  final bool fullVideo;

  @override
  Widget build(BuildContext context) {
    final id = look.known(version);
    final dunes = look == AppLook.dunes ? DunesLook.of(id) : null;
    final hero = look == AppLook.hero ? VesperGround.of(id)?.hero : null;
    return Container(
      decoration: BoxDecoration(
          color: const Color(0xFF060606),
          borderRadius: BorderRadius.circular(8)),
      foregroundDecoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.white24),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(fit: StackFit.expand, children: [
        if (!fullVideo)
          LookGround(look: look, version: version, palette: palette),
        CustomPaint(
          painter: _ScreenPainter(
            look: look,
            dunes: dunes,
            hero: hero,
            accent: palette.swatch.first,
            light: palette.primary,
            compact: compact,
            fullVideo: fullVideo,
            oled: oled,
          ),
        ),
      ]),
    );
  }
}

/// A theme's picture under a lock: seen, not to be put on here yet.
class LockedPicture extends StatelessWidget {
  const LockedPicture({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(fit: StackFit.expand, children: [
        child,
        DecoratedBox(
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.4),
            borderRadius: BorderRadius.circular(8),
          ),
          child: const Center(
            child: DecoratedBox(
              decoration:
                  BoxDecoration(color: Colors.black54, shape: BoxShape.circle),
              child: Padding(
                padding: EdgeInsets.all(8),
                child: Icon(Icons.lock, size: 20, color: vesperGold),
              ),
            ),
          ),
        ),
      ]);
}

/// What a look puts behind everything, at a picture's size. Nothing for the
/// standard one.
class LookGround extends StatelessWidget {
  const LookGround(
      {super.key,
      required this.look,
      this.version = '',
      required this.palette});

  final AppLook look;
  final String version;
  final CyberpunkPalette palette;

  @override
  Widget build(BuildContext context) {
    final id = look.known(version);
    switch (look) {
      case AppLook.standard:
        return const SizedBox.expand();
      case AppLook.vesper || AppLook.cosmos:
        return VesperBackdrop(VesperGround.of(id)!, shootingStars: false);
      case AppLook.hero:
        // Decoded at a tile's size, as Dunes' below.
        return HeroGround(VesperGround.of(id)!.hero!, width: 480);
      case AppLook.frost:
        return BakedBackdrop(
            layers:
                FrostBackdrop.glowLayers(palette.primary, palette.secondary));
      case AppLook.filament:
        return FilamentBackdrop(FilamentGround.of(id)!);
      case AppLook.dunes:
        final dunes = DunesLook.of(id)!;
        // Decoded at a tile's size: the page's own is a full screen.
        return Image.asset(dunes.ground,
            cacheWidth: 480,
            fit: BoxFit.cover,
            color: ThemeLight.filter(dunes.lightKey)?.color,
            colorBlendMode: ThemeLight.filter(dunes.lightKey)?.mode,
            gaplessPlayback: true,
            excludeFromSemantics: true);
    }
  }
}

/// Drawn on a 160 x 90 screen, scaled to the tile.
class _ScreenPainter extends CustomPainter {
  const _ScreenPainter({
    required this.look,
    required this.dunes,
    required this.hero,
    required this.accent,
    required this.light,
    required this.compact,
    required this.fullVideo,
    required this.oled,
  });

  final bool oled;

  final AppLook look;
  final DunesLook? dunes;
  final HeroLook? hero;

  /// The viewer's colour; [light]: Filament's.
  final Color accent, light;
  final bool compact, fullVideo;

  static const _guide = Rect.fromLTRB(42, 51, 154, 88);
  static const _groups = Rect.fromLTRB(5, 17, 37, 88);
  static const _picture = Rect.fromLTRB(42, 16, 95, 46);
  static const _card = Rect.fromLTRB(93, 15, 157, 35);

  /// Where the blocks of the guide's rows end, row by row.
  static const _cuts = [
    [40.0, 74.0],
    [38.0, 66.0],
    [46.0],
    [34.0, 66.0],
    [22.0, 50.0, 80.0],
  ];

  Color get _ink => switch (look) {
        AppLook.filament => Filament.cream,
        AppLook.dunes => dunes!.ink,
        _ => Colors.white,
      };

  /// The open group and tab.
  Color get _mark => switch (look) {
        AppLook.frost => Colors.white,
        AppLook.filament => light,
        AppLook.dunes => dunes!.mark,
        AppLook.hero => hero!.rail,
        _ => accent,
      };

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 160, size.height / 90);
    if (look == AppLook.standard && !oled && !fullVideo) {
      // The standard look's boxes, which OLED black leaves out.
      final box = Paint()..color = const Color(0xFF1C1F27);
      for (final r in [_groups.inflate(1.5), _guide.inflate(1.5)]) {
        canvas.drawRRect(
            RRect.fromRectAndRadius(r, const Radius.circular(3)), box);
      }
    }
    if (fullVideo) {
      _scene(canvas, const Rect.fromLTWH(0, 0, 160, 90));
      // The app's see-through guide over the picture.
      final smoke = Paint()..color = const Color(0x8F000000);
      canvas.drawRect(const Rect.fromLTWH(0, 0, 40, 90), smoke);
      canvas.drawRect(const Rect.fromLTWH(40, 48, 120, 42), smoke);
    } else {
      canvas.save();
      canvas.clipRRect(RRect.fromRectAndRadius(
          _picture, Radius.circular(look == AppLook.filament ? 0 : 2.5)));
      _scene(canvas, _picture);
      canvas.restore();
    }
    if (look == AppLook.frost) {
      _glass(canvas, _groups.inflate(1.5));
      _glass(canvas, _guide.inflate(1.5));
    }
    _tabs(canvas);
    _groupRows(canvas);
    fullVideo ? _infoCard(canvas) : _info(canvas);
    _guideRows(canvas);
  }

  /// A thin bar where text is.
  void _bar(Canvas canvas, double x, double y, double w, Color color,
          {double h = 2.2}) =>
      canvas.drawRRect(
          RRect.fromRectAndRadius(
              Rect.fromLTWH(x, y, w, h), Radius.circular(h / 2)),
          Paint()..color = color);

  /// Filament's lines.
  void _line(Canvas canvas, Offset a, Offset b, double alpha) =>
      canvas.drawLine(
          a,
          b,
          Paint()
            ..strokeWidth = 0.6
            ..color = Filament.cream.withValues(alpha: alpha));

  /// What is on: an evening over hills.
  void _scene(Canvas canvas, Rect r) {
    canvas.drawRect(
        r,
        Paint()
          ..shader = const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Color(0xFF1C3553),
                Color(0xFF8A5A6B),
                Color(0xFFE3A062),
              ]).createShader(r));
    canvas.drawCircle(Offset(r.left + r.width * 0.7, r.top + r.height * 0.52),
        r.height * 0.11, Paint()..color = const Color(0xFFFFE2B0));
    void hill(double from, double top, double to, Color color) {
      final path = Path()
        ..moveTo(r.left, r.bottom)
        ..lineTo(r.left, r.top + r.height * from)
        ..quadraticBezierTo(r.left + r.width * 0.4, r.top + r.height * top,
            r.right, r.top + r.height * to)
        ..lineTo(r.right, r.bottom)
        ..close();
      canvas.drawPath(path, Paint()..color = color);
    }

    hill(0.62, 0.38, 0.82, const Color(0xFF3B3550));
    hill(0.86, 0.72, 0.66, const Color(0xFF1B1E30));
  }

  /// Frost's panels.
  void _glass(Canvas canvas, Rect r) {
    final rr = RRect.fromRectAndRadius(r, const Radius.circular(4));
    canvas.drawRRect(rr, Paint()..color = const Color(0x1FFFFFFF));
    canvas.drawRRect(
        rr.deflate(0.3),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.6
          ..color = const Color(0x4DFFFFFF));
  }

  void _tabs(Canvas canvas) {
    const widths = [11.0, 9.0, 13.0, 9.0, 11.0];
    var x = look == AppLook.filament ? 5.0 : 41.0;
    for (var i = 0; i < widths.length; i++) {
      final on = i == 2;
      if (on && look == AppLook.frost) {
        canvas.drawRRect(
            RRect.fromRectAndRadius(Rect.fromLTWH(x - 3, 4, widths[i] + 6, 7),
                const Radius.circular(3.5)),
            Paint()..color = Frost.focusFill);
      }
      if (hero case final hero? when on) {
        final tab = Rect.fromLTWH(x - 3, 2.5, widths[i] + 6, 10);
        canvas
          ..drawRect(tab, Paint()..color = hero.tab.first)
          ..drawRect(Rect.fromLTRB(tab.left, 11.7, tab.right, 12.5),
              Paint()..color = hero.rail);
      }
      _bar(
          canvas,
          x,
          6.4,
          widths[i],
          on
              ? (look == AppLook.frost
                  ? Frost.onFocus
                  : hero?.onTab ?? _mark)
              : _ink.withValues(alpha: 0.45));
      if (on && look == AppLook.dunes) {
        // The dune's crest under the open tab.
        canvas.drawPath(
            Path()
              ..moveTo(x - 4, 12.4)
              ..quadraticBezierTo(
                  x + widths[i] / 2, 9.4, x + widths[i] + 4, 12.4),
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1
              ..color = _mark);
      }
      x += widths[i] + (look == AppLook.filament ? 8 : 6);
    }
    if (look == AppLook.filament) {
      _line(canvas, const Offset(0, 13), const Offset(160, 13), 0.38);
      _poster(canvas, '21:24', 8, right: 155, middle: 7);
    }
  }

  /// Filament's poster type, from [left] or up to [right].
  void _poster(Canvas canvas, String words, double size,
      {double? left, double? right, required double middle}) {
    final text = TextPainter(
        text: TextSpan(text: words, style: Filament.poster(size)),
        textDirection: TextDirection.ltr)
      ..layout();
    text.paint(
        canvas, Offset(left ?? right! - text.width, middle - text.height / 2));
    text.dispose();
  }

  void _groupRows(Canvas canvas) {
    const widths = [20.0, 17.0, 23.0, 14.0, 19.0, 16.0, 21.0];
    for (var i = 0; i < widths.length; i++) {
      final y = 21 + i * 9.6;
      final on = i == 1;
      if (on && look != AppLook.filament) {
        final fill = switch (look) {
          AppLook.frost => Colors.white,
          AppLook.dunes => dunes!.ink,
          _ => accent,
        };
        canvas.drawRRect(
            RRect.fromRectAndRadius(
                Rect.fromLTWH(6, y - 2.9, 30, 8), const Radius.circular(2)),
            Paint()..color = fill.withValues(alpha: 0.2));
      }
      if (look == AppLook.filament && i < widths.length - 1) {
        _line(canvas, Offset(5, y + 5.9), Offset(37, y + 5.9), 0.2);
      }
      _bar(canvas, 9, y, widths[i], on ? _mark : _ink.withValues(alpha: 0.5));
    }
    if (look == AppLook.filament) {
      _line(canvas, const Offset(39, 13), const Offset(39, 90), 0.38);
    }
  }

  /// The programme's details, right of the picture: its name, the channel,
  /// how far it is, what it is about.
  void _info(Canvas canvas) {
    const left = 100.0;
    // Dunes: clear of the moons.
    final right = look == AppLook.dunes ? 128.0 : _guide.right;
    final width = right - left;
    if (look == AppLook.filament) {
      _poster(canvas, '21:00', 15, left: left, middle: 23.5);
    } else {
      _bar(canvas, left, 18, width * 0.72, _ink.withValues(alpha: 0.92),
          h: 4.4);
      _bar(canvas, left, 25.4, width * 0.4, _ink.withValues(alpha: 0.4));
    }
    _done(canvas, left, 33, right);
    _bar(canvas, left, 37.6, width * 0.94, _ink.withValues(alpha: 0.45));
    _bar(canvas, left, 42.2, width * 0.7, _ink.withValues(alpha: 0.45));
  }

  /// The same over a picture that fills the screen: a small card.
  void _infoCard(Canvas canvas) {
    final card = RRect.fromRectAndRadius(
        _card, Radius.circular(look == AppLook.dunes ? 0.5 : 2.5));
    canvas.drawRRect(card, Paint()..color = const Color(0x8F000000));
    final left = _card.left + 4, right = _card.right - 4;
    _bar(canvas, left, 18, 34, _ink.withValues(alpha: 0.92), h: 3);
    _bar(canvas, left, 22.8, 19, _ink.withValues(alpha: 0.45), h: 1.8);
    _done(canvas, left, 27.6, right);
    _bar(canvas, left, 30.6, 50, _ink.withValues(alpha: 0.6), h: 1.8);
  }

  /// The programme's times and its line, a third of it done.
  void _done(Canvas canvas, double left, double y, double right) {
    _bar(canvas, left, y - 0.9, 9, _ink.withValues(alpha: 0.6), h: 1.8);
    final from = left + 12, now = from + (right - from) * 0.34;
    _bar(canvas, from, y - 0.6, right - from, _ink.withValues(alpha: 0.22),
        h: 1.2);
    _bar(canvas, from, y - 0.6, now - from, _mark, h: 1.2);
    if (look == AppLook.filament) {
      canvas.drawCircle(
          Offset(now, y), 1.2, Paint()..color = const Color(0xFFFFF3DC));
    }
  }

  void _guideRows(Canvas canvas) {
    final count = compact ? 5 : 3;
    final pitch = _guide.height / count;
    final height = pitch - (look == AppLook.filament ? 0 : 1.6);
    const focused = 1;
    const start = 58.0;
    for (var i = 0; i < count; i++) {
      final top = _guide.top + i * pitch;
      // The channel's logo.
      final side = math.min(height - 1.6, 8.0);
      canvas.drawRRect(
          RRect.fromRectAndRadius(
              Rect.fromLTWH(
                  _guide.left + 1, top + (height - side) / 2, side * 1.4, side),
              const Radius.circular(1.2)),
          Paint()..color = _ink.withValues(alpha: 0.32));
      if (look == AppLook.filament) {
        _line(canvas, Offset(39, top), Offset(160, top), i == 0 ? 0.38 : 0.2);
      }
      final cuts = [0.0, ..._cuts[i], _guide.right - start];
      for (var b = 0; b + 1 < cuts.length; b++) {
        final block = Rect.fromLTRB(
            start + cuts[b], top, start + cuts[b + 1], top + height);
        final on = i == focused && b == 0;
        _block(canvas, block, on);
        final ink = !on
            ? _ink.withValues(alpha: 0.6)
            : switch (look) {
                AppLook.frost => Frost.onFocus,
                AppLook.filament => const Color(0xFF0B0B0A),
                AppLook.dunes => dunes!.on,
                AppLook.hero => hero!.on,
                _ => Colors.white,
              };
        _bar(canvas, block.left + 4, top + (height - 2.2) / 2,
            math.min(block.width - 10, on ? 20 : 17), ink);
      }
    }
    if (look == AppLook.filament) {
      // The light, on its way along the line to what the remote is on.
      final y = _guide.top + focused * pitch;
      const from = 104.0, to = 160.0;
      canvas.drawLine(
          Offset(from, y),
          Offset(to, y),
          Paint()
            ..strokeWidth = 1.1
            ..shader =
                LinearGradient(colors: [light, light.withValues(alpha: 0)])
                    .createShader(Rect.fromLTRB(from, y - 1, to, y + 1)));
      canvas.drawCircle(
          Offset(from, y), 1.4, Paint()..color = const Color(0xFFFFF3DC));
    }
  }

  void _block(Canvas canvas, Rect block, bool on) {
    final r = look == AppLook.filament ? block : block.deflate(0.7);
    final rr = RRect.fromRectAndRadius(
        r, Radius.circular(look == AppLook.frost ? 1.2 : 2));
    void outline(Color color, double width) => canvas.drawRRect(
        rr,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = width
          ..color = color);
    switch (look) {
      case AppLook.filament:
        if (on) {
          canvas.drawRect(r, Paint()..color = Filament.cream);
        } else {
          _line(canvas, r.topLeft, r.bottomLeft, 0.2);
        }
      case AppLook.frost:
        canvas.drawRRect(
            rr, Paint()..color = on ? Frost.focusFill : Frost.blockOnVideo);
      case AppLook.dunes:
        if (on) {
          _sand(canvas, r);
        } else {
          canvas.drawRRect(rr, Paint()..color = dunes!.block);
          if (dunes!.edge case final edge?) outline(edge, 0.4);
        }
      case AppLook.hero:
        final hero = this.hero!;
        final path = hero.box(r);
        Paint line(Color color, double width) => Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = width
          ..color = color;
        if (on) {
          canvas
            ..drawPath(path, line(hero.halo.withValues(alpha: 0.4), 2.6))
            ..drawPath(
                path,
                Paint()
                  ..shader = LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: hero.plate,
                      stops: const [0, 0.48, 1]).createShader(r))
            ..drawPath(path, line(hero.edge, 0.7));
        } else {
          canvas
            ..drawPath(path, Paint()..color = hero.live)
            ..drawPath(path, line(hero.line.withValues(alpha: 0.5), 0.4));
        }
      case AppLook.standard:
      case AppLook.vesper:
      case AppLook.cosmos:
        canvas.drawRRect(
            rr,
            Paint()
              ..color =
                  on ? accent.withValues(alpha: 0.3) : const Color(0x1FFFFFFF));
        if (on) outline(accent, 1.1);
    }
  }

  /// A strip of rippled sand, its end already on its way.
  void _sand(Canvas canvas, Rect r) {
    final color = dunes!.grain;
    final solid = Rect.fromLTRB(r.left, r.top, r.right - 6, r.bottom);
    canvas.drawRect(solid, Paint()..color = color);
    final hsl = HSLColor.fromColor(color);
    final ripple = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.6
      ..color =
          hsl.withLightness((hsl.lightness * 0.8).clamp(0.0, 1.0)).toColor();
    canvas.save();
    canvas.clipRect(solid);
    for (var y = r.top + 1.2; y < r.bottom + 2; y += 2.3) {
      final wave = Path()..moveTo(r.left, y);
      for (var x = r.left; x < solid.right; x += 8) {
        wave
          ..quadraticBezierTo(x + 2, y - 1.1, x + 4, y)
          ..quadraticBezierTo(x + 6, y + 1.1, x + 8, y);
      }
      canvas.drawPath(wave, ripple);
    }
    canvas.restore();
    // The same grains every time.
    final random = math.Random(7);
    final grain = Paint()..color = color;
    for (var i = 0; i < 70; i++) {
      final t = math.pow(random.nextDouble(), 1.7).toDouble();
      final s = 1.3 - 0.7 * t;
      canvas.drawRect(
          Rect.fromLTWH(solid.right - 0.4 + 16 * t,
              r.top + random.nextDouble() * (r.height - s), s, s),
          grain);
    }
  }

  @override
  bool shouldRepaint(_ScreenPainter old) =>
      old.look != look ||
      old.dunes != dunes ||
      old.hero != hero ||
      old.accent != accent ||
      old.light != light ||
      old.compact != compact ||
      old.fullVideo != fullVideo ||
      old.oled != oled;
}
