// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:ui' show Size;

/// The phone layout's size rule, shared by every screen that has one.
///
/// A phone = under 600 wide, and under [uprightMax] when held upright: an
/// open iPhone Duo is 626 x 890, and got the TV layout squeezed into it
/// (owner, 2026-12-30); a 7-inch tablet (600 x 960) too. Bigger open
/// phones (750 and up) keep the TV layout, which has the room there.
///
/// Settings > Appearance > Size, language & clock > Layout > Phone
/// ([forced], layout mode `phone_tall`) makes any screen taller than it is
/// wide a phone too: a car's portrait screen or a tablet held upright, 700-
/// 900 wide (owner, 2026-12-20). Layout > TV ([tvPicked]) keeps the TV
/// layout from 600 up. A wide screen keeps the usual rule, so a TV box is
/// never changed by any of it.
class PhoneLayout {
  PhoneLayout._();

  /// The saved layout mode for "Phone".
  static const mode = 'phone_tall';

  /// How wide a screen held upright can be and still be a phone by itself.
  static const uprightMax = 700.0;

  /// Set from AppPreferences.layoutMode ([follow]).
  static bool forced = false;
  static bool tvPicked = false;

  static void follow(String layoutMode) {
    forced = layoutMode == mode;
    tvPicked = layoutMode == 'tv';
  }

  static bool _tall(Size s) => s.height > s.width;

  /// A phone held upright: TvHomeScreen's one-column layout (`_compact`).
  static bool portrait(Size s) =>
      _tall(s) && (forced || s.width < (tvPicked ? 600 : uprightMax));

  /// A phone-width screen: the screens that switch on width alone.
  static bool narrow(Size s) => s.width < 600 || portrait(s);

  /// [narrow], for the screens Layout > Phone leaves as they are on a car's
  /// screen or a tablet (they have the room there).
  static bool slim(Size s) =>
      s.width < 600 || (portrait(s) && s.width < uprightMax);
}
