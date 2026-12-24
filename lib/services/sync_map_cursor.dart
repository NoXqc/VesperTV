// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/foundation.dart';

/// Where the remote is on the sync map (sync_map.dart).
enum SyncMapZone {
  /// The page's top bar (Back, the look): the map lets the remote go.
  top,
  devices,
  profiles,
  lists,

  /// Undo / Save.
  bar,
}

enum SyncMapKey { up, down, left, right }

/// How much there is to move over.
@immutable
class SyncMapCounts {
  const SyncMapCounts(
      {required this.devices,
      required this.profiles,
      required this.lists,
      required this.bar});
  final int devices, profiles, lists;

  /// Undo / Save are there.
  final bool bar;
}

/// The map has one focus node and this place on it, not a node per box: what
/// a look draws may leave out what doesn't fit (CLAUDE.md §10: asking an
/// unbuilt node for the remote does nothing).
@immutable
class SyncMapCursor {
  const SyncMapCursor(
      {this.zone = SyncMapZone.devices,
      this.device = 0,
      this.profile,
      this.list = 0,
      this.bar = 1});

  final SyncMapZone zone;
  final int device;

  /// The profile whose playlists show; null = every profile of the device
  /// (Constellation, on the devices).
  final int? profile;
  final int list;

  /// 0 = Undo, 1 = Save.
  final int bar;

  SyncMapCursor to(SyncMapZone zone,
          {int? device, int? profile, int? list, int? bar, bool all = false}) =>
      SyncMapCursor(
          zone: zone,
          device: device ?? this.device,
          profile: all ? null : profile ?? this.profile,
          list: list ?? this.list,
          bar: bar ?? this.bar);

  /// Still on something after a device, profile or playlist went away.
  SyncMapCursor within(SyncMapCounts n) {
    int at(int i, int count) => i.clamp(0, count < 1 ? 0 : count - 1);
    final p = profile;
    var z = zone;
    if (z == SyncMapZone.bar && !n.bar) z = SyncMapZone.devices;
    if (z == SyncMapZone.lists && n.lists == 0) z = SyncMapZone.profiles;
    if (z == SyncMapZone.profiles && n.profiles == 0) z = SyncMapZone.devices;
    return SyncMapCursor(
        zone: z,
        device: at(device, n.devices),
        profile: p == null || n.profiles == 0 ? null : at(p, n.profiles),
        list: at(list, n.lists),
        bar: bar);
  }

  @override
  bool operator ==(Object other) =>
      other is SyncMapCursor &&
      other.zone == zone &&
      other.device == device &&
      other.profile == profile &&
      other.list == list &&
      other.bar == bar;

  @override
  int get hashCode => Object.hash(zone, device, profile, list, bar);
}

/// Constellation: three columns. Up / Down in a column, Left / Right across
/// them; Down from a column's end = the bar. [firstProfile] / [firstList]:
/// where Right lands (the first one connected).
SyncMapCursor constellationMove(
    SyncMapCursor at, SyncMapKey key, SyncMapCounts n,
    {int firstProfile = 0, int firstList = 0}) {
  final up = key == SyncMapKey.up, down = key == SyncMapKey.down;
  final left = key == SyncMapKey.left, right = key == SyncMapKey.right;
  SyncMapCursor column(int i, int count, SyncMapCursor Function(int) go) {
    if (up) return i > 0 ? go(i - 1) : at.to(SyncMapZone.top);
    if (i + 1 < count) return go(i + 1);
    return n.bar ? at.to(SyncMapZone.bar, bar: 1) : at;
  }

  switch (at.zone) {
    case SyncMapZone.top:
      return down ? at.to(SyncMapZone.devices, all: true) : at;
    case SyncMapZone.devices:
      if (up || down) {
        return column(at.device, n.devices,
            (i) => at.to(SyncMapZone.devices, device: i, all: true));
      }
      return right && n.profiles > 0
          ? at.to(SyncMapZone.profiles, profile: firstProfile)
          : at;
    case SyncMapZone.profiles:
      if (up || down) {
        return column(at.profile ?? 0, n.profiles,
            (i) => at.to(SyncMapZone.profiles, profile: i));
      }
      if (left) return at.to(SyncMapZone.devices, all: true);
      return n.lists > 0 ? at.to(SyncMapZone.lists, list: firstList) : at;
    case SyncMapZone.lists:
      if (up || down) {
        return column(
            at.list, n.lists, (i) => at.to(SyncMapZone.lists, list: i));
      }
      return left ? at.to(SyncMapZone.profiles) : at;
    case SyncMapZone.bar:
      if (up) return at.to(SyncMapZone.devices, all: true);
      if (left) return at.to(SyncMapZone.bar, bar: 0);
      return right ? at.to(SyncMapZone.bar, bar: 1) : at;
  }
}
