// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

part of 'playlist_manager.dart';

/// Movies / TV Shows drawn like the Media Hub (`OnDemandScreen`): what its
/// rows may show, and Newest.
extension PlaylistOnDemand on PlaylistManager {
  /// The playlists whose movies and shows are in the catalog database, for
  /// the whole household: the lists are matched once for every profile.
  List<String> get catalogPlaylistIds => [
        for (final s in _loadedSessionsSorted)
          if (s.catalogInDb) s.profile.id
      ];

  /// Reads the public lists again when they are due ([OnDemandLists]).
  Future<void> refreshOnDemandLists() async {
    final ids = catalogPlaylistIds;
    await onDemandLists.refresh(ArchiveType.movie, ids);
    await onDemandLists.refresh(ArchiveType.series, ids);
  }

  /// Whether the viewer in use sees a title of [kind] ('vod' / 'series') in
  /// [category] of [playlistId]: [catalogCategoryVisible], and a category the
  /// provider still lists (a dropped one keeps its rows until a content
  /// update). Asks each category once: made for one pass over many titles.
  bool Function(String playlistId, String category) onDemandSees(String kind) {
    final checked = <String, bool>{};
    final listed = <String, Set<String>?>{};
    // Hide this playlist's groups (the tab's Playlists menu).
    final hidden = _storage.getHiddenPlaylistGroups(kind);
    return (playlistId, category) =>
        checked.putIfAbsent('$playlistId\u0000$category', () {
          if (hidden.contains(playlistId)) return false;
          if (!catalogCategoryVisible(kind, playlistId, category)) return false;
          final names = listed.putIfAbsent(
              playlistId,
              () => kind == 'series'
                  ? listedSeriesCategories(playlistId)
                  : listedVodCategories(playlistId));
          return names?.contains(category) ?? true;
        });
  }

  /// The categories [onDemandSees] shows, by playlist: what the page's All
  /// row and its Expand catalog hold.
  Map<String, List<String>> onDemandGroups(String kind) {
    final hidden = _storage.getHiddenPlaylistGroups(kind);
    final groups = <String, List<String>>{};
    for (final g in visibleCatalogCategories(kind)) {
      if (!hidden.contains(g.playlistId)) {
        (groups[g.playlistId] ??= []).add(g.title);
      }
    }
    return groups;
  }

  /// Every title of [onDemandGroups] in [sort]'s order, as row ids: a big
  /// provider's 250k titles are read [onDemandAllTitles] at a time.
  Future<Int32List> onDemandAllKeys(String kind, CatalogSort sort) async {
    await _catalogDb.setAllCatalogGroups(onDemandGroups(kind));
    return _catalogDb.allCatalogKeys(
        series: kind == 'series', orderBy: sort.orderBy);
  }

  Future<List<Object>> onDemandAllTitles(String kind, List<int> keys) async =>
      kind == 'series'
          ? [
              for (final s in await _catalogDb.seriesByKeys(keys))
                if (s != null && !GoneSeries.has(s.id)) s
            ]
          : [
              for (final c in await _catalogDb.vodByKeys(keys))
                if (c != null) c
            ];

  /// The titles the providers added last, each film or show once ([Channel]s
  /// for 'vod', [XtreamSeries] for 'series'). Providers add old films every
  /// day too: with enough of them, only titles of this year and the last one
  /// (or without a year) count as new.
  /// [read]: how many of the last added files are looked at.
  Future<List<Object>> newestTitles(String kind,
      {int limit = 40, int read = 600, DateTime? now}) async {
    final series = kind == 'series';
    final ids = [
      for (final s in _enabledSessionsSorted)
        if (s.catalogInDb) s.profile.id
    ];
    final sees = onDemandSees(kind);
    final rows = series
        ? await _catalogDb.getRecentlyAddedSeries(ids, limit: read)
        : await _catalogDb.getRecentlyAddedVod(ids, limit: read);
    return newestOncePerTitle([
      for (final o in rows)
        if (switch (o) {
          Channel c => (
              c as Object,
              c.name,
              c.playlistId,
              c.group,
              c.knownYear
            ),
          XtreamSeries s when !GoneSeries.has(s.id) => (
              s as Object,
              s.name,
              s.playlistId,
              s.categoryId,
              s.knownYear
            ),
          _ => null,
        }
            case (
              final item,
              final name,
              final playlistId,
              final group,
              final year
            )?)
          if (name.isNotEmpty && sees(playlistId, group))
            (item: item, name: name, group: group, year: year)
    ],
        language: L10n.code,
        since: (now ?? DateTime.now()).year - 1,
        limit: limit);
  }
}
