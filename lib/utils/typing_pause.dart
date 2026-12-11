// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter/widgets.dart';

/// The text a search's results are for: it follows a field's text after a
/// short pause in typing ([delay]), at once when the field is emptied, and
/// never for a change of the cursor alone.
///
/// VesperTV's own on-screen keyboard is drawn by Flutter, in the same
/// frames as the page: a page that filters or rebuilds its whole list on
/// every letter froze the keyboard with it (Settings search on the
/// Homatics, 1260: 1.36 s for one letter; presses queued, then the
/// highlight jumped several keys). A system keyboard is its own window
/// and never showed it.
class TypingPause {
  TypingPause(this.controller, this.onChanged, {this.delay = defaultDelay});

  final TextEditingController controller;

  /// The results' text changed: rebuild them.
  final VoidCallback onChanged;
  final Duration delay;

  static const defaultDelay = Duration(milliseconds: 220);

  /// What the results are for.
  String text = '';
  String _heard = '';
  Timer? _timer;
  bool _listening = false;

  /// Starts following the field (call from initState).
  void listen() {
    text = _heard = controller.text;
    if (!_listening) controller.addListener(_onField);
    _listening = true;
  }

  void _onField() {
    final now = controller.text;
    if (now == _heard) return;
    _heard = now;
    _timer?.cancel();
    if (now.trim().isEmpty) {
      _apply();
    } else {
      _timer = Timer(delay, _apply);
    }
  }

  /// The results now, not after the pause (a keyboard's search key).
  void now() {
    _timer?.cancel();
    _apply();
  }

  void _apply() {
    _timer = null;
    if (text == _heard) return;
    text = _heard;
    onChanged();
  }

  void dispose() {
    _timer?.cancel();
    if (_listening) controller.removeListener(_onField);
    _listening = false;
  }
}
