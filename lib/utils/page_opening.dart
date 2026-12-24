// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// Settings > Appearance > Look > Page opening (per viewer, Android): how a
/// page comes in when it opens, and goes away on Back.
///
/// Flutter's own transition draws two whole pages, each faded and slid, on
/// every frame for 450 ms. On a weak box each full-screen layer costs GPU
/// time (CLAUDE.md §10 "Frame cost on weak boxes"; interface speed audit,
/// SHELL-2), so a viewer can pick a lighter one.
///
/// Set once, on the app's theme ([transitions]): `MaterialPageRoute` reads
/// it there. A route with a transition of its own never looks at it: the
/// player's glide (`PlayerGlideRoute`), the Settings glass panels, Vesper
/// AI's panel, menus, drawers and dialogs.
enum PageOpening {
  /// As before the setting: Android's slide and fade, and the page following
  /// the finger on a phone's back swipe (predictive back).
  standard('standard'),

  /// The new page fades in over the old one, which stays still.
  shortFade('short_fade'),

  /// The new page is there in its first frame, and gone at once on Back.
  instant('instant');

  const PageOpening(this.id);

  /// What is saved.
  final String id;

  /// An unknown or missing value is [standard].
  static PageOpening byId(String? id) =>
      values.firstWhere((o) => o.id == id, orElse: () => standard);

  /// Android only. The builders below replace no other platform's, so a
  /// choice synced to an iPhone, an Apple TV or a computer changes nothing.
  static bool get supported => defaultTargetPlatform == TargetPlatform.android;

  /// For `ThemeData(pageTransitionsTheme:)`; null = Flutter's default. The
  /// same object every time: a theme must come back equal between builds.
  PageTransitionsTheme? get transitions => switch (this) {
        standard => null,
        shortFade => _shortFade,
        instant => _instant,
      };

  static final _shortFade = _android(const ShortFadePageTransitionsBuilder());
  static final _instant = _android(const InstantPageTransitionsBuilder());

  static PageTransitionsTheme _android(PageTransitionsBuilder builder) =>
      PageTransitionsTheme(builders: {
        ...const PageTransitionsTheme().builders,
        TargetPlatform.android: builder,
      });
}

/// [PageOpening.shortFade]. No `delegatedTransition`: the page underneath is
/// drawn as it is.
class ShortFadePageTransitionsBuilder extends PageTransitionsBuilder {
  const ShortFadePageTransitionsBuilder();

  static const fade = Duration(milliseconds: 120);

  @override
  Duration get transitionDuration => fade;

  @override
  Duration get reverseTransitionDuration => fade;

  @override
  Widget buildTransitions<T>(
          PageRoute<T> route,
          BuildContext context,
          Animation<double> animation,
          Animation<double> secondaryAnimation,
          Widget child) =>
      FadeTransition(opacity: animation, child: child);
}

/// [PageOpening.instant]. No time at all either way, as Multiview's route
/// and the on-screen keyboard's.
class InstantPageTransitionsBuilder extends PageTransitionsBuilder {
  const InstantPageTransitionsBuilder();

  @override
  Duration get transitionDuration => Duration.zero;

  @override
  Duration get reverseTransitionDuration => Duration.zero;

  @override
  Widget buildTransitions<T>(
          PageRoute<T> route,
          BuildContext context,
          Animation<double> animation,
          Animation<double> secondaryAnimation,
          Widget child) =>
      child;
}
