// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:http/http.dart' as http;

import '../l10n/l10n.dart';
import '../models/archive_models.dart';
import '../utils/adult_groups.dart';
import '../utils/image_urls.dart';
import 'archive_service.dart';
import 'hub_direct_catalogs.dart';
import 'persistent_image_cache.dart';

/// A film or a show whose wide picture fills the screen saver.
class SaverTitle {
  SaverTitle({required this.source, required this.meta, required this.picture});

  final ArchiveSource source;
  final ArchiveMeta meta;

  /// Its wide picture's address (a cleaner one from TMDB replaces it).
  String picture;
  String? _logo;
  String? get logo => _logo ?? meta.logo;

  /// TMDB was asked about it.
  bool _asked = false;

  /// "2026 · Drama · ★ 7.8"
  String get facts => [
        if (meta.year case final y? when y.isNotEmpty) y,
        if (meta.genres.isNotEmpty) meta.genres.first,
        if (meta.rating case final r? when r.isNotEmpty) '★ $r',
      ].join(' · ');
}

/// The pictures of films and shows for the screen saver: the titles of the
/// viewer's own Media Hub rows, and this week's popular ones from TMDB when
/// they saved a key of their own.
///
/// - Never a title from an add-on under Other, of an adult category or with a
///   type of its own, nor a horror film; TMDB never on a kids profile.
/// - Nothing is read before the screen saver is about to start, and a show
///   goes around the same [most] titles: their pictures are kept on the
///   device ([_cache]), so an evening of it costs a few MB once.
class ScreenSaverArt {
  ScreenSaverArt({
    required ArchiveService hub,
    required String? Function() tmdbKey,
    bool Function()? hubShown,
    http.Client? client,
    Future<File?> Function(String url)? file,
    DateTime Function()? now,
    math.Random? random,
  })  : _hub = hub,
        _tmdbKey = tmdbKey,
        _hubShown = hubShown,
        _given = client,
        _file = file ?? _fromCache,
        _now = now ?? DateTime.now,
        _random = random ?? math.Random();

  /// Set by main.dart on the devices that have the screen saver.
  static ScreenSaverArt? instance;

  final ArchiveService _hub;
  final String? Function() _tmdbKey;

  /// The Media Hub is one of the viewer's tabs; null = yes.
  final bool Function()? _hubShown;
  final http.Client? _given;
  late final http.Client _client = _given ?? http.Client();
  final Future<File?> Function(String url) _file;
  final DateTime Function() _now;
  final math.Random _random;

  static const most = 40;

  /// Of those, from TMDB while the Media Hub has titles too.
  static const popular = 12;

  /// Titles looked at in the rows; a big catalog has thousands.
  static const _pool = 1200;

  static const cacheName = 'screen_saver_art';
  static final CacheManager _cache = persistentCacheManager(cacheName,
      maxFiles: 2 * most + 10, stale: const Duration(days: 30));
  static Future<void> clearCache() => _cache.emptyCache();

  static Future<File?> _fromCache(String url) async {
    try {
      return await _cache.getSingleFile(url);
    } catch (_) {
      return null;
    }
  }

  /// The picture at [url], kept with the others (Home's slideshow, for a
  /// viewer without Media Hub pictures).
  static Future<File?> fileOf(String url) async =>
      url.startsWith('http') ? _fromCache(url) : null;

  DateTime? _nothingAt;
  String _nothingFor = '';

  bool get _hubOn =>
      (_hubShown?.call() ?? true) && _hub.enabledSources.isNotEmpty;

  /// Whose pictures: another profile, source or key = worth another look.
  String get _where => [
        _hub.isKidsProfile,
        _popularOn,
        if (_hubOn)
          for (final s in _hub.enabledSources) s.manifestUrl,
      ].join('|');

  bool get _popularOn =>
      (_tmdbKey() ?? '').trim().isNotEmpty && !_hub.isKidsProfile;

