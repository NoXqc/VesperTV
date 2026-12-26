// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

/// Settings > Appearance > Theme > Dunes (owner, 2026-12-24, from mock-ups
/// and a demo on their own TV: "It feels right. Build all four as different
/// options"). A desert at night: what the remote is on is a slab of rippled
/// sand whose end is already loose, and once the remote rests a gust takes
/// those grains and new ones run out of the block. The name is the owner's:
/// "We can still call it Dunes. Dunes are real not just a movie name". The
/// pictures are made here (tools/dunes); nothing is taken from a film or a
/// book, and no text points at one.
///
/// The TV home in columns (TVs, computers, a phone held sideways) wears the
/// whole look; Home and the Settings pages get its ground. Never with Frost,
/// OLED black, the Vesper theme or Filament (`AppPreferences.dunesOn`).
///
/// Cost: the ground and the sand are pictures, the loose grains are points
/// drawn in a few dozen calls, no live blur, and nothing moves while the
/// remote does (widgets/dunes_sand.dart).
library;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/app_preferences.dart';

/// The four looks: three sands on the night desert, and white sand under a
/// black sun.
enum DunesLook {
  nightTan('night_tan',
      sand: 'tan',
      mark: Color(0xFFF0B75E),
      on: Color(0xFF1C1004),
      now: Color(0xFF58B7FF),
      tag: Color(0xFF8CCBFF),
      grain: Color(0xFFDCBD8E),
      flying: Color(0xFFF6DFB4),
      tooth: Color(0xFFE6CA9C),
      gum: Color(0xFFDDBD8A)),
  nightBlue('night_blue',
      sand: 'blue',
      mark: Color(0xFF86C4FF),
      on: Color(0xFFFFFFFF),
      now: Color(0xFFF3DBAE),
      tag: Color(0xFFF3DBAE),
      grain: Color(0xFF2060A1),
      flying: Color(0xFF5AA4EA),
      tooth: Color(0xFFE6CA9C),
      gum: Color(0xFF5AA4EA)),
  nightWhite('night_white',
      sand: 'white',
      mark: Color(0xFFFFFFFF),
      on: Color(0xFF1C1004),
      now: Color(0xFF58B7FF),
      tag: Color(0xFF8CCBFF),
      grain: Color(0xFFE5DDCF),
      flying: Color(0xFFFFF9EE),
      tooth: Color(0xFFEFE4D2),
      gum: Color(0xFFFFF9EE)),
  blackSun('black_sun',
      sand: 'bone',
      mark: Color(0xFFFFFFFF),
      on: Color(0xFF000000),
      now: Color(0xFFFFFFFF),
      tag: Color(0xFFFFFFFF),
      grain: Color(0xFFDEDEDA),
      flying: Color(0xFFFFFFFF),
      tooth: Color(0xFFF1F1EE),
      gum: Color(0xFFFFFFFF),
      ink: Color(0xFFF1F1EE),
      block: Color(0xBD000000),
      edge: Color(0x24FFFFFF),
      box: Color(0xB3000000),
      desert: 'black');

  const DunesLook(
    this.id, {
    required this.sand,
    required this.mark,
    required this.on,
    required this.now,
    required this.tag,
    required this.grain,
    required this.flying,
    required this.tooth,
    required this.gum,
    this.ink = const Color(0xFFF3E8D9),
    this.block = const Color(0xAD0C0704),
    this.edge,
    this.box = const Color(0x9E060403),
    this.desert = 'night',
  }) : lightKey = 'dunes.$id';

  /// What is saved.
  final String id;

  /// Theme brightness's key (`ThemeLight`): the desert follows it, the sand
  /// doesn't.
  final String lightKey;

  /// The slab's picture (assets/dunes/sand_*.jpg).
  final String sand;

  /// The open group and tab, the generic accent.
  final Color mark;

  /// Text on the sand.
  final Color on;

  /// The time line and a programme's progress; NOW PLAYING.
  final Color now, tag;

  /// A grain lying still (the slab's own colour, or the block would show a
  /// seam) and one in the wind.
  final Color grain, flying;

  /// The mouth in the empty preview.
  final Color tooth, gum;

  /// Text off the sand.
  final Color ink;

  /// A programme's box, its edge (none on the night desert) and the
  /// preview's / menus' box.
  final Color block, box;
  final Color? edge;

  /// The ground's pictures (assets/dunes): with its moons or its sun for
  /// the guide with its preview, calm for everywhere else.
  final String desert;
  String get ground => 'assets/dunes/$desert.jpg';
  String get calm => 'assets/dunes/${desert}_calm.jpg';

  /// The desert's darkest: behind a list over the video.
  Color get dark => block.withValues(alpha: 1);

  Color get soft => ink.withValues(alpha: .80);
  Color get line => ink.withValues(alpha: .25);

  static DunesLook? of(String id) {
    for (final l in values) {
      if (l.id == id) return l;
    }
    return null;
  }
}

class Dunes extends InheritedWidget {
  const Dunes({super.key, required this.look, required super.child});

  /// Null = the look is off here.
  final DunesLook? look;

  /// The look above [context], or null when it's off.
  static DunesLook? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<Dunes>()?.look;

  static bool isOn(BuildContext context) => of(context) != null;

  /// The look above [context], or without a scope the viewer's setting
  /// (Settings pages are routes of their own). As `Filament.effective`.
  static DunesLook? effective(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<Dunes>();
    if (scope != null) return scope.look;
    return context.watch<AppPreferences?>()?.dunesOn;
  }

  /// [base] with the look's accent. Every mark is light, so what is written
  /// on it is dark.
  static ColorScheme scheme(DunesLook look, ColorScheme base) =>
      _schemes[(look, base)] ??= base.copyWith(
          primary: look.mark,
          onPrimary: const Color(0xFF120B05),
          primaryContainer: look.mark,
          onPrimaryContainer: look.mark,
          secondary: look.mark,
          onSecondary: const Color(0xFF120B05),
          secondaryContainer: look.mark.withValues(alpha: .18),
          onSecondaryContainer: look.mark,
          tertiary: look.mark);
  static final _schemes = <(DunesLook, ColorScheme), ColorScheme>{};

  /// The look's type. [weight] 100-900.
  static TextStyle text(double size,
          {double weight = 400, required Color color, double spacing = 0}) =>
      TextStyle(
          fontFamily: 'Jost',
          fontSize: size,
          // The font's own line is half as tall again as its letters.
          height: 1.2,
          color: color,
          letterSpacing: spacing,
          fontWeight: weight >= 600
              ? FontWeight.w600
              : weight >= 500
                  ? FontWeight.w500
                  : weight < 350
                      ? FontWeight.w300
                      : FontWeight.w400,
          fontVariations: [FontVariation('wght', weight)]);

  @override
  bool updateShouldNotify(Dunes old) => look != old.look;
}
