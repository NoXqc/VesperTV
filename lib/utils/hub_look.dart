// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

/// Settings > Appearance > Movies & TV Shows > Media Hub look.
enum HubLook {
  /// Tall strips of the titles' pictures; the one in use opens.
  slices,

  /// The title in use fills the screen, one row of cards along the bottom.
  full,
  classic;

  static HubLook decode(String? id) =>
      values.where((v) => v.name == id).firstOrNull ?? slices;
}
