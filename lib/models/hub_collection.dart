/// Media Hub collections (owner, 2026-11-11, from a Nuvio setup): a row of
/// tiles on the Media Hub tab ("Streaming": Netflix, Prime Video…), each
/// tile a folder of add-on catalogs that opens its own page. The format is
/// Nuvio's collections export, so community packs import as they are:
///
/// ```json
/// [{"id": "…", "title": "🎬 Streaming", "folders": [
///   {"id": "…", "title": "Netflix", "tileShape": "LANDSCAPE",
///    "coverImageUrl": "…webp", "focusGifUrl": "…webp",
///    "titleLogoUrl": "…", "heroBackdropUrl": "…",
///    "catalogSources": [{"addonId": "aio-metadata",
///      "catalogId": "tmdb.discover.movie.streaming.netflix",
///      "type": "movie", "genre": "None"}]}]}]
/// ```
///
/// Older exports name the list `sources` and add `provider: "addon"`. The
/// catalogs themselves come from the user's own add-ons (AIOMetadata):
/// a tile whose catalogs aren't installed is left out.
library;

/// The tile's shape on the Media Hub tab.
enum HubTileShape {
  /// 16:9, as wide as a focused wide card.
  landscape,

  /// A poster's 2:3.
  poster,

  /// 1:1.
  square;

  static HubTileShape parse(Object? v) => switch (v?.toString().toUpperCase()) {
        'POSTER' || 'PORTRAIT' => poster,
        'SQUARE' => square,
        'WIDE' || 'LANDSCAPE' => landscape,
        _ => landscape,
      };

  String get wire => name.toUpperCase();
}

/// Where a folder row's titles come from: an installed Stremio add-on catalog
/// (Nuvio exports) or a direct TMDB / Trakt metadata query (Strand / Shipflix
/// exports — no catalog add-on needed).
enum HubCollectionSourceKind {
  addon,
  tmdbDiscover,
  tmdbList,
  tmdbCollection,
  traktList;

  static HubCollectionSourceKind? parse(Object? v) => switch (v?.toString()) {
        'addon' => addon,
        'tmdbDiscover' => tmdbDiscover,
        'tmdbList' => tmdbList,
        'tmdbCollection' => tmdbCollection,
        'traktList' => traktList,
        _ => null,
      };
}

/// One catalog a folder shows: either [catalogId] of the add-on whose manifest
/// id is [addonId] (of [type], narrowed to [genre]), or a direct TMDB / Trakt
/// query ([kind] != [HubCollectionSourceKind.addon]).
class HubCollectionSource {
  const HubCollectionSource({
    this.addonId = '',
    this.catalogId = '',
    required this.type,
    this.genre,
    this.kind = HubCollectionSourceKind.addon,
    this.name,
    this.params,
  });

  final String addonId;
  final String catalogId;
  final String type;
  final String? genre;
  final HubCollectionSourceKind kind;

  /// Row label inside the folder page (direct TMDB / Trakt sources).
  final String? name;

  /// Query parameters for direct TMDB / Trakt sources.
  final Map<String, dynamic>? params;

  bool get isDirect => kind != HubCollectionSourceKind.addon;

  /// Whether resolving this source requires the viewer's TMDB API key.
  bool get needsTmdbKey =>
      kind == HubCollectionSourceKind.tmdbDiscover ||
      kind == HubCollectionSourceKind.tmdbList ||
      kind == HubCollectionSourceKind.tmdbCollection;

  /// Human-readable row label.
  String get displayName {
    final n = name?.trim() ?? '';
    if (n.isNotEmpty) return n;
    return switch (kind) {
      HubCollectionSourceKind.addon => catalogId,
      HubCollectionSourceKind.tmdbDiscover =>
        type == 'series' ? 'TMDB Series' : 'TMDB Movies',
      HubCollectionSourceKind.tmdbList => 'TMDB List',
      HubCollectionSourceKind.tmdbCollection => 'Collection',
      HubCollectionSourceKind.traktList => 'Trakt List',
    };
  }

