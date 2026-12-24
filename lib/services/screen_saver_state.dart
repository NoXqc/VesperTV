// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/services.dart';

/// Whether the photo screen saver (`FamilyShow`) is up, for everything that
/// listens to the remote behind the pages.
///
/// The key that ends a screen saver does nothing else. The show takes it from
/// the focus tree itself, but Flutter calls every early key handler and every
/// HardwareKeyboard handler whatever another one answers: a learned remote
/// button, a digit, Play / Pause, the Guide key or a held Right would have
/// acted as well. They ask [owns] first.
class ScreenSaver {
  ScreenSaver._();

  static bool _up = false;
  static bool get up => _up;

  static KeyEvent? _ending;

  static void began() {
    _up = true;
    _ending = null;
  }

  /// [by]: the press that ended it, null for a touch or the time.
  static void ended([KeyEvent? by]) {
    _up = false;
    _ending = by;
  }

  /// [event] is the screen saver's: any key while it is up, then the rest of
  /// the press that ended it.
  static bool owns(KeyEvent event) {
    if (_up) return true;
    if (event.physicalKey != _ending?.physicalKey) return false;
    // The framework hands every listener the same object for one event.
    if (event is KeyDownEvent && !identical(event, _ending)) {
      _ending = null; // pressed again
      return false;
    }
    return true;
  }
}
