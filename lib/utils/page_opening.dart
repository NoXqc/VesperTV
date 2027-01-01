// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// Settings > Appearance > Menu & tabs > Page opening (per viewer, Android): how a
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

  /// The new page slides in from the right over the old one, which stays
  /// still, and back out on Back: Apple TV's way (owner, 2026-12-23, in
  /// place of a 120 ms fade nobody could see: "Apple TV does that from
  /// preview to full screen and it's not bad").
  slide('slide'),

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
        slide => _slide,
        instant => _instant,
      };

  static final _slide = _android(const SlidePageTransitionsBuilder());
  static final _instant = _android(const InstantPageTransitionsBuilder());

  static PageTransitionsTheme _android(PageTransitionsBuilder builder) =>
      PageTransitionsTheme(builders: {
        ...const PageTransitionsTheme().builders,
        TargetPlatform.android: builder,
      });
}

/// [PageOpening.slide]. No `delegatedTransition`: the page underneath is
/// drawn as it is, and a video playing in it keeps its place.
class SlidePageTransitionsBuilder extends PageTransitionsBuilder {
  const SlidePageTransitionsBuilder();

  /// The movement itself. The routes' own times below are longer: it starts
  /// once the page's first frame is built, which takes a weak box 100-500
  /// ms. On the route's clock alone it would be over before it was seen, as
  /// the short fade was.
  static const slide = Duration(milliseconds: 280);

  static const opening = Duration(milliseconds: 600);
  static const closing = Duration(milliseconds: 450);

  @override
  Duration get transitionDuration => opening;

  @override
  Duration get reverseTransitionDuration => closing;

  @override
  Widget buildTransitions<T>(
          PageRoute<T> route,
          BuildContext context,
          Animation<double> animation,
          Animation<double> secondaryAnimation,
          Widget child) =>
      _SlideOver(animation: animation, child: child);
}

class _SlideOver extends StatefulWidget {
  const _SlideOver({required this.animation, required this.child});
  final Animation<double> animation;
  final Widget child;

  @override
  State<_SlideOver> createState() => _SlideOverState();
}

class _SlideOverState extends State<_SlideOver> {
  /// How far to the right the page is: 0 = in its place, 1 = off the screen.
  double _x = 0;

  /// On its way out; null = at rest.
  bool? _out;

  double _startX = 0;

  /// The route's clock when the movement started; null = the first frame of
  /// this way isn't drawn yet.
  double? _from;
  bool _drawn = false;

  @override
  void initState() {
    super.initState();
    _waitForFrame();
  }

  void _waitForFrame() {
    _drawn = false;
    WidgetsBinding.instance.addPostFrameCallback((_) => _drawn = true);
  }

  void _turn(bool out) {
    final opening = _out == null && !out;
    _startX = opening ? 1 : _x;
    _x = _startX;
    _out = out;
    _from = null;
    // Flutter builds a new page out of sight first, its clock at the end
    // (HeroController): that frame was the one to wait for.
    if (!opening) _waitForFrame();
  }

  double _place() {
    final status = widget.animation.status;
    if (!status.isAnimating) {
      _out = null;
      return _x = status.isCompleted ? 0 : 1;
    }
    final out = status == AnimationStatus.reverse;
    if (out != _out) _turn(out);
    final at = widget.animation.value;
    if (_from == null) {
      if (!_drawn) return _x;
      _from = at;
    }
    final from = _from!;
    final whole = out
        ? SlidePageTransitionsBuilder.closing
        : SlidePageTransitionsBuilder.opening;
    // What is left of the route's time when the first frame took most of it.
    final span = math.min(
        out ? from : 1 - from,
        SlidePageTransitionsBuilder.slide.inMilliseconds /
            whole.inMilliseconds);
    final done = span <= 0 ? 1.0 : ((at - from).abs() / span).clamp(0.0, 1.0);
    final end = out ? 1.0 : 0.0;
    return _x = _startX + (end - _startX) * Curves.easeOutCubic.transform(done);
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: widget.animation,
        builder: (_, child) => FractionalTranslation(
            translation: Offset(_place(), 0), child: child),
        child: widget.child,
      );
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
