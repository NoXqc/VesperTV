// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// Apple TV's trailers for the What's New slideshow (owner, 2026-12-01:
/// "iTunes on Apple TV"): Apple's own preview of a film from the iTunes
/// Search API, a plain H.264 file our player opens. tvOS has no web view
/// for YouTube's embedded player and YouTube's own files are off on every
/// Apple build ([YouTubeStreams.supported]).
///
/// Keyless; films only (shows have episode clips, not trailers there); the
/// previews are 640x356 (checked 2026-12-01: Gladiator II, 2.5 min, 1.5
/// Mbit/s). `media=movie` / `entity=movie` answered nothing, so the search is
/// unfiltered and the films picked by `kind`.
class AppleTrailers {
  AppleTrailers._();
  static final instance = AppleTrailers._();

  /// Tests swap the HTTP client.
  @visibleForTesting
  static http.Client Function() clientFactory = http.Client.new;

  static const _timeout = Duration(seconds: 6);
  final _found = <String, Uri?>{};

  /// The preview of the film [title] ([year] = its release year, null =
  /// any), or null. Asked in the viewer's country, then in the US.
  Future<Uri?> previewFor({required String title, int? year}) async {
    final key = '${_fold(title)}|${year ?? ''}';
    if (_found.containsKey(key)) return _found[key];
    final country =
        (PlatformDispatcher.instance.locale.countryCode ?? 'US').toUpperCase();
    Uri? found;
    for (final c in {country, 'US'}) {
      found = await _search(title, year, c);
      if (found != null) break;
    }
    debugPrint('AppleTrailers: ${found == null ? 'no preview' : 'preview'} '
        'for "$title"${year == null ? '' : ' ($year)'}');
    _found[key] = found;
    return found;
  }

  Future<Uri?> _search(String title, int? year, String country) async {
    final client = clientFactory();
    try {
      final uri = Uri.https('itunes.apple.com', '/search',
          {'term': title, 'country': country, 'limit': '15'});
      final res = await client.get(uri).timeout(_timeout);
      if (res.statusCode != 200) return null;
      final body = jsonDecode(utf8.decode(res.bodyBytes));
      final results = body is Map ? body['results'] : null;
      if (results is! List) return null;
      return pick(results, title: title, year: year);
    } catch (_) {
      return null;
    } finally {
      client.close();
    }
  }

  /// The film among the search [results] with the same title (letters and
  /// digits only) and a release year within one of [year].
  @visibleForTesting
  static Uri? pick(List<dynamic> results, {required String title, int? year}) {
    final want = _fold(title);
    for (final r in results) {
      if (r is! Map || r['kind'] != 'feature-movie') continue;
      final name = r['trackName'];
      final preview = r['previewUrl'];
      if (name is! String || preview is! String || _fold(name) != want) {
        continue;
      }
      if (year != null) {
        final released = int.tryParse(
            '${r['releaseDate'] ?? ''}'.padRight(4).substring(0, 4));
        if (released != null && (released - year).abs() > 1) continue;
      }
      final uri = Uri.tryParse(preview);
      if (uri != null && uri.scheme == 'https') return uri;
    }
    return null;
  }

  static String _fold(String s) =>
      s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '');

  @visibleForTesting
  void clearForTest() => _found.clear();
}
