// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../utils/build_safe_notifier.dart';
import '../../utils/desktop_platform.dart';
import '../device_memory_service.dart';
import '../storage_service.dart';
import 'family_album.dart';
import 'family_post.dart';

/// Family photos on this device: its switches (this device only, whatever
/// the profile) and the two ends photos travel between, set by main.dart.
class FamilyPhotos extends ChangeNotifier with BuildSafeNotifier {
  FamilyPhotos();

  static final instance = FamilyPhotos();

  StorageService? _storage;

  /// The TV's side and the phone's; null until main.dart made them (and
  /// where that side doesn't exist).
  FamilyPhotoDoor? door;
  FamilyPhotoPost? post;

  /// Told when [on] changes: the door opens or closes.
  VoidCallback? onSwitched;

  /// TV boxes, Apple TV and computers keep an album.
  static bool get keepsAlbum =>
      debugKeepsAlbum ??
      (DeviceTypeService.television || isAppleTv || isDesktop);

  /// Phones and tablets send (computers have the album).
  static bool get sends => !keepsAlbum;

  @visibleForTesting
  static bool? debugKeepsAlbum;

  Future<void> attach(StorageService storage) async {
    _storage = storage;
    if (!keepsAlbum) return;
    FamilyAlbum.instance = FamilyAlbum(keep: keep);
  }

  /// The one switch (owner, 2026-12-23: "And a toggle : turn family photo
  /// off"). Off: nothing comes in or goes out, no pop-up, no show, no entry
  /// in More, no row on Home; the photos already here stay. On to start, but
  /// off on a computer (a listening app there brings up the firewall's
  /// question).
  bool get on => _storage?.getFamilyPhotosOn() ?? !isDesktop;

  /// Photos can come in here.
  bool get takes => keepsAlbum && on;

  Future<void> setOn(bool value) async {
    await _storage?.setFamilyPhotosOn(value);
    debugPrint('FamilyPhotos: turned ${value ? 'on' : 'off'}');
    onSwitched?.call();
    notifyListeners();
  }

  /// How many photos stay on this TV.
  int get keep {
    final saved = _storage?.getFamilyPhotosInt('keep');
    return FamilyAlbum.keepChoices.contains(saved)
        ? saved!
        : FamilyAlbum.defaultKeep;
  }

  Future<void> setKeep(int count) async {
    await _storage?.setFamilyPhotosInt('keep', count);
    await FamilyAlbum.instance.setKeep(count);
    notifyListeners();
  }

  /// "Hey superstar, Anna sent you a photo."
  bool get popUp => _storage?.getFamilyPhotosInt('popup') != 0;

  Future<void> setPopUp(bool value) async {
    await _storage?.setFamilyPhotosInt('popup', value ? 1 : 0);
    notifyListeners();
  }

  /// The show once the Sleep timer has stopped the picture, in minutes; 0 =
  /// off.
  static const afterSleepChoices = [0, 15, 30, 60, 120];
  int get afterSleepMinutes => _minutes('after_sleep', afterSleepChoices, 30);
  Future<void> setAfterSleepMinutes(int minutes) =>
      _setMinutes('after_sleep', minutes);

  /// The show when nothing plays and nobody touched the remote for that
  /// many minutes; 0 = off.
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

  /// There is something to see or somebody to hear from: the tabs column
  /// has no More, so its row only comes then.
  bool get inUse =>
      !FamilyAlbum.instance.isEmpty || (door?.senders.isNotEmpty ?? false);
}
