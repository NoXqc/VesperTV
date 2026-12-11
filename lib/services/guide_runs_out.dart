// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:convert';

/// When the stored guide runs out, measured after each update: a guide whose
/// listings end before the next scheduled update is updated early.
///
/// Owner's Homatics (2026-12-11, "Back to this again"): the provider's guide
/// sent ~15 programmes per channel (about 10 h), the interval was 12 h, so
/// from ~08:00 its 1,027 channels said "No program data available" until
/// the next update. Same as 2026-11-26 (ESPN 4K blank after ~06:30).
class GuideRunsOut {
  const GuideRunsOut({
    required this.endsAt,
    required this.host,
    required this.channels,
    required this.measuredAt,
    this.triedEnd,
  });

  /// When [share] of the channels of the guide that runs out first have no
  /// programme left.
  final DateTime endsAt;

  /// That guide's host (a guide link carries the account's login: never
  /// the link).
  final String host;

  /// How many of its channels had a programme to come when measured.
  final int channels;

  final DateTime measuredAt;

  /// The [endsAt] an early update was already made for. An early update
  /// that brought no later listings (the provider only ever sends this
  /// much) doesn't repeat every hour: the normal interval takes over.
  final DateTime? triedEnd;

  /// A guide "runs out" when this share of its channels have nothing left.
  static const share = 0.25;

  /// An early update starts this long before the guide runs out.
  static const lead = Duration(hours: 1);

  /// Early updates at most this often (from the last update's start).
  static const minGap = Duration(hours: 1);

  /// Channels whose last programme ends within this of the update ([since])
  /// are left out: event channels with one game, channels the guide stopped
  /// sending. They'd make every guide "run out" right away.
  static const _ignoreWithin = Duration(minutes: 30);

  /// From each channel's last programme end (ms) and its guide's address
  /// (`EpgDatabase.lastStopPerChannel`): the guide that runs out first.
  /// Null when no guide has a channel with listings to come.
  ///
  /// [since]: when the stored guide was downloaded (default [now]): at a
  /// launch with no measure yet, a guide that already ran out still counts.
  static GuideRunsOut? measure(
      Iterable<({String source, int stop})> lastStops, DateTime now,
      {DateTime? since}) {
    final cut = (since ?? now).add(_ignoreWithin).millisecondsSinceEpoch;
    final bySource = <String, List<int>>{};
    for (final r in lastStops) {
      if (r.stop <= cut) continue;
      (bySource[r.source] ??= []).add(r.stop);
    }
    GuideRunsOut? first;
    bySource.forEach((source, stops) {
      stops.sort();
      final at = DateTime.fromMillisecondsSinceEpoch(
          stops[(stops.length * share).floor().clamp(0, stops.length - 1)]);
      if (first == null || at.isBefore(first!.endsAt)) {
        first = GuideRunsOut(
            endsAt: at,
            host: hostOf(source),
            channels: stops.length,
            measuredAt: now);
      }
    });
    return first;
  }

  static String hostOf(String url) => Uri.tryParse(url)?.host ?? '?';

  /// When the guide should update before it runs out, or null when the
  /// next scheduled update ([scheduled]) comes first or an early update
  /// was already made for this end. Never before [lastStart] + [gap].
  DateTime? earlyDue({
    required DateTime scheduled,
    DateTime? lastStart,
    Duration gap = minGap,
  }) {
    final tried = triedEnd;
    if (tried != null && !endsAt.isAfter(tried.add(lead))) return null;
    var at = endsAt.subtract(lead);
    if (!at.isBefore(scheduled)) return null;
    if (lastStart != null && at.isBefore(lastStart.add(gap))) {
      at = lastStart.add(gap);
    }
    return at.isBefore(scheduled) ? at : null;
  }

  GuideRunsOut tried() => GuideRunsOut(
      endsAt: endsAt,
      host: host,
      channels: channels,
      measuredAt: measuredAt,
      triedEnd: endsAt);

  /// Keeps the tried mark of [before] when this measure found the same end
  /// (or an earlier one): the early update didn't help.
  GuideRunsOut keepTried(GuideRunsOut? before) {
    final tried = before?.triedEnd;
    if (tried == null || endsAt.isAfter(tried.add(lead))) return this;
    return GuideRunsOut(
        endsAt: endsAt,
        host: host,
        channels: channels,
        measuredAt: measuredAt,
        triedEnd: tried);
  }

  String toJson() => jsonEncode({
        'end': endsAt.millisecondsSinceEpoch,
        'host': host,
        'n': channels,
        'at': measuredAt.millisecondsSinceEpoch,
        if (triedEnd != null) 'tried': triedEnd!.millisecondsSinceEpoch,
      });

  static GuideRunsOut? fromJson(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final m = jsonDecode(raw) as Map<String, dynamic>;
      DateTime t(Object? v) =>
          DateTime.fromMillisecondsSinceEpoch((v as num).toInt());
      return GuideRunsOut(
          endsAt: t(m['end']),
          host: m['host'] as String? ?? '?',
          channels: (m['n'] as num?)?.toInt() ?? 0,
          measuredAt: t(m['at']),
          triedEnd: m['tried'] == null ? null : t(m['tried']));
    } catch (_) {
      return null;
    }
  }

  static String clock(DateTime t) =>
      '${t.month}-${t.day} ${t.hour.toString().padLeft(2, '0')}:'
      '${t.minute.toString().padLeft(2, '0')}';

  @override
  String toString() =>
      '${clock(endsAt)} ($host, ${(share * 100).round()} % of its $channels '
      'channel(s) have nothing left)';
}
