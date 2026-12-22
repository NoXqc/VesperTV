// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/foundation.dart';

/// Work nobody waits for holds back while a live channel starts.
///
/// A channel starts with half a second in reserve and fills up over its first
/// seconds. On the owner's Homatics (2026-12-22) a guide being read took the
/// processor just then: 1-2 MB of a 4K channel sat on the box unread and it
/// froze 3-10 times per start. The guide reader, the playlists only other
/// profiles use and the launch jobs ask [clear] between two pieces of work.
///
/// No timer runs unless something waits.
class LiveStartHold {
  LiveStartHold._();

  /// How long after a live start.
  static const holdFor = Duration(seconds: 12);

  /// Channel after channel: the hold ends after this all the same...
  static const maxHold = Duration(seconds: 40);

  /// ...and none begins for this long, so a guide always gets done. Well under
  /// the guide download's own stall limit (2 min) with [maxHold].
  static const restAfterMax = Duration(seconds: 60);

  @visibleForTesting
  static DateTime Function() now = DateTime.now;

  static DateTime? _since;
  static DateTime? _until;
  static DateTime? _restUntil;

  static bool get active => _until != null && now().isBefore(_until!);

  /// A live channel starts now.
  static void begin() {
    final t = now();
    if (_restUntil != null && t.isBefore(_restUntil!)) return;
    if (!active) _since = t;
    final end = t.add(holdFor);
    final cap = _since!.add(maxHold);
    if (end.isBefore(cap)) {
      _until = end;
    } else {
      _until = cap;
      _restUntil = cap.add(restAfterMax);
    }
  }

  /// Returns at once unless a channel is starting. [what] is for the Send log.
  static Future<void> clear(String what) async {
    if (!active) return;
    final from = now();
    while (active) {
      await Future<void>.delayed(_until!.difference(now()));
    }
    debugPrint('LiveStartHold: $what waited '
        '${(now().difference(from).inMilliseconds / 1000).toStringAsFixed(1)} s');
  }

  @visibleForTesting
  static void reset() {
    _since = _until = _restUntil = null;
    now = DateTime.now;
  }
}