  /// Stable, cache-safe catalog id for direct sources.
  String get directKey {
    final p = params ?? const <String, dynamic>{};
    switch (kind) {
      case HubCollectionSourceKind.addon:
        return '$type|$catalogId';
      case HubCollectionSourceKind.tmdbCollection:
        final id = '${p['collectionId'] ?? ''}';
        final sort = '${p['sortBy'] ?? ''}';
        return sort.isEmpty || sort == 'original'
            ? 'direct:tmdb_collection:$id'
            : 'direct:tmdb_collection:$id:$sort';
      case HubCollectionSourceKind.tmdbList:
        final id = '${p['listId'] ?? ''}';
        final media = '${p['mediaType'] ?? ''}';
        final sort = '${p['sortBy'] ?? ''}';
        return 'direct:tmdb_list:$id:$media:$sort';
      case HubCollectionSourceKind.traktList:
        final user = '${p['username'] ?? ''}'.trim();
        final slug = '${p['listSlug'] ?? ''}'.trim();
        final id = '${p['listId'] ?? ''}'.trim();
        final key = user.isNotEmpty && slug.isNotEmpty ? '$user/$slug' : id;
        return 'direct:trakt_list:$key';
      case HubCollectionSourceKind.tmdbDiscover:
        return 'direct:tmdb_discover:$type:${_paramsHash(p)}';
    }
  }

  static String _paramsHash(Map<String, dynamic> p) {
    final keys = p.keys.toList()..sort();
    final buf = StringBuffer();
    for (final k in keys) {
      buf
        ..write(k)
        ..write('=');
      final v = p[k];
      if (v is List) {
        buf.write(v.join(','));
      } else {
        buf.write(v);
      }
      buf.write(';');
    }
    var hash = 0x811c9dc5;
    for (final unit in buf.toString().codeUnits) {
      hash = ((hash ^ unit) * 0x01000193) & 0xffffffff;
    }
    return hash.toRadixString(16).padLeft(8, '0');
  }

  static String _normalizeType(Object? raw, {String fallback = ''}) =>
      switch (raw?.toString().trim().toLowerCase() ?? '') {
        'movie' || 'movies' => 'movie',
        'tv' || 'series' || 'show' || 'shows' || 'tv shows' => 'series',
        '' => fallback,
        final t => t,
      };

  static Map<String, dynamic>? _unwrapStrand(Object? raw) {
    if (raw is! Map) return null;
    final inner = raw['_0'];
    if (inner is Map) return Map<String, dynamic>.from(inner);
    return Map<String, dynamic>.from(raw);
  }

  static List<int> _intList(Object? raw) {
    if (raw is! List) return const [];
    return [
      for (final item in raw)
        if (item is num)
          item.toInt()
        else if (int.tryParse('$item') case final n?)
          n,
    ];
  }

  static List<String> _stringList(Object? raw) {
    if (raw is String) {
      final s = raw.trim();
      return s.isEmpty ? const [] : [s];
    }
    if (raw is! List) return const [];
    return [
      for (final item in raw)
        if (item?.toString().trim() case final s? when s.isNotEmpty) s,
    ];
  }

