// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../models/cyberpunk_palette.dart';
import '../../utils/looks.dart';
import '../../utils/on_demand_look.dart';
import '../../utils/refined_finish.dart';
import '../walkthrough/steps/look_pictures.dart';

/// Settings > Appearance's small drawings of its places, in the switches' own
/// state (owner, 2026-12-28: the page was "tedious to read through for a new
/// user"). The tabs are drawn by first setup's picture (`TabsPicture`), and
/// its `LookPicture` is the gallery's. Drawn, never a screenshot, on a
/// 160 x 90 screen.
///
/// Theme and Live TV don't share a drawing: both were the TV home at first,
/// side by side on a phone (owner: "these two I guess could confuse some
/// people").
class _Screen extends StatelessWidget {
  const _Screen({required this.painter});
  final CustomPainter painter;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: Container(
          decoration: BoxDecoration(
              color: const Color(0xFF0A0A0B),
              borderRadius: BorderRadius.circular(8)),
          foregroundDecoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: Colors.white24),
          ),
          clipBehavior: Clip.antiAlias,
          child: CustomPaint(painter: painter, size: Size.infinite),
        ),
      );
}

/// What [_Screen]'s painters share. [state]: everything drawn, compared
/// before painting again.
abstract class _Painter<T extends Record> extends CustomPainter {
  const _Painter(this.state);
  final T state;

  void draw(Canvas canvas);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 160, size.height / 90);
    draw(canvas);
  }

  @override
  bool shouldRepaint(_Painter<T> old) => old.state != state;

  static void box(
          Canvas canvas, double x, double y, double w, double h, Color color,
          [double radius = 2]) =>
      canvas.drawRRect(
          RRect.fromRectAndRadius(
              Rect.fromLTWH(x, y, w, h), Radius.circular(radius)),
          Paint()..color = color);
}

/// Real letters, from [left] or up to [right].
void _text(Canvas canvas, String words, double size, Color color,
    {double? left, double? right, required double middle, FontWeight? weight}) {
  final text = TextPainter(
    text: TextSpan(
        text: words,
        style: TextStyle(
            fontSize: size, color: color, fontWeight: weight, height: 1)),
    textDirection: TextDirection.ltr,
    maxLines: 1,
    ellipsis: '…',
  )..layout(maxWidth: 84);
  text.paint(
      canvas, Offset(left ?? right! - text.width, middle - text.height / 2));
  text.dispose();
}

/// Pictures of titles, by their place.
const _titles = [
  Color(0xFF8A5540),
  Color(0xFF3F6A92),
  Color(0xFF7A4577),
  Color(0xFF417A5E),
  Color(0xFF8C7741),
  Color(0xFF55558C),
];

/// Theme: the look in use over two others, and the colours, as cards.
class ThemePicture extends StatelessWidget {
  const ThemePicture({
    super.key,
    required this.look,
    required this.version,
    required this.oled,
    required this.palette,
    required this.palettes,
  });

  final AppLook look;
  final String version;

  /// The standard look without its boxes.
  final bool oled;
  final CyberpunkPalette palette;
  final List<CyberpunkPalette> palettes;

