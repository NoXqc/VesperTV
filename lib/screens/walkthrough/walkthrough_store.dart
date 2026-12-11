// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:convert';

import '../../services/storage_service.dart';

/// Where the walkthrough's progress is kept between launches: the step it
/// is on, the steps behind it (Back) and the answers. Device-only: never
/// transferred, synced or backed up ([StorageService] keeps the key out),
/// and cleared when the walkthrough ends.
abstract class WalkthroughStore {
  Map<String, Object?>? load();
  Future<void> save(Map<String, Object?> progress);
  Future<void> clear();
}

/// The app's store: one JSON string in the preferences.
class StorageWalkthroughStore implements WalkthroughStore {
  StorageWalkthroughStore(this.storage);
  final StorageService storage;

  @override
  Map<String, Object?>? load() {
    final raw = storage.getWalkthroughProgress();
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map ? decoded.cast<String, Object?>() : null;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> save(Map<String, Object?> progress) =>
      storage.setWalkthroughProgress(jsonEncode(progress,
          // An answer a step left that JSON can't hold is dropped, not a
          // crash.
          toEncodable: (_) => null));

  @override
  Future<void> clear() => storage.setWalkthroughProgress(null);
}

/// Tests and a run that keeps nothing.
class MemoryWalkthroughStore implements WalkthroughStore {
  MemoryWalkthroughStore([this.progress]);
  Map<String, Object?>? progress;

  @override
  Map<String, Object?>? load() => progress;

  @override
  Future<void> save(Map<String, Object?> value) async =>
      progress = jsonDecode(jsonEncode(value, toEncodable: (_) => null))
          as Map<String, Object?>;

  @override
  Future<void> clear() async => progress = null;
}