  static HubCollectionSource? _fromDirectKind(
      HubCollectionSourceKind kind, Map<String, dynamic> raw,
      {String? explicitType, String? explicitName}) {
    final name =
        (explicitName ?? raw['name'] ?? raw['listName'])?.toString().trim();
    final cleanName = (name == null || name.isEmpty) ? null : name;
    switch (kind) {
      case HubCollectionSourceKind.addon:
        return null;
      case HubCollectionSourceKind.tmdbDiscover:
        final type = _normalizeType(
            explicitType ?? raw['mediaType'] ?? raw['type'],
            fallback: 'movie');
        final p = <String, dynamic>{};
        void addStr(String key) {
          final v = raw[key]?.toString().trim();
          if (v != null && v.isNotEmpty) p[key] = v;
        }

        void addInts(String key) {
          final v = _intList(raw[key]);
          if (v.isNotEmpty) p[key] = v;
        }

        addStr('sortBy');
        addInts('genres');
        addInts('excludeGenres');
        if (raw['genresMatchAny'] == true) p['genresMatchAny'] = true;
        addInts('companies');
        addInts('networks');
        addInts('keywords');
        addInts('excludeKeywords');
        if (raw['keywordsMatchAll'] == true) p['keywordsMatchAll'] = true;
        addStr('originalLanguage');
        final countries = _stringList(raw['originCountry']);
        if (countries.isNotEmpty) p['originCountry'] = countries;
        if (raw['voteCountGte'] is num && (raw['voteCountGte'] as num) > 0) {
          p['voteCountGte'] = (raw['voteCountGte'] as num).toInt();
        }
        if (raw['voteAverageGte'] is num &&
            (raw['voteAverageGte'] as num) > 0) {
          p['voteAverageGte'] = (raw['voteAverageGte'] as num).toDouble();
        }
        addStr('releaseDateGte');
        addStr('releaseDateLte');
        if (raw['year'] is num && (raw['year'] as num) > 0) {
          p['year'] = (raw['year'] as num).toInt();
        }
        addInts('watchProviders');
        addStr('watchRegion');
        return HubCollectionSource(
          type: type,
          kind: kind,
          name: cleanName,
          params: p,
        );
      case HubCollectionSourceKind.tmdbList:
        final listId = raw['listId']?.toString().trim() ?? '';
        if (listId.isEmpty) return null;
        final rawMedia =
            raw['mediaType']?.toString().trim().toLowerCase() ?? '';
        final type = _normalizeType(
            explicitType ?? (rawMedia.isEmpty ? null : rawMedia),
            fallback: 'movie');
        final sortBy = raw['sortBy']?.toString().trim() ?? '';
        return HubCollectionSource(
          type: type,
          kind: kind,
          name: cleanName,
          params: {
            'listId': listId,
            if (rawMedia.isNotEmpty) 'mediaType': rawMedia,
            if (sortBy.isNotEmpty) 'sortBy': sortBy,
          },
        );
      case HubCollectionSourceKind.tmdbCollection:
        final collectionId = raw['collectionId']?.toString().trim() ?? '';
        if (collectionId.isEmpty) return null;
        final sortBy = raw['sortBy']?.toString().trim() ?? '';
        return HubCollectionSource(
          type: 'movie',
          kind: kind,
          name: cleanName,
          params: {
            'collectionId': collectionId,
            if (sortBy.isNotEmpty) 'sortBy': sortBy,
          },
        );
      case HubCollectionSourceKind.traktList:
        final listId = raw['listId']?.toString().trim() ?? '';
        final username = raw['username']?.toString().trim() ?? '';
        final listSlug = raw['listSlug']?.toString().trim() ?? '';
        if (listId.isEmpty && (username.isEmpty || listSlug.isEmpty)) {
          return null;
        }
        return HubCollectionSource(
          type: _normalizeType(explicitType, fallback: 'movie'),
          kind: kind,
          name: cleanName,
          params: {
            if (listId.isNotEmpty) 'listId': listId,
            if (username.isNotEmpty) 'username': username,
            if (listSlug.isNotEmpty) 'listSlug': listSlug,
          },
        );
    }
  }

  static HubCollectionSource? fromJson(Object? j) {
    if (j is! Map) return null;
    // Our own serialized direct format: {"kind": "tmdbDiscover", ...}.
    final kind = HubCollectionSourceKind.parse(j['kind']);
    if (kind != null && kind != HubCollectionSourceKind.addon) {
      final params = j['params'] is Map
          ? Map<String, dynamic>.from(j['params'] as Map)
          : const <String, dynamic>{};
      return _fromDirectKind(
        kind,
        params,
        explicitType: j['type']?.toString(),
        explicitName: j['name']?.toString(),
      );
    }
    // Strand / Shipflix Swift Codable enum wrappers.
    for (final entry in const [
      ('tmdbDiscover', HubCollectionSourceKind.tmdbDiscover),
      ('tmdbList', HubCollectionSourceKind.tmdbList),
      ('tmdbCollection', HubCollectionSourceKind.tmdbCollection),
      ('traktList', HubCollectionSourceKind.traktList),
    ]) {
      if (j.containsKey(entry.$1)) {
        final inner = _unwrapStrand(j[entry.$1]);
        if (inner != null) return _fromDirectKind(entry.$2, inner);
      }
    }
    // Only add-on catalogs: Nuvio's other providers have no add-on here.
    final provider = j['provider']?.toString();
    if (provider != null && provider != 'addon') return null;
    final catalogId = j['catalogId']?.toString().trim() ?? '';
    // Some exports write the plural ("movies": antonangel/nuvio-template);
    // add-ons name their catalogs' types movie / series.
    final type = switch (j['type']?.toString().trim() ?? '') {
      'movies' => 'movie',
      'shows' || 'tv shows' => 'series',
      final t => t,
    };
    if (catalogId.isEmpty || type.isEmpty) return null;
    final genre = j['genre']?.toString().trim();
    return HubCollectionSource(
      addonId: j['addonId']?.toString().trim() ?? '',
      catalogId: catalogId,
      type: type,
      genre: genre == null || genre.isEmpty || genre == 'None' ? null : genre,
    );
  }