  @override
  Widget build(BuildContext context) {
    final others = [
      for (final l in const [AppLook.hero, AppLook.dunes, AppLook.vesper])
        if (l != look) l
    ];
    return ExcludeSemantics(
      child: LayoutBuilder(builder: (context, box) {
        final u = box.maxWidth / 160;
        Widget card(AppLook l,
                {String version = '',
                required double left,
                required double top,
                required double width,
                required double height,
                double turn = 0}) =>
            Positioned(
              left: left * u,
              top: top * u,
              width: width * u,
              height: height * u,
              child: Transform.rotate(
                angle: turn * math.pi / 180,
                child: Container(
                  decoration: BoxDecoration(
                    color: l == AppLook.standard && !oled
                        ? const Color(0xFF1C1F27)
                        : const Color(0xFF060606),
                    borderRadius: BorderRadius.circular(5 * u),
                    boxShadow: GlassBlur.shadows(const [
                      BoxShadow(color: Colors.black54, blurRadius: 6)
                    ]),
                  ),
                  foregroundDecoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(5 * u),
                    border: Border.all(
                        color:
                            l == look ? palette.swatch.first : Colors.white38,
                        width: l == look ? 1.6 : 1),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child:
                      LookGround(look: l, version: version, palette: palette),
                ),
              ),
            );
        return Container(
          decoration: BoxDecoration(
              color: const Color(0xFF15161A),
              borderRadius: BorderRadius.circular(8)),
          foregroundDecoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: Colors.white24),
          ),
          clipBehavior: Clip.antiAlias,
          child: Stack(children: [
            card(others[0], left: 17, top: 13, width: 50, height: 46, turn: -9),
            card(others[1], left: 93, top: 13, width: 50, height: 46, turn: 9),
            card(look,
                version: version, left: 47, top: 8, width: 66, height: 54),
            Positioned.fill(
              child: CustomPaint(
                painter: _ColoursPainter((
                  accent: palette.swatch.first,
                  colours: palettes,
                  chosen: palettes.indexWhere((p) => p.id == palette.id),
                )),
              ),
            ),
          ]),
        );
      }),
    );
  }
}

/// A title and a button on the front card, and the theme colours along the
/// bottom, a ring around the one in use.
class _ColoursPainter extends _Painter<
    ({Color accent, List<CyberpunkPalette> colours, int chosen})> {
  const _ColoursPainter(super.state);

  @override
  void draw(Canvas canvas) {
    _Painter.box(canvas, 54, 34, 34, 5, Colors.white, 2);
    _Painter.box(canvas, 54, 42, 24, 2.6, Colors.white60, 1.3);
    _Painter.box(canvas, 54, 49, 19, 7, state.accent, 3);
    final count = state.colours.length;
    // As big as the row leaves room for.
    final pitch = math.min(13.6, 150 / count), r = pitch * 0.338;
    const y = 77.0;
    for (var i = 0; i < count; i++) {
      final at = Offset(80 + (i - (count - 1) / 2) * pitch, y);
      final circle = Rect.fromCircle(center: at, radius: r);
      canvas.drawCircle(
          at,
          r,
          Paint()
            ..shader = LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: state.colours[i].swatch,
            ).createShader(circle));
      if (i == state.chosen) {
        canvas.drawCircle(
            at,
            r + 1.8,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.2
              ..color = Colors.white);
      }
    }
  }
}

/// Live TV: the guide from close up, its channels and what is on.
class GuidePicture extends StatelessWidget {
  const GuidePicture({
    super.key,
    required this.accent,
    required this.times,
    required this.timeline,
    required this.compact,
    required this.fullVideo,
    required this.names,
    required this.nameWidth,
    required this.numbers,
  });

  final Color accent;

  /// The hours over the guide, as the app writes them.
  final List<String> times;

  /// false = the Live guide: a list of channels with what is on now.
  final bool timeline;
  final bool compact;

  /// The channel's picture behind the guide.
  final bool fullVideo;

  /// The channels' names beside their logos, [nameWidth] times as wide.
  final bool names;
  final double nameWidth;
  final bool numbers;

  @override
  Widget build(BuildContext context) => _Screen(
          painter: _GuidePainter((
        accent: accent,
        times: times.join(' '),
        timeline: timeline,
        compact: compact,
        fullVideo: fullVideo && timeline,
        names: names,
        nameWidth: nameWidth,
        numbers: numbers,
      )));
}

