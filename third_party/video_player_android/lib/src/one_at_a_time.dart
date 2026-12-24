// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only
// VesperTV's own file: GNU GPL v3 with the App Store exception, not BSD (see
// LICENSE-VESPERTV.md in the video_player_android folder).

/// A reading Dart asks Android for again and again (the position, every
/// 100 ms), one question at a time: whoever asks while the last one is still
/// unanswered gets that answer.
///
/// Dart and Android share the main thread, and Android runs ALL of Flutter's
/// waiting work before each SINGLE message of its own (`MessageQueue.next`).
/// While Dart is busy in pieces of 100-250 ms, Android's queue moves 4-10
/// messages a second. The position alone sent 10 a second, answered or not:
/// they piled up, and the menus' next frame waited behind all of them for
/// 1-5 s while a channel played (owner's Homatics, build 1420, 2026-12-23:
/// "Skipped 183 frames", questions answered after 3-7 s, no thread blocked).
class OneAtATime<T> {
  OneAtATime(
    this._ask, {
    this.giveUpAfter = const Duration(seconds: 10),
    int Function()? nowMs,
  }) : _nowMs = nowMs ?? _clockMs;

  final Future<T> Function() _ask;

  /// A question this old counts as lost: the next one is sent anyway.
  final Duration giveUpAfter;
  final int Function() _nowMs;

  static final Stopwatch _clock = Stopwatch()..start();
  static int _clockMs() => _clock.elapsedMilliseconds;

  Future<T>? _asked;
  int _askedAtMs = 0;

  /// A question is on its way.
  bool get waiting =>
      _asked != null && _nowMs() - _askedAtMs < giveUpAfter.inMilliseconds;

  /// The answer to the question on its way, else to a new one.
  Future<T> ask() {
    final Future<T>? asked = _asked;
    if (asked != null && waiting) return asked;
    final Future<T> next = _ask();
    _asked = next;
    _askedAtMs = _nowMs();
    void done() {
      if (identical(_asked, next)) _asked = null;
    }

    // First in line for the answer: whoever waited for it and asks again
    // sends a new question. An error goes to them, not here.
    next.then((_) => done(), onError: (Object _) => done());
    return next;
  }

  /// The question on its way is too old for whoever asks next (a seek goes
  /// out now): they get one asked after it.
  void forget() => _asked = null;
}
