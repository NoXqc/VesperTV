// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'sync_map_cursor.dart';

/// Orbit (screens/settings/sync/map/orbit_view.dart): the roots (the devices,
/// or the profiles) are a strip at the bottom, over it the planets (the
/// branches), over those the moons (playlists) of the chosen planet. Left /
/// Right along the strip and the planets, Up / Down along the moons, which
/// are one above the other.
///
/// The chosen planet stays while the remote goes along the strip ("is Kids
/// on this one too?"), and so does the moon while it goes through the
/// planets: Up, OK, Left, Right, Up is the same playlist on the next planet.
///
/// [firstBranch]: the planet when none was chosen yet (the first one
/// connected).
SyncMapCursor orbitMove(SyncMapCursor at, SyncMapKey key, SyncMapCounts n,
    {int firstBranch = 0}) {
  final up = key == SyncMapKey.up, down = key == SyncMapKey.down;
  final side = key == SyncMapKey.left
      ? -1
      : key == SyncMapKey.right
          ? 1
          : 0;
  final chosen = n.branches == 0
      ? null
      : (at.branch ?? firstBranch).clamp(0, n.branches - 1);

  /// The chosen planet; with no planet at all, [none].
  SyncMapCursor planet(SyncMapZone none) => chosen == null
      ? at.to(none)
      : at.to(SyncMapZone.branches, branch: chosen);

  switch (at.zone) {
    case SyncMapZone.top:
      return down ? planet(SyncMapZone.roots) : at;
    case SyncMapZone.roots:
      if (up) return planet(SyncMapZone.top);
      if (down) return n.bar ? at.to(SyncMapZone.bar, bar: 1) : at;
      final to = at.root + side;
      return to < 0 || to >= n.roots
          ? at
          : at.to(SyncMapZone.roots, root: to, branch: chosen);
    case SyncMapZone.branches:
      if (up) {
        return n.lists == 0
            ? at.to(SyncMapZone.top)
            : at.to(SyncMapZone.lists,
                branch: chosen, list: at.list.clamp(0, n.lists - 1));
      }
      if (down || chosen == null) return at.to(SyncMapZone.roots);
      final to = chosen + side;
      return to < 0 || to >= n.branches
          ? at
          : at.to(SyncMapZone.branches, branch: to);
    case SyncMapZone.lists:
      if (up) {
        return at.list > 0
            ? at.to(SyncMapZone.lists, list: at.list - 1)
            : at.to(SyncMapZone.top);
      }
      return down && at.list + 1 < n.lists
          ? at.to(SyncMapZone.lists, list: at.list + 1)
          : planet(SyncMapZone.roots);
    case SyncMapZone.bar:
      if (up) return at.to(SyncMapZone.roots);
      return side == 0 ? at : at.to(SyncMapZone.bar, bar: side < 0 ? 0 : 1);
  }
}
