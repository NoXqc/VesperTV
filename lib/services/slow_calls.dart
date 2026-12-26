// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

/// The callbacks of [SlowCalls.busyMs] or more of one window: how many, their
/// time, and the names that took most of it.
typedef BusyWork = ({int count, int ms, List<String> by});

/// Names the Dart work behind a `MainStall:` (claude/stall-diag,
/// 2026-12-19). The owner's Homatics (LOG-FZA7RM) stalled 0.7-0.8 s about
/// once a minute while idle with `jobs=[]`: no named [PerfDiagnostics.task]
/// ran, so nothing said what held the UI thread.
///
/// The app's zone ([AppLog.capture]) times every callback it runs: timers,
/// microtasks, future and stream callbacks, platform messages, frame
/// callbacks. One that ran [slowMs] or more on its own (time in slow
/// callbacks it ran itself is theirs) is noted: a timer by where it was
/// made (its first app frame), anything else by the closure's name. The
/// `MainStall:` line lists the slowest of its window (`slow=[...]`); a stall
/// with none of them was outside Dart callbacks (a GC, the engine).
///
/// Diagnostics only: the callbacks run exactly as before, in the same zone.
class SlowCalls {
  SlowCalls._();

  /// A callback this long, on its own, is noted.
  static const slowMs = 250;

  /// Notes kept per window (the line shows the slowest 4).
  static const _keep = 24;

  static final Stopwatch _clock = Stopwatch()..start();
  static final List<(String, int)> _window = [];

  /// Time spent in noted (slow) callbacks run inside the callback running
  /// now, per nesting level.
  static final List<int> _inner = [];

  /// The same for callbacks of [busyMs] or more.
  static final List<int> _innerBusy = [];

  /// Where the callback running now was registered (an async function, a
  /// `.then`, a timer: its zone registration), and whether it is a timer's.
  static StackTrace? _origin;
  static bool _timer = false;

  // The timing, without a closure per callback (they run thousands of
  // times a second): [_begin] before, [_end] after.

  @pragma('vm:prefer-inline')
  static int _begin() {
    _inner.add(0);
    _innerBusy.add(0);
    return _clock.elapsedMicroseconds;
  }

  static void _end(Object fn, int start, bool returned) {
    final ms = (_clock.elapsedMicroseconds - start) ~/ 1000;
    final inner = _inner.removeLast();
    final own = ms - inner;
    final slow = own >= slowMs;
    if (slow) _note(fn, own, returned);
    if (_inner.isNotEmpty) _inner.last += slow ? ms : inner;
    final innerBusy = _innerBusy.removeLast();
    final ownBusy = ms - innerBusy;
    final busy = ownBusy >= busyMs;
    if (busy) _noteBusy(fn, ownBusy);
    if (_innerBusy.isNotEmpty) _innerBusy.last += busy ? ms : innerBusy;
  }

  static void _note(Object fn, int ms, bool returned) {
    if (_window.length >= _keep) {
      // Keep the slowest.
      var low = 0;
      for (var i = 1; i < _window.length; i++) {
        if (_window[i].$2 < _window[low].$2) low = i;
      }
      if (_window[low].$2 >= ms) return;
      _window.removeAt(low);
    }
    final label = _labelOf(fn);
    _window.add((returned ? label : '$label (threw)', ms));
  }

  static String _labelOf(Object fn) {
    try {
      final origin = _origin;
      return origin != null
          ? '${_timer ? 'timer' : 'async'} ${originOf(origin)}'
          : nameOf(fn);
    } catch (_) {
      return '?';
    }
  }

  /// Pieces of work long enough to hold Android's queue up when they come one
  /// after the other (`AndroidQueue:`), each too short for a `MainStall:`.
  static const busyMs = 50;

  static int _busyCount = 0;
  static int _busyTotalMs = 0;
  static final Map<String, (int, int)> _busyBy = {};

