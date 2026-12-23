// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../widgets/native_video_hole.dart';

/// The live picture a page may let rest: the player, its channel ([key], a
/// new one starts over) and whether it plays along well enough to start now
/// ([steady]; a rest that began goes on through a pause or a wait for data).
typedef PictureRestTarget = ({int playerId, String key, bool steady});

/// Android, native video surface: while Sports Trak covers the live picture,
/// its decoder stops; the sound, the connection, Live pause and recordings go
/// on (`RestingVideoRenderer.java`). Owner, 2026-12-23, on his Homatics: "with
/// a 4K channel playing it's slow", "What if we stop video decoding and keep
/// the audio while in sports trak", "I'm okay with a 1sec delay".
///
/// Starts [after] the picture left the screen (a quick look keeps it), ends
/// as soon as any [NativeVideoHole] shows again: the first frame of the way
/// back, a preview, the full-screen player. The page says what may rest
/// ([cover]); a player in the PiP window, a movie, catch-up or a channel
/// just started never does.
///
/// A picture that isn't back [backWithin] = no more rests this run: a box
/// that can't do it works as before.
class PictureRest {
  PictureRest({@visibleForTesting this.after = const Duration(seconds: 1)});

  static final PictureRest instance = PictureRest();

  static const _stats = MethodChannel('vespertv/stats');

  final Duration after;
  static const backWithin = Duration(seconds: 6);

  final Map<Object, PictureRestTarget? Function()> _pages = {};
  Timer? _timer;
  PictureRestTarget? _seen;
  PictureRestTarget? _resting;
  PictureRestTarget? _refused;
  bool _off = false;
  int _turn = 0;

  @visibleForTesting
  bool get resting => _resting != null;

  /// [page] is open: what [target] gives rests while no picture shows.
  void cover(Object page, PictureRestTarget? Function() target) {
    if (!NativeVideoSurface.active || _off) return;
    if (_pages.isEmpty) {
      NativeVideoSurface.pictureOnScreen.addListener(_onScreenChanged);
    }
    _pages[page] = target;
    _watch();
  }

  /// [page] closed.
  void uncover(Object page) {
    if (_pages.remove(page) == null || _pages.isNotEmpty) return;
    NativeVideoSurface.pictureOnScreen.removeListener(_onScreenChanged);
    _timer?.cancel();
    _timer = null;
    _seen = _refused = null;
    wake('page closed');
  }

  void _onScreenChanged() {
    if (NativeVideoSurface.pictureOnScreen.value) {
      _timer?.cancel();
      _timer = null;
      _seen = null;
      wake('on screen');
    } else {
      _watch();
    }
  }

  /// Looks once per [after] while nothing shows: Dart only, no call to the
  /// player unless something changes.
  void _watch() {
    _timer?.cancel();
    _timer = null;
    if (NativeVideoSurface.pictureOnScreen.value) return;
    _seen = _target();
    _timer = Timer.periodic(after, (_) => _look());
  }

  PictureRestTarget? _target() {
    for (final target in _pages.values) {
      final t = target();
      if (t == null) continue;
      return t.playerId == NativeVideoSurface.away ? null : t;
    }
    return null;
  }

  static bool _same(PictureRestTarget? a, PictureRestTarget? b) =>
      a != null && b != null && a.playerId == b.playerId && a.key == b.key;

  void _look() {
    final now = _target();
    final before = _seen;
    _seen = now;
    if (_resting != null) {
      if (_same(_resting, now)) return;
      // Stopped, or another channel (it starts with its picture, natively).
      wake('another channel');
    }
    if (_off || now == null || !now.steady) return;
    if (!_same(before, now) || _same(_refused, now)) return;
    unawaited(_rest(now));
  }

  Future<void> _rest(PictureRestTarget target) async {
    _resting = target;
    final turn = ++_turn;
    final before = await _read(target.playerId);
    if (turn != _turn) return;
    final ok = await _send(target.playerId, true);
    if (turn != _turn) return;
    if (!ok) {
      _resting = null;
      _refused = target;
      debugPrint('PictureRest: not possible with player ${target.playerId}');
      return;
    }
    // One line for the Send log, once the decoder is gone.
    await Future<void>.delayed(const Duration(seconds: 1));
    if (turn != _turn) return;
    final m = await _read(target.playerId);
    if (turn != _turn || m == null) return;
    debugPrint('PictureRest: ${m['resting'] == true ? 'on' : 'asked'}, decoder '
        'let go in ${m['restReleaseMs']} ms, sound gaps '
        '${_rise(before, m, 'underruns')}');
  }

  /// The picture back, now. Also before the player goes to somebody else
  /// (Multiview, the PiP window).
  void wake(String why) {
    final target = _resting;
    if (target == null) return;
    _resting = null;
    final turn = ++_turn;
    unawaited(_wake(target, why, turn));
  }

  Future<void> _wake(PictureRestTarget target, String why, int turn) async {
    final clock = Stopwatch()..start();
    // Off first: the reading only times it.
    final sent = _send(target.playerId, false);
    final before = await _read(target.playerId);
    await sent;
    if (before == null) return; // the player is gone
    final from = (before['rendered'] as num?)?.toInt() ?? 0;
    const step = Duration(milliseconds: 100);
    for (var waited = Duration.zero; waited < backWithin; waited += step) {
      await Future<void>.delayed(step);
      if (turn != _turn) return; // rests again, or another wake
      final m = await _read(target.playerId);
      if (m == null) return;
      // A new source starts its count over.
      final shown = (m['rendered'] as num?)?.toInt() ?? 0;
      if (shown != from) {
        debugPrint('PictureRest: off ($why), picture back after '
            '${clock.elapsedMilliseconds} ms, decoder start '
            '${m['decoderStartMs']} ms, sound gaps '
            '${_rise(before, m, 'underruns')}');
        return;
      }
      // Paused, or waiting for data: no picture is due.
      if (m['isPlaying'] == false) {
        debugPrint('PictureRest: off ($why), the player is paused or loading');
        return;
      }
    }
    _off = true;
    debugPrint('PictureRest: off ($why), no picture after '
        '${backWithin.inSeconds} s: no more rests this run');
  }

  static num _rise(
          Map<Object?, Object?>? a, Map<Object?, Object?> b, String k) =>
      ((b[k] as num?) ?? 0) - ((a?[k] as num?) ?? 0);

  Future<bool> _send(int playerId, bool on) async {
    try {
      return await _stats.invokeMethod<bool>(
              'setPictureRest', {'playerId': playerId, 'on': on}) ??
          false;
    } catch (_) {
      return false; // the player is gone, or an older plugin
    }
  }

  Future<Map<Object?, Object?>?> _read(int playerId) async {
    try {
      return await _stats.invokeMapMethod<Object?, Object?>(
          'getStats', {'playerId': playerId});
    } catch (_) {
      return null;
    }
  }
}
