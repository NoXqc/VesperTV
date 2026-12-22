// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

/// Settings > Appearance > Movies & TV Shows > Media Hub look.
enum HubLook {
  slices,
  classic;

  static HubLook decode(String? id) =>
      values.where((v) => v.name == id).firstOrNull ?? slices;
}