  static void _noteBusy(Object fn, int ms) {
    _busyCount++;
    _busyTotalMs += ms;
    // Names only while registrations are followed: that's when they say
    // something, and a name costs a stack trace's text.
    if (!armed) return;
    var label = _labelOf(fn);
    if (_busyBy.length >= 40 && !_busyBy.containsKey(label)) label = 'others';
    final (n, total) = _busyBy[label] ?? (0, 0);
    _busyBy[label] = (n + 1, total + ms);
  }

  /// The window's [BusyWork], and a new window.
  static BusyWork takeBusy({int max = 6}) {
    final by = _busyBy.entries.toList()
      ..sort((a, b) => b.value.$2.compareTo(a.value.$2));
    final work = (
      count: _busyCount,
      ms: _busyTotalMs,
      by: [
        for (final e in by.take(max)) '${e.key} ${e.value.$2}ms x${e.value.$1}'
      ],
    );
    _busyCount = _busyTotalMs = 0;
    _busyBy.clear();
    return work;
  }

  /// The window's slow callbacks, slowest first (`label Nms`), and a new
  /// window.
  static List<String> take({int max = 4}) {
    final all = List.of(_window)..sort((a, b) => b.$2.compareTo(a.$2));
    _window.clear();
    return [for (final (l, ms) in all.take(max)) '$l ${ms}ms'];
  }

  /// The first frame of the app's own code in [stack] (not this file, the
  /// log or the diagnostics): `file.dart:line Class.method`.
  static String originOf(StackTrace stack) {
    final frames = stack.toString().split('\n');
    final frame =
        RegExp(r'#\d+\s+(.+?) \((package:nox_iptv/[^)]+|[^)]*/test/[^)]+)\)');
    for (final line in frames) {
      final m = frame.firstMatch(line);
      if (m == null) continue;
      final where = m.group(2)!;
      if (where.contains('slow_calls.dart') ||
          where.contains('app_log.dart') ||
          where.contains('perf_diagnostics.dart')) {
        continue;
      }
      final file = where.split('/').last.replaceFirst(RegExp(r'(:\d+)+$'), '');
      final lineNo = RegExp(r':(\d+)(?::\d+)?$').firstMatch(where)?.group(1);
      return '$file${lineNo == null ? '' : ':$lineNo'} '
          '${m.group(1)!.replaceAll('<anonymous closure>', '<closure>')}';
    }
    return 'outside the app';
  }

  /// A closure's name as Dart prints it (`Closure: () => void from Function
  /// 'X':` -> `X`), else its type, short.
  static String nameOf(Object fn) {
    final s = fn.toString();
    final m = RegExp(r"from Function '([^']+)'").firstMatch(s);
    final name = m?.group(1) ?? s.replaceFirst('Closure: ', '');
    return 'call ${name.length > 80 ? name.substring(0, 80) : name}';
  }

  /// The zone hooks [AppLog.capture] adds.
  static R run<R>(Zone self, ZoneDelegate parent, Zone zone, R Function() f) {
    final start = _begin();
    var ok = false;
    try {
      final r = parent.run(zone, f);
      ok = true;
      return r;
    } finally {
      _end(f, start, ok);
    }
  }

  static R runUnary<R, T>(
      Zone self, ZoneDelegate parent, Zone zone, R Function(T) f, T arg) {
    final start = _begin();
    var ok = false;
    try {
      final r = parent.runUnary(zone, f, arg);
      ok = true;
      return r;
    } finally {
      _end(f, start, ok);
    }
  }

  static R runBinary<R, T1, T2>(Zone self, ZoneDelegate parent, Zone zone,
      R Function(T1, T2) f, T1 a, T2 b) {
    final start = _begin();
    var ok = false;
    try {
      final r = parent.runBinary(zone, f, a, b);
      ok = true;
      return r;
    } finally {
      _end(f, start, ok);
    }
  }

  // Registration: where a callback comes from. A stack per registration
  // costs (AOT on the PC: 1.7 us per async function call against 0.05 us
  // plain; futures register thousands a second during a catalog load or a
  // scroll), so registrations are only followed for [armTime] after a stall
  // was seen ([arm]): the next one is named. Timers always (rare).