class _GuidePainter extends _Painter<
    ({
      Color accent,
      String times,
      bool timeline,
      bool compact,
      bool fullVideo,
      bool names,
      double nameWidth,
      bool numbers,
    })> {
  const _GuidePainter(super.state);

  /// Where the programmes end, row by row.
  static const _cuts = [
    [52.0, 96.0],
    [66.0],
    [30.0, 78.0],
    [58.0, 88.0],
    [40.0, 84.0],
    [70.0],
  ];

  @override
  void draw(Canvas canvas) {
    const box = _Painter.box;
    final accent = state.accent;
    if (state.fullVideo) {
      const all = Rect.fromLTWH(0, 0, 160, 90);
      canvas.drawRect(
          all,
          Paint()
            ..shader = const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0xFF1C3553), Color(0xFF8A5A6B), Color(0xFFE3A062)],
            ).createShader(all));
      canvas.drawCircle(
          const Offset(118, 20), 9, Paint()..color = const Color(0xFFFFE2B0));
      canvas.drawRect(all, Paint()..color = const Color(0x59000000));
    }
    final top = state.timeline ? 17.0 : 5.0;
    final rows = state.compact && state.timeline ? 6 : 4;
    final pitch = (87 - top) / rows;
    final height = pitch - 2.4;
    final side = math.min(height - 1, state.names ? 11.0 : 13.0);
    final logo = state.numbers ? 14.0 : 6.0;
    final name = logo + side * 1.4 + 4;
    final start = name + (state.names ? 24 * state.nameWidth : 0);
    for (var i = 0; i < rows; i++) {
      final y = top + i * pitch, middle = y + height / 2;
      final on = i == 1;
      if (!state.timeline && on) {
        _focus(canvas, Rect.fromLTRB(3, y, 157, y + height));
      }
      if (state.numbers) {
        _text(canvas, '${i + 1}', 6.5, Colors.white60, left: 5, middle: middle);
      }
      box(canvas, logo, middle - side / 2, side * 1.4, side, _titles[i], 2);
      if (state.names) {
        box(
            canvas,
            name,
            middle - 1.6,
            const [19.0, 14.0, 20.0, 12.0, 17.0, 15.0][i],
            3.2,
            Colors.white.withValues(alpha: 0.85),
            1.6);
      }
      if (!state.timeline) {
        // What is on, and how far it is.
        final width = const [52.0, 60.0, 44.0, 56.0][i];
        box(canvas, start + 2, middle - 4.2, width, 3,
            Colors.white.withValues(alpha: 0.7), 1.5);
        box(canvas, start + 2, middle + 2, 66, 2, Colors.white24, 1);
        box(canvas, start + 2, middle + 2, 66 * const [0.6, 0.35, 0.8, 0.2][i],
            2, accent, 1);
        continue;
      }
      final end = 157 - start;
      final cuts = [
        0.0,
        for (final cut in _cuts[i])
          if (cut < end - 12) cut,
        end
      ];
      for (var b = 0; b + 1 < cuts.length; b++) {
        final block = Rect.fromLTRB(
            start + cuts[b], y, start + cuts[b + 1] - 1.6, y + height);
        if (on && b == 0) {
          _focus(canvas, block);
        } else {
          box(
              canvas,
              block.left,
              block.top,
              block.width,
              block.height,
              state.fullVideo
                  ? const Color(0x99000000)
                  : const Color(0xFF26282E));
        }
        box(
            canvas,
            block.left + 4,
            middle - 1.4,
            math.min(block.width - 9, const [30.0, 24.0, 18.0][b]),
            2.8,
            Colors.white.withValues(alpha: on && b == 0 ? 1 : 0.55),
            1.4);
      }
    }
    if (!state.timeline) return;
    final times = state.times.split(' ');
    for (final (i, time) in times.indexed) {
      final x = start + i * 44;
      if (x < 146) {
        _text(canvas, time, 7.5, Colors.white70, left: x, middle: 9);
      }
    }
    // Now.
    final now = start + 25;
    canvas.drawRect(Rect.fromLTRB(now - 0.6, 14, now + 0.6, 87),
        Paint()..color = const Color(0xFFFF5252));
    canvas.drawCircle(
        Offset(now, 14), 2, Paint()..color = const Color(0xFFFF5252));
  }

  /// What the remote is on.
  void _focus(Canvas canvas, Rect r) {
    final shape = RRect.fromRectAndRadius(r, const Radius.circular(2.5));
    canvas.drawRRect(shape, Paint()..color = const Color(0xFF17181B));
    canvas.drawRRect(
        shape, Paint()..color = state.accent.withValues(alpha: 0.32));
    canvas.drawRRect(
        shape,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4
          ..color = state.accent);
  }
}