  Map<String, dynamic> toJson() => isDirect
      ? {
          'kind': kind.name,
          'type': type,
          if (name != null) 'name': name,
          if (params != null && params!.isNotEmpty) 'params': params,
        }
      : {
          'addonId': addonId,
          'catalogId': catalogId,
          'type': type,
          if (genre != null) 'genre': genre,
        };
}

/// One tile: its pictures and the catalogs its page lists.
class HubFolder {
  const HubFolder({
    required this.id,
    required this.title,
    required this.sources,
    this.shape = HubTileShape.landscape,
    this.hideTitle = false,
    this.coverUrl,
    this.focusUrl,
    this.logoUrl,
    this.backdropUrl,
    this.emoji,
  });

  final String id;
  final String title;
  final List<HubCollectionSource> sources;
  final HubTileShape shape;

  /// The picture already shows the name (a logo cover): no label under it.
  final bool hideTitle;

  /// The still picture.
  final String? coverUrl;

  /// The animated picture (Nuvio's "focus GIF", an animated WebP) shown
  /// while the tile is focused.
  final String? focusUrl;

  /// The folder page's title logo and backdrop.
  final String? logoUrl;
  final String? backdropUrl;

  /// Shown when there is no picture.
  final String? emoji;

  bool get hasDirectSources => sources.any((s) => s.isDirect);
  bool get needsTmdbKey => sources.any((s) => s.needsTmdbKey);

  static String? _url(Object? v) {
    final s = v?.toString().trim() ?? '';
    return s.startsWith('http://') || s.startsWith('https://') ? s : null;
  }

  static HubFolder? fromJson(Object? j) {
    if (j is! Map) return null;
    final title = j['title']?.toString().trim() ?? '';
    final sources = [
      for (final s in (j['catalogSources'] ?? j['sources']) is List
          ? (j['catalogSources'] ?? j['sources']) as List
          : const [])
        if (HubCollectionSource.fromJson(s) case final source?) source,
    ];
    if (title.isEmpty || sources.isEmpty) return null;
    return HubFolder(
      id: j['id']?.toString() ?? title,
      title: title,
      sources: sources,
      shape: HubTileShape.parse(j['tileShape']),
      hideTitle: j['hideTitle'] == true,
      coverUrl: _url(j['coverImageUrl'] ?? j['coverImageURL']),
      // A focus picture switched off in Nuvio stays still here too.
      focusUrl: j['focusGifEnabled'] == false ? null : _url(j['focusGifUrl']),
      logoUrl: _url(j['titleLogoUrl'] ?? j['titleLogoURL']),
      backdropUrl: _url(j['heroBackdropUrl'] ?? j['backgroundImageURL']),
      emoji: (j['coverEmoji']?.toString().trim().isNotEmpty ?? false)
          ? j['coverEmoji'].toString().trim()
          : null,
    );
  }

  HubFolder copyWith({String? title, List<HubCollectionSource>? sources}) =>
      HubFolder(
        id: id,
        title: title ?? this.title,
        sources: sources ?? this.sources,
        shape: shape,
        hideTitle: hideTitle,
        coverUrl: coverUrl,
        focusUrl: focusUrl,
        logoUrl: logoUrl,
        backdropUrl: backdropUrl,
        emoji: emoji,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'tileShape': shape.wire,
        'hideTitle': hideTitle,
        if (coverUrl != null) 'coverImageUrl': coverUrl,
        if (focusUrl != null) 'focusGifUrl': focusUrl,
        'focusGifEnabled': focusUrl != null,
        if (logoUrl != null) 'titleLogoUrl': logoUrl,
        if (backdropUrl != null) 'heroBackdropUrl': backdropUrl,
        if (emoji != null) 'coverEmoji': emoji,
        'catalogSources': [for (final s in sources) s.toJson()],
      };
}

/// One row of tiles on the Media Hub tab.
class HubCollection {
  const HubCollection({
    required this.id,
    required this.title,
    required this.folders,
    this.enabled = true,
    this.onHome = false,
    this.link,
  });

  final String id;

  /// As written in the file, emoji included ("🎬 Streaming").
  final String title;
  final List<HubFolder> folders;

  /// Shown on the Media Hub tab (Settings > Media Hub sources > Collections).
  final bool enabled;

  /// Its tiles also show on Home (owner, 2026-11-11: "if a user chose so").
  final bool onHome;

  /// Where it was imported from (Update reads it again).
  final String? link;

