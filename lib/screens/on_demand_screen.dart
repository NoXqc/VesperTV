// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data' show Int32List;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../l10n/l10n.dart';
import '../models/archive_models.dart';
import '../models/channel.dart';
import '../models/xtream_series.dart';
import '../services/app_preferences.dart';
import '../services/archive_service.dart' show ArchiveRow, ArchiveService;
import '../services/external_player.dart';
import '../services/for_you.dart';
import '../services/for_you_viewer.dart';
import '../services/gone_series.dart';
import '../services/hub_digital_releases.dart';
import '../services/on_demand_lists.dart';
import '../services/on_demand_rows.dart';
import '../services/play_on_tv/play_on_tv_items.dart';
import '../services/playback_service.dart';
import '../services/playlist_manager.dart';
import '../services/desktop_mini_player.dart';
import '../services/search_title_groups.dart';
import '../services/storage_service.dart';
import '../services/tracker_sync.dart';
import '../services/vesper_ai/watch_list.dart';
import '../utils/catalog_sort.dart';
import '../utils/desktop_platform.dart';
import '../utils/hub_title_order.dart';
import '../utils/on_demand_look.dart';
import '../utils/phone_layout.dart';
import '../utils/poster_look.dart';
import '../widgets/card_trailer.dart';
import '../widgets/glass_menu.dart';
import '../widgets/hold_to_activate.dart';
import '../widgets/hub_folder_look.dart';
import '../widgets/hub_slices.dart';
import '../widgets/hub_spotlight.dart';
import '../widgets/on_demand_row_settings.dart';
import '../widgets/phone_pill_bar.dart';
import '../widgets/poster_card.dart';
import '../widgets/title_hold_menu.dart';
import '../widgets/top_notice_overlay.dart';
import '../widgets/tv_dialog_option.dart';
import '../widgets/vod_group_pick.dart';
import 'desktop_player_screen.dart';
import 'external_player_open.dart';
import 'group_catalog_screen.dart';
import 'movie_detail_screen.dart';
import 'player_screen.dart';
import 'search_screen.dart';
import 'series_detail_screen.dart';

part 'on_demand_phone.dart';

/// Movies / TV Shows of the viewer's playlists as a page like the Media Hub
/// (owner, 2026-12-27: "set the On Demand vod and series to look like media
/// hub with Newest. Popular trending etc and skipper the groups"): Settings >
/// Appearance > Movies & TV Shows > Movies & TV Shows look. Its rows hold
/// only what the playlists have ([OnDemandLists]); a title opens its usual
/// page. The provider's categories stay under it, one press away
/// ([onCategories]).
class OnDemandScreen extends StatefulWidget {
  const OnDemandScreen({super.key, required this.type, this.onCategories});

  final ArchiveType type;

  /// All categories, for the type on screen; the page closes itself after.
  final void Function(ArchiveType type)? onCategories;

  /// The profile in use has its Movies / TV Shows like this, from playlists
  /// whose titles are in the catalog database. A phone held upright draws it
  /// inside its tabs ([OnDemandPhonePage]).
  static bool on(AppPreferences prefs, PlaylistManager playlist) =>
      prefs.onDemandLook != OnDemandLook.categories && playlist.hasCatalogDb;

  /// It opens as a page of its own here: a screen with room for the looks, or
  /// a phone on its side (the phone's rows).
  static bool wanted(BuildContext context) => wantedIn(
      MediaQuery.sizeOf(context),
      context.read<AppPreferences>(),
      context.read<PlaylistManager>());
  static bool wantedIn(
          Size size, AppPreferences prefs, PlaylistManager playlist) =>
      on(prefs, playlist) &&
      !PhoneLayout.portrait(size) &&
      (hubLooksFitIn(size) || (!prefs.isTelevision && !isDesktopTarget));

  @override
  State<OnDemandScreen> createState() => _OnDemandScreenState();
}

/// One card: a title of the playlists.
class _Title {
  _Title(this.meta, this.ids,
      {this.movie, this.show, this.resume, this.progress, this.done = false});

  final ArchiveMeta meta;

  /// Its copies in the playlists, the one to open first.
  final List<String> ids;
  Channel? movie;
  XtreamSeries? show;

  /// Continue watching: the episode or movie that was left.
  final Channel? resume;
  final double? progress;

  /// Marked done on the watch list.
  final bool done;
}

/// All's titles, read a page at a time.
class _AllTitles {
  _AllTitles(this.sort, this.keys);
  final CatalogSort sort;
  final Int32List keys;
  final titles = <Object>[];
  int read = 0;
  Future<void>? reading;
}