/// Home: the wallpaper, the profiles, What's New, the mini player and the
/// rows.
class HomePicture extends StatelessWidget {
  const HomePicture({
    super.key,
    required this.accent,
    required this.profiles,
    required this.whatsNew,
    required this.mini,
    required this.rows,
    this.full = false,
  });

  final Color accent;
  final bool profiles, whatsNew, mini;

  /// Home layout "Full picture": one row along the bottom.
  final bool full;

  /// Continue Watching (one or two), recordings, photos.
  final int rows;

  @override
  Widget build(BuildContext context) => _Screen(
          painter: _HomePainter((
        accent: accent,
        profiles: profiles,
        whatsNew: whatsNew,
        mini: mini,
        rows: full ? 1 : rows,
      )));
}

class _HomePainter extends _Painter<
    ({Color accent, bool profiles, bool whatsNew, bool mini, int rows})> {
  const _HomePainter(super.state);

  @override
  void draw(Canvas canvas) {
    const all = Rect.fromLTWH(0, 0, 160, 90);
    canvas.drawRect(
        all,
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF16243A), Color(0xFF33425E)],
          ).createShader(all));
    void hill(List<Offset> top, Color color) => canvas.drawPath(
        Path()
          ..addPolygon(
              [const Offset(0, 90), ...top, const Offset(160, 90)], true),
        Paint()..color = color);
    hill(const [
      Offset(0, 60),
      Offset(34, 30),
      Offset(58, 48),
      Offset(98, 20),
      Offset(160, 62),
    ], const Color(0xFF27364F));
    hill(const [Offset(0, 72), Offset(70, 56), Offset(160, 74)],
        const Color(0xFF1A2438));
    if (state.profiles) {
      for (var i = 0; i < 4; i++) {
        canvas.drawCircle(
            Offset(14 + i * 13, 12),
            4.6,
            Paint()
              ..color =
                  i == 0 ? state.accent : Colors.white.withValues(alpha: 0.4));
      }
    }
    if (state.whatsNew) {
      final top = state.profiles ? 21.0 : 8.0;
      _Painter.box(canvas, 8, top, 144, 28, const Color(0x80000000), 3);
      _Painter.box(canvas, 14, top + 6, 44, 5, Colors.white, 1.5);
      _Painter.box(canvas, 14, top + 14, 20, 7, state.accent, 3);
      _Painter.box(canvas, 38, top + 14, 20, 7, Colors.white24, 3);
    }
    if (state.mini) {
      _Painter.box(canvas, 113, 6, 40, 23, const Color(0xE6000000), 2.5);
      canvas.drawPath(
          Path()
            ..addPolygon(const [
              Offset(130, 13),
              Offset(130, 22),
              Offset(137.5, 17.5),
            ], true),
          Paint()..color = Colors.white);
    }
    final height = state.rows > 2 ? 9.5 : 14.0;
    for (var r = 0; r < state.rows; r++) {
      final y = 87 - (state.rows - r) * (height + 3);
      for (var i = 0; i < 6; i++) {
        _Painter.box(
            canvas, 8 + i * 25.5, y, 22.5, height, _titles[(i + r * 2) % 6]);
      }
    }
  }
}

/// The Movies / TV Shows pages: the provider's groups, or a page like the
/// Media Hub's.
class TitlesPicture extends StatelessWidget {
  const TitlesPicture(
      {super.key,
      required this.accent,
      required this.look,
      required this.wide});

  final Color accent;
  final OnDemandLook look;
  final bool wide;

