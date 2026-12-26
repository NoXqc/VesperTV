// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import '../models/catchup.dart';
import '../models/channel.dart';
import '../models/epg_program.dart';
import '../models/playlist_profile.dart';
import '../models/stream_drm.dart';
import 'catchup_session.dart';

/// Saving a past programme from its channel's catch-up (owner, 2026-12-24:
/// "add catch-up recordings"): what is asked for and with which links.
/// `RecordingService.saveCatchup` queues it; the copying is `CatchupCopy`
/// (computers) and CatchupCopy.kt (Android).
class CatchupSavePlan {
  const CatchupSavePlan({
    required this.live,
    required this.programme,
    required this.from,
    required this.until,
    required this.ready,
    required this.leaves,
    required this.links,
    required this.later,
  });

  final Channel live;
  final EpgProgram programme;

  /// What is saved: the programme with the recordings' extra minutes, as
  /// far as the archive has them.
  final DateTime from;
  final DateTime until;

  /// When the archive has all of it (a programme that just ended).
  final DateTime ready;

  /// When its start leaves the archive.
  final DateTime leaves;

  /// The replay's link, then the one to ask when it is refused.
  final List<String> links;

  /// (seconds after [from], the link from there): how a server that can't
  /// carry on in the middle does it.
  final List<(int, String)> later;

  Duration get span => until.difference(from);

  /// Its start already left the archive.
  bool get startGone => from.isAfter(programme.start);

  /// The archive is this far behind the channel at most.
  static const behind = Duration(minutes: 2);

  /// The longest that is asked for in one go.
  static const maxSpan = Duration(hours: 12);

  /// Whether [programme] on [live] can be saved at [now]: it has ended and
  /// is still in the channel's catch-up. A protected channel (DRM) can't.
  static bool possible(Channel live, EpgProgram programme, DateTime now) =>
      live.hasCatchup &&
      !live.transientPlayback &&
      StreamDrm.of(live.httpHeaders) == null &&
      programme.stop.isAfter(programme.start) &&
      !programme.stop.isAfter(now) &&
      CatchupSession.oldest(live, now)
          .add(behind)
          .isBefore(programme.stop.subtract(behind));

  /// Null when it can't be saved ([possible], or no link can be built).
  /// [ext] = the replay's own choice (`CatchupFormat.extFor`); [before] /
  /// [after] = the recordings' Start early / Keep recording.
  static CatchupSavePlan? of(
    Channel live,
    EpgProgram programme,
    PlaylistProfile? profile, {
    required DateTime now,
    required String ext,
    int before = 0,
    int after = 0,
  }) {
    if (!possible(live, programme, now)) return null;
    // A little later than the oldest minute: that one goes any moment.
    final oldest = CatchupSession.oldest(live, now).add(behind);
    var from = programme.start.subtract(Duration(minutes: before));
    if (from.isBefore(oldest)) from = oldest;
    from = CatchupSession.floorToMinute(from);
    // The extra minutes only as far as the archive goes now; the programme
    // itself whole.
    final latest = now.subtract(behind);
    var until = programme.stop.add(Duration(minutes: after));
    if (until.isAfter(latest)) until = latest;
    if (until.isBefore(programme.stop)) until = programme.stop;
    until = until.toUtc();
    if (until.difference(from) > maxSpan) until = from.add(maxSpan);
    final minutes = (until.difference(from).inSeconds / 60).ceil();
    final span = Duration(minutes: minutes < 1 ? 1 : minutes);
    String? link(DateTime start, Duration span, String ext) =>
        CatchupSession.linkFor(live, profile,
            start: start, span: span, now: now, ext: ext);
    final first = link(from, span, ext);
    if (first == null) return null;
    final xc = live.catchupKind == CatchupKind.xc;
    final second = xc && ext != 'ts' ? link(from, span, 'ts') : null;
    // At most ~120 of them: every minute of a two hour film, every six of
    // twelve hours.
    final step = (minutes / 120).ceil();
    return CatchupSavePlan(
      live: live,
      programme: programme,
      from: from,
      until: from.add(span),
      ready: from.add(span).add(behind),
      leaves: programme.start.add(Duration(days: live.catchupDays)),
      links: [first, if (second != null) second],
      later: [
        for (var m = step; m < minutes; m += step)
          if (link(from.add(Duration(minutes: m)), span - Duration(minutes: m),
                  'ts')
              case final url?)
            (m * 60, url),
      ],
    );
  }
}