/// The rows and what their titles do, for the page and the phone's tab.
abstract class _OnDemandState<W extends StatefulWidget> extends State<W>
    implements HubLookSource {
  static const _source = ArchiveSource(
      manifestUrl: 'vesper:on-demand', name: 'Playlists', listOnly: true);

  ArchiveType get _firstType;
  late ArchiveType _type = _firstType;
  late final PlaylistManager _playlist = context.read<PlaylistManager>();
  OnDemandLists get _lists => _playlist.onDemandLists;
  late final ForYouViewer _forYou = ForYouViewer(
      playlist: _playlist,
      storage: context.read<StorageService>(),
      playback: context.read<PlaybackService>(),
      archive: context.read<ArchiveService?>());

  /// "Because you watched" what, on the rows as they are.
  String? _becauseOf;

  bool _opening = false;

  final _newest = <ArchiveType, List<Object>>{};
  final _all = <ArchiveType, _AllTitles>{};
  final _allReading = <ArchiveType, Future<void>>{};
  int _favorites = 0;

  /// What is on screen, by row key; made again when [_rows] is null.
  List<ArchiveRow>? _rows;
  final _titles = <String, List<_Title>>{};
  final _names = <String, String>{};
  final _details = <String, Future<ArchiveMeta?>>{};

  String get _kind => _type == ArchiveType.movie ? 'vod' : 'series';

  @override
  void initState() {
    super.initState();
    _lists.addListener(_changed);
    _playlist.forYou.addListener(_changed);
    WatchList.instance.changes.addListener(_changed);
    unawaited(_load());
  }

  @override
  void dispose() {
    _lists.removeListener(_changed);
    _playlist.forYou.removeListener(_changed);
    WatchList.instance.changes.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() => _rows = null);
  }

  Future<void> _load() async {
    final type = _type;
    unawaited(_lists.load(type));
    unawaited(_playlist.forYou.load(_forYou.storage.getActiveViewerId(), type));
    unawaited(_playlist.ensureVodGroupRows(_kind).then((_) => _changed()));
    await _readNewest(type);
    _changed();
    // After the page's own reads: the other tab's, and today's lists.
    final other =
        type == ArchiveType.movie ? ArchiveType.series : ArchiveType.movie;
    if (!mounted) return;
    if (_bothTypes && _newest[other] == null) {
      await _readNewest(other);
      _changed();
    }
    if (!mounted) return;
    unawaited(_playlist.refreshOnDemandLists().whenComplete(() {
      _asked = true;
      _changed();
      // After them: both read the whole catalog.
      if (mounted) unawaited(_forYou.refresh());
    }));
  }

  bool _asked = false;

  /// The other rows are in (or the lists can't be read): All may come under
  /// them. Before, the page is short and All would be read at every opening.
  bool get _listsIn =>
      _newest[_type] != null &&
      (_lists.ready(_type) || (_asked && !_lists.working(_type)));

  /// The remote's row: All is read once it comes near.
  int _rowOn = 0;

  /// Movies and TV Shows are one press apart here.
  bool get _bothTypes => true;

  Future<void> _readNewest(ArchiveType type) async {
    final kind = type == ArchiveType.movie ? 'vod' : 'series';
    try {
      _newest[type] = await _playlist.newestTitles(kind);
    } catch (e) {
      _newest[type] ??= const [];
      debugPrint('OnDemand: newest $kind failed ($e)');
    }
  }

  // ---- All: every title, in the order its grid was last sorted in ----------

  static const _allPage = 60;

  /// Reads All's first titles: near the end of the page, or when it is picked.
  /// [again]: in another order; the row stays as it is until then.
  Future<void> _readAll({bool again = false}) {
    final type = _type;
    final kind = _kind;
    if (_all[type] != null && !again) return Future.value();
    return _allReading[type] ??= () async {
      try {
        final sort = catalogSortFrom(
            context.read<StorageService>().getCatalogSort(kind));
        final watch = Stopwatch()..start();
        final keys = await _playlist.onDemandAllKeys(kind, sort);
        final all = _AllTitles(sort, keys);
        await _readMore(all, kind);
        debugPrint('OnDemand: all $kind ${keys.length} title(s) '
            'in ${watch.elapsedMilliseconds} ms');
        if (!mounted) return;
        _all[type] = all;
        _changed();
      } catch (e) {
        debugPrint('OnDemand: all $kind failed ($e)');
        // No row then, rather than asking again at every step.
        if (!mounted) return;
        _all[type] = _AllTitles(CatalogSort.none, Int32List(0));
        _changed();
      } finally {
        unawaited(_allReading.remove(type));
      }
    }();
  }

  Future<void> _readMore(_AllTitles all, String kind) =>
      all.reading ??= () async {
        try {
          final from = all.read;
          final to = math.min(from + _allPage, all.keys.length);
          if (from >= to) return;
          final titles = await _playlist.onDemandAllTitles(
              kind, all.keys.sublist(from, to));
          all.read = to;
          all.titles.addAll(titles);
        } finally {
          all.reading = null;
        }
      }();

  @override
  Future<bool> more(ArchiveRow row) async {
    final all = _all[_type];
    if (row.catalog.id != _allId ||
        all == null ||
        all.reading != null ||
        all.read >= all.keys.length) {
      return false;
    }
    await _readMore(all, _kind);
    if (!mounted) return false;
    final titles = _titles[row.key];
    if (titles == null) return false;
    // This row, or the one made since.
    for (var i = titles.length; i < all.titles.length; i++) {
      titles.add(_titleOf(all.titles[i]));
    }
    for (var i = row.items.length; i < titles.length; i++) {
      row.items.add(titles[i].meta);
    }
    return true;
  }

  static const _allId = 'all';
  static const _ownId = OnDemandRows.ownId;
  static const _favouritesId = OnDemandRows.favouritesId;
  static const _watchListId = OnDemandRows.watchListId;
  static const _continueId = OnDemandRows.continueId;
  static const _newestId = OnDemandRows.newestId;
  static const _forYouId = OnDemandRows.forYouId;
  static const _becauseId = OnDemandRows.becauseId;

  /// Every row but the watch list and Continue Watching (owner, 2026-12-27:
  /// "I don't see expand row or catalog when holding", on a title of Newest).
  bool _expands(ArchiveRow row) =>
      row.catalog.id != _continueId && row.catalog.id != _watchListId;

  /// The titles of a list's row, all of them (the row stops at
  /// [OnDemandLists.maxTitles]), as the playlists have them.
  Future<List<Object>> _wholeRow(String id) async {
    if (id == _newestId) {
      return _playlist.newestTitles(_kind, limit: 300, read: 4000);
    }
    final sees = _playlist.onDemandSees(_kind);
    final titles = switch (id) {
      _forYouId => _forYou.titles(_type).picks,
      _becauseId => _forYou.titles(_type).because,
      _ => _lists.list(_type, id, (copy) => sees(copy.playlistId, copy.group),
          most: 1000),
    };
    final ids = [
      for (final t in titles) ...[for (final c in t.copies) c.id]
    ];
    final found = <String, Object>{};
    // Older boxes' SQLite takes 999 ids in one question.
    for (var i = 0; i < ids.length; i += 400) {
      final some = ids.sublist(i, math.min(i + 400, ids.length));
      if (_type == ArchiveType.movie) {
        for (final c in await _playlist.visibleVodByIds(some)) {
          found[c.id] = c;
        }
      } else {
        for (final s in (await _playlist.seriesByIds(some)).values) {
          if (!GoneSeries.has(s.id) && _playlist.canSeeShow(s)) found[s.id] = s;
        }
      }
    }
    return titles
        .map((t) => t.copies.map((c) => found[c.id]).nonNulls.firstOrNull)
        .nonNulls
        .toList();
  }

  /// A row as a grid, with its Sort and Year.
  Future<void> _expand(ArchiveRow row) async {
    if (_opening) return;
    _opening = true;
    try {
      await _openGrid(row);
    } finally {
      _opening = false;
    }
  }

  Future<void> _openGrid(ArchiveRow row) async {
    final id = row.catalog.id;
    final movies = _type == ArchiveType.movie;
    // A list's titles are at hand, like the favourites; All and an own group
    // can hold a quarter of a million.
    final List<Object>? at = id == _favouritesId
        ? (movies ? _playlist.favoriteMovies : _playlist.favoriteSeries)
        : id == _allId || id.startsWith(_ownId)
            ? null
            : await _wholeRow(id);
    final own = id.startsWith(_ownId) ? id.substring(_ownId.length) : null;
    // The grid and All read through the same table of groups.
    await _allReading[_type];
    if (!mounted) return;
    await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => at != null
            ? GroupCatalogScreen.favourites(
                title: _names[row.key] ?? row.catalog.name,
                movies: movies ? at.cast<Channel>() : null,
                series: movies ? null : at.cast<XtreamSeries>())
            : GroupCatalogScreen.all(
                category: _kind,
                title: own ?? _allName,
                groups: _playlist.onDemandGroups(_kind),
                ids: own == null ? null : _playlist.vodGroupIds(_kind, own))));
    if (!mounted) return;
    // Another Sort picked there: the row follows.
    final sort =
        catalogSortFrom(context.read<StorageService>().getCatalogSort(_kind));
    final all = _all[_type];
    _changed();
    if (all == null || all.sort == sort) return;
    await _readAll(again: true);
    if (!mounted || id != _allId) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _toStart(row.key);
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  /// All is in another order now: at its first title again.
  void _toStart(String key) {}

  String get _allName => '${tr('All')}  ·  '
      '${_type == ArchiveType.movie ? tr('Movies') : tr('TV Shows')}';

  // ---- The rows ------------------------------------------------------------

  ArchiveMeta _metaOfMovie(Channel c) =>
      _lists.metaOf(ArchiveType.movie, c.id) ??
      () {
        final parts = searchTitleParts(c.name);
        return ArchiveMeta(
          id: 'title:${c.id}',
          type: ArchiveType.movie,
          name: parts.title,
          posterUrl: c.logoUrl,
          backgroundUrl: c.anyBackdropUrl,
          year: (parts.year ?? c.knownYear)?.toString(),
          rating: _rating(c.rating),
        );
      }();

  ArchiveMeta _metaOfShow(XtreamSeries s) =>
      _lists.metaOf(ArchiveType.series, s.id) ??
      () {
        final parts = searchTitleParts(s.name);
        return ArchiveMeta(
          id: 'title:${s.id}',
          type: ArchiveType.series,
          name: parts.title,
          posterUrl: s.coverUrl,
          backgroundUrl: s.anyBackdropUrl,
          year: (parts.year ?? s.knownYear)?.toString(),
          rating: _rating(s.rating),
        );
      }();

  static String? _rating(String? r) {
    final n = double.tryParse(r ?? '');
    return n == null || n <= 0 ? null : n.toStringAsFixed(1);
  }

  _Title _titleOf(Object o) => switch (o) {
        Channel c => _Title(_metaOfMovie(c), [c.id], movie: c),
        XtreamSeries s => _Title(_metaOfShow(s), [s.id], show: s),
        _ => throw ArgumentError('$o'),
      };

  /// A new file can be another language's copy of a film the playlists have
  /// had for a while: the copy the lists would open comes first.
  _Title _newestTitle(
      Object o, bool Function(String playlistId, String category) sees) {
    final t = _titleOf(o);
    final copies = [
      for (final c in _lists.copiesOf(_type, t.ids.single))
        if (sees(c.playlistId, c.group)) c.id
    ];
    if (copies.isEmpty || copies.first == t.ids.single) return t;
    return _Title(t.meta, copies);
  }

  /// The viewer's watch list, its movies or its shows (a Media Hub title is on
  /// the Media Hub's own page); the ones marked done last.
  List<_Title> _watchList(StorageService storage) => [
        for (final i in WatchList.instance.load(storage))
          if (_type == ArchiveType.movie && i.channel?.isLive == false)
            _Title(_metaOfMovie(i.channel!), [i.channel!.id],
                movie: i.channel, done: i.isDone)
          else if (_type == ArchiveType.series && i.series != null)
            _Title(_metaOfShow(i.series!), [i.series!.id],
                show: i.series, done: i.isDone),
      ];

  /// What the Movies / TV Shows tabs' Continue Watching row holds: a movie, or
  /// the show of the episode that was left.
  List<_Title> _continue(StorageService storage) {
    final movies = _type == ArchiveType.movie;
    final prefix = movies ? 'xt_vod_' : 'xt_ep_';
    var items = context
        .read<PlaybackService>()
        .recentlyPlayed
        .where((c) =>
            c.rawId.startsWith(prefix) && storage.getLastPosition(c.id) > 0)
        .toList();
    if (movies) {
      items = TrackerSync.instance.withPausedMovies(items, storage);
      return [
        for (final c in items)
          _Title(_metaOfMovie(c), [c.id],
              movie: c, resume: c, progress: storage.getWatchedFraction(c.id)),
      ];
    }
    final seen = <String>{};
    final out = <_Title>[];
    for (final c in items) {
      final id = c.seriesId;
      if (id == null || !seen.add('${c.playlistId}|$id')) continue;
      final show = XtreamSeries(
        seriesId: id,
        playlistId: c.playlistId,
        name: c.seriesName ?? c.name,
        categoryId: '',
        coverUrl: c.seriesCoverUrl ?? c.logoUrl,
      );
      out.add(_Title(_metaOfShow(show), [show.id],
          show: show, resume: c, progress: storage.getWatchedFraction(c.id)));
    }
    return out;
  }

  static String _genreName(String genre) {
    final key = 'genre.$genre';
    final s = tr(key);
    return s == key ? genre : s;
  }

  /// Every row but All, in the usual order.
  List<String> get _usualRows => OnDemandRows.usualFor(
      [for (final g in _playlist.vodGroupsOf(_kind)) g.title]);

  String _nameOfRow(String id) => switch (id) {
        _watchListId => tr('Watch list'),
        _continueId => tr('Continue Watching'),
        _newestId => tr('Newest'),
        _forYouId => tr('Recommended for you'),
        _becauseId => _becauseOf == null
            ? tr('Because you watched…')
            : tr('Because you watched {title}', {'title': _becauseOf!}),
        OnDemandLists.trending => tr('Trending now'),
        OnDemandLists.popular => tr('Popular'),
        OnDemandLists.newReleases => tr('New releases'),
        _favouritesId => tr('Favourites'),
        _ when id.startsWith(_ownId) => id.substring(_ownId.length),
        _ => _genreName(OnDemandLists.genres
            .firstWhere((g) => '${OnDemandRows.genreId}${g.$1}' == id)
            .$2),
      };

  /// Customize rows, from the bar, the phone's button or a title of row
  /// [from].
  Future<void> _customizeRows([ArchiveRow? from]) async {
    // An own group not read yet would lose its place.
    await _playlist.ensureVodGroupRows(_kind);
    if (!mounted) return;
    final before = _savedRows;
    await showOnDemandRowSettings(context,
        kind: _kind,
        usual: _usualRows,
        nameOf: _nameOfRow,
        first: from?.catalog.id);
    if (!mounted || _savedRows == before) return;
    _rowsMoved(from);
  }

  /// The rows are in another order now, or some are hidden: the remote goes
  /// back to [from], or to the page's first row.
  void _rowsMoved(ArchiveRow? from) {}

  List<ArchiveRow> _makeRows() {
    final storage = context.read<StorageService>();
    final rows = <ArchiveRow>[];
    _titles.clear();
    _names.clear();
    void add(String id, String name, List<_Title> titles, {int least = 1}) {
      if (titles.length < least) return;
      final row = ArchiveRow(
          source: _source,
          catalog: ArchiveCatalog(type: _type, id: id, name: name),
          items: [for (final t in titles) t.meta]);
      _titles[row.key] = titles;
      _names[row.key] = name;
      rows.add(row);
    }

    final sees = _playlist.onDemandSees(_kind);
    List<_Title> made(List<OnDemandTitle> titles) => [
          for (final t in titles)
            _Title(t.meta, [for (final c in t.copies) c.id]),
        ];
    List<_Title> listed(String id) => made(_lists.list(
        _type, id, (copy) => sees(copy.playlistId, copy.group)));
    final forYou = _forYou.titles(_type);
    _becauseOf = forYou.becauseOf;

    final kept = OnDemandRows(
        context.read<AppPreferences>().onDemandRows(_kind), _usualRows);
    for (final id in kept.visible) {
      final (titles, least) = switch (id) {
        _watchListId => (_watchList(storage), 1),
        _continueId => (_continue(storage), 1),
        _forYouId => (made(forYou.picks), ForYou.minTitles),
        // Some of them sent away leaves fewer.
        _becauseId => (made(forYou.because), 1),
        _newestId => (
            [for (final o in _newest[_type] ?? const []) _newestTitle(o, sees)],
            1
          ),
        _favouritesId => (
            [
              if (_type == ArchiveType.movie)
                for (final c in _playlist.favoriteMovies) _titleOf(c)
              else
                for (final s in _playlist.favoriteSeries) _titleOf(s),
            ],
            1
          ),
        _ when id.startsWith(_ownId) => (
            [
              for (final o in _playlist.vodGroupItems(
                  _kind, id.substring(_ownId.length)))
                _titleOf(o)
            ],
            1
          ),
        _ => (
            listed(id.startsWith(OnDemandRows.genreId)
                ? id.substring(OnDemandRows.genreId.length)
                : id),
            OnDemandLists.minTitles
          ),
      };
      add(id, _nameOfRow(id), titles, least: least);
    }
    if (_all[_type] case final all?) {
      add(_allId, _allName, [for (final o in all.titles) _titleOf(o)]);
    }
    return rows;
  }

  _Title _at(ArchiveRow row, int i) => _titles[row.key]![i];

  // ---- What the cards say --------------------------------------------------

  @override
  HubLookCard cardOf(ArchiveRow row, int i) {
    final t = _at(row, i);
    final meta = row.items[i];
    final resume = t.resume;
    final tag = meta.releaseTag;
    return HubLookCard(
      progress: t.progress,
      closedLabel:
          t.progress == null ? null : '${(t.progress! * 100).round()} %',
      actionLabel: resume == null || t.movie == null ? null : tr('Resume'),
      tag: t.done ? '✓' : (resume == null ? tag?.label : null),
      tagStrong: tag == HubReleaseTag.isNew,
      favorite: t.ids.any(_type == ArchiveType.movie
          ? _playlist.isChannelFavorited
          : _playlist.isSeriesFavorited),
    );
  }

  /// The playlist's own copy of a title: read from the catalog the first time
  /// it is needed (a row draws without).
  Future<Object?> _resolve(_Title t) async {
    if (_type == ArchiveType.movie) {
      return t.movie ??= (await _playlist.visibleVodByIds(t.ids)).firstOrNull;
    }
    if (t.show case final show?) return show;
    final found = await _playlist.seriesByIds(t.ids);
    for (final id in t.ids) {
      if (found[id] case final show?
          when !GoneSeries.has(show.id) && _playlist.canSeeShow(show)) {
        return t.show = show;
      }
    }
    return null;
  }

  /// The provider's story and backdrop, for a title without its own.
  @override
  Future<ArchiveMeta?> details(ArchiveRow row, int i) {
    final t = _at(row, i);
    final meta = row.items[i];
    return _details[meta.id] ??= () async {
      final o = await _resolve(t);
      final (story, backdrop) = switch (o) {
        Channel c => (
            await _playlist.getHeroVodDescription(c),
            c.anyBackdropUrl
          ),
        XtreamSeries s => (
            await _playlist.getHeroSeriesDescription(s),
            s.anyBackdropUrl
          ),
        _ => (null, null),
      };
      return ArchiveMeta(
        id: meta.id,
        type: meta.type,
        name: meta.name,
        imdbId: meta.imdbId,
        posterUrl: meta.originalPosterUrl,
        backgroundUrl: backdrop ?? meta.backgroundUrl,
        logoUrl: meta.logoUrl,
        year: meta.year,
        description: meta.description ?? story,
        genres: meta.genres,
        runtime: meta.runtime,
        rating: meta.rating,
        released: meta.released,
      );
    }();
  }

  @override
  Future<Uri?> trailer(BuildContext context, ArchiveRow row, int i,
      {required bool large}) {
    final meta = row.items[i];
    // Trailers are found by IMDb id.
    if (meta.imdb == null) return Future.value();
    return CardTrailer.findIn(context, meta, HubDigitalReleases.source,
        large: large);
  }

  // ---- OK and hold OK ------------------------------------------------------

  void _gone() =>
      TopNotice.show(tr('This title is no longer in your playlists.'));

  Future<void> _open(ArchiveRow row, int i) async {
    if (_opening) return;
    _opening = true;
    try {
      final o = await _resolve(_at(row, i));
      if (!mounted) return;
      if (o == null) return _gone();
      // A film that was left goes on; a show opens on its episodes.
      if (_at(row, i).resume != null && o is Channel) {
        await _playMovie(o);
      } else {
        await _openPage(o);
      }
      if (mounted) _backFromTitle();
    } finally {
      _opening = false;
    }
  }

  /// Back from a title's page or the player. Its card can be gone (taken off
  /// the watch list there, or watched to the end).
  void _backFromTitle() {}

  /// Plays from where it was left, like the title page's own Play.
  Future<void> _playMovie(Channel movie) async {
    if (usesMediaKit) {
      DesktopMiniPlayer.instance.clear();
      await Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => DesktopPlayerScreen(channel: movie)));
    } else if (!await ExternalPlayer.instance.handOff(movie)) {
      if (!mounted) return;
      await context.read<PlaybackService>().play(movie);
      if (!mounted) return;
      await Navigator.of(context).push(
          PlayerPageRoute<void>(builder: (_) => PlayerScreen(channel: movie)));
    }
    _changed();
  }

  Future<void> _openPage(Object o) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => o is Channel
            ? MovieDetailScreen(channel: o)
            : SeriesDetailScreen(series: o as XtreamSeries)));
    // Watched further, starred...
    _changed();
  }

  Future<void> _hold(ArchiveRow row, int i) async {
    final t = _at(row, i);
    final o = await _resolve(t);
    if (!mounted) return;
    if (o == null) return _gone();
    final movie = o is Channel ? o : null;
    final show = o is XtreamSeries ? o : null;
    final resume = t.resume;
    final id = movie?.id ?? show!.id;
    final name = movie?.name ?? show!.name;
    final storage = context.read<StorageService>();
    final own = row.catalog.id.startsWith(_ownId)
        ? row.catalog.id.substring(_ownId.length)
        : null;
    final plays = movie ?? resume;
    final action = await showTitleHoldMenu(context,
        title: name,
        isFavorite: movie != null
            ? _playlist.isChannelFavorited(id)
            : _playlist.isSeriesFavorited(id),
        watchItem: WatchListItem(channel: movie, series: show),
        watchListRow: row.catalog.id == _watchListId,
        watched: movie == null ? null : storage.isFullyWatched(id),
        external: plays != null && ExternalPlayer.instance.canOpen(plays),
        addToGroup: true,
        expandCatalog: _expands(row),
        customizeRows: row.catalog.id != _allId,
        notInterested:
            row.catalog.id == _forYouId || row.catalog.id == _becauseId,
        details: resume != null && movie != null,
        removeFromHistory: resume != null,
        removeFromGroup: own,
        playOnTv:
            (plays == null ? null : PlayOnTvItems.channel(_playlist, plays)) ??
                (show == null ? null : PlayOnTvItems.show(_playlist, show)));
    if (!mounted || action == null) return;
    switch (action) {
      case TitleHoldAction.expandCatalog:
        return _expand(row);
      case TitleHoldAction.customizeRows:
        return _customizeRows(row);
      case TitleHoldAction.removeFromGroup:
        if (own != null) await _playlist.removeFromVodGroup(_kind, own, [id]);
      case TitleHoldAction.addToGroup:
        await addTitleToVodGroup(context, kind: _kind, id: id, name: name);
      case TitleHoldAction.removeFromHistory:
        if (resume != null) {
          await context.read<PlaybackService>().removeFromHistory(resume);
        }
      case TitleHoldAction.details:
        await _openPage(o);
      case TitleHoldAction.external:
        if (plays != null) await openInExternalPlayer(context, plays);
      case TitleHoldAction.notInterested:
        await _forYou.refuse(row.items[i].id);
        if (!mounted) return;
        _changed();
        return _backFromTitle();
      case TitleHoldAction.favorite:
        movie != null
            ? _playlist.toggleFavorite(movie)
            : _playlist.toggleSeriesFavorite(show!);
      // Another page's, and what the menu does by itself.
      case TitleHoldAction.searchLayout ||
            TitleHoldAction.playOnTv ||
            TitleHoldAction.watchList ||
            TitleHoldAction.done:
        break;
      case TitleHoldAction.watched || TitleHoldAction.unwatched:
        final watched = action == TitleHoldAction.watched;
        movie != null
            ? await setMovieWatched(context, movie, watched: watched)
            : await setSeriesWatched(context, show!, watched: watched);
    }
    _changed();
  }

  // ---- The bar and the phone's buttons -------------------------------------

  Future<void> _openSearch() async {
    await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => SearchScreen(
            initialScope: _type == ArchiveType.movie ? 'Movies' : 'TV Shows')));
    _changed();
  }

  List<ArchiveRow> _genreRows(List<ArchiveRow> rows) => [
        for (final row in rows)
          if (row.catalog.id.startsWith(OnDemandRows.genreId)) row
      ];

  /// Genres: a genre's row, or All; then [go] there.
  Future<void> _pickGenre(void Function(String key) go) async {
    final genres = _genreRows(_rows ?? const []);
    final picked = await showGlassMenu<String>(
      context: context,
      builder: (dialogContext) => SwallowHeldActivate(
        child: GlassMenuDialog(
          title: Text(tr('Genres')),
          children: [
            TvDialogOption(
              autofocus: true,
              onPressed: () => Navigator.of(dialogContext).pop(_allId),
              child: Text(_allName),
            ),
            for (final row in genres)
              TvDialogOption(
                onPressed: () => Navigator.of(dialogContext).pop(row.key),
                child: Text(_names[row.key]!),
              ),
          ],
        ),
      ),
    );
    if (!mounted || picked == null) return;
    if (picked != _allId) return go(picked);
    await _readAll();
    if (!mounted) return;
    // On screen first, then there.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final row = _rows?.where((r) => r.catalog.id == _allId).firstOrNull;
      if (mounted && row != null) go(row.key);
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  Widget _empty() => Center(
        child: !_listsIn || _allReading[_type] != null
            ? Column(mainAxisSize: MainAxisSize.min, children: [
                const CircularProgressIndicator(),
                const SizedBox(height: 16),
                Text(tr('Looking for titles in your playlists…'),
                    style: const TextStyle(
                        color: Color(0xFFB4AC9D), fontSize: 15)),
              ])
            : Text(tr('No titles here yet.'),
                style: const TextStyle(color: Color(0xFFB4AC9D), fontSize: 15)),
      );

  /// The rows the viewer moved or hid on this tab, as they were drawn.
  String? _savedRows;

  /// The rows as they are now; made again after a star, or a row moved or
  /// hidden.
  List<ArchiveRow> _rowsNow() {
    final saved = context.select<AppPreferences, String>(
        (p) => p.onDemandRows(_kind).join('\n'));
    if (saved != _savedRows) {
      _savedRows = saved;
      _rows = null;
    }
    final favorites =
        context.select<PlaylistManager, int>((p) => p.favoritesVersion);
    if (favorites != _favorites) {
      _favorites = favorites;
      _rows = null;
    }
    final rows = _rows ??= _makeRows();
    // Nothing else to show: everything there is.
    if (_listsIn && (rows.isEmpty || _rowOn >= rows.length - 5)) {
      unawaited(_readAll());
    }
    return rows;
  }
}