  @override
  Widget build(BuildContext context) => _Screen(
      painter: _TitlesPainter((accent: accent, look: look, wide: wide)));
}

class _TitlesPainter
    extends _Painter<({Color accent, OnDemandLook look, bool wide})> {
  const _TitlesPainter(super.state);

  @override
  void draw(Canvas canvas) {
    const box = _Painter.box;
    switch (state.look) {
      case OnDemandLook.slices:
        var x = 6.0;
        for (var i = 0; i < 6; i++) {
          final width = i == 1 ? 58.0 : 16.0;
          box(canvas, x, 8, width, 74, _titles[i], 3);
          if (i == 1) {
            box(canvas, x + 6, 60, 34, 5, Colors.white, 1.5);
            box(canvas, x + 6, 69, 17, 6, state.accent, 2.5);
          }
          x += width + 3;
        }
      case OnDemandLook.full:
        const all = Rect.fromLTWH(0, 0, 160, 90);
        canvas.drawRect(
            all,
            Paint()
              ..shader = const LinearGradient(
                colors: [Color(0xFF14202E), Color(0xFF4B7499)],
              ).createShader(all));
        canvas.drawCircle(const Offset(118, 30), 15,
            Paint()..color = const Color(0xFFE2B98A));
        canvas.drawPath(
            Path()
              ..moveTo(84, 90)
              ..quadraticBezierTo(118, 32, 152, 90)
              ..close(),
            Paint()..color = const Color(0xFF22384F));
        box(canvas, 10, 18, 52, 7, Colors.white, 2);
        box(canvas, 10, 29, 38, 3, Colors.white60, 1.5);
        box(canvas, 10, 37, 20, 7, state.accent, 3);
        for (var i = 0; i < 6; i++) {
          box(canvas, 10 + i * 24.5, 62, 21.5, 21, _titles[i]);
        }
      case OnDemandLook.categories:
        for (var i = 0; i < 6; i++) {
          box(
              canvas,
              7,
              12 + i * 12,
              const [20.0, 17.0, 22.0, 15.0, 19.0, 16.0][i],
              3,
              i == 0 ? state.accent : Colors.white38,
              1.5);
        }
        final width = state.wide ? 36.0 : 19.0;
        final height = state.wide ? 21.0 : 30.0;
        for (var row = 0; row < 2; row++) {
          final y = 8 + row * 40.0;
          box(canvas, 36, y, 18, 2.4, Colors.white54, 1.2);
          for (var i = 0; 36 + i * (width + 3) + width < 158; i++) {
            box(canvas, 36 + i * (width + 3), y + 5, width, height,
                _titles[(i + row * 2) % 6]);
          }
        }
    }
  }
}

/// How big things are, and the clock.
class SizePicture extends StatelessWidget {
  const SizePicture(
      {super.key,
      required this.accent,
      required this.size,
      required this.clock,
      required this.language});

  final Color accent;

  /// `AppPreferences.uiSize`.
  final String size;

  /// The time as the app writes it; null = no clock.
  final String? clock;
  final String language;

  @override
  Widget build(BuildContext context) => _Screen(
      painter: _SizePainter(
          (accent: accent, size: size, clock: clock, language: language)));
}

class _SizePainter extends _Painter<
    ({Color accent, String size, String? clock, String language})> {
  const _SizePainter(super.state);

  @override
  void draw(Canvas canvas) {
    final size = switch (state.size) {
      'compact' => 28.0,
      'large' => 52.0,
      _ => 40.0,
    };
    _text(canvas, 'Aa', size, Colors.white,
        left: 12, middle: 45, weight: FontWeight.w600);
    if (state.clock case final clock?) {
      _text(canvas, clock, clock.length > 5 ? 17 : 23, state.accent,
          right: 150, middle: 38, weight: FontWeight.w600);
    }
    _text(canvas, state.language, 9.5, Colors.white60, right: 150, middle: 58);
  }
}
