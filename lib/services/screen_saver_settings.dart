// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/foundation.dart';

import '../utils/build_safe_notifier.dart';
import 'family_photos/family_photo_settings.dart';
import 'storage_service.dart';

/// What the screen saver shows.
enum ScreenSaverPictures { off, photos, art, both }

/// Settings > Appearance > Size, language & clock > Screen saver, for this device whatever the
/// profile. It began as Family photos' own show, whose two times it keeps
/// (and their saved names): pictures from the Media Hub came later (owner,
/// 2026-12-24: "I don't see a specific *screen saver*. Something that could
/// be nice is using media hub artwork as an option for the screen saver too",
/// "Or TMDB").
class ScreenSaverSettings extends ChangeNotifier with BuildSafeNotifier {
  ScreenSaverSettings();

  static final instance = ScreenSaverSettings();

  StorageService? _storage;
  void attach(StorageService storage) => _storage = storage;

  /// TV boxes, Apple TV and computers; phones have their own.
  static bool get supported => FamilyPhotos.keepsAlbum;

  /// Nothing picked yet = the photos, as before there was a choice: with
  /// Family photos off (as it is to start with) nothing comes up.
  ScreenSaverPictures get _chosen {
    final saved = _storage?.getFamilyPhotosInt('show');
    return saved != null &&
            saved >= 0 &&
            saved < ScreenSaverPictures.values.length
        ? ScreenSaverPictures.values[saved]
        : ScreenSaverPictures.photos;
  }

  /// What it can show now: photos only while Family photos is on.
  ScreenSaverPictures get pictures {
    if (!supported) return ScreenSaverPictures.off;
    if (FamilyPhotos.instance.takes) return _chosen;
    return switch (_chosen) {
      ScreenSaverPictures.photos => ScreenSaverPictures.off,
      ScreenSaverPictures.both => ScreenSaverPictures.art,
      final other => other,
    };
  }

  Future<void> setPictures(ScreenSaverPictures value) async {
    await _storage?.setFamilyPhotosInt('show', value.index);
    debugPrint('ScreenSaver: ${value.name}');
    notifyListeners();
  }

  bool get on => pictures != ScreenSaverPictures.off;
  bool get photos =>
      pictures == ScreenSaverPictures.photos ||
      pictures == ScreenSaverPictures.both;
  bool get art =>
      pictures == ScreenSaverPictures.art ||
      pictures == ScreenSaverPictures.both;

  /// Once the Sleep timer has stopped the picture, in minutes; 0 = off.
  static const afterSleepChoices = [0, 15, 30, 60, 120];
  int get afterSleepMinutes => _minutes('after_sleep', afterSleepChoices, 30);
  Future<void> setAfterSleepMinutes(int minutes) =>
      _setMinutes('after_sleep', minutes);

  /// When nothing plays and nobody touched the remote for that many minutes;
  /// 0 = off.
  static const idleChoices = [0, 5, 10, 20, 30];
  int get idleMinutes => _minutes('idle', idleChoices, 10);
  Future<void> setIdleMinutes(int minutes) => _setMinutes('idle', minutes);

  int _minutes(String key, List<int> choices, int standard) {
    final saved = _storage?.getFamilyPhotosInt(key);
    return choices.contains(saved) ? saved! : standard;
  }

  Future<void> _setMinutes(String key, int minutes) async {
    await _storage?.setFamilyPhotosInt(key, minutes);
    notifyListeners();
  }
}
