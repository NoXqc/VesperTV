import '../models/archive_library.dart';
import '../models/archive_models.dart';
import '../models/channel.dart';
import 'archive_service.dart';
import 'episode_alerts.dart';
import 'playback_service.dart';
import 'storage_service.dart';
import 'tracker_sync.dart';

/// What one card of Home's Continue Watching rows is about.
enum ContinueKind {
  /// A playlist show: [ContinueEntry.channel] is its last played episode.
  episode,

  /// A playlist movie played here.
  movie,

  /// A playlist movie paused on Trakt / Simkl that never played here.
  trackerMovie,

  /// A Media Hub movie or show ([ContinueEntry.hub]).
  hub,

  /// A followed show's new episode with no card of its own ("Notify me").
  notice,
}

/// One card of Home's Continue Watching rows (playlists and Media Hub), in
/// the row's order. Home draws these ([HomeScreen]); AI apps list them
/// (the watched tool). Built by [continueWatchingEntries].
class ContinueEntry {
  const ContinueEntry({
    required this.kind,
    required this.title,
    this.channel,
    this.finished = false,
    this.nextCode,
    this.notice,
    this.followed,
    this.airs,
    this.hub,
    this.paused,
    this.progress,
  });

  final ContinueKind kind;
  final String title;

  /// The episode or movie (playlists, Trakt / Simkl pauses).
  final Channel? channel;

  /// The episode was watched to the end; the show stays for its next one.
  final bool finished;

  /// "S2 E5" of the next episode, when [finished] and it is known.
  final String? nextCode;

  /// A "Notify me" show's new episode (gold NEW tag).
  final EpisodeNotice? notice;

  /// The followed show behind [notice] (also on [ContinueKind.notice]).
  final FollowedShow? followed;

  /// When a followed show's scheduled next episode airs.
  final DateTime? airs;
  final ArchiveContinueItem? hub;
  final TrackerPausedMovie? paused;

  /// Watched fraction of what resumes (null = none known).
  final double? progress;
}

