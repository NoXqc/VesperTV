// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'sync_map_cursor.dart';

/// Orbit (screens/settings/sync/map/orbit_view.dart): the devices are a strip
/// at the bottom, over it the planets (profiles), over those the moons
/// (playlists) of the chosen planet. Left / Right along the devices and the
/// planets, Up / Down along the moons, which are one above the other.
///
/// The chosen planet stays while the remote goes through the devices ("is
/// Kids on this one too?"), and so does the moon while it goes through the
/// planets: Up, OK, Left, Right, Up is the same playlist on the next profile.
///
/// [firstProfile]: the planet when none was chosen yet (the first one the
/// device shows).
SyncMapCursor orbitMove(SyncMapCursor at, SyncMapKey key, SyncMapCounts n,
    {int firstProfile = 0}) {
  final up = key == SyncMapKey.up, down = key == SyncMapKey.down;
  final side = key == SyncMapKey.left
      ? -1
      : key == SyncMapKey.right
          ? 1
          : 0;
  final chosen = n.profiles == 0
      ? null
      : (at.profile ?? firstProfile).clamp(0, n.profiles - 1);

  /// The chosen planet; with no profiles at all, [none].
  SyncMapCursor planet(SyncMapZone none) => chosen == null
      ? at.to(none)
      : at.to(SyncMapZone.profiles, profile: chosen);

  switch (at.zone) {
    case SyncMapZone.top:
      return down ? planet(SyncMapZone.devices) : at;
    case SyncMapZone.devices:
      if (up) return planet(SyncMapZone.top);
      if (down) return n.bar ? at.to(SyncMapZone.bar, bar: 1) : at;
      final to = at.device + side;
      return to < 0 || to >= n.devices
          ? at
          : at.to(SyncMapZone.devices, device: to, profile: chosen);
    case SyncMapZone.profiles:
      if (up) {
        return n.lists == 0
            ? at.to(SyncMapZone.top)
            : at.to(SyncMapZone.lists,
                profile: chosen, list: at.list.clamp(0, n.lists - 1));
      }
      if (down || chosen == null) return at.to(SyncMapZone.devices);
      final to = chosen + side;
      return to < 0 || to >= n.profiles
          ? at
          : at.to(SyncMapZone.profiles, profile: to);
    case SyncMapZone.lists:
      if (up) {
        return at.list > 0
            ? at.to(SyncMapZone.lists, list: at.list - 1)
            : at.to(SyncMapZone.top);
      }
      return down && at.list + 1 < n.lists
          ? at.to(SyncMapZone.lists, list: at.list + 1)
          : planet(SyncMapZone.devices);
    case SyncMapZone.bar:
      if (up) return at.to(SyncMapZone.devices);
      return side == 0 ? at : at.to(SyncMapZone.bar, bar: side < 0 ? 0 : 1);
  }
}
