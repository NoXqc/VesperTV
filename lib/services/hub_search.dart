// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../models/archive_library.dart';
import '../models/archive_models.dart';
import '../utils/title_search.dart';
import 'archive_service.dart';
import 'archive_stream_session.dart';

/// One title a Media Hub search found, and the source to open it from.
class HubSearchHit {
  const HubSearchHit(this.source, this.meta, this.sourceName);

  final ArchiveSource source;
  final ArchiveMeta meta;

  /// The source's name, or every stream add-on sharing its catalog.
  final String sourceName;

  String get key => '${source.key}|${meta.wire}|${meta.id}';
}

/// A source in a search: how far it got, for the Sources menu.
typedef HubSearchSource = ({
  String key,
  String name,
  ArchiveSourceStatus status
});

/// The Media Hub's search: movies and TV shows at once, best match first,
/// whatever source they come from (owner, 2026-12-27: "merge the media hub
/// search for movies and series"). The page shows each kind as a row ([of]).
/// Belongs to one search page: leaving it ends the search.
class HubSearch extends ChangeNotifier {
  HubSearch(this._service, {this.other = false});

  final ArchiveService _service;

  /// Opened with the Media Hub on Other: only those sources are searched.
  /// Otherwise none of them ever is ([ArchiveService.searchRows]).
  final bool other;

  /// More titles of one source than this are the tail of a vague search.
  static const _perRow = 100;

  /// Replies that come close together are shown together.
  static const publishGap = Duration(milliseconds: 250);

  String _query = '';
  String get query => _query;

  bool _searching = false;
  bool get searching => _searching;

  /// Still the titles of the search before ([search]).
  bool _stale = false;
  bool get stale => _stale;

  /// Still waiting for a source's movies / TV shows.
  bool asking(ArchiveType type) => _asking.contains(type);
  final _asking = <ArchiveType>{};

  int _run = 0;
  bool _disposed = false;
  Timer? _gap;
  bool _waiting = false;

  final Map<ArchiveType, List<ArchiveRow>> _rows = {};
  final Map<String, Map<ArchiveType, (String, ArchiveSourceStatus)>> _states =
      {};

  List<HubSearchHit> _all = const [];
  final Map<ArchiveType, List<HubSearchHit>> _byType = {};

  /// Every title found ([source] applied).
  List<HubSearchHit> get hits => _all;

  /// The movies or the TV shows among them, the same list object until the
  /// titles change.
  List<HubSearchHit> of(ArchiveType type) => _byType[type] ??= [
        for (final h in _all)
          if (h.meta.type == type) h
      ];

  void _setAll(List<HubSearchHit> all) {
    _all = all;
    _byType.clear();
  }

  /// One source's titles only ([HubSearchSource.key]); null = all.
  String? get source => _source;
  String? _source;
  set source(String? value) {
    _source = value;
    _setAll(const []);
    _merge();
    notifyListeners();
  }

  /// The remote is among the results: a late source adds its titles at the
  /// end, nothing moves under the frame.
  bool keepOrder = false;

  /// The sources asked, in their order. What's New's list isn't one the
  /// viewer added: its titles count, its name would only puzzle.
  List<HubSearchSource> get sources => [
        for (final MapEntry(:key, value: byType) in _states.entries)
          if (key != _service.whatsNewSource?.key)
            (
              key: key,
              name: byType.values.first.$1,
              status: _together([for (final s in byType.values) s.$2]),
            ),
      ];

  static ArchiveSourceStatus _together(List<ArchiveSourceStatus> all) =>
      all.contains(ArchiveSourceStatus.ready)
          ? ArchiveSourceStatus.ready
          : all.contains(ArchiveSourceStatus.loading)
              ? ArchiveSourceStatus.loading
              : all.contains(ArchiveSourceStatus.empty)
                  ? ArchiveSourceStatus.empty
                  : ArchiveSourceStatus.failed;

