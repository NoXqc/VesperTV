import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../l10n/l10n.dart';
import '../models/archive_models.dart';
import 'tracker_api.dart';

/// What the spotlight says about a title beside its genre and year: a new
/// season, the network, the day it came out ([HubDigitalReleases.noteOf]).
class HubReleaseNote {
  const HubReleaseNote({this.date, this.season, this.network});

  /// Movies: the day it came out on digital. Shows: the season's first day.
  final String? date;

  /// Shows: the season that premiered (1 = a new series).
  final int? season;

  /// Shows: where it airs ("Netflix", "Prime Video").
  final String? network;
}

/// Media Hub > Movies / TV Shows > **What's New** (and its spotlight
/// slideshow): films that came out on DIGITAL (rent, buy or a streaming
/// service) in the last 30 days, never ones only in theatres, and shows
/// whose new season (or first one) started in the last 30 days; most watched
/// first (owner, 2026-11-29: "a what's new to media hub but we'd need to
/// target the digital releases not what's in theater", "Build it for tv
/// show also").
///
/// Trakt's public calendars (`calendars/all/streaming/…` for films,
/// `calendars/all/shows/premieres/…` for shows) list exactly those with no
/// key from the viewer: they only need the app's own Trakt client id, which
/// ships for Trakt sign-in (owner: "can't this be used instead of having a
/// user adding a TMDB API key?"; Cinemeta's `dvdRelease` is empty for every
/// recent film). Each title is an IMDb-id title like a Trakt list's, so its
/// page comes from Cinemeta and Play asks every stream add-on
/// ([ArchiveService] treats [source] as a list-only source).
class HubDigitalReleases {
  HubDigitalReleases({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  /// The rows' source: never saved, never in the Media Hub sources list.
  static const url = 'vesper:digital-releases';
  static const movieCatalogId = 'trakt.digital';
  static const showCatalogId = 'trakt.premieres';

  static ArchiveSource get source => ArchiveSource(
        manifestUrl: url,
        name: 'Trakt',
        description: tr('Movies out on digital in the last 30 days'),
        listOnly: true,
        catalogs: [
          ArchiveCatalog(
              type: ArchiveType.movie,
              id: movieCatalogId,
              name: tr("What's New")),
          ArchiveCatalog(
              type: ArchiveType.series,
              id: showCatalogId,
              name: tr("What's New")),
        ],
      );

  static bool isSource(ArchiveSource s) => s.manifestUrl == url;

  /// Whether the rows can be offered: the app's Trakt client id is set.
  static bool get available => TrackerApi.isConfigured(TrackerKind.trakt);

  /// How far back a release counts as new (Trakt allows 33 days).
  static const days = 30;

  /// Titles in a row.
  static const maxTitles = 40;

  final _memo = <ArchiveType, ({String day, List<ArchiveMeta> items})>{};

  static final _notes = <String, HubReleaseNote>{};

  /// The spotlight's extra line for [id] (an IMDb id), once its list loaded
  /// this run.
  static HubReleaseNote? noteOf(String id) => _notes[id];

  /// The [type] row, asked once a day (the row cache keeps it across
  /// starts).
  Future<List<ArchiveMeta>> fetch(ArchiveType type, {DateTime? now}) async {
    final today = now ?? DateTime.now();
    final day = _date(today);
    if (_memo[type] case final memo? when memo.day == day) return memo.items;
    final start = _date(today.subtract(const Duration(days: days)));
    final path = type == ArchiveType.movie
        ? 'calendars/all/streaming/$start/${days + 1}'
        : 'calendars/all/shows/premieres/$start/${days + 1}';
    final response = await _client
        .get(Uri.parse('https://api.trakt.tv/$path?extended=full'), headers: {
      'Content-Type': 'application/json',
      'trakt-api-version': '2',
      'trakt-api-key': kTraktClientId,
    }).timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) {
      throw StateError('Trakt calendar: HTTP ${response.statusCode}');
    }
    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    final entries = decoded is List ? decoded : const [];
    final items =
        type == ArchiveType.movie ? pick(entries, today) : pickShows(entries);
    debugPrint('HubDigital: ${type.wire} calendar=${entries.length} '
        'titles=${items.length}');
    _memo[type] = (day: day, items: items);
    return items;
  }

  /// The calendar's films as the row: this year's and last year's only (a
  /// streaming service adding an old film is not a new release), IMDb id
  /// needed (the stream add-ons look titles up by it), most watched first.
  @visibleForTesting
  static List<ArchiveMeta> pick(List<Object?> entries, DateTime today) {
    final seen = <String>{};
    final films = <(int, ArchiveMeta)>[];
    for (final e in entries) {
      if (e is! Map || e['movie'] is! Map) continue;
      final movie = Map<String, dynamic>.from(e['movie'] as Map);
      final year = (movie['year'] as num?)?.toInt();
      if (year == null || year < today.year - 1) continue;
      final digital = '${e['released'] ?? ''}';
      final meta = metaOf(movie, ArchiveType.movie, released: digital);
      if (meta == null || !seen.add(meta.id)) continue;
      _notes[meta.id] = HubReleaseNote(date: meta.released);
      films.add(((movie['votes'] as num?)?.toInt() ?? 0, meta));
    }
    films.sort((a, b) => b.$1.compareTo(a.$1));
    return [for (final (_, m) in films.take(maxTitles)) m];
  }

  /// The season premieres as the row: one card per show (its first premiere
  /// in the window), most watched first. New series and new seasons alike.
  @visibleForTesting
  static List<ArchiveMeta> pickShows(List<Object?> entries) {
    final seen = <String>{};
    final shows = <(int, ArchiveMeta)>[];
    for (final e in entries) {
      if (e is! Map || e['show'] is! Map) continue;
      final show = Map<String, dynamic>.from(e['show'] as Map);
      final aired = '${e['first_aired'] ?? ''}';
      final meta = metaOf(show, ArchiveType.series, released: aired);
      if (meta == null || !seen.add(meta.id)) continue;
      final episode = e['episode'];
      _notes[meta.id] = HubReleaseNote(
        date: meta.released,
        season: episode is Map ? (episode['season'] as num?)?.toInt() : null,
        network: show['network'] is String && '${show['network']}'.isNotEmpty
            ? show['network'] as String
            : null,
      );
      shows.add(((show['votes'] as num?)?.toInt() ?? 0, meta));
    }
    shows.sort((a, b) => b.$1.compareTo(a.$1));
    return [for (final (_, m) in shows.take(maxTitles)) m];
  }

  /// One calendar film or show (`extended=full`) as a Media Hub title; null
  /// without an IMDb id. [released] is the day it came out on digital / the
  /// season began: the NEW tag counts from it.
  @visibleForTesting
  static ArchiveMeta? metaOf(Map<String, dynamic> item, ArchiveType type,
      {String? released}) {
    final ids = item['ids'];
    final imdb = ids is Map ? ids['imdb']?.toString() : null;
    final name = item['title']?.toString().trim();
    if (imdb == null || !RegExp(r'^tt\d+$').hasMatch(imdb)) return null;
    if (name == null || name.isEmpty) return null;
    final genres = item['genres'];
    final runtime = item['runtime'];
    return ArchiveMeta(
      id: imdb,
      imdbId: imdb,
      type: type,
      name: name,
      // Keyless pictures by IMDb id, as the Trakt rows use.
      posterUrl: 'https://images.metahub.space/poster/medium/$imdb/img',
      backgroundUrl: 'https://images.metahub.space/background/medium/$imdb/img',
      logoUrl: 'https://images.metahub.space/logo/medium/$imdb/img',
      year: item['year']?.toString(),
      description: item['overview'] is String ? item['overview'] : null,
      genres: [
        for (final g in genres is List ? genres : const [])
          if (g is String && g.isNotEmpty) genreName(g),
      ],
      runtime: runtime is num && runtime > 0 ? '$runtime min' : null,
      released: released != null && released.length >= 10
          ? released.substring(0, 10)
          : null,
      popularity: (item['votes'] as num?)?.toDouble(),
    );
  }

  /// Trakt's genre slug as a name: "science-fiction" -> "Science Fiction".
  static String genreName(String slug) => slug
      .split('-')
      .where((w) => w.isNotEmpty)
      .map((w) => w[0].toUpperCase() + w.substring(1))
      .join(' ');

  static String _date(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}
