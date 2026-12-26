// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'persistent_image_cache.dart';

/// Channel logos already on this device, by their link, so a guide row shows
/// one straight from its file.
///
/// The picture cache asks its index for every picture, looks twice whether
/// the file is there, writes down when it was shown and hands it on through a
/// stream: about 4.5 ms of the app's own thread per logo on the Homatics, a
/// quarter of its work while a held Down brings a new row every 50 ms
/// (profile, 2026-12-26). Here the index is read once a run, and what was
/// shown is written down once a minute, all in one go (or logos would be the
/// first to go when the cache is full).
///
/// Everything else stays the picture cache's: downloads, a logo older than
/// its server allows ([grace]), one whose file is gone.
class LogoFiles {
  LogoFiles._();

  /// A logo past its date is still shown from its file this long; after that
  /// the picture cache asks the server for a newer one.
  static const grace = Duration(days: 1);

  static Map<String, String>? _paths;
  static bool _asked = false;
  static final Set<String> _noted = {};
  static final List<String> _toNote = [];
  static Timer? _noteTimer;

  /// The file of the logo at [url]; null = through the picture cache.
  static File? of(String url) {
    final paths = _paths;
    if (paths == null) {
      if (!_asked && PosterCacheFiles.indexed) {
        _asked = true;
        unawaited(_load());
      }
      return null;
    }
    final path = paths[url];
    if (path == null) return null;
    if (_noted.add(url)) {
      _toNote.add(url);
      _noteTimer ??= Timer(const Duration(minutes: 1), _note);
    }
    return File(path);
  }

  /// Its file didn't open: the picture cache's from now on.
  static void forget(String url) => _paths?.remove(url);

  /// The picture cache was emptied.
  static void forgetAll() => _paths?.clear();

  static Future<void> _load() async {
    try {
      final sw = Stopwatch()..start();
      _paths = await PosterCacheFiles.paths(
          validAfter: DateTime.now().subtract(grace));
      debugPrint('LogoFiles: ${_paths!.length} pictures known in '
          '${sw.elapsedMilliseconds} ms');
    } catch (e) {
      debugPrint('LogoFiles: $e');
    }
  }

  static Future<void> _note() async {
    _noteTimer = null;
    final keys = List.of(_toNote);
    _toNote.clear();
    try {
      await PosterCacheFiles.shown(keys);
    } catch (e) {
      debugPrint('LogoFiles: $e');
    }
  }

  @visibleForTesting
  static void debugSet(Map<String, String>? paths) {
    _noteTimer?.cancel();
    _noteTimer = null;
    _toNote.clear();
    _noted.clear();
    _paths = paths;
    _asked = false;
  }

  @visibleForTesting
  static Future<void> debugNote() {
    _noteTimer?.cancel();
    return _note();
  }
}
