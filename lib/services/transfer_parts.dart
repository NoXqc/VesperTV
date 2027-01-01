// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import '../utils/app_store.dart';
import '../utils/constants.dart';
import 'sync_parts.dart';

/// The parts Transfer can leave out (Settings > Transfer to another device >
/// Customize; owner, 2026-12-31: "just a customize for data transfer. All on
/// by default and toggles similar to the sync/device", for a setup given to
/// a friend). The first eight are Sync's own parts ([SyncPart]); profiles
/// and accounts exist here only.
///
/// A part that is off isn't in the payload, and the receiving device keeps
/// its own copy of it ([transferLeavesOut] says which keys on both sides).
///
/// The ids travel in the payload: never rename them.
enum TransferPart {
  playlists('playlists', SyncPart.playlists),
  favourites('favourites', SyncPart.favourites),
  history('history', SyncPart.history),
  appearance('appearance', SyncPart.appearance),
  playback('playback', SyncPart.playback),
  mediaHub('media_hub', SyncPart.mediaHub),
  sports('sports', SyncPart.sports),
  music('music', SyncPart.music),
  profiles('profiles', null),
  accounts('accounts', null);

  const TransferPart(this.id, this.syncPart);
  final String id;

  /// Sync's part with the same keys and the same name; null = Transfer only.
  final SyncPart? syncPart;

  static Set<TransferPart> byIds(Object? ids) => {
        if (ids is List)
          for (final p in values)
            if (ids.contains(p.id)) p,
      };
}

/// The owner's own sign-ins and keys, whole settings ([TransferPart
/// .accounts]). Trakt / Simkl sit inside the Media Hub sources list and the
/// network folder inside the recording settings: StorageService takes those
/// two out by themselves.
const Set<String> _accountKeys = {
  AppConstants.keyDispatcharr,
  AppConstants.keyTuliprox,
  AppConstants.keyTmdbApiKey,
  if (!kAppStoreBinary) AppConstants.keyRealDebridToken,
  if (!kAppStoreBinary) AppConstants.keyTorBoxKey,
  AppConstants.keyAiProvider,
  AppConstants.keyAiModel,
  AppConstants.keyAiApiKey,
  AppConstants.keyAiBaseUrl,
  AppConstants.keySupporter,
};

/// The profiles themselves ([TransferPart.profiles]); every other profile's
/// settings go by their suffix.
const Set<String> _profileKeys = {
  AppConstants.keyViewerProfiles,
  AppConstants.keyActiveViewerId,
  AppConstants.keyParentalPin,
  AppConstants.keyProfilePin,
  AppConstants.keyProfileGuardians,
  AppConstants.keyLaunchWithProfiles,
};

/// The parts [key] needs: it is left out when any of them is off. [key] is a
/// setting, or the name of a history file (`recently_played...`).
Set<TransferPart> transferPartsOf(String key) {
  final history = key.startsWith('recently_played');
  final out = <TransferPart>{
    if (key.contains(AppConstants.viewerKeySuffix) ||
        (history && key.startsWith('recently_played_vp_')))
      TransferPart.profiles,
  };
  if (_accountKeys.contains(key)) return out..add(TransferPart.accounts);
  if (_profileKeys.contains(key)) return out..add(TransferPart.profiles);
  // These save whole channels, the playlist's address and login included:
  // never without the playlists.
  if (history || key.startsWith(AppConstants.keyVesperWatchList)) {
    return out..addAll({TransferPart.history, TransferPart.playlists});
  }
  final part = syncPartOf(key);
  for (final p in TransferPart.values) {
    if (part != null && p.syncPart == part) out.add(p);
  }
  // Media Hub titles: their history, searches and where they were stopped.
  if (key.startsWith('vesper_archive_') || key.contains('archive::arc_')) {
    out.add(TransferPart.mediaHub);
  }
  // A poster service's address holds the viewer's key for it.
  if (key == AppConstants.keyArchivePosterPattern) {
    out.add(TransferPart.accounts);
  }
  return out;
}

/// Whether a transfer without [off] leaves [key] out (sending), and so
/// whether the receiving device keeps its own (receiving).
bool transferLeavesOut(String key, Set<TransferPart> off) =>
    off.isNotEmpty && transferPartsOf(key).any(off.contains);
