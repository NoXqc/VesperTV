// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/foundation.dart';

/// Where the remote is on the sync map (sync_map.dart).
enum SyncMapZone {
  /// The page's top bar (Back, the look): the map lets the remote go.
  top,

  /// What the map starts from: the devices, or the profiles
  /// (`SyncMapStart`).
  roots,

  /// The other kind, as the root under the remote has them.
  branches,
  lists,

  /// Undo / Save.
  bar,
}

enum SyncMapKey { up, down, left, right }

/// How much there is to move over.
@immutable
class SyncMapCounts {
  const SyncMapCounts(
      {required this.roots,
      required this.branches,
      required this.lists,
      required this.bar});
  final int roots, branches, lists;

  /// Undo / Save are there.
  final bool bar;
}

/// The map has one focus node and this place on it, not a node per box: what
/// a look draws may leave out what doesn't fit (CLAUDE.md §10: asking an
/// unbuilt node for the remote does nothing).
@immutable
class SyncMapCursor {
  const SyncMapCursor(
      {this.zone = SyncMapZone.roots,
      this.root = 0,
      this.branch,
      this.list = 0,
      this.bar = 1});

  final SyncMapZone zone;
  final int root;

  /// The branch whose playlists show; null = every branch of the root
  /// (Constellation, on the roots).
  final int? branch;
  final int list;

  /// 0 = Undo, 1 = Save.
  final int bar;

  SyncMapCursor to(SyncMapZone zone,
          {int? root, int? branch, int? list, int? bar, bool all = false}) =>
      SyncMapCursor(
          zone: zone,
          root: root ?? this.root,
          branch: all ? null : branch ?? this.branch,
          list: list ?? this.list,
          bar: bar ?? this.bar);

  /// Still on something after a device, profile or playlist went away.
  SyncMapCursor within(SyncMapCounts n) {
    int at(int i, int count) => i.clamp(0, count < 1 ? 0 : count - 1);
    final b = branch;
    var z = zone;
    if (z == SyncMapZone.bar && !n.bar) z = SyncMapZone.roots;
    if (z == SyncMapZone.lists && n.lists == 0) z = SyncMapZone.branches;
    if (z == SyncMapZone.branches && n.branches == 0) z = SyncMapZone.roots;
    return SyncMapCursor(
        zone: z,
        root: at(root, n.roots),
        branch: b == null || n.branches == 0 ? null : at(b, n.branches),
        list: at(list, n.lists),
        bar: bar);
  }

  @override
  bool operator ==(Object other) =>
      other is SyncMapCursor &&
      other.zone == zone &&
      other.root == root &&
      other.branch == branch &&
      other.list == list &&
      other.bar == bar;

  @override
  int get hashCode => Object.hash(zone, root, branch, list, bar);
}

/// Constellation: three columns. Up / Down in a column, Left / Right across
/// them; Down from a column's end = the bar. [firstBranch] / [firstList]:
/// where Right lands (the first one connected).
SyncMapCursor constellationMove(
    SyncMapCursor at, SyncMapKey key, SyncMapCounts n,
    {int firstBranch = 0, int firstList = 0}) {
  final up = key == SyncMapKey.up, down = key == SyncMapKey.down;
  final left = key == SyncMapKey.left, right = key == SyncMapKey.right;
  SyncMapCursor column(int i, int count, SyncMapCursor Function(int) go) {
    if (up) return i > 0 ? go(i - 1) : at.to(SyncMapZone.top);
    if (i + 1 < count) return go(i + 1);
    return n.bar ? at.to(SyncMapZone.bar, bar: 1) : at;
  }

  switch (at.zone) {
    case SyncMapZone.top:
      return down ? at.to(SyncMapZone.roots, all: true) : at;
    case SyncMapZone.roots:
      if (up || down) {
        return column(at.root, n.roots,
            (i) => at.to(SyncMapZone.roots, root: i, all: true));
      }
      return right && n.branches > 0
          ? at.to(SyncMapZone.branches, branch: firstBranch)
          : at;
    case SyncMapZone.branches:
      if (up || down) {
        return column(at.branch ?? 0, n.branches,
            (i) => at.to(SyncMapZone.branches, branch: i));
      }
      if (left) return at.to(SyncMapZone.roots, all: true);
      return n.lists > 0 ? at.to(SyncMapZone.lists, list: firstList) : at;
    case SyncMapZone.lists:
      if (up || down) {
        return column(
            at.list, n.lists, (i) => at.to(SyncMapZone.lists, list: i));
      }
      return left ? at.to(SyncMapZone.branches) : at;
    case SyncMapZone.bar:
      if (up) return at.to(SyncMapZone.roots, all: true);
      if (left) return at.to(SyncMapZone.bar, bar: 0);
      return right ? at.to(SyncMapZone.bar, bar: 1) : at;
  }
}
