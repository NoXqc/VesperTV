// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import '../../storage_service.dart';

/// Reads and writes this device's own notes on Family photos
/// (`family_photos_dev_...`): never synced, transferred or in a backup.
abstract interface class FamilyNotes {
  String? read(String name);
  Future<void> write(String name, String? value);
}

class StorageFamilyNotes implements FamilyNotes {
  const StorageFamilyNotes(this._storage);
  final StorageService _storage;

  @override
  String? read(String name) => _storage.getFamilyPhotos(name);

  @override
  Future<void> write(String name, String? value) =>
      _storage.setFamilyPhotos(name, value);
}
