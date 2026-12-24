// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../remote_buttons.dart';
import '../screen_saver_state.dart';
import 'music_player.dart';

/// The remote's Play/Pause (and Pause / Stop) pauses V-Musik wherever it
/// plays (owner, 2026-12-11: "the remote play/pause stops a live channel.
/// Not the musik tho"). Home turned its mini player on with it and Sports
/// Trak previewed a game, while the music went on.
///
/// Taken before the focus tree ([FocusManager.addEarlyKeyEventHandler]),
/// only while music plays. Music never plays with a channel or a video
/// (they pause it), so a player keeps its own Play/Pause; inside V-Musik a
/// pause is what its own Play/Pause does while music plays. Paused music:
/// the key goes on to the page as before (it never starts the music).
/// A learned remote button set to Play/Pause goes through
/// [pauseIfPlaying] too (`RemoteButtonActions`).
class MusicRemoteKeys {
  MusicRemoteKeys._();

  static bool _installed = false;

  /// Remote assistance (Help someone): this device's keys go to the other
  /// device, never to its own music.
  static int suspended = 0;

  /// Keys whose press paused the music: their repeats and release are
  /// taken too (a page acting on the release or a hold would still act).
  static final _taken = <PhysicalKeyboardKey>{};

  static final _keys = {
    LogicalKeyboardKey.mediaPlayPause,
    LogicalKeyboardKey.mediaPause,
    LogicalKeyboardKey.mediaStop,
  };

  /// Once, at the app root.
  static void install() {
    if (_installed) return;
    _installed = true;
    FocusManager.instance.addEarlyKeyEventHandler(handle);
  }

  @visibleForTesting
  static KeyEventResult handle(KeyEvent event) {
    if (event is KeyDownEvent) {
      // A release missed (the app left mid-press): a new press starts over.
      _taken.remove(event.physicalKey);
      if (!_keys.contains(event.logicalKey) || ScreenSaver.owns(event)) {
        return KeyEventResult.ignored;
      }
      // A learned remote button (Settings > Remote buttons) acts through
      // RemoteButtonActions, which pauses the music itself: Flutter calls
      // every early handler, so pausing here too would let its Play/Pause
      // (on release, with a hold action) reach the page as well.
      if (RemoteButtons.instance.owns(event)) return KeyEventResult.ignored;
      if (!pauseIfPlaying('the remote\'s ${event.logicalKey.keyLabel}')) {
        return KeyEventResult.ignored;
      }
      _taken.add(event.physicalKey);
      return KeyEventResult.handled;
    }
    if (!_taken.contains(event.physicalKey)) return KeyEventResult.ignored;
    if (event is KeyUpEvent) _taken.remove(event.physicalKey);
    return KeyEventResult.handled;
  }

  /// Pauses V-Musik when it plays; true when it did.
  static bool pauseIfPlaying(String why) {
    if (suspended > 0) return false;
    if (!(MusicPlayer.supported || MusicPlayer.serverOnly)) return false;
    final player = MusicPlayer.instance;
    if (!player.playWhenReady) return false;
    debugPrint('MusicKeys: $why pauses the music');
    unawaited(player.pause());
    return true;
  }

  @visibleForTesting
  static void debugReset() => _taken.clear();
}