  /// How long registrations are followed after a stall. The owner's box
  /// stalled about once a minute: 2 minutes reach the next one.
  static const armTime = Duration(minutes: 2);
  static int _armedUntilUs = -1;

  /// ... and at most once in this long. A box that stalls every minute or
  /// two followed them all the time: 27 % of the Dart work of a held Down on
  /// the Homatics were these stacks (profile, 2026-12-26).
  static const armEvery = Duration(minutes: 20);
  static int? _armedAtUs;

  /// A stall was seen: follow registrations for [armTime].
  static void arm() {
    final now = _clock.elapsedMicroseconds;
    final last = _armedAtUs;
    if (last != null && now - last < armEvery.inMicroseconds) return;
    _armedAtUs = now;
    _armedUntilUs = now + armTime.inMicroseconds;
  }

  static bool get armed {
    final now = _clock.elapsedMicroseconds;
    return now < _armedUntilUs && now >= _restUntilUs;
  }

  /// Not while a key of the remote is held: a held Down is where the stacks
  /// cost most (28 % of its Dart work on the Homatics, 2026-12-26), and a
  /// launch, whose stalls always arm this, is followed by just that.
  static const keyRest = Duration(milliseconds: 400);
  static int _restUntilUs = -1;

  static void heldKey() =>
      _restUntilUs = _clock.elapsedMicroseconds + keyRest.inMicroseconds;

  /// Tests.
  static void debugDisarm({bool rested = true}) {
    _armedUntilUs = -1;
    _restUntilUs = -1;
    if (rested) _armedAtUs = null;
  }

  static ZoneCallback<R> registerCallback<R>(
      Zone self, ZoneDelegate parent, Zone zone, R Function() f) {
    if (!armed) return parent.registerCallback(zone, f);
    final origin = StackTrace.current;
    return parent.registerCallback(zone, () {
      final outer = _origin;
      _origin = origin;
      try {
        return f();
      } finally {
        _origin = outer;
      }
    });
  }

  static ZoneUnaryCallback<R, T> registerUnaryCallback<R, T>(
      Zone self, ZoneDelegate parent, Zone zone, R Function(T) f) {
    if (!armed) return parent.registerUnaryCallback(zone, f);
    final origin = StackTrace.current;
    return parent.registerUnaryCallback(zone, (T a) {
      final outer = _origin;
      _origin = origin;
      try {
        return f(a);
      } finally {
        _origin = outer;
      }
    });
  }

  static ZoneBinaryCallback<R, T1, T2> registerBinaryCallback<R, T1, T2>(
      Zone self, ZoneDelegate parent, Zone zone, R Function(T1, T2) f) {
    if (!armed) return parent.registerBinaryCallback(zone, f);
    final origin = StackTrace.current;
    return parent.registerBinaryCallback(zone, (T1 a, T2 b) {
      final outer = _origin;
      _origin = origin;
      try {
        return f(a, b);
      } finally {
        _origin = outer;
      }
    });
  }

  /// A timer's callback is registered too (where it was made); this only
  /// says it's a timer's.
  static Timer createTimer(Zone self, ZoneDelegate parent, Zone zone,
      Duration duration, void Function() f) {
    final origin = StackTrace.current;
    return parent.createTimer(zone, duration, () {
      final outer = _timer, outerOrigin = _origin;
      _timer = true;
      _origin ??= origin;
      try {
        f();
      } finally {
        _timer = outer;
        _origin = outerOrigin;
      }
    });
  }

  static Timer createPeriodicTimer(Zone self, ZoneDelegate parent, Zone zone,
      Duration period, void Function(Timer) f) {
    final origin = StackTrace.current;
    return parent.createPeriodicTimer(zone, period, (t) {
      final outer = _timer, outerOrigin = _origin;
      _timer = true;
      _origin = origin;
      try {
        f(t);
      } finally {
        _timer = outer;
        _origin = outerOrigin;
      }
    });
  }
}
