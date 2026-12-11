// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import '../models/channel.dart';
import '../models/xtream_series.dart';
import 'm3u_parser.dart';
import 'playlist_manager.dart';

/// Movies / TV Shows' History group (owner, 2026-12-11: "our MOVIE and tv
/// show (IPTV) Watch history only shows up when we press the ALL group"):
/// the titles the viewer played, newest first, from the watch history
/// (`PlaybackService.recentlyPlayed`, which already leaves out groups
/// locked with the PIN), partly watched and finished alike.
enum BrowseHistoryKind { movies, shows }

/// Which tab a watched title belongs to; null for a live channel and
/// anything else (Media Hub's titles have their own playlist id and are left
/// out by [loadBrowseHistory]).
BrowseHistoryKind? browseHistoryKindOf(Channel c) {
  if (c.isLive) return null;
  if (c.rawId.startsWith('xt_vod_')) return BrowseHistoryKind.movies;
  if (c.rawId.startsWith('xt_ep_') || c.seriesId != null) {
    return BrowseHistoryKind.shows;
  }
  return switch (M3uParser.entryCategory(c.url, c.group, c.name)) {
    'vod' => BrowseHistoryKind.movies,
    'series' => BrowseHistoryKind.shows,
    _ => null,
  };
}

/// One History card: a movie, an episode (a list's own entry, no show to
/// open), or a show ([show] set: [channel] is its newest watched episode,
/// what Continue Watching resumes).
class BrowseHistoryEntry {
  const BrowseHistoryEntry(this.channel, [this.show]);

  final Channel channel;
  final XtreamSeries? show;

  String get key => show?.id ?? channel.id;
}

/// At most this many History cards (the history itself keeps 100 titles).
const browseHistoryMax = 100;

/// The [kind] tab's History: [recent] (newest first) kept to what the viewer
/// in use sees: a shown playlist, a group not hidden or locked, and on a
/// kids profile a group it allows. A show is one card (its newest episode)
/// and is checked by its own category, read from the catalog database; a
/// show missing there is left out on a kids profile.
Future<List<BrowseHistoryEntry>> loadBrowseHistory(
    PlaylistManager playlist, List<Channel> recent, BrowseHistoryKind kind,
    {int max = browseHistoryMax}) async {
  final candidates = <BrowseHistoryEntry>[];
  final seen = <String>{};
  for (final c in recent) {
    if (browseHistoryKindOf(c) != kind) continue;
    if (!playlist.isPlaylistEnabled(c.playlistId)) continue;
    final seriesId = c.seriesId;
    if (kind == BrowseHistoryKind.shows && seriesId != null) {
      final show = XtreamSeries(
        seriesId: seriesId,
        playlistId: c.playlistId,
        name: c.seriesName ?? c.name,
        categoryId: '',
        coverUrl: c.seriesCoverUrl,
      );
      if (seen.add(show.id)) candidates.add(BrowseHistoryEntry(c, show));
    } else if (seen.add(c.id)) {
      candidates.add(BrowseHistoryEntry(c));
    }
  }
  final showIds = [
    for (final e in candidates)
      if (e.show != null) e.show!.id
  ];
  final shows = await playlist.seriesByIds(showIds);
  final out = <BrowseHistoryEntry>[];
  for (final e in candidates) {
    final show = e.show;
    if (show == null) {
      // A movie, or a list's own episode: its group is its category.
      final visible = kind == BrowseHistoryKind.movies
          ? playlist.canSeeMovie(e.channel)
          : playlist.canSeeShow(XtreamSeries(
              seriesId: 0,
              playlistId: e.channel.playlistId,
              name: e.channel.name,
              categoryId: e.channel.group,
            ));
      if (visible) out.add(e);
    } else {
      final known = shows[show.id];
      if (known != null) {
        if (playlist.canSeeShow(known)) {
          out.add(BrowseHistoryEntry(e.channel, known));
        }
      } else if (!playlist.viewerRestricted) {
        // Not in the catalog database (gone from the provider, or an M3U
        // show): kept, its category unknown.
        out.add(e);
      }
    }
    if (out.length >= max) break;
  }
  return out;
}
