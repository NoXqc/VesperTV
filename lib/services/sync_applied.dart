// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import '../utils/constants.dart';
import 'cloud_sync_service.dart' show isHistoryKey;
import 'profile_keys.dart';
import 'sync_parts.dart';

/// What the running app reads again after a sync wrote settings
/// (`CloudSyncService.onApplied`, main.dart): only what they concern, since
/// a big playlist's reload is felt on a TV box. Every key
/// `StorageService.isLiveSyncKey` lets through is either read from storage on
/// each use or covered here.
class SyncApplied {
  SyncApplied(Set<String> keys, {required String viewerId})
      : _keys = {
          for (final k in keys)
            // Another profile's settings: read when it is switched to.
            if (profileKeyOwner(k) case final owner
                when owner == null || owner == viewerId)
              k.split(AppConstants.viewerKeySuffix).first,
        };

  final Set<String> _keys;

  bool has(String key) => _keys.contains(key);
  bool _part(Set<SyncPart?> parts) => _keys
      .any((k) => !_ownReload.contains(k) && parts.contains(syncPartOf(k)));

  /// In the playlists' part, nothing the loaded playlists keep.
  static const _ownReload = {
    AppConstants.keyTuliprox,
    AppConstants.keyDispatcharr,
    AppConstants.keyDispatcharrSources,
    AppConstants.keyRefreshInterval,
    AppConstants.keyRefreshHourly,
    AppConstants.keyGuideShifts,
    AppConstants.keyProviderExpiryNoticeDay,
    AppConstants.keyCatchupTsPlaylists,
    AppConstants.keyContentUpdateTime,
  };

  /// `PlaylistManager.applyActiveViewer`: favourites, groups, hides, order,
  /// editor changes; null = the profiles themselves.
  bool get playlists =>
      _part(const {null, SyncPart.playlists, SyncPart.favourites});

  /// `PlaybackService.reloadForViewer`: Continue Watching and its stars.
  bool get recents => playlists || _part(const {SyncPart.history});

  /// `AppPreferences.reloadAfterSync`: every setting it keeps.
  bool get settings => _part(const {
        SyncPart.appearance,
        SyncPart.favourites,
        SyncPart.playback,
        SyncPart.sports,
        SyncPart.mediaHub,
      });

  /// Media Hub's and Home's rows are drawn again.
  bool get mediaHub =>
      _keys.any(isHistoryKey) || _part(const {SyncPart.mediaHub});

  /// The phone's game reminders and goal alerts are armed again.
  bool get sports => _part(const {SyncPart.sports});

  bool get music => _part(const {SyncPart.music});
}
