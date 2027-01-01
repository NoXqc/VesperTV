// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:math' as math;
import 'dart:ui' show Size;

/// How tall the Timeline guide's small player is on a tablet (an iPad, an
/// Android tablet, an open foldable).
///
/// A TV's is 160 of its 540: three tenths of the picture. The same 160 on an
/// iPad's 834 - 1366 was a stamp in the corner (a viewer's photo, 2027-01-01).
/// A computer has its own rule (half the window).
class TabletPreview {
  TabletPreview._();

  /// What the TV layout has, and the least a tablet gets.
  static const base = 160.0;

  /// Under this, what is left beside the picture is too thin for the
  /// programme's details: they stay out until the columns fold.
  static const detailsMin = 180.0;

  /// A third of the [screen]'s height, or the whole row when that is less: a
  /// tablet held upright has little width left beside its [columns] (the tabs
  /// folded, the groups open). Counted with the groups open at all times, so
  /// the guide doesn't jump when they fold.
  static double height(Size screen, {required double columns}) => math.max(
      base,
      math
          .min(screen.height / 3, (screen.width - columns) * 9 / 16)
          .floorToDouble());

  /// [wanted] in the [room] the guide and its preview share: an on-screen
  /// keyboard takes half of it, and the channels need what is left.
  static double fit(double wanted, double room) =>
      math.min(wanted, math.max(base, room * 0.45));
}
