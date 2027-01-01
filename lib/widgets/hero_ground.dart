// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../utils/hero_look.dart';
import '../utils/phone_layout.dart';
import '../utils/theme_light.dart';

/// A hero's ground under a page: one picture, at this device's Theme
/// brightness as it is drawn (no layer of its own).
class HeroGround extends StatelessWidget {
  const HeroGround(this.look, {super.key, this.dim = 0, this.width});

  final HeroLook look;

  /// How much black over it (pages of small text).
  final double dim;

  /// Decoded this wide: a theme's little picture in Settings. Null = a page.
  final int? width;

  @override
  Widget build(BuildContext context) {
    // A phone held upright shows a quarter of the picture's width: the part
    // with something in it, darker, as its lists run over all of it.
    final size = MediaQuery.maybeSizeOf(context);
    final upright =
        width == null && size != null && PhoneLayout.portrait(size);
    final light = ThemeLight.filter(look.lightKey,
        dim: upright ? math.max(dim, 0.4) : dim);
    return ColoredBox(
      color: Colors.black,
      child: Image.asset(
        look.picture,
        cacheWidth: width,
        fit: BoxFit.cover,
        alignment: upright ? Alignment(look.upright, 0) : Alignment.center,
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