class _OnDemandScreenState extends _OnDemandState<OnDemandScreen>
    with _PhoneRows<OnDemandScreen> {
  @override
  ArchiveType get _firstType => widget.type;

  final _remote = HubLookRemote();
  final _barScope = FocusScopeNode(debugLabel: 'on-demand-bar');

  /// Movies <-> TV Shows makes the rows' part again: the bar moves over with
  /// the remote on it.
  final _barKey = GlobalKey();
  final _moviesNode = FocusNode(debugLabel: 'on-demand-movies');
  final _showsNode = FocusNode(debugLabel: 'on-demand-shows');
  final _searchNode = FocusNode(debugLabel: 'on-demand-search');
  final _genresNode = FocusNode(debugLabel: 'on-demand-genres');
  final _categoriesNode = FocusNode(debugLabel: 'on-demand-categories');
  final _rowsNode = FocusNode(debugLabel: 'on-demand-rows');

  /// The remote was used here: rows coming in no longer take it off the bar.
  bool _used = false;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_noteKey);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // Something always has the remote: the bar until the first row is in.
      if (mounted && !_remote.inRows && !_barScope.hasFocus) {
        _barNow.requestFocus();
      }
    });
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_noteKey);
    _barScope.dispose();
    for (final node in [
      _moviesNode,
      _showsNode,
      _searchNode,
      _genresNode,
      _categoriesNode,
      _rowsNode
    ]) {
      node.dispose();
    }
    super.dispose();
  }

  bool _noteKey(KeyEvent event) {
    if (event is KeyDownEvent) _used = true;
    return false;
  }

  @override
  void _toStart(String key) => _remote.toStart(key);

  @override
  void _rowsMoved(ArchiveRow? from) {
    if (from == null) return _remote.showTop();
    (_rows ?? const <ArchiveRow>[]).any((row) => row.key == from.key)
        ? _remote.toRow(from.key)
        : _remote.enter();
  }

  /// Without its card the remote was on the bar: one more Back left the page.
  @override
  void _backFromTitle() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_remote.inRows) _remote.enter();
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  FocusNode get _barNow =>
      _type == ArchiveType.movie ? _moviesNode : _showsNode;

  void _setType(ArchiveType type) {
    if (type == _type) return;
    setState(() {
      _type = type;
      _rows = null;
      _rowOn = 0;
    });
    unawaited(_load());
  }

  void _openCategories() {
    widget.onCategories?.call(_type);
    Navigator.of(context).pop();
  }

  Widget _bar(List<ArchiveRow> rows, {required bool full}) {
    final prefs = context.read<AppPreferences>();
    final nodes = [
      if (!prefs.hideMovies || _type == ArchiveType.movie) _moviesNode,
      if (!prefs.hideShows || _type == ArchiveType.series) _showsNode,
      _searchNode,
      _genresNode,
      if (widget.onCategories != null) _categoriesNode,
      _rowsNode,
    ];
    void move(int by) {
      final i = nodes.indexWhere((n) => n.hasFocus);
      if (i >= 0) nodes[(i + by).clamp(0, nodes.length - 1)].requestFocus();
    }

    return FocusScope(
      key: _barKey,
      node: _barScope,
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.arrowLeft): () => move(-1),
          const SingleActivator(LogicalKeyboardKey.arrowRight): () => move(1),
          const SingleActivator(LogicalKeyboardKey.arrowUp): () {},
          const SingleActivator(LogicalKeyboardKey.arrowDown): _remote.enter,
        },
        child: HubBarFrame(left: [
          if (needsBackArrow)
            HubBarBack(onTap: () => Navigator.of(context).pop()),
          if (nodes.contains(_moviesNode))
            HubBarItem(
                focusNode: _moviesNode,
                onPicture: full,
                label: tr('Movies'),
                active: _type == ArchiveType.movie,
                onTap: () => _setType(ArchiveType.movie)),
          if (nodes.contains(_showsNode))
            HubBarItem(
                focusNode: _showsNode,
                onPicture: full,
                label: tr('TV Shows'),
                active: _type == ArchiveType.series,
                onTap: () => _setType(ArchiveType.series)),
        ], right: [
          HubBarItem(
              focusNode: _searchNode,
              onPicture: full,
              icon: Icons.search,
              label: tr('Search'),
              onTap: _openSearch),
          HubBarItem(
              focusNode: _genresNode,
              onPicture: full,
              label: tr('Genres'),
              onTap: () => _pickGenre(_remote.toRow)),
          if (widget.onCategories != null)
            HubBarItem(
                focusNode: _categoriesNode,
                onPicture: full,
                label: tr('All categories'),
                onTap: _openCategories),
          HubBarItem(
              focusNode: _rowsNode,
              onPicture: full,
              icon: Icons.tune,
              label: tr('Customize'),
              onTap: _customizeRows),
        ]),
      ),
    );
  }

  /// A phone on its side: its own rows, with the bar's choices above.
  Widget _smallPage(List<ArchiveRow> rows) {
    Widget tab(ArchiveType type, String label) => TextButton(
          onPressed: () => _setType(type),
          style: TextButton.styleFrom(
              foregroundColor: _type == type ? Colors.white : Colors.white60),
          child: Text(label,
              style: TextStyle(
                  fontSize: 17,
                  fontWeight:
                      _type == type ? FontWeight.w700 : FontWeight.w500)),
        );
    final prefs = context.read<AppPreferences>();
    return Scaffold(
      body: SafeArea(
        minimum: const EdgeInsets.symmetric(horizontal: 12),
        child: Column(children: [
          Row(children: [
            const BackButton(color: Colors.white),
            if (!prefs.hideMovies || _type == ArchiveType.movie)
              tab(ArchiveType.movie, tr('Movies')),
            if (!prefs.hideShows || _type == ArchiveType.series)
              tab(ArchiveType.series, tr('TV Shows')),
            const Spacer(),
            IconButton(
              tooltip: tr('Search'),
              icon: const Icon(Icons.search, color: Colors.white),
              onPressed: _openSearch,
            ),
          ]),
          Expanded(
            child: _phoneRows(rows,
                onCategories:
                    widget.onCategories == null ? null : _openCategories),
          ),
        ]),
      ),
    );
  }

  /// All's row says what holding OK there does.
  String _nameOf(ArchiveRow row) {
    final name = _names[row.key] ?? row.catalog.name;
    final all = _all[_type];
    if (row.catalog.id != _OnDemandState._allId || all == null) return name;
    return [
      name,
      tr('{n} titles', {'n': all.keys.length}),
      if (context.read<AppPreferences>().isTelevision)
        tr('Hold OK: Expand catalog'),
    ].join('   ·   ');
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rowsNow();
    if (!hubLooksFit(context)) return _smallPage(rows);
    final full =
        context.read<AppPreferences>().onDemandLook == OnDemandLook.full;
    return PopScope(
      // Back from the rows goes to the bar first, like the Media Hub.
      canPop: false,
      onPopInvokedWithResult: (popped, _) {
        if (popped) return;
        if (_remote.inRows) {
          _barNow.requestFocus();
        } else {
          Navigator.of(context).pop();
        }
      },
      child: CallbackShortcuts(
        bindings: {
          if (isDesktop)
            const SingleActivator(LogicalKeyboardKey.escape): () =>
                Navigator.of(context).maybePop(),
        },
        child: HubFolderLook(
          key: ValueKey(_type),
          rows: rows,
          full: full,
          nameOf: _nameOf,
          onOpen: _open,
          onHold: _hold,
          empty: _empty(),
          top: _bar(rows, full: full),
          onTop: () => _barNow.requestFocus(),
          mayTakeRemote: () => !(_used && _barScope.hasFocus),
          onRow: (r) {
            _rowOn = r;
            if (_listsIn && r >= rows.length - 5) unawaited(_readAll());
          },
          remote: _remote,
          source: this,
        ),
      ),
    );
  }
}
