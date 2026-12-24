// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/foundation.dart';

/// What plays when a photo is looked at.
typedef FamilyFilm = ({
  Object player,
  String id,

  /// A movie, an episode, a recording or catch-up: it can wait.
  bool waits,
  bool playing,
  Future<void> Function() pause,
  Future<void> Function() resume,
});

/// The pop-up's Look now: a film waits until its viewer comes back from the
/// photos and carries on by itself. A live channel goes on.
Future<void> filmWaits(
    FamilyFilm? Function() film, Future<void> Function() look) async {
  final f = film();
  Future<void>? paused;
  if (f != null && f.waits && f.playing) paused = f.pause();
  try {
    await look();
  } finally {
    if (f != null && paused != null) {
      try {
        await paused;
        final now = film();
        // Stopped, another title or started again meanwhile: left alone.
        if (now != null &&
            identical(now.player, f.player) &&
            now.id == f.id &&
            !now.playing) {
          await now.resume();
        }
      } catch (e) {
        debugPrint('FamilyPhotos: the film did not carry on: $e');
      }
    }
  }
}
