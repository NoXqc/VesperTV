// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../../services/box_in_use.dart';

/// Keeps the TV's screen on for the photos, and lets go of it. One switch for
/// the whole app is all Android has: whoever turns it off turns it off for
/// the player too, so it is left alone while something else needs it.
class FamilyAwake {
  FamilyAwake({
    Future<void> Function(bool on)? set,
    Future<bool> Function()? isOn,
    bool Function()? playing,
  })  : _set = set ?? ((on) => WakelockPlus.toggle(enable: on)),
        _isOn = isOn ?? (() => WakelockPlus.enabled),
        _playing = playing ?? _somethingPlays;

  static FamilyAwake instance = FamilyAwake();

  final Future<void> Function(bool on) _set;
  final Future<bool> Function() _isOn;
  final bool Function() _playing;

  final _holders = <Object>{};

  Future<void> _turn = Future.value();

  bool get held => _holders.isNotEmpty;

  static bool _somethingPlays() =>
      (BoxInUse.playerOpen?.call() ?? false) ||
      BoxInUse.playerScreens > 0 ||
      BoxInUse.multiviewOpen > 0;

  /// [who] wants the screen on. Asked again while it does (a player that
  /// closes turns the switch off for everyone).
  void hold(Object who) {
    _holders.add(who);
    _then(() async {
      if (held) await _set(true);
    });
  }

  /// The screen is kept on, and not by us. (Not remembered for [release]: a
  /// player that is just closing still has it on, and a TV left on for good
  /// is worse than one that sleeps a little early.)
  Future<bool> someoneElse() async {
    await _turn;
    if (held) return false;
    try {
      return await _isOn();
    } catch (_) {
      return false;
    }
  }

  void release(Object who) {
    if (!_holders.remove(who) || held) return;
    _then(() async {
      if (!held && !_playing()) await _set(false);
    });
  }

  /// One after the other: a release never overtakes the hold before it.
  void _then(Future<void> Function() body) {
    _turn = _turn.then((_) => body()).catchError((Object e) {
      debugPrint('FamilyPhotos: screen on/off failed (${e.runtimeType})');
    });
  }

  @visibleForTesting
  Future<void> get settled => _turn;
}
