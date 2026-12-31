// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

/// Settings > Appearance > Theme > Hero (owner, 2026-12-30, a moderator's
/// idea: "a Hero theme where the shades would be different super hero colours
/// and details without showing their symbol or anything", then on the
/// mock-ups: "Build them for everyone kids will love these. Brightness always
/// adjustable"). Four versions, each with its own ground, corners, type and
/// one short piece of life once the remote rests:
/// - [ink]: wet black ink and spider webs, white boxes;
/// - [armour]: red and gold plates with light in their seams;
/// - [thunder]: storm clouds, steel, lightning;
/// - [rage]: cracked rock with green light in it, violet.
///
/// No name, emblem, mask or figure of anybody's hero, anywhere: not in the
/// pictures (made here, tools/heroes), not in a text.
///
/// The ground is a [VesperGround] ([VesperGround.hero]), so every page that
/// stands on the Vesper theme's sky stands on it, and Theme brightness follows
/// for all four. The TV home in columns and Home wear the rest under a
/// [HeroScope]: the boxes (widgets/hero_box.dart), the light and movement
/// (widgets/hero_stage.dart) and the programme's details. A phone held
/// upright gets the ground.
///
/// Cost: the ground is one picture, the boxes are paths filled once, no blur,
/// nothing moves while the remote does.
library;

import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import 'theme_light.dart';

enum HeroLook {
  ink('ink',
      font: 'Anton',
      size: 1.06,
      glass: Color(0xD6060609),
      cell: Color(0xD609090D),
      live: Color(0xD130313E),
      floor: Color(0x85020204),
      soft: Color(0xFFABACBA),
      line: Color(0xFF8D91AC),
      now: Color(0xFFEF3E45),
      rail: Color(0xFFF1EFE8),
      tab: [Color(0xFFF1EFE8), Color(0xFFF1EFE8)],
      onTab: Color(0xFF08080A),
      tabIcon: Color(0xFF08080A),
      plate: [Color(0xFFFFFFFF), Color(0xFFF1EFE8), Color(0xFFCFCDC8)],
      on: Color(0xFF08080A),
      edge: Color(0xFFF1EFE8),
      halo: Color(0xFFAEB3D6),
      small: _Corners.round(10, 3.5, 12, 4.5),
      big: _Corners.round(17, 7, 20, 9)),
  armour('armour',
      font: 'Archivo',
      weight: 700,
      glass: Color(0xDB180406),
      cell: Color(0xD61E0508),
      live: Color(0xD6700E14),
      floor: Color(0x4D080102),
      soft: Color(0xFFE2B48C),
      line: Color(0xFFC98B32),
      now: Color(0xFFC4F3FF),
      rail: Color(0xFFF6BE52),
      tab: [Color(0xFFA5141C), Color(0xFF5E080D)],
      onTab: Color(0xFFFFFFFF),
      tabIcon: Color(0xFFFFD27A),
      plate: [Color(0xFFFFE9B4), Color(0xFFEDB04A), Color(0xFFA86A1C)],
      on: Color(0xFF250804),
      edge: Color(0xFFFFF2CF),
      halo: Color(0xFF9CEBFF),
      small: _Corners.cut(7),
      big: _Corners.cut(12)),
  thunder('thunder',
      font: 'Jost',
      weight: 600,
      glass: Color(0xDB0C121C),
      cell: Color(0xD10C121B),
      live: Color(0xCC3A4C65),
      floor: Color(0x4D03060B),
      soft: Color(0xFFAFC0D4),
      line: Color(0xFF8BA3BF),
      now: Color(0xFFF0434F),
      rail: Color(0xFF9CCBFF),
      tab: [Color(0xFF4D6583), Color(0xFF2A3A50)],
      onTab: Color(0xFFFFFFFF),
      tabIcon: Color(0xFFBFE0FF),
      plate: [Color(0xFF8FB4DE), Color(0xFF4E74A5), Color(0xFF2C4668)],
      on: Color(0xFFFFFFFF),
      edge: Color(0xFFEAF5FF),
      halo: Color(0xFF6FB4FF),
      small: _Corners.square(),
      big: _Corners.square()),
  rage('rage',
      font: 'Archivo',
      weight: 800,
      size: 0.96,
      glass: Color(0xE00C120C),
      cell: Color(0xD60C120C),
      live: Color(0xD62B4C23),
      floor: Color(0x66030603),
      soft: Color(0xFFB9CBAE),
      line: Color(0xFF7C9C6C),
      now: Color(0xFFB77BFF),
      rail: Color(0xFF9DF24C),
      tab: [Color(0xFF7437B8), Color(0xFF43177A)],
      onTab: Color(0xFFFFFFFF),
      tabIcon: Color(0xFFB8FF6E),
      plate: [Color(0xFFB9F55E), Color(0xFF76CB2E), Color(0xFF3E8C14)],
      on: Color(0xFF081503),
      edge: Color(0xFFE6FFC2),
      halo: Color(0xFF8CFF3C),
      small: _Corners.chipped(0.5),
      big: _Corners.chipped(0.85));