  /// Searches for [text]. The titles of the search before stay until the
  /// first of the new ones come: a letter more never empties the page.
  Future<void> search(String text) async {
    final q = text.trim();
    if (q == _query) return;
    final run = ++_run;
    bool current() => !_disposed && run == _run;
    _query = q;
    _rows.clear();
    _states.clear();
    _asking.clear();
    _source = null;
    _gap?.cancel();
    _gap = null;
    _waiting = false;
    keepOrder = false;
    if (TitleSearch(q).isEmpty) {
      _searching = _stale = false;
      _setAll(const []);
      notifyListeners();
      return;
    }
    _searching = true;
    _asking.addAll(ArchiveType.values);
    _stale = _all.isNotEmpty;
    notifyListeners();
    await Future.wait([
      for (final type in ArchiveType.values)
        _service.searchRows(type, q, underOther: other, isCurrent: current,
            onRows: (rows) {
          if (!current()) return;
          _rows[type] = rows;
          _publish();
        }, onStatus: (key, name, status) {
          if (!current()) return;
          (_states[key] ??= {})[type] = (name, status);
          _publish();
        }).catchError((Object e) {
          debugPrint('HubSearch: ${type.wire} failed=${e.runtimeType}');
          return const <ArchiveRow>[];
        }).whenComplete(() {
          if (!current()) return;
          _asking.remove(type);
          if (_rows.values.any((rows) => rows.isNotEmpty)) _merge();
          notifyListeners();
        }),
    ]);
    if (!current()) return;
    _searching = false;
    _gap?.cancel();
    _gap = null;
    _waiting = false;
    _merge();
    notifyListeners();
  }

  void _publish() {
    // Nothing found yet: the titles before stay a little longer.
    if (_rows.values.every((rows) => rows.isEmpty)) return;
    if (_gap != null) {
      _waiting = true;
      return;
    }
    _merge();
    notifyListeners();
    _gap = Timer(publishGap, () {
      _gap = null;
      if (!_waiting || _disposed) return;
      _waiting = false;
      _publish();
    });
  }

  void _merge() {
    _setAll(mix(
      _query,
      [
        for (final type in ArchiveType.values)
          for (final row in _rows[type] ?? const <ArchiveRow>[])
            if (_source == null || row.source.key == _source) row,
      ],
      first: keepOrder && !_stale ? _all : const [],
    ));
    _stale = false;
  }

  /// [rows]' titles in one list: an exact title first, then names starting
  /// with the words, then the rest, each source's own order kept and movies
  /// and shows taking turns. A title several add-ons have is one card, the
  /// best placed one's; a copy on a media server keeps its own (it plays
  /// from there). [first] stay where they are, at the start.
  static List<HubSearchHit> mix(String query, List<ArchiveRow> rows,
      {List<HubSearchHit> first = const []}) {
    final search = TitleSearch(query);
    String compact(String name) => TitleSearch.fold(name).replaceAll(' ', '');
    final found = <(int, int, int, HubSearchHit)>[
      for (final (r, row) in rows.indexed)
        for (var i = 0; i < min(row.items.length, _perRow); i++)
          (
            compact(row.items[i].name) == search.compact
                ? -1
                : search.rank(row.items[i].name) ?? 4,
            i,
            r,
            HubSearchHit(row.sourceAt(i), row.items[i], row.labelAt(i)),
          ),
    ]..sort((a, b) {
        final rank = a.$1.compareTo(b.$1);
        if (rank != 0) return rank;
        final place = a.$2.compareTo(b.$2);
        return place != 0 ? place : a.$3.compareTo(b.$3);
      });
    final ids = <String>{};
    final names = <String, Set<String?>>{};
    bool fresh(HubSearchHit h) {
      final meta = h.meta;
      if (h.source.server != null) return ids.add('server|${h.key}');
      if (!ids.add(archiveTitleIdentity(h.source, meta))) return false;
      final year = RegExp(r'\d{4}').firstMatch(meta.year ?? '')?.group(0);
      if (year == null || meta.wireType != null) return true;
      // The same film under another catalog's id (tmdb:… and tt…).
      final same =
          names['${meta.type.wire}|$year|${compact(meta.name)}'] ??= {};
      final imdb = meta.imdb;
      final known = same.isNotEmpty &&
          (imdb == null || same.contains(null) || same.contains(imdb));
      if (!known) same.add(imdb);
      return !known;
    }

    return [
      for (final h in first)
        if (fresh(h)) h,
      for (final f in found)
        if (fresh(f.$4)) f.$4,
    ];
  }

  @override
  void dispose() {
    _disposed = true;
    _gap?.cancel();
    super.dispose();
  }
}
