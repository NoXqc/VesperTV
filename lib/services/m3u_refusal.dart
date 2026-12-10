// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:convert';

import 'm3u_parser.dart';

/// What a scheduled update of an M3U link last got wrong (the saved list
/// stayed): kept per playlist on this device only, so the next try waits
/// ([retryAfter]), the Updates tab can say why, and a list that really
/// became much smaller is taken after three identical answers ([least]).
class M3uRefusal {
  const M3uRefusal(
      {required this.at,
      required this.kind,
      this.size = 0,
      this.saved = 0,
      this.count = 1});

  /// When it was refused.
  final DateTime at;

  /// `html` (a web page), `empty` (no entry), `cut` (far fewer entries than
  /// the saved list had), `other` (no answer, an HTTP error, a stalled
  /// download).
  final String kind;

  /// `cut`: the entries the new list had, and the saved list's.
  final int size;
  final int saved;

  /// `cut`: how many answers in a row came back about this size.
  final int count;

  /// What the viewer is told about (the rest is a plain connection failure).
  bool get isBadReply => kind == 'html' || kind == 'empty' || kind == 'cut';

  /// A refused update is tried again after this, not at every check.
  static const retryCap = Duration(hours: 2);

  Duration retryAfter(Duration interval) =>
      interval < retryCap ? interval : retryCap;

  /// The next scheduled attempt may start at this time at the earliest.
  DateTime nextTry(Duration interval) => at.add(retryAfter(interval));

  /// The same smaller size this many times in a row is the new list.
  static const acceptAfter = 3;

  /// Within a tenth of the last one.
  static bool sameSize(int a, int b) => (a - b).abs() <= (b * 0.1).ceil();

  /// What a refused answer [error] makes of [previous].
  static M3uRefusal of(Object error, M3uRefusal? previous,
      {required int saved, required DateTime at}) {
    if (error is M3uBadReplyError) {
      if (error.reason == 'cut') {
        final size = int.tryParse(error.detail) ?? 0;
        final again = previous != null &&
            previous.kind == 'cut' &&
            sameSize(size, previous.size);
        return M3uRefusal(
            at: at,
            kind: 'cut',
            size: size,
            saved: saved,
            count: again ? previous.count + 1 : 1);
      }
      return M3uRefusal(at: at, kind: error.reason);
    }
    return M3uRefusal(at: at, kind: 'other');
  }

  /// The fewest entries a scheduled update may bring: [cutLimit] (a fifth of
  /// the saved list), less once the same smaller list came back
  /// [acceptAfter] - 1 times already (a lineup that really was cut).
  static int? least(int? cutLimit, M3uRefusal? last) {
    if (cutLimit == null) return null;
    if (last != null && last.kind == 'cut' && last.count >= acceptAfter - 1) {
      final floor = (last.size * 0.9).floor();
      return floor < cutLimit ? floor : cutLimit;
    }
    return cutLimit;
  }

  Map<String, dynamic> toJson() => {
        'at': at.millisecondsSinceEpoch,
        'kind': kind,
        if (size > 0) 'size': size,
        if (saved > 0) 'saved': saved,
        if (count > 1) 'count': count,
      };

  static M3uRefusal? fromJsonString(String? raw) {
    if (raw == null) return null;
    try {
      final j = jsonDecode(raw);
      if (j is! Map) return null;
      final at = j['at'];
      final kind = j['kind'];
      if (at is! int || kind is! String) return null;
      return M3uRefusal(
          at: DateTime.fromMillisecondsSinceEpoch(at),
          kind: kind,
          size: (j['size'] as num?)?.toInt() ?? 0,
          saved: (j['saved'] as num?)?.toInt() ?? 0,
          count: (j['count'] as num?)?.toInt() ?? 1);
    } catch (_) {
      return null;
    }
  }
}
