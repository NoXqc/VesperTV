// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

/// Settings > Appearance > Movies & TV Shows > Movies & TV Shows look.
enum OnDemandLook {
  /// The provider's categories, a row of posters each.
  categories,

  /// A page like the Media Hub's (`OnDemandScreen`), drawn as its look of the
  /// same name.
  slices,
  full;

  static OnDemandLook decode(String? id) =>
      values.where((v) => v.name == id).firstOrNull ?? categories;
}
