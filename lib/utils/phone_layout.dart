// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:ui' show Size;

/// The phone layout's size rule, shared by every screen that has one.
///
/// A phone = under 600 wide. Settings > Appearance > Size, language & clock > Layout > Phone
/// ([forced], layout mode `phone_tall`) makes any screen taller than it is
/// wide a phone too: a car's portrait screen or a tablet held upright, 700-
/// 900 wide, got the TV layout squeezed into it (owner, 2026-12-20). A wide
/// screen keeps the usual rule, so a TV box is never changed by it.
class PhoneLayout {
  PhoneLayout._();

  /// The saved layout mode for "Phone".
  static const mode = 'phone_tall';

  /// Set from AppPreferences.layoutMode.
  static bool forced = false;

  static bool _tall(Size s) => s.height > s.width;

  /// A phone held upright: TvHomeScreen's one-column layout (`_compact`).
  static bool portrait(Size s) => (s.width < 600 || forced) && _tall(s);

  /// A phone-width screen: the screens that switch on width alone.
  static bool narrow(Size s) => s.width < 600 || (forced && _tall(s));
}