/// Home's Continue Watching cards, newest first: the playlists' row
/// ([playlists]) and Media Hub's ([hub]); both true = one row with both.
List<ContinueEntry> continueWatchingEntries({
  required PlaybackService playback,
  required StorageService storage,
  required ArchiveService archive,
  EpisodeAlerts? alerts,
  bool playlists = true,
  bool hub = false,
  DateTime? now,
}) {
  final items = <({num at, ContinueEntry entry})>[];
  final played = playback.recentlyPlayed;
  final today = now ?? DateTime.now();

  // "Notify me" shows (owner + Kal-el23, 2026-11-25: no New episodes row):
  // a show's card gets the gold NEW tag and "S6 E4 is available" and goes
  // first, newest notice first; a show the viewer had finished (no card)
  // comes back as one. A followed show whose next episode is scheduled
  // says "Airs in 5 days" on its card.
  final notices = alerts?.notices ?? const <EpisodeNotice>[];
  final noticeAt = {
    for (final (i, n) in notices.indexed) n.showKey: i - notices.length
  };
  final tagged = <String>{};
  EpisodeNotice? noticeFor(String showKey) {
    final at = noticeAt[showKey];
    if (at == null || !tagged.add(showKey)) return null;
    return notices[at + notices.length];
  }

  DateTime? airsFor(String showKey) {
    final next = alerts?.show(showKey)?.next;
    return next != null && next.upcoming(today) ? next.displayDate : null;
  }

  // Playlists' movies and episodes (one card per show), newest first.
  final seenSeries = <String>{};
  for (var i = 0; playlists && i < played.length; i++) {
    final c = played[i];
    if (c.isLive ||
        c.playlistId == ArchiveService.playlistId ||
        storage.getLastPosition(c.id) <= 0) {
      continue;
    }
    final isEpisode = c.rawId.startsWith('xt_ep_');
    final finished = storage.isFullyWatched(c.id);
    // A finished movie leaves; a show stays while it has a later episode
    // (Critical, Discord, 2026-12-08: finishing one took the show off
    // Home while TV Shows kept it). Only what this run already knows (the
    // show page's queue): none is fetched here, and a show whose last
    // known episode was finished leaves.
    if (finished && (!isEpisode || c.seriesId == null)) continue;
    if (isEpisode && c.seriesId != null) {
      if (!seenSeries.add('${c.playlistId}:${c.seriesId}')) continue;
      final after = finished ? playback.episodeAfter(c) : null;
      if (after != null && after.known && after.next == null) continue;
      final nextCode = after?.next == null
          ? null
          : RegExp(r'^S(\d+)\s*E(\d+)', caseSensitive: false)
              .firstMatch(after!.next!.name);
      final showKey = FollowedShow.iptvKey(c.playlistId, c.seriesId!);
      final notice = noticeFor(showKey);
      items.add((
        at: notice != null ? noticeAt[showKey]! : i,
        entry: ContinueEntry(
          kind: ContinueKind.episode,
          title: c.seriesName ?? c.name,
          channel: c,
          finished: finished,
          nextCode: nextCode == null
              ? null
              : 'S${int.parse(nextCode.group(1)!)} '
                  'E${int.parse(nextCode.group(2)!)}',
          notice: notice,
          airs: notice != null ? null : airsFor(showKey),
          progress: finished ? null : storage.getWatchedFraction(c.id),
        )
      ));
    } else if (!isEpisode) {
      items.add((
        at: i,
        entry: ContinueEntry(
          kind: ContinueKind.movie,
          title: c.name,
          channel: c,
          progress: storage.getWatchedFraction(c.id),
        )
      ));
    }
  }

  // Movies paused on Trakt / Simkl (another device, another app) that
  // this device never played, by the time of their pause among this
  // device's plays (cillfog, Discord, 2026-12-08). A play here wins.
  if (playlists) {
    final paused =
        TrackerSync.instance.pausedMoviesFor(storage.getActiveViewerId());
    final playedAt =
        paused.isEmpty ? const <String, int>{} : storage.getPlayedAt();
    final here = {for (final c in played) c.id};
    for (final m in paused) {
      final c = m.channel;
      if (here.contains(c.id) || storage.isFullyWatched(c.id)) continue;
      final when = m.pausedAt.millisecondsSinceEpoch;
      // Before the first play here older than the pause; plays from
      // before play times were kept count as newer.
      num at = played.length;
      for (var i = 0; i < played.length; i++) {
        final t = playedAt[played[i].id];
        if (t != null && t < when) {
          at = i - 0.5;
          break;
        }
      }
      items.add((
        at: at,
        entry: ContinueEntry(
          kind: ContinueKind.trackerMovie,
          title: c.name,
          channel: c,
          paused: m,
          progress: storage.getWatchedFraction(c.id) ?? m.progress,
        )
      ));
    }
  }

  // Media Hub (add-ons / debrid / Jellyfin): its own history, in the
  // order of its last plays (their place among every play).
  for (final entry in [
    if (hub) ...[
      ...archive.continueWatching(ArchiveType.movie),
      ...archive.continueWatching(ArchiveType.series),
    ],
  ]) {
    final source = entry.source, meta = entry.meta;
    // Matched by the played episode's own id: a show opened from "More
    // like this" has a tmdb: id while its episodes keep IMDb ids
    // (tt…:1:2), so a show-id prefix never matched and the show sank to
    // the end of the row, past the 20 cards shown (owner, 2026-11-13).
    final vod = 'arc_vod_${source.key}_${meta.id}';
    final ep = 'arc_ep_${source.key}_';
    final episodes = {
      for (final v in meta.videos) '$ep${v.id}',
      if (entry.episode case final v?) '$ep${v.id}',
    };
    var at = played.indexWhere((c) =>
        c.rawId == vod ||
        episodes.contains(c.rawId) ||
        c.rawId.startsWith('$ep${meta.id}'));
    if (at < 0) at = played.length;
    final showKey = FollowedShow.hubKey(source.manifestUrl, meta.id);
    final series = meta.type == ArchiveType.series;
    final notice = series ? noticeFor(showKey) : null;
    items.add((
      at: notice != null ? noticeAt[showKey]! : at,
      entry: ContinueEntry(
        kind: ContinueKind.hub,
        title: meta.name,
        hub: entry,
        notice: notice,
        followed: notice == null ? null : alerts?.show(showKey),
        airs: notice == null && series ? airsFor(showKey) : null,
        progress: entry.progress,
      )
    ));
  }

  // New episodes of shows with no card here (watched to the end), in
  // the row of the show's kind.
  for (final n in notices) {
    if (tagged.contains(n.showKey)) continue;
    final show = alerts?.show(n.showKey);
    if (show == null || (show.isMediaHub ? !hub : !playlists)) continue;
    items.add((
      at: noticeAt[n.showKey]!,
      entry: ContinueEntry(
          kind: ContinueKind.notice, title: n.title, notice: n, followed: show),
    ));
  }
  items.sort((a, b) => a.at.compareTo(b.at));
  return [for (final e in items) e.entry];
}
