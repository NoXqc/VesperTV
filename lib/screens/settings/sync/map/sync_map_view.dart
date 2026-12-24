// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/material.dart';

import '../../../../l10n/l10n.dart';
import '../../../../services/sync_map.dart';
import '../../../../services/sync_map_cursor.dart';

/// What the page hands a look of the sync map (constellation_view.dart,
/// orbit_view.dart). A look draws [draft] with the remote at [cursor]; it
/// holds no focus and takes no key itself: the page has the one focus node,
/// moves the cursor and shows Undo / Save and the hint under the look.
class SyncMapView {
  const SyncMapView(
      {required this.draft,
      this.start = SyncMapStart.devices,
      required this.cursor,
      required this.focused,
      required this.onPoint,
      required this.onPress,
      this.onHold});

  final SyncMapDraft draft;

  /// What the map starts from; [tree] says what each place stands for.
  final SyncMapStart start;
  final SyncMapCursor cursor;

  /// The remote is on the map (not on Back or the look's button): only then
  /// is the cursor's box lit.
  final bool focused;

  /// A click or tap on something the cursor isn't on: the cursor goes there.
  final ValueChanged<SyncMapCursor> onPoint;

  /// OK, or a click on what the cursor is on: connect / disconnect (a
  /// root: on to its branches; a planet of Orbit: on to its playlists).
  final VoidCallback onPress;

  /// A long press on a box that OK goes on from ([tap]'s `holds`): connect /
  /// disconnect it, as a held OK does.
  final ValueChanged<SyncMapCursor>? onHold;

  SyncMapData get data => draft.data;

  SyncMapTree get tree => SyncMapTree(draft, start);

  /// A box of the map: the click rule above, and what a screen reader says.
  Widget tap(SyncMapCursor at,
          {required String label,
          bool? checked,
          bool selected = false,
          bool holds = false,
          required Widget child}) =>
      Semantics(
        button: true,
        label: label,
        checked: checked,
        selected: selected,
        focusable: true,
        focused: focused && at == cursor,
        excludeSemantics: true,
        onTap: () => _press(at),
        onLongPress: holds ? () => onHold?.call(at) : null,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _press(at),
              onLongPress: holds ? () => onHold?.call(at) : null,
              child: child),
        ),
      );

  void _press(SyncMapCursor at) => at == cursor ? onPress() : onPoint(at);
}

/// A device's name on the map.
String syncMapDeviceName(SyncMapDevice d) =>
    d.name.isEmpty ? tr('A device without a name') : d.name;

String syncMapDeviceCount(int n) =>
    n == 1 ? tr('1 device') : tr('{n} devices', {'n': n});

String syncMapListCount(int n) => n == 0
    ? tr('No playlist')
    : n == 1
        ? tr('1 playlist')
        : tr('{n} playlists', {'n': n});

IconData syncMapDeviceIcon(SyncMapDevice d) => switch (d.kind) {
      'tv' => Icons.tv,
      'phone' => Icons.smartphone,
      'computer' => Icons.computer,
      _ => Icons.devices_other,
    };

/// Vesper's four-point star around [c], [r] to a point.
void addVesperStar(Path path, Offset c, double r) {
  final w = r * 0.24;
  path
    ..moveTo(c.dx, c.dy - r)
    ..lineTo(c.dx + w, c.dy - w)
    ..lineTo(c.dx + r, c.dy)
    ..lineTo(c.dx + w, c.dy + w)
    ..lineTo(c.dx, c.dy + r)
    ..lineTo(c.dx - w, c.dy + w)
    ..lineTo(c.dx - r, c.dy)
    ..lineTo(c.dx - w, c.dy - w)
    ..close();
}
