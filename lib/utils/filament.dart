// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

/// Settings > Appearance > Theme > Filament (owner, 2026-12-22, from
/// mock-ups and a demo on their own TV: "Colours looks great"). A poster
/// instead of panels: thin lines, big condensed type, no boxes, on black,
/// very dark red, very dark green or very dark blue. The lines carry light: once the
/// remote rests a spark leaves the clock and runs along them to what it is
/// on, then the programme's start time is drawn in light
/// (widgets/filament_light.dart). **Borderless** hides the lines; the
/// spark still runs where they were.
///
/// The TV home in columns (TVs, computers, a phone held sideways) wears the
/// whole look; Home and the Settings pages get its ground. Never with Frost,
/// OLED black or the Vesper theme (`AppPreferences.filamentOn`).
///
/// Cost, measured on the owner's Homatics (dev-notes/features.md): the page
/// draws cheaper than the boxes it replaces. Keep it so: the ground and
/// every glow are painted once into images, no live blur, and nothing moves
/// while the remote does.
library;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/cyberpunk_palette.dart';
import '../services/app_preferences.dart';
import 'theme_light.dart';

/// Filament's ground: the light part, the middle and the edges. Its light is
/// the app's gold on each of them ([vesperGold], which was black's and
/// oxblood's first).
enum FilamentGround {
  black('black', Color(0xFF0B0B0A), Color(0xFF0B0B0A), Color(0xFF0B0B0A)),
  // All darker than the Vesper theme's Deep blue (about a third of its light at
  // the brightest spot). In 1401 they were 3A0A10, like red wine on the
  // owner's TV ("a little more red ... and a bit darker"), and 09241A
  // ("green darker too").
  oxblood('oxblood', Color(0xFF350604), Color(0xFF1A0302), Color(0xFF090101)),
  forest('forest', Color(0xFF061D13), Color(0xFF030E09), Color(0xFF010402)),
  // "People want to see a very dark blue" (owner, 2026-12-23).
  midnight('midnight', Color(0xFF051533), Color(0xFF030B1C), Color(0xFF01040B));

  const FilamentGround(this.id, this._glow, this._middle, this._edge)
      : lightKey = 'filament.$id';

  /// What is saved.
  final String id;
  final Color _glow, _middle, _edge;

  /// Theme brightness's key.
  final String lightKey;

  /// As this device draws them ([ThemeLight]).
  Color get glow => ThemeLight.on(lightKey, _glow);
  Color get middle => ThemeLight.on(lightKey, _middle);
  Color get edge => ThemeLight.on(lightKey, _edge);

  static FilamentGround? of(String id) {
    for (final g in values) {
      if (g.id == id) return g;
    }
    return null;
  }
}

class Filament extends InheritedWidget {
  Filament(
      {super.key,
      required this.ground,
      this.borderless = false,
      this.numbers = true,
      required super.child});

  /// Null = the look is off here.
  final FilamentGround? ground;

  /// No lines between rows, programmes and columns.
  final bool borderless;

  /// A number beside each group; off = only its name.
  final bool numbers;
  final int _light = ThemeLight.version;

  /// The look above [context], or null when it's off.
  static Filament? of(BuildContext context) {
    final f = context.dependOnInheritedWidgetOfExactType<Filament>();
    return f?.ground == null ? null : f;
  }

  static bool isOn(BuildContext context) => of(context) != null;

  /// The ground above [context], or without a scope the viewer's setting
  /// (Settings pages are routes of their own). As `VesperSky.effective`.
  static FilamentGround? effective(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<Filament>();
    if (scope != null) return scope.ground;
    return context.watch<AppPreferences?>()?.filamentOn;
  }

  /// Warm white: the text, the selected block, the time line.
  static const cream = Color(0xFFF2EEE3);
  static Color dim(double alpha) => cream.withValues(alpha: alpha);

  /// The stronger lines (under the tabs, around the hours) and the quiet
  /// ones between rows and programmes.
  static final Color rule = dim(0.38);
  static final Color hairline = dim(0.20);

  /// A line's side, or none when [borderless].
  BorderSide side(Color color, {double width = 0.75}) =>
      borderless ? BorderSide.none : BorderSide(color: color, width: width);

  /// The light's colour: the viewer's theme colour, the gold with Dark / Gold
  /// (and for who had Platinum there, `AppPreferences._paletteOf`).
  static Color lightOf(CyberpunkPalette palette) => palette.primary;

  /// [base] with the light as its accent.
  static ColorScheme scheme(
          FilamentGround ground, CyberpunkPalette palette, ColorScheme base) =>
      _schemes[(ground, ground.edge, palette, base)] ??= () {
        final light = lightOf(palette);
        return base.copyWith(
            primary: light,
            onPrimary: ground.edge,
            primaryContainer: light,
            onPrimaryContainer: light,
            tertiary: light);
      }();
  static final _schemes =
      <(FilamentGround, Color, CyberpunkPalette, ColorScheme), ColorScheme>{};

  // ---- type

  /// The big condensed titles, numbers and clock.
  static TextStyle poster(double size, {Color color = cream}) => TextStyle(
      fontFamily: 'Anton', fontSize: size, height: 1.12, color: color);

  /// Rows, tabs and programmes. [weight] 400-800.
  static TextStyle text(double size,
          {double weight = 500, Color color = cream, double spacing = 0}) =>
      TextStyle(
          fontFamily: 'Archivo',
          fontSize: size,
          color: color,
          letterSpacing: spacing,
          fontWeight: weight >= 650 ? FontWeight.w700 : FontWeight.w500,
          fontVariations: [FontVariation('wght', weight)]);

  /// Times, channel lines and small marks.
  static TextStyle mono(double size, {Color color = cream}) => TextStyle(
      fontFamily: 'VesperMono',
      fontSize: size,
      letterSpacing: size * 0.09,
      color: color);

  /// A programme's title as a poster: the big part and the line under it.
  /// "Hockey LNH : Flyers c. Bruins" splits at the colon when what comes
  /// before it is short; else the title is the big part.
  static (String, String?) split(String title) {
    final at = title.indexOf(':');
    if (at < 2 || at > 24) return (title.trim(), null);
    final head = title.substring(0, at).trim();
    final rest = title.substring(at + 1).trim();
    // "20:15 news", "Mission: x" with nothing after it.
    if (rest.length < 3 || RegExp(r'\d$').hasMatch(head)) {
      return (title.trim(), null);
    }
    return (head, rest);
  }

  @override
  bool updateShouldNotify(Filament old) =>
      ground != old.ground ||
      _light != old._light ||
      borderless != old.borderless ||
      numbers != old.numbers;
}
