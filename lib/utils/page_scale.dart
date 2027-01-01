// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

import '../services/app_preferences.dart';
import 'desktop_platform.dart';

/// How much bigger than on a 960x540 TV box the title pages (a movie, a
/// show) and the What's New slideshows are drawn on a bigger screen.
///
/// They grow with the screen, up to [tvMost]: right from the couch. On a
/// computer the lists beside them don't grow, so opening a movie on a
/// 2560x1440 monitor looked like the app had zoomed in (GitHub #88,
/// 2026-12-30). There the most follows Interface size: Large, or Layout on
/// TV, keeps the couch's.
class PageScale {
  PageScale._();

  static const double tvMost = 2.2;
  static const double computerMost = 1.35;

  /// The most on this device. [uiSize] and [layoutMode] as in
  /// [AppPreferences].
  static double most({required String uiSize, required String layoutMode}) {
    if (!isDesktopTarget || layoutMode == 'tv') return tvMost;
    return switch (uiSize) {
      'compact' => 1.0,
      'large' => tvMost,
      _ => computerMost,
    };
  }

  /// [most] with the viewer's settings; [context] rebuilds when it changes.
  /// Call it in `build`, not in a LayoutBuilder (`select` can't there).
  static double mostOf(BuildContext context) {
    if (!isDesktopTarget) return tvMost;
    return context.select<AppPreferences?, double>((p) => p == null
        ? computerMost
        : most(uiSize: p.uiSize, layoutMode: p.layoutMode));
  }

  static double of(Size screen, double most) =>
      math.min(screen.width / 960, screen.height / 540).clamp(1.0, most);
}
