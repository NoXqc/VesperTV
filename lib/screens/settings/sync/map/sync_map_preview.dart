// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../../services/app_preferences.dart';
import '../../../../services/cloud_sync.dart' show SyncDeviceSlot;
import '../../../../services/cloud_sync_service.dart';
import '../../../../services/playlist_manager.dart';
import '../../../../services/sync_map.dart';
import '../../../../services/sync_map_cursor.dart';
import '../../../../services/viewer_profile_service.dart';
import 'constellation_view.dart';
import 'orbit_view.dart';
import 'sync_map_view.dart';

/// The Sync page's Sync map tab: the viewer's map as a still picture. The
/// map itself needs a whole page (the pane beside Settings' categories is
/// too small to walk through), so this is that page drawn smaller; a click
/// opens it ([onOpen]). Nothing here takes the remote.
class SyncMapPreview extends StatefulWidget {
  const SyncMapPreview({super.key, required this.slots, required this.onOpen});

  final List<SyncDeviceSlot> slots;
  final VoidCallback onOpen;

  @override
  State<SyncMapPreview> createState() => _SyncMapPreviewState();
}

class _SyncMapPreviewState extends State<SyncMapPreview> {
  late final _sync = context.read<CloudSyncService>();
  late final _viewers = context.read<ViewerProfileService>();
  late final _playlists = context.read<PlaylistManager>();
  late final SyncMapDraft _draft = SyncMapDraft(_read());

  SyncMapData _read() => SyncMapData.read(
      sync: _sync,
      viewers: _viewers,
      playlists: _playlists,
      slots: widget.slots);

  @override
  void initState() {
    super.initState();
    _draft.addListener(_drawn);
    for (final Listenable l in [_sync, _viewers, _playlists]) {
      l.addListener(_changed);
    }
  }

  @override
  void didUpdateWidget(SyncMapPreview old) {
    super.didUpdateWidget(old);
    // The parent is building: the draft's news waits for the next frame.
    if (!identical(old.slots, widget.slots)) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _changed());
    }
  }

  @override
  void dispose() {
    for (final Listenable l in [_sync, _viewers, _playlists]) {
      l.removeListener(_changed);
    }
    _draft.dispose();
    super.dispose();
  }

  /// Redraws only when one of the map's facts changed ([SyncMapDraft.update]).
  void _changed() {
    if (mounted) _draft.update(_read());
  }

  void _drawn() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final chosen =
        context.select<AppPreferences, SyncMapLook?>((p) => p.syncMapLook);
    final wanted =
        context.select<AppPreferences, SyncMapStart>((p) => p.syncMapStart);
    final data = _draft.data;
    if (data.devices.isEmpty) return const SizedBox.shrink();
    final start = data.profiles.isEmpty ? SyncMapStart.devices : wanted;
    final tree = SyncMapTree(_draft, start);
    final orbit = (chosen ?? SyncMapLook.automatic(tree)) == SyncMapLook.orbit;
    final view = SyncMapView(
        draft: _draft,
        start: start,
        cursor: SyncMapCursor(
            root: tree.home,
            branch: orbit && tree.branches > 0
                ? tree.firstBranch(tree.home)
                : null),
        focused: false,
        onPoint: (_) {},
        onPress: () {});
    // The page less its title, its Save line and the hint under them.
    final page = MediaQuery.sizeOf(context);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        key: const ValueKey('sync-map-preview'),
        behavior: HitTestBehavior.opaque,
        onTap: widget.onOpen,
        child: ExcludeSemantics(
          child: IgnorePointer(
            child: RepaintBoundary(
              child: FittedBox(
                child: SizedBox(
                  width: page.width - 32,
                  height: page.height - 160,
                  child: orbit
                      ? OrbitView(view: view)
                      : ConstellationView(view: view),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