  const HeroLook(
    this.id, {
    required this.font,
    this.weight = 400,
    this.size = 1,
    required Color glass,
    required Color cell,
    required Color live,
    required Color floor,
    required this.soft,
    required this.line,
    required this.now,
    required this.rail,
    required this.tab,
    required this.onTab,
    required this.tabIcon,
    required this.plate,
    required this.on,
    required this.edge,
    required this.halo,
    required _Corners small,
    required _Corners big,
  })  : _glass = glass,
        _cell = cell,
        _live = live,
        _floor = floor,
        _small = small,
        _big = big,
        lightKey = 'vesper.$id',
        picture = 'assets/heroes/$id.jpg';

  /// What is saved (`VesperGround`'s id).
  final String id;

  /// Theme brightness's key: the ground's.
  final String lightKey;

  /// The ground (assets/heroes, 1920 x 1080).
  final String picture;

  /// Which part of it a phone held upright shows, across (-1..1).
  double get upright => switch (this) {
        HeroLook.ink => 0.62,
        HeroLook.armour => 0.3,
        HeroLook.thunder => 0.62,
        HeroLook.rage => 0.5,
      };

  /// The headings' typeface and its weight; [size] evens it out with the
  /// others at the same number.
  final String font;
  final double weight, size;

  final Color _glass, _cell, _live, _floor;

  /// The tabs' bar and what opens over the page.
  Color get glass => ThemeLight.on(lightKey, _glass);

  /// A programme later on; one on now, the open group.
  Color get cell => ThemeLight.on(lightKey, _cell);
  Color get live => ThemeLight.on(lightKey, _live);

  /// Behind the channels' names.
  Color get floor => ThemeLight.on(lightKey, _floor);

  /// Text beside the white; the lines; the time line; the accent.
  final Color soft, line, now, rail;

  /// The open tab, its word and its icon.
  final List<Color> tab;
  final Color onTab, tabIcon;

  /// What the remote is on: top, middle and bottom of its plate, the words on
  /// it, its edge and the light around it.
  final List<Color> plate;
  final Color on, edge, halo;

  final _Corners _small, _big;

  static HeroLook? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<HeroScope>()?.look;

  static bool isOn(BuildContext context) => of(context) != null;

  /// The headings' type. What a typeface hasn't got (Greek, Cyrillic in
  /// some) comes from Roboto Condensed at the same weight.
  TextStyle type(double size, {Color color = const Color(0xFFFFFFFF)}) =>
      TextStyle(
          fontFamily: font,
          fontFamilyFallback: const ['RobotoCondensed'],
          fontSize: size * this.size,
          height: 1.18,
          color: color,
          // Anton has one weight: asked for bold, it would be smeared.
          fontWeight: weight >= 700
              ? FontWeight.w700
              : weight >= 600
                  ? FontWeight.w600
                  : FontWeight.w400,
          fontVariations: [FontVariation('wght', math.max(weight, 700))]);