  /// There may be pictures. Nothing at the last look = not for an hour, so
  /// the TV isn't kept on for nothing.
  bool get mayHave {
    final nothing = _nothingAt;
    if (nothing != null && _nothingFor == _where) {
      final since = _now().difference(nothing);
      if (!since.isNegative && since < const Duration(hours: 1)) return false;
    }
    return _hubOn || _popularOn;
  }

  /// Something changed that may bring pictures (Start it now, the setting).
  void lookAgain() => _nothingAt = null;

  /// The titles of one show, in a new order each time; the first one's
  /// picture is there already. Empty: no pictures.
  Future<List<SaverTitle>> gather() async {
    List<SaverTitle> found;
    final where = _where;
    try {
      found = await _gather().timeout(const Duration(seconds: 60));
    } catch (e) {
      // Only its type: an address has the viewer's TMDB key in it.
      debugPrint('ScreenSaver: no pictures (${e.runtimeType})');
      found = const [];
    }
    _nothingAt = found.isEmpty ? _now() : null;
    _nothingFor = where;
    // The profile changed meanwhile: these are somebody else's.
    return where == _where ? found : const [];
  }

  Future<List<SaverTitle>> _gather() async {
    final week = _popularOn ? _thisWeek() : null;
    var own = _hubOn ? hubTitles(_hub) : const <SaverTitle>[];
    if (own.isEmpty && _hubOn) {
      // The Media Hub wasn't opened yet: its saved rows, else fresh ones.
      await _hub.open();
      for (var i = 0; i < 24; i++) {
        own = hubTitles(_hub);
        if (own.isNotEmpty) break;
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
    }
    own = List.of(own)..shuffle(_random);
    final trending = List.of(await week ?? const <SaverTitle>[])
      ..shuffle(_random);
    final seen = <String>{};
    final titles = <SaverTitle>[
      for (final t in [
        ...trending.take(own.isEmpty ? most : popular),
        ...own,
      ])
        if (seen.add('${t.meta.name.toLowerCase()}|${t.meta.year ?? ''}')) t,
    ].take(most).toList()
      ..shuffle(_random);
    for (var tries = 0; tries < 6 && titles.isNotEmpty; tries++) {
      if (await picture(titles.first) != null) {
        debugPrint('ScreenSaver: ${titles.length} titles '
            '(${own.length} in the Media Hub, ${trending.length} popular)');
        return titles;
      }
      titles.removeAt(0);
    }
    return const [];
  }

  /// The titles of the rows loaded now that have a wide picture.
  @visibleForTesting
  static List<SaverTitle> hubTitles(ArchiveService hub) {
    final out = <SaverTitle>[];
    final seen = <String>{};
    for (final type in const [ArchiveType.movie, ArchiveType.series]) {
      var here = 0;
      for (final (source, catalog, items) in hub.loadedTitles(type)) {
        if (source.underOther ||
            isAdultGroupName(source.name) ||
            isAdultGroupName(catalog.name)) {
          continue;
        }
        for (final meta in items) {
          if (here >= _pool ~/ 2) break;
          final picture = _wide(meta);
          if (picture == null || meta.wireType != null || _unfit(meta)) {
            continue;
          }
          if (!seen.add('${meta.wire}:${meta.id}')) continue;
          here++;
          out.add(SaverTitle(source: source, meta: meta, picture: picture));
        }
      }
    }
    return out;
  }

  static final _notHere = RegExp(
      'erotic|hentai|horror|horreur|terror|τρόμου|жах',
      caseSensitive: false);

  /// Not for a living room where nobody asked for a picture: adult titles,
  /// and horror (children walk past).
  static bool _unfit(ArchiveMeta meta) =>
      isAdultGroupName(meta.name) ||
      meta.genres.any((g) => isAdultGroupName(g) || _notHere.hasMatch(g));

  /// The title's wide picture, else MetaHub's by IMDb id (where Cinemeta's
  /// come from).
  static String? _wide(ArchiveMeta meta) {
    final own = meta.backgroundUrl?.trim() ?? '';
    // Some add-ons send the poster again.
    if (own.isNotEmpty && own != meta.posterUrl) return own;
    final imdb = meta.imdb;
    return imdb == null
        ? null
        : 'https://images.metahub.space/background/medium/$imdb/img';
  }

  // ------------------------------------------------------------------- TMDB

  Future<Map<String, dynamic>?> _tmdb(
      String path, Map<String, String> query) async {
    final key = (_tmdbKey() ?? '').trim();
    if (key.isEmpty) return null;
    try {
      final answer = await _client
          .get(Uri.https(
              'api.themoviedb.org', '/3/$path', {...query, 'api_key': key}))
          .timeout(const Duration(seconds: 12));
      if (answer.statusCode != 200) return null;
      final json = jsonDecode(utf8.decode(answer.bodyBytes));
      return json is Map<String, dynamic> ? json : null;
    } catch (e) {
      debugPrint('ScreenSaver: TMDB $path: ${e.runtimeType}');
      return null;
    }
  }

  /// This week's most watched films and shows.
  Future<List<SaverTitle>> _thisWeek() async {
    final pages = await Future.wait([
      for (final page in ['1', '2'])
        _tmdb('trending/all/week', {'page': page, 'language': L10n.code}),
    ]);
    return [
      for (final page in pages)
        for (final raw in page?['results'] is List
            ? page!['results'] as List
            : const <Object?>[])
          if (raw is Map<String, dynamic> && raw['adult'] != true)
            if (switch (raw['media_type']) {
              'movie' => ArchiveType.movie,
              'tv' => ArchiveType.series,
              _ => null, // a person
            }
                case final type?)
              if (HubDirectCatalogs.tmdbSummaryToMeta(raw, type)
                  case final meta?)
                if (meta.backgroundUrl case final picture?)
                  if (!_unfit(meta))
                    SaverTitle(
                        source: HubDirectCatalogs.source,
                        meta: meta,
                        picture: picture),
    ];
  }

  static final _tmdbId = RegExp(r'^tmdb:(\d+)$');

  /// A TMDB title's picture without words on it, and its logo in the
  /// viewer's language, else in English. Asked when its turn comes.
  Future<void> _clean(SaverTitle t) async {
    final id = _tmdbId.firstMatch(t.meta.id)?[1];
    if (t._asked || id == null || t.source.manifestUrl != _direct) return;
    t._asked = true;
    final kind = t.meta.type == ArchiveType.series ? 'tv' : 'movie';
    final json = await _tmdb(
        '$kind/$id/images', {'include_image_language': '${L10n.code},en,null'});
    if (json == null) return;
    List<Map<String, dynamic>> list(String name) => [
          for (final e in json[name] is List ? json[name] as List : const [])
            if (e is Map<String, dynamic> && e['file_path'] is String) e,
        ];
    for (final e in list('backdrops')) {
      if (e['iso_639_1'] == null) {
        t.picture = 'https://image.tmdb.org/t/p/w1280${e['file_path']}';
        break; // the best liked comes first
      }
    }
    for (final language in {L10n.code, 'en'}) {
      for (final e in list('logos')) {
        final path = e['file_path'] as String;
        if (e['iso_639_1'] == language && path.endsWith('.png')) {
          t._logo = 'https://image.tmdb.org/t/p/w500$path';
          return;
        }
      }
    }
  }

  static const _direct = HubDirectCatalogs.sourceManifestUrl;

  // ---------------------------------------------------------------- pictures

  /// [t]'s picture on the device; null = there is none to show.
  Future<File?> picture(SaverTitle t, {int width = 1920}) async {
    await _clean(t);
    return _get(hdImageUrl(t.picture, ImageKind.backdrop, width));
  }

  /// Its logo; null = its name in letters.
  Future<File?> logo(SaverTitle t) async {
    final url = t.logo;
    if (url == null || url.toLowerCase().endsWith('.svg')) return null;
    return _get(url);
  }

  Future<File?> _get(String url) async {
    if (!url.startsWith('http')) return null;
    try {
      return await _file(url).timeout(const Duration(seconds: 15));
    } catch (_) {
      return null;
    }
  }
}
