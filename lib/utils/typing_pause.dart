// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter/widgets.dart';

import '../widgets/vesper_keyboard.dart';
import 'title_search.dart';

/// Waits for typing to rest before a search runs.
///
/// VesperTV's own on-screen keyboard is drawn by Flutter, in the same
/// frames as the page, and the remote takes longer to reach the next letter
/// than any short wait: a search that ran on the way stalled the keyboard
/// (Settings search 1.36 s for one letter, 1260; global Search, 1261: "the
/// search filtering content as you type slows the input and makes it hard
/// to get to our letters"). So with VesperTV's keyboard open the wait is
/// [keyboardWait] after the last remote PRESS on it, arrows included; a
/// system keyboard (its own window, its moves unseen) gets [textWait] after
/// the last letter.
class TypingWait {
  TypingWait(
      {this.keyboardWait = defaultKeyboardWait,
      this.textWait = defaultTextWait});

  /// After the last remote press on VesperTV's keyboard.
  final Duration keyboardWait;

  /// After the last letter when the keyboard isn't VesperTV's.
  final Duration textWait;

  static const defaultKeyboardWait = Duration(seconds: 1);
  static const defaultTextWait = Duration(milliseconds: 1500);

  /// Tests: pretend VesperTV's keyboard is open (true) or not (false).
  @visibleForTesting
  static bool? debugKeyboard;

  Timer? _timer;
  VoidCallback? _fire;
  bool _listening = false;

  /// Something is waiting to run.
  bool get pending => _fire != null;

  /// Runs [fire] once typing has rested; a newer call replaces it.
  void schedule(VoidCallback fire) {
    cancel();
    _fire = fire;
    if (debugKeyboard ?? VesperKeyboard.isOpen) {
      VesperKeyboard.presses.addListener(_pressed);
      _listening = true;
      _timer = Timer(keyboardWait, _run);
    } else {
      _timer = Timer(textWait, _run);
    }
  }

  /// Runs [fire] after [keyboardWait] for an embedded TV keyboard whose own
  /// remote presses call [noteActivity] instead of [VesperKeyboard.presses].
  void scheduleKeyboard(VoidCallback fire) {
    cancel();
    _fire = fire;
    _timer = Timer(keyboardWait, _run);
  }

  /// A remote press on an embedded TV keyboard (arrows included): restart the
  /// wait while a search is pending so moving across keys never stalls.
  void noteActivity() => _pressed();

  /// A remote press on the keyboard: the wait starts again.
  void _pressed() {
    if (_fire == null) return;
    _timer?.cancel();
    _timer = Timer(keyboardWait, _run);
  }

  void _run() {
    final fire = _fire;
    cancel();
    fire?.call();
  }

  void cancel() {
    _timer?.cancel();
    _timer = null;
    _fire = null;
    if (_listening) VesperKeyboard.presses.removeListener(_pressed);
    _listening = false;
  }
}

/// The text a search's results are for: it follows a field's text once
/// typing has rested ([TypingWait]), at once when the field is emptied (or
/// is down to fewer than [minLetters] letters: one letter matches nearly
/// everything and is the heaviest search of all), and never for a change of
/// the cursor alone. [now] is the keyboard's search key: the results at
/// once, whatever the length.
class TypingPause {
  TypingPause(this.controller, this.onChanged,
      {this.minLetters = defaultMinLetters, TypingWait? wait})
      : _wait = wait ?? TypingWait();

  final TextEditingController controller;

  /// The results' text changed: rebuild them.
  final VoidCallback onChanged;

  /// Fewer letters than this show the empty state, like an empty field.
  final int minLetters;
  final TypingWait _wait;

  static const defaultMinLetters = 2;

  /// What the results are for.
  String text = '';
  String _heard = '';
  bool _listening = false;

  /// Starts following the field (call from initState).
  void listen() {
    text = _heard = controller.text;
    if (!_listening) controller.addListener(_onField);
    _listening = true;
  }

  /// The text the results should have for what the field holds.
  String get _target => TitleSearch(_heard).compact.runes.length < minLetters
      ? ''
      : _heard;

  void _onField() {
    final now = controller.text;
    if (now == _heard) return;
    _heard = now;
    _wait.cancel();
    if (_target.isEmpty) {
      _apply();
    } else {
      _wait.schedule(_apply);
    }
  }

  /// The results now, not after the wait (a keyboard's search key).
  void now() {
    _wait.cancel();
    _heard = controller.text;
    if (text == _heard) return;
    text = _heard;
    onChanged();
  }

  void _apply() {
    final target = _target;
    if (text == target) return;
    text = target;
    onChanged();
  }

  void dispose() {
    _wait.cancel();
    if (_listening) controller.removeListener(_onField);
    _listening = false;
  }
}
