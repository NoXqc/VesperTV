// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

/// Settings > Appearance > Theme > Vesper theme: a night sky with golden
/// stars and now and then a shooting star, in four colours. It was "Deep
/// blue" until 2026-12-23 (owner, 2026-12-18: "use the original non frost
/// theme and create a deep blue toggle for it which takes the black and make
/// it deep sky blue. Add some shooting stars or golden stars in there to
/// keep our originality"; then: "the same colours as filament on the deep
/// blue theme which should become Vesper Theme"). On, under this scope:
/// - the page background is the sky in its [VesperGround]: dark at the
///   edges, lighter where the tabs are, small golden stars baked into it
///   once and now and then a shooting star (`VesperBackdrop`);
/// - the glass of Refined finish, the guide's dark blocks and the top pill
///   are [VesperGround.panelFill] (the ground, see-through) instead of black;
/// - a row the remote isn't on has no box, wash or shadow (OLED black's
///   rule: the tabs and groups read like the guide's channel names).
/// Focus highlights, gold accents, group colours and live styles stay as
/// they are. Never with Frost, OLED black or Filament
/// (`AppPreferences.vesperOn`). The TV home and Home set the scope; Settings
/// pages read the preference ([effective]).
library;

import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

import '../models/cyberpunk_palette.dart';
import '../services/app_preferences.dart';
import 'theme_light.dart';

/// The sky's colours: where the light is, the middle, the edges, and
/// [panel], what was a near-black box on the original look (the guide's
/// blocks on now, its search / day buttons, Refined finish's glass, the top
/// pill), see-through so the sky shows a little.
enum VesperGround {
  /// Pure black (OLED): only the stars light up.
  black('black', Color(0xFF000000), Color(0xFF000000), Color(0xFF000000),
      Color(0xFF000000)),
  // Filament's own two (`FilamentGround`), as the owner tuned them on TV.
  oxblood('oxblood', Color(0xFF350604), Color(0xFF1A0302), Color(0xFF090101),
      Color(0xFF120202)),
  forest('forest', Color(0xFF061D13), Color(0xFF030E09), Color(0xFF010402),
      Color(0xFF020906)),
  // Deep blue's (a step darker after the owner's 1354 photo: "a bit
  // darker"). Unchanged: who had Deep blue on sees the same sky.
  blue('blue', Color(0xFF0C2E63), Color(0xFF061740), Color(0xFF020716),
      Color(0xFF040F2C));

  const VesperGround(
      this.id, this._glow, this._middle, this._edge, this._panel)
      : lightKey = 'vesper.$id';

  /// What is saved.
  final String id;
  final Color _glow, _middle, _edge, _panel;

  /// Theme brightness's key. Pure [black] has nothing to follow it.
  final String lightKey;

  /// As this device draws them ([ThemeLight]).
  Color get glow => ThemeLight.on(lightKey, _glow);
  Color get middle => ThemeLight.on(lightKey, _middle);
  Color get edge => ThemeLight.on(lightKey, _edge);
  Color get panel => ThemeLight.on(lightKey, _panel);

  static const panelAlpha = 0.62;
  Color get panelFill => panel.withValues(alpha: panelAlpha);

  static VesperGround? of(String id) {
    for (final g in values) {
      if (g.id == id) return g;
    }
    return null;
  }
}

class VesperSky extends InheritedWidget {
  VesperSky({super.key, required this.ground, required super.child});

  /// Null = the look is off here.
  final VesperGround? ground;
  final int _light = ThemeLight.version;

  /// Gold stars, white-gold shooting stars, on every ground.
  static const gold = vesperGold;
  static const paleGold = Color(0xFFFFF1C9);

  /// The ground of the scope above [context]; null = off, or no scope.
  static VesperGround? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<VesperSky>()?.ground;

  static bool isOn(BuildContext context) => of(context) != null;

  /// The scope, or without one the viewer's setting (Settings pages are
  /// routes of their own, outside the TV home's scope).
  static VesperGround? effective(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<VesperSky>();
    if (scope != null) return scope.ground;
    // watch, not select: select asserts inside a LayoutBuilder (CLAUDE.md
    // §10 (14)). Null = no AppPreferences above (a widget test).
    return context.watch<AppPreferences?>()?.vesperOn;
  }

  @override
  bool updateShouldNotify(VesperSky oldWidget) =>
      ground != oldWidget.ground || _light != oldWidget._light;
}
