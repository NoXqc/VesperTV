// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import '../models/channel.dart';
import '../models/xtream_series.dart';
import '../utils/title_search.dart';
import 'playlist_manager.dart';
import 'search_title_groups.dart';

/// A movie / show page's "Other versions" (owner, 2026-12-20: "it would do a
/// quick search and match the same title ... shows me the different quality
/// for this movie (4k or 4kDV)"): the same title's other copies in the
/// viewer's playlists, best picture first. The searches are Search's own
/// (`searchVisibleVod` / `searchVisibleSeries`), so hidden, locked and a kids
/// profile's other titles never show here.
class TitleVersions {
  TitleVersions._();

  /// Versions listed at most (the best ones).
  static const maxVersions = 20;

  /// [movie] and its other versions; [year] = the page's own (the provider's
  /// details), for a name without one. Only [movie] = no other version.
  static Future<List<Channel>> ofMovie(PlaylistManager playlists, Channel movie,
      {int? year}) async {
    if (movie.isLive) return [movie];
    final rows = await playlists.searchVisibleVod(
        searchTitleParts(movie.name).title,
        [for (final p in playlists.shownProfiles) p.id],
        limit: 100);
    return same(movie, rows,
        idOf: (c) => c.id,
        nameOf: (c) => c.name,
        tmdbOf: (c) => c.tmdbId,
        yearOf: (c) => c.knownYear,
        year: year);
  }

  /// [ofMovie] for a show.
  static Future<List<XtreamSeries>> ofShow(
      PlaylistManager playlists, XtreamSeries show,
      {int? year}) async {
    final rows = await playlists.searchVisibleSeries(
        searchTitleParts(show.name).title,
        [for (final p in playlists.shownProfiles) p.id],
        limit: 100);
    return same(show, rows,
        idOf: (s) => s.id,
        nameOf: (s) => s.name,
        tmdbOf: (s) => s.tmdbId,
        yearOf: (s) => s.knownYear,
        year: year);
  }

  /// [current] and the [rows] that are the same title, best picture first
  /// (the provider's order within one quality).
  ///
  /// Two TMDB ids decide by themselves. Else the cleaned title must be the
  /// same and the years at most one apart. A row (or [current]) without a
  /// year could be any film of that name ("War" 1983 or 2026): it only
  /// counts while the dated ones all are one film.
  static List<T> same<T>(
    T current,
    List<T> rows, {
    required String Function(T) idOf,
    required String Function(T) nameOf,
    required String? Function(T) tmdbOf,
    required int? Function(T) yearOf,
    int? year,
  }) {
    final mine = _title(nameOf(current), yearOf(current) ?? year);
    final myTmdb = _tmdb(tmdbOf(current));
    if (mine.key.isEmpty) return [current];
    final sure = <T>[];
    final undated = <T>[];
    final years = <int>{if (mine.year case final y?) y};
    final seen = {idOf(current)};
    for (final row in rows) {
      if (!seen.add(idOf(row))) continue;
      final tmdb = _tmdb(tmdbOf(row));
      if (myTmdb != null && tmdb != null) {
        if (tmdb == myTmdb) sure.add(row);
        continue;
      }
      final t = _title(nameOf(row), yearOf(row));
      if (t.key != mine.key) continue;
      if (t.year case final y?) years.add(y);
      if (t.year == null || mine.year == null) {
        undated.add(row);
      } else if ((t.year! - mine.year!).abs() <= 1) {
        sure.add(row);
      }
    }
    final oneFilm = years.isEmpty ||
        years.reduce((a, b) => a > b ? a : b) -
                years.reduce((a, b) => a < b ? a : b) <=
            1;
    final all = [current, ...sure, if (oneFilm) ...undated];
    final quality = {
      for (final c in all) idOf(c): titleQualityOf(nameOf(c)).index
    };
    final place = {for (final (i, c) in all.indexed) idOf(c): i};
    all.sort((a, b) {
      final byQuality = quality[idOf(b)]! - quality[idOf(a)]!;
      return byQuality != 0 ? byQuality : place[idOf(a)]! - place[idOf(b)]!;
    });
    if (all.length <= maxVersions) return all;
    final best = all.sublist(0, maxVersions);
    // The one on the page stays listed.
    if (!best.any((c) => idOf(c) == idOf(current))) best.last = current;
    return best;
  }

  static String? _tmdb(String? id) {
    final t = id?.trim() ?? '';
    return t.isEmpty || t == '0' ? null : t;
  }

  /// A name's title key and year; [known] = the catalog's year. A bare year
  /// at the end ("The Odyssey 2026") is only one when it is [known]: "Blade
  /// Runner 2049" keeps its number.
  static ({String key, int? year}) _title(String name, int? known) {
    final parts = searchTitleParts(name);
    final year = parts.year ?? known;
    var title = parts.title;
    if (year != null && title.endsWith(' $year')) {
      title = title.substring(0, title.length - 5);
    }
    return (key: TitleSearch.key(title), year: year);
  }
}
