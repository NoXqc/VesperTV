// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter/foundation.dart';

/// What the player shows at one moment (media_kit's `PlayerState`).
typedef PulsePlayerLook = ({
  /// The player itself: Apple TV changes it (mpv <-> AetherEngine).
  Object player,
  bool playing,
  bool buffering,
  int? width,
  Duration position,

  /// The provider answered the stream with an error (404, 403...).
  bool refused,
});

/// V-Pulse on the media_kit player (Apple TV): whether the channel just asked
/// for came. Android's player says so itself; this one keeps the old picture's
/// state until the new stream opens, and a live channel never "fails", it
/// reconnects for ever.
class PulsePictureWatch {
  PulsePictureWatch({
    required this.look,
    required this.onPicture,
    required this.onFailed,
  });

  final PulsePlayerLook Function() look;
  final VoidCallback onPicture;
  final VoidCallback onFailed;

  /// No picture in this time = the game's next channel. Android gives up
  /// after its second try, ~7 s; a slow provider here also waits for the
  /// stream before to be let go.
  static const limit = Duration(seconds: 12);
  static const _every = Duration(milliseconds: 150);

  Timer? _timer;
  int _ticks = 0;
  bool _fresh = false;

  /// The refusal still standing is the channel's before.
  bool _oldRefusal = false;
  Object? _player;
  Duration _from = Duration.zero;

  bool get waiting => _timer != null;

  static bool _shows(PulsePlayerLook l) =>
      l.playing &&
      !l.buffering &&
      // Sound only (radio): once it has played a little.
      (l.width != null || l.position > const Duration(seconds: 2));

  /// A new channel was just asked for: what shows now is the one before.
  void asked() {
    stop();
    final now = look();
    _ticks = 0;
    _player = now.player;
    _from = now.position;
    _fresh = !_shows(now);
    _oldRefusal = now.refused;
    _timer = Timer.periodic(_every, (_) => _tick());
  }

  void _tick() {
    final now = look();
    _ticks++;
    if (!now.refused) _oldRefusal = false;
    if (!_fresh) {
      if (!_shows(now) ||
          !identical(now.player, _player) ||
          now.position < _from) {
        _fresh = true;
      } else {
        _from = now.position;
      }
    }
    if (_fresh && _shows(now)) {
      stop();
      onPicture();
    } else if (_every * _ticks >= limit ||
        (_fresh && now.refused && !_oldRefusal)) {
      stop();
      onFailed();
    }
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }
}