  /// This hero's box in [r]; [big] = the bar, the preview.
  Path box(Rect r, {bool big = false}) => (big ? _big : _small).path(r);

  /// The preview's frame. Simple shapes only: a video is cut along it in every
  /// frame (at most eight corners, or one radius for all four).
  Path frame(Rect r) => switch (this) {
        ink => Path()
          ..addRRect(RRect.fromRectAndRadius(r, const Radius.circular(16))),
        armour => const _Corners.cut(12).path(r),
        thunder => Path()..addRect(r),
        rage => Path()
          ..addPolygon([
            Offset(r.left + 7, r.top),
            Offset(r.right - 13, r.top),
            Offset(r.right, r.top + 10),
            Offset(r.right, r.bottom - 7),
            Offset(r.right - 9, r.bottom),
            Offset(r.left + 14, r.bottom),
            Offset(r.left, r.bottom - 11),
            Offset(r.left, r.top + 6),
          ], true),
      };

  /// What the words of a [width] wide plate keep free at its right end: the
  /// web, the cracks.
  double clearOf(double width) => width < 130
      ? 0
      : switch (this) {
          ink => 34,
          rage => 26,
          _ => 0,
        };
}

/// A box's corners, in logical pixels.
class _Corners {
  const _Corners.round(this.a, this.b, this.c, this.d) : kind = 0;
  const _Corners.cut(this.a)
      : kind = 1,
        b = 0,
        c = 0,
        d = 0;
  const _Corners.square()
      : kind = 2,
        a = 0,
        b = 0,
        c = 0,
        d = 0;
  const _Corners.chipped(this.a)
      : kind = 3,
        b = 0,
        c = 0,
        d = 0;

  final int kind;

  /// Round: the radii from the top left on; cut: how much; chipped: how big.
  final double a, b, c, d;

  /// A chipped slab: share of the width, + pixels; share of the height, +
  /// pixels.
  static const _chips = [
    (0.0, 9.0, 0.0, 0.0),
    (1.0, -17.0, 0.0, 0.0),
    (1.0, -7.0, 0.0, 6.0),
    (1.0, 0.0, 0.0, 19.0),
    (1.0, 0.0, 1.0, -9.0),
    (1.0, -11.0, 1.0, 0.0),
    (0.0, 23.0, 1.0, 0.0),
    (0.0, 8.0, 1.0, -5.0),
    (0.0, 0.0, 1.0, -16.0),
    (0.0, 0.0, 0.0, 8.0),
  ];

  Path path(Rect r) {
    final path = Path();
    // A sliver of a box (a two-minute programme) keeps its shape.
    final fit = math.min(1.0, r.shortestSide / 28);
    switch (kind) {
      case 0:
        path.addRRect(RRect.fromRectAndCorners(r,
            topLeft: Radius.circular(a * fit),
            topRight: Radius.circular(b * fit),
            bottomRight: Radius.circular(c * fit),
            bottomLeft: Radius.circular(d * fit)));
      case 1:
        final c = a * fit;
        path
          ..moveTo(r.left, r.top)
          ..lineTo(r.right - c, r.top)
          ..lineTo(r.right, r.top + c)
          ..lineTo(r.right, r.bottom)
          ..lineTo(r.left + c, r.bottom)
          ..lineTo(r.left, r.bottom - c)
          ..close();
      case 2:
        path.addRect(r);
      default:
        final k = a * fit;
        path.addPolygon([
          for (final (u, x, v, y) in _chips)
            Offset(r.left + u * r.width + x * k, r.top + v * r.height + y * k),
        ], true);
    }
    return path;
  }
}

/// Over the TV home in columns and Home while the look is on.
class HeroScope extends InheritedWidget {
  HeroScope({super.key, required this.look, required super.child});

  /// Null = the look is off here.
  final HeroLook? look;
  final int _light = ThemeLight.version;

  @override
  bool updateShouldNotify(HeroScope old) =>
      look != old.look || _light != old._light;
}
