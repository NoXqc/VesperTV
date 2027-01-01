// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:window_manager/window_manager.dart';

/// A computer in Windowed mode: the window itself goes full screen while a
/// video plays, then back to the window it was, same place and size (GitHub
/// #87, Windows 11: the title bar stayed above a playing movie; F11 or the
/// player bar's button).
///
/// The choice is remembered: the next video opens the same way.
/// `DesktopWindow` owns one and never saves the window's place meanwhile.
class VideoWindow {
  VideoWindow({required this.enter, required this.leave});

  /// Makes the window full screen, and the window it was again.
  final Future<void> Function() enter, leave;

  /// The viewer's choice, for the videos opened while windowed.
  final wanted = ValueNotifier<bool>(false);

  /// Full screen only counts while VesperTV itself is in a window.
  bool _windowed = false;
  bool get windowed => _windowed;
  set windowed(bool value) {
    if (_windowed == value) return;
    _windowed = value;
    // The app's own full screen takes over from here, or just ended.
    _full = false;
    _follow();
  }

  /// The players on screen: a player that replaces another one opens before
  /// that one closes, and the window stays as it is.
  final _players = <Object>{};

  void opened(Object player) {
    _players.add(player);
    _follow();
  }

  void closed(Object player) {
    if (_players.remove(player)) _follow();
  }

  /// What the window was last told.
  bool _full = false;
  Future<void>? _moving;

  bool get _want => _windowed && wanted.value && _players.isNotEmpty;

  void toggle() {
    wanted.value = !wanted.value;
    _follow();
  }

  /// One change at a time; a change of mind meanwhile is followed after it.
  void _follow() {
    if (_moving != null || _want == _full) return;
    _moving = () async {
      try {
        while (_want != _full) {
          _full = _want;
          await (_full ? enter() : leave());
        }
      } catch (e) {
        debugPrint('DesktopWindow: a video\'s full screen failed: $e');
      } finally {
        _moving = null;
      }
    }();
  }

  @visibleForTesting
  Future<void> get settled async {
    while (_moving != null) {
      await _moving;
    }
  }

  /// Windows: the title bar goes first. window_manager takes it off a normal
  /// window by itself, but a maximized one kept it in full screen.
  static Future<void> enterFullScreen() async {
    if (Platform.isWindows) {
      await windowManager.setTitleBarStyle(TitleBarStyle.hidden);
    }
    await windowManager.setFullScreen(true);
    await _reached(true);
  }

  static Future<void> leaveFullScreen() async {
    await windowManager.setFullScreen(false);
    await _reached(false);
    if (Platform.isWindows) {
      await windowManager.setTitleBarStyle(TitleBarStyle.normal);
    }
  }

  /// A Mac slides in and out of full screen and ignores a second change
  /// meanwhile.
  static Future<void> _reached(bool full) async {
    if (!Platform.isMacOS) return;
    for (var i = 0; i < 20; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      if (await windowManager.isFullScreen() == full) return;
    }
  }
}