  bool get hasDirectSources => folders.any((f) => f.hasDirectSources);
  bool get needsTmdbKey => folders.any((f) => f.needsTmdbKey);

  /// [title] without its leading emoji: the row header ("Streaming").
  String get label {
    final clean =
        title.replaceFirst(RegExp(r'^[^\p{L}\p{N}]+', unicode: true), '');
    return clean.isEmpty ? title : clean;
  }

  HubCollection copyWith(
          {bool? enabled, bool? onHome, List<HubFolder>? folders}) =>
      HubCollection(
        id: id,
        title: title,
        folders: folders ?? this.folders,
        enabled: enabled ?? this.enabled,
        onHome: onHome ?? this.onHome,
        link: link,
      );

  static List<Object?>? _rawFolders(Map j) {
    if (j['folders'] is List) return j['folders'] as List;
    if (j['contentSources'] is List) return j['contentSources'] as List;
    final source = j['source'];
    if (source is Map) {
      final group = source['group'];
      if (group is Map) {
        final inner = group['_0'] is Map ? group['_0'] as Map : group;
        if (inner['contentSources'] is List) {
          return inner['contentSources'] as List;
        }
      }
    }
    return null;
  }

  static HubCollection? fromJson(Object? j, {String? link}) {
    if (j is! Map) return null;
    final title = j['title']?.toString().trim() ?? '';
    final rawFolders = _rawFolders(j);
    final folders = [
      for (final f in rawFolders ?? const [])
        if (HubFolder.fromJson(f) case final folder?) folder,
    ];
    if (title.isEmpty || folders.isEmpty) return null;
    return HubCollection(
      id: j['id']?.toString() ?? title,
      title: title,
      folders: folders,
      enabled: j['enabled'] != false && j['isEnabled'] != false,
      onHome: j['home'] == true,
      link: j['link']?.toString() ?? link,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'enabled': enabled,
        if (onHome) 'home': true,
        if (link != null) 'link': link,
        'folders': [for (final f in folders) f.toJson()],
      };

  /// Every collection in a Nuvio or Strand/Shipflix export: a list of
  /// collections/shelves, an object with `collections`, or one collection /
  /// shelf. Empty when it isn't one.
  static List<HubCollection> parseExport(Object? json, {String? link}) {
    final list = json is List
        ? json
        : json is Map && json['collections'] is List
            ? json['collections'] as List
            : json is Map && _rawFolders(json) != null
                ? [json]
                : const [];
    final parsed = <(int?, int, HubCollection)>[];
    for (var i = 0; i < list.length; i++) {
      final raw = list[i];
      final collection = HubCollection.fromJson(raw, link: link);
      if (collection == null) continue;
      final order = raw is Map && raw['sortOrder'] is num
          ? (raw['sortOrder'] as num).toInt()
          : null;
      parsed.add((order, i, collection));
    }
    if (parsed.any((e) => e.$1 != null)) {
      parsed.sort((a, b) {
        final ao = a.$1;
        final bo = b.$1;
        if (ao != null && bo != null && ao != bo) return ao.compareTo(bo);
        return a.$2.compareTo(b.$2);
      });
    }
    return [for (final (_, _, c) in parsed) c];
  }

  /// The collections JSON inside pasted [text] (a title line or ``` around
  /// it is left out), or null when it is a link or anything else.
  static String? jsonIn(String text) {
    final t = text.trim();
    if (RegExp(r'^\w+://\S+$').hasMatch(t)) return null;
    final from = t.indexOf(RegExp(r'[\[{]'));
    if (from < 0) return null;
    final to = t.lastIndexOf(RegExp(r'[\]}]'));
    return to > from ? t.substring(from, to + 1) : null;
  }

  /// A link to a `.json` that isn't an add-on manifest: maybe a
  /// collections file (the Add field and the phone page try it as one).
  static bool isFileLink(String text) {
    final t = text.trim();
    return RegExp(r'^https?://\S+\.json(\?\S*)?$').hasMatch(t) &&
        !t.contains('manifest.json');
  }

  /// A GitHub page link to a file, as its raw file (people copy the page).
  static String rawLink(String link) {
    final m = RegExp(r'^https?://github\.com/([^/]+)/([^/]+)/blob/(.+)$')
        .firstMatch(link.trim());
    return m == null
        ? link.trim()
        : 'https://raw.githubusercontent.com/${m[1]}/${m[2]}/${m[3]}';
  }
}
