import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../l10n/l10n.dart';
import '../models/archive_models.dart';
import '../models/hub_collection.dart';
import 'tracker_api.dart';

/// Direct TMDB and Trakt catalog fetcher for Media Hub collection folders
/// (Strand / Shipflix exports): fetches `tmdbDiscover`, `tmdbList`,
/// `tmdbCollection`, and `traktList` sources without requiring a separate
/// Stremio catalog add-on.
///
/// Uses the viewer's own TMDB API key (Settings > TMDB) for TMDB endpoints,
/// and the app's public Trakt client id ([kTraktClientId]) for public Trakt
/// lists. Items open and play via the viewer's stream add-ons, media servers,
/// or IPTV just like [HubDigitalReleases].
class HubDirectCatalogs {
  HubDirectCatalogs({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  static const sourceManifestUrl = 'vesper:direct';

  /// Virtual list-only source backing direct TMDB / Trakt collection rows.
  /// Never saved in storage or shown in `enabledSources`.
  static const ArchiveSource source = ArchiveSource(
    manifestUrl: sourceManifestUrl,
    name: 'TMDB / Trakt',
    listOnly: true,
  );

  static bool isSource(ArchiveSource s) => s.manifestUrl == sourceManifestUrl;

  /// Whether [src] can be fetched right now (TMDB sources need the viewer's
  /// TMDB API key; Trakt lists work whenever [kTraktClientId] is configured).
  static bool canResolve(HubCollectionSource src, {required String? tmdbKey}) {
    if (!src.isDirect) return false;
    if (src.kind == HubCollectionSourceKind.traktList) {
      return kTraktClientId.isNotEmpty;
    }
    return (tmdbKey ?? '').trim().isNotEmpty;
  }

  /// Builds the virtual [ArchiveCatalog] for a direct [HubCollectionSource].
  /// Kept per source: its id is a hash of the whole query, and a Shipflix pack
  /// has ~1,500 sources asked for on every build of the Collections page.
  static ArchiveCatalog catalogFor(HubCollectionSource src) =>
      _catalogs[src] ??= ArchiveCatalog(
        type: src.type == 'series' ? ArchiveType.series : ArchiveType.movie,
        id: src.directKey,
        name: src.displayName,
      );
  static final _catalogs = Expando<ArchiveCatalog>();

  static const _tmdbPosterBase = 'https://image.tmdb.org/t/p/w500';
  static const _tmdbBackdropBase = 'https://image.tmdb.org/t/p/w1280';
  static const _traktPageSize = 40;
  static const _tmdbPageSize = 20;

  static final _tmdbIdPattern = RegExp(r'^tmdb:(\d+)$');
  static final _imdbIdPattern = RegExp(r'^tt\d+$');

  /// In-memory cache of TMDB id -> IMDb id (`movie:550` -> `tt0137523`) so
  /// opening the same title again skips the TMDB external-ids lookup.
  final Map<String, String> _imdbByTmdb = {};

  /// A GET whose failure never carries the address: it has the viewer's TMDB
  /// key in it, and errors end up in the Send log.
  Future<http.Response> _get(Uri uri, {Map<String, String>? headers}) async {
    try {
      return await _client
          .get(uri, headers: headers)
          .timeout(const Duration(seconds: 20));
    } catch (e) {
      throw StateError('${uri.host}${uri.path}: ${e.runtimeType}');
    }
  }

  /// The page after the [skip] titles in hand. Rounded up: a page can give a
  /// title less than its size (no name, no IMDb id, a duplicate), and asking
  /// for that page again ended the list there.
  @visibleForTesting
  static int pageAfter(int skip, int size) => (skip + size - 1) ~/ size + 1;

  /// Fetches one page of [src] starting at [skip].
  Future<List<ArchiveMeta>> fetch(
    HubCollectionSource src, {
    String? tmdbKey,
    int skip = 0,
  }) async {
    final key = (tmdbKey ?? '').trim();
    switch (src.kind) {
      case HubCollectionSourceKind.addon:
        return const [];
      case HubCollectionSourceKind.tmdbDiscover:
        if (key.isEmpty) return const [];
        return _fetchTmdbDiscover(src, key, skip: skip);
      case HubCollectionSourceKind.tmdbList:
        if (key.isEmpty || skip > 0) return const [];
        return _fetchTmdbList(src, key);
      case HubCollectionSourceKind.tmdbCollection:
        if (key.isEmpty || skip > 0) return const [];
        return _fetchTmdbCollection(src, key);
      case HubCollectionSourceKind.traktList:
        if (kTraktClientId.isEmpty) return const [];
        return _fetchTraktList(src, skip: skip);
    }
  }

  /// Resolves full metadata (and IMDb id for streams / episodes) for a title
  /// from a direct collection source.
  Future<ArchiveMeta?> resolveMeta(
    ArchiveMeta preview, {
    required String? tmdbKey,
    required Future<ArchiveMeta?> Function(ArchiveType type, String id)
        fetchCinemeta,
  }) async {
    final existingImdb = preview.imdb;
    if (existingImdb != null) {
      return fetchCinemeta(preview.type, existingImdb);
    }
    final match = _tmdbIdPattern.firstMatch(preview.id);
    if (match == null) return null;
    final tmdbId = match[1]!;
    final cacheKey = '${preview.type.wire}:$tmdbId';
    var imdb = _imdbByTmdb[cacheKey];
    Map<String, dynamic>? tmdbDetails;

    final key = (tmdbKey ?? '').trim();
    if (imdb == null && key.isNotEmpty) {
      final path = preview.type == ArchiveType.series
          ? '/3/tv/$tmdbId'
          : '/3/movie/$tmdbId';
      final response = await _get(Uri.https('api.themoviedb.org', path, {
            'api_key': key,
            'language': L10n.code,
            'append_to_response': 'external_ids',
          }));
      if (response.statusCode == 200) {
        final decoded = jsonDecode(utf8.decode(response.bodyBytes));
        if (decoded is Map) {
          tmdbDetails = Map<String, dynamic>.from(decoded);
          final ext = tmdbDetails['external_ids'];
          final candidate =
              (ext is Map ? ext['imdb_id'] : tmdbDetails['imdb_id'])
                  ?.toString()
                  .trim();
          if (candidate != null && _imdbIdPattern.hasMatch(candidate)) {
            imdb = candidate;
            _imdbByTmdb[cacheKey] = candidate;
          }
        }
      }
    }

    if (imdb != null) {
      try {
        final full = await fetchCinemeta(preview.type, imdb);
        if (full != null) {
          return _mergeFallbackArt(full, preview);
        }
      } catch (e) {
        debugPrint('HubDirect: Cinemeta lookup for $imdb failed: $e');
      }
    }

    if (tmdbDetails != null) {
      return _tmdbDetailToMeta(tmdbDetails, preview.type, imdbId: imdb);
    }
    return null;
  }

  static ArchiveMeta _mergeFallbackArt(ArchiveMeta full, ArchiveMeta preview) {
    if ((full.posterUrl?.isNotEmpty ?? false) &&
        (full.backgroundUrl?.isNotEmpty ?? false)) {
      return full;
    }
    return ArchiveMeta(
      id: full.id,
      type: full.type,
      name: full.name,
      posterUrl: (full.posterUrl?.isNotEmpty ?? false)
          ? full.posterUrl
          : preview.posterUrl,
      backgroundUrl: (full.backgroundUrl?.isNotEmpty ?? false)
          ? full.backgroundUrl
          : preview.backgroundUrl,
      logoUrl: full.logoUrl ?? preview.logoUrl,
      year: full.year ?? preview.year,
      description: full.description ?? preview.description,
      rating: full.rating ?? preview.rating,
      genres: full.genres.isNotEmpty ? full.genres : preview.genres,
      cast: full.cast,
      director: full.director,
      runtime: full.runtime,
      imdbId: full.imdbId ?? preview.imdbId,
      released: full.released ?? preview.released,
      popularity: full.popularity ?? preview.popularity,
      videos: full.videos,
      trailers: full.trailers,
      trailerStreams: full.trailerStreams,
      wireType: full.wireType,
    );
  }

  Future<List<ArchiveMeta>> _fetchTmdbDiscover(
    HubCollectionSource src,
    String key, {
    required int skip,
  }) async {
    final isSeries = src.type == 'series';
    final page = pageAfter(skip, _tmdbPageSize);
    final p = src.params ?? const <String, dynamic>{};
    final query = buildTmdbDiscoverQuery(
      p,
      isSeries: isSeries,
      apiKey: key,
      language: L10n.code,
      page: page,
    );
    final path = isSeries ? '/3/discover/tv' : '/3/discover/movie';
    final response = await _get(Uri.https('api.themoviedb.org', path, query));
    if (response.statusCode != 200) {
      throw StateError('TMDB discover $path: HTTP ${response.statusCode}');
    }
    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    if (decoded is! Map) return const [];
    final totalPages = (decoded['total_pages'] as num?)?.toInt();
    if (totalPages != null && page > totalPages) return const [];
    final results = decoded['results'];
    if (results is! List) return const [];
    final type = isSeries ? ArchiveType.series : ArchiveType.movie;
    return [
      for (final raw in results)
        if (raw is Map)
          if (tmdbSummaryToMeta(Map<String, dynamic>.from(raw), type)
              case final meta?)
            meta,
    ];
  }

  /// Builds TMDB `/3/discover/{movie|tv}` query parameters from Strand's
  /// `tmdbDiscover` params map.
  @visibleForTesting
  static Map<String, String> buildTmdbDiscoverQuery(
    Map<String, dynamic> p, {
    required bool isSeries,
    required String apiKey,
    required String language,
    required int page,
  }) {
    final query = <String, String>{
      'api_key': apiKey,
      'language': language,
      'include_adult': 'false',
      'page': '$page',
    };

    String joinNums(Object? raw, String sep) {
      if (raw is! List) return '';
      return raw.where((e) => e != null).map((e) => '$e').join(sep);
    }

    String joinStrs(Object? raw, String sep) {
      if (raw is String) return raw.trim();
      if (raw is! List) return '';
      return raw
          .map((e) => e?.toString().trim() ?? '')
          .where((e) => e.isNotEmpty)
          .join(sep);
    }

    var sortBy = p['sortBy']?.toString().trim() ?? '';
    if (sortBy.isNotEmpty) {
      if (isSeries && sortBy.startsWith('primary_release_date.')) {
        sortBy =
            sortBy.replaceFirst('primary_release_date.', 'first_air_date.');
      } else if (!isSeries && sortBy.startsWith('first_air_date.')) {
        sortBy =
            sortBy.replaceFirst('first_air_date.', 'primary_release_date.');
      }
      query['sort_by'] = sortBy;
    }

    final genres =
        joinNums(p['genres'], p['genresMatchAny'] == true ? '|' : ',');
    if (genres.isNotEmpty) query['with_genres'] = genres;

    final excludeGenres = joinNums(p['excludeGenres'], ',');
    if (excludeGenres.isNotEmpty) query['without_genres'] = excludeGenres;

    final companies = joinNums(p['companies'], '|');
    if (companies.isNotEmpty) query['with_companies'] = companies;

    final networks = joinNums(p['networks'], '|');
    if (networks.isNotEmpty && isSeries) query['with_networks'] = networks;

    final keywords =
        joinNums(p['keywords'], p['keywordsMatchAll'] == true ? ',' : '|');
    if (keywords.isNotEmpty) query['with_keywords'] = keywords;

    final excludeKeywords = joinNums(p['excludeKeywords'], ',');
    if (excludeKeywords.isNotEmpty) query['without_keywords'] = excludeKeywords;

    final originalLanguage = p['originalLanguage']?.toString().trim() ?? '';
    if (originalLanguage.isNotEmpty) {
      query['with_original_language'] = originalLanguage;
    }

    final originCountry = joinStrs(p['originCountry'], '|');
    if (originCountry.isNotEmpty) {
      query['with_origin_country'] = originCountry;
    }

    if (p['voteCountGte'] is num && (p['voteCountGte'] as num) > 0) {
      query['vote_count.gte'] = '${(p['voteCountGte'] as num).toInt()}';
    }
    if (p['voteAverageGte'] is num && (p['voteAverageGte'] as num) > 0) {
      query['vote_average.gte'] = '${p['voteAverageGte']}';
    }

    final watchProviders = joinNums(p['watchProviders'], '|');
    if (watchProviders.isNotEmpty) {
      query['with_watch_providers'] = watchProviders;
      final region = p['watchRegion']?.toString().trim() ?? '';
      query['watch_region'] = region.isNotEmpty ? region : 'US';
    }

    final dateGte = p['releaseDateGte']?.toString().trim() ?? '';
    final dateLte = p['releaseDateLte']?.toString().trim() ?? '';
    if (dateGte.isNotEmpty) {
      query[isSeries ? 'first_air_date.gte' : 'primary_release_date.gte'] =
          dateGte;
    }
    if (dateLte.isNotEmpty) {
      query[isSeries ? 'first_air_date.lte' : 'primary_release_date.lte'] =
          dateLte;
    }
    if (dateGte.isEmpty &&
        dateLte.isEmpty &&
        p['year'] is num &&
        (p['year'] as num) > 0) {
      query[isSeries ? 'first_air_date_year' : 'primary_release_year'] =
          '${(p['year'] as num).toInt()}';
    }

    return query;
  }

  Future<List<ArchiveMeta>> _fetchTmdbList(
      HubCollectionSource src, String key) async {
    final p = src.params ?? const <String, dynamic>{};
    final listId = p['listId']?.toString().trim() ?? '';
    if (listId.isEmpty) return const [];
    final response = await _get(Uri.https('api.themoviedb.org', '/3/list/$listId', {
          'api_key': key,
          'language': L10n.code,
        }));
    if (response.statusCode != 200) {
      throw StateError('TMDB list $listId: HTTP ${response.statusCode}');
    }
    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    if (decoded is! Map) return const [];
    final rawItems = decoded['items'];
    if (rawItems is! List) return const [];
    final wantMedia = p['mediaType']?.toString().trim().toLowerCase() ?? '';
    final entries = <(double, String, ArchiveMeta)>[];
    for (final raw in rawItems) {
      if (raw is! Map) continue;
      final map = Map<String, dynamic>.from(raw);
      final mediaType = map['media_type']?.toString().toLowerCase() ?? '';
      if (wantMedia == 'movie' && mediaType == 'tv') continue;
      if ((wantMedia == 'tv' || wantMedia == 'series') &&
          mediaType == 'movie') {
        continue;
      }
      final isTv = mediaType == 'tv' ||
          (mediaType.isEmpty &&
              (wantMedia == 'tv' ||
                  wantMedia == 'series' ||
                  (map['title'] == null && map['name'] != null)));
      final meta =
          tmdbSummaryToMeta(map, isTv ? ArchiveType.series : ArchiveType.movie);
      if (meta == null) continue;
      final rating = (map['vote_average'] as num?)?.toDouble() ?? 0.0;
      final date =
          (isTv ? map['first_air_date'] : map['release_date'])?.toString() ??
              '';
      entries.add((rating, date, meta));
    }
    _sortEntries(entries, p['sortBy']?.toString());
    return [for (final e in entries) e.$3];
  }

  Future<List<ArchiveMeta>> _fetchTmdbCollection(
      HubCollectionSource src, String key) async {
    final p = src.params ?? const <String, dynamic>{};
    final collectionId = p['collectionId']?.toString().trim() ?? '';
    if (collectionId.isEmpty) return const [];
    final response = await _get(Uri.https('api.themoviedb.org', '/3/collection/$collectionId', {
          'api_key': key,
          'language': L10n.code,
        }));
    if (response.statusCode != 200) {
      throw StateError(
          'TMDB collection $collectionId: HTTP ${response.statusCode}');
    }
    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    if (decoded is! Map) return const [];
    final parts = decoded['parts'];
    if (parts is! List) return const [];
    final entries = <(double, String, ArchiveMeta)>[];
    for (final raw in parts) {
      if (raw is! Map) continue;
      final map = Map<String, dynamic>.from(raw);
      final meta = tmdbSummaryToMeta(map, ArchiveType.movie);
      if (meta == null) continue;
      final rating = (map['vote_average'] as num?)?.toDouble() ?? 0.0;
      final date = map['release_date']?.toString() ?? '';
      entries.add((rating, date, meta));
    }
    _sortEntries(entries, p['sortBy']?.toString());
    return [for (final e in entries) e.$3];
  }

  static void _sortEntries(
      List<(double, String, ArchiveMeta)> entries, String? sortBy) {
    switch (sortBy?.trim().toLowerCase()) {
      case 'rating' || 'vote_average.desc':
        entries.sort((a, b) => b.$1.compareTo(a.$1));
      case 'release_date' || 'release_date.desc':
        entries.sort((a, b) => b.$2.compareTo(a.$2));
      case 'release_date.asc':
        entries.sort((a, b) => a.$2.compareTo(b.$2));
    }
  }

  Future<List<ArchiveMeta>> _fetchTraktList(
    HubCollectionSource src, {
    required int skip,
  }) async {
    final p = src.params ?? const <String, dynamic>{};
    final listId = p['listId']?.toString().trim() ?? '';
    final username = p['username']?.toString().trim() ?? '';
    final listSlug = p['listSlug']?.toString().trim() ?? '';
    final page = pageAfter(skip, _traktPageSize);
    final String path;
    if (username.isNotEmpty && listSlug.isNotEmpty) {
      path =
          'users/${Uri.encodeComponent(username)}/lists/${Uri.encodeComponent(listSlug)}/items';
    } else if (listId.isNotEmpty) {
      path = 'lists/${Uri.encodeComponent(listId)}/items';
    } else {
      return const [];
    }
    final uri = Uri.https('api.trakt.tv', '/$path', {
      'extended': 'full',
      'page': '$page',
      'limit': '$_traktPageSize',
    });
    final response = await _get(uri, headers: {
      'Content-Type': 'application/json',
      'trakt-api-version': '2',
      'trakt-api-key': kTraktClientId,
    });
    if (response.statusCode != 200) {
      throw StateError('Trakt $path: HTTP ${response.statusCode}');
    }
    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    if (decoded is! List) return const [];
    final seen = <String>{};
    final out = <ArchiveMeta>[];
    for (final entry in decoded) {
      if (entry is! Map) continue;
      final typeStr = entry['type']?.toString();
      ArchiveMeta? meta;
      if (typeStr == 'movie' && entry['movie'] is Map) {
        meta = _traktItemToMeta(
            Map<String, dynamic>.from(entry['movie'] as Map),
            ArchiveType.movie);
      } else if (typeStr == 'show' && entry['show'] is Map) {
        meta = _traktItemToMeta(Map<String, dynamic>.from(entry['show'] as Map),
            ArchiveType.series);
      } else if (entry['movie'] is Map) {
        meta = _traktItemToMeta(
            Map<String, dynamic>.from(entry['movie'] as Map),
            ArchiveType.movie);
      } else if (entry['show'] is Map) {
        meta = _traktItemToMeta(Map<String, dynamic>.from(entry['show'] as Map),
            ArchiveType.series);
      }
      if (meta != null && seen.add(meta.id)) {
        out.add(meta);
      }
    }
    return out;
  }

  static ArchiveMeta? _traktItemToMeta(
      Map<String, dynamic> item, ArchiveType type) {
    final ids = item['ids'];
    final imdb = ids is Map ? ids['imdb']?.toString().trim() : null;
    final name = item['title']?.toString().trim();
    if (imdb == null || !_imdbIdPattern.hasMatch(imdb)) return null;
    if (name == null || name.isEmpty) return null;
    final genres = item['genres'];
    final runtime = item['runtime'];
    final rating = (item['rating'] as num?)?.toDouble();
    return ArchiveMeta(
      id: imdb,
      imdbId: imdb,
      type: type,
      name: name,
      posterUrl: 'https://images.metahub.space/poster/medium/$imdb/img',
      backgroundUrl: 'https://images.metahub.space/background/medium/$imdb/img',
      logoUrl: 'https://images.metahub.space/logo/medium/$imdb/img',
      year: item['year']?.toString(),
      description:
          item['overview'] is String && '${item['overview']}'.isNotEmpty
              ? item['overview'] as String
              : null,
      rating: rating != null && rating > 0 ? rating.toStringAsFixed(1) : null,
      genres: [
        for (final g in genres is List ? genres : const [])
          if (g is String && g.isNotEmpty) _titleCaseSlug(g),
      ],
      runtime: runtime is num && runtime > 0 ? '${runtime.toInt()} min' : null,
      popularity: (item['votes'] as num?)?.toDouble(),
    );
  }

  static String _titleCaseSlug(String slug) => slug
      .split('-')
      .where((w) => w.isNotEmpty)
      .map((w) => w[0].toUpperCase() + w.substring(1))
      .join(' ');

  /// Converts a TMDB discover / list / collection summary object into an
  /// [ArchiveMeta] with TMDB poster/backdrop art and `tmdb:<id>` identity.
  @visibleForTesting
  static ArchiveMeta? tmdbSummaryToMeta(
      Map<String, dynamic> d, ArchiveType type) {
    final id = d['id'];
    if (id is! num) return null;
    final name = (type == ArchiveType.series
            ? (d['name'] ?? d['original_name'] ?? d['title'])
            : (d['title'] ?? d['original_title'] ?? d['name']))
        ?.toString()
        .trim();
    if (name == null || name.isEmpty) return null;
    final posterPath = d['poster_path']?.toString().trim() ?? '';
    final backdropPath = d['backdrop_path']?.toString().trim() ?? '';
    final date = (type == ArchiveType.series
            ? (d['first_air_date'] ?? d['release_date'])
            : (d['release_date'] ?? d['first_air_date']))
        ?.toString()
        .trim();
    final vote = (d['vote_average'] as num?)?.toDouble();
    final genreIds = d['genre_ids'];
    return ArchiveMeta(
      id: 'tmdb:${id.toInt()}',
      type: type,
      name: name,
      posterUrl: posterPath.isNotEmpty ? '$_tmdbPosterBase$posterPath' : null,
      backgroundUrl:
          backdropPath.isNotEmpty ? '$_tmdbBackdropBase$backdropPath' : null,
      year: date != null && date.length >= 4 ? date.substring(0, 4) : null,
      description: d['overview'] is String && '${d['overview']}'.isNotEmpty
          ? d['overview'] as String
          : null,
      rating: vote != null && vote > 0 ? vote.toStringAsFixed(1) : null,
      genres: [
        for (final g in genreIds is List ? genreIds : const [])
          if (g is num && _tmdbGenres[g.toInt()] != null)
            _tmdbGenres[g.toInt()]!,
      ],
      released:
          date != null && date.length >= 10 ? date.substring(0, 10) : null,
      popularity: (d['popularity'] as num?)?.toDouble(),
    );
  }

  static ArchiveMeta? _tmdbDetailToMeta(
      Map<String, dynamic> d, ArchiveType type,
      {String? imdbId}) {
    final id = d['id'];
    if (id is! num) return null;
    final name = (type == ArchiveType.series
            ? (d['name'] ?? d['original_name'] ?? d['title'])
            : (d['title'] ?? d['original_title'] ?? d['name']))
        ?.toString()
        .trim();
    if (name == null || name.isEmpty) return null;
    final posterPath = d['poster_path']?.toString().trim() ?? '';
    final backdropPath = d['backdrop_path']?.toString().trim() ?? '';
    final date =
        (type == ArchiveType.series ? d['first_air_date'] : d['release_date'])
            ?.toString()
            .trim();
    final vote = (d['vote_average'] as num?)?.toDouble();
    final runtime = d['runtime'];
    final genres = d['genres'];
    return ArchiveMeta(
      id: imdbId ?? 'tmdb:${id.toInt()}',
      imdbId: imdbId,
      type: type,
      name: name,
      posterUrl: posterPath.isNotEmpty ? '$_tmdbPosterBase$posterPath' : null,
      backgroundUrl:
          backdropPath.isNotEmpty ? '$_tmdbBackdropBase$backdropPath' : null,
      year: date != null && date.length >= 4 ? date.substring(0, 4) : null,
      description: d['overview'] is String && '${d['overview']}'.isNotEmpty
          ? d['overview'] as String
          : null,
      rating: vote != null && vote > 0 ? vote.toStringAsFixed(1) : null,
      runtime: runtime is num && runtime > 0 ? '${runtime.toInt()} min' : null,
      genres: [
        for (final g in genres is List ? genres : const [])
          if (g is Map && g['name'] is String) g['name'] as String,
      ],
      released:
          date != null && date.length >= 10 ? date.substring(0, 10) : null,
      popularity: (d['popularity'] as num?)?.toDouble(),
    );
  }

  /// Standard TMDB movie & TV genre names by id.
  static const Map<int, String> _tmdbGenres = {
    12: 'Adventure',
    14: 'Fantasy',
    16: 'Animation',
    18: 'Drama',
    27: 'Horror',
    28: 'Action',
    35: 'Comedy',
    36: 'History',
    37: 'Western',
    53: 'Thriller',
    80: 'Crime',
    99: 'Documentary',
    878: 'Science Fiction',
    9648: 'Mystery',
    10402: 'Music',
    10749: 'Romance',
    10751: 'Family',
    10752: 'War',
    10759: 'Action & Adventure',
    10762: 'Kids',
    10763: 'News',
    10764: 'Reality',
    10765: 'Sci-Fi & Fantasy',
    10766: 'Soap',
    10767: 'Talk',
    10768: 'War & Politics',
    10770: 'TV Movie',
  };
}
