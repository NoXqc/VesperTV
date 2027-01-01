// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import 'storage_service.dart';

/// The live MPEG-TS channels that go to mpv through the app's relay
/// (`PlaylistDnsRelay` + `LiveTsFilter`) instead of straight from the
/// provider. Only those that showed they need it, everything else opens as
/// it always did:
///
/// * a channel that played 5 s with a picture and **no audio track at all**
///   ([noteNoSound], GitHub #86), or that never started: mpv reads on until
///   it gives up naming that sound, which takes a low bitrate longer than
///   the 25 s after which it is opened again anyway. Remembered on this device by a hash of its
///   address when the relay did find a Dolby track to label; a channel that
///   really has no sound is asked once per run and left alone;
/// * a channel **the provider closed** after it played a while ([noteEnded],
///   GitHub #78: every 30-60 s, and mpv only opened it again once all it held
///   had played, a ~5 s hole each time). Two of them on one server and all
///   its live channels go this way, for this run.
class LiveTsCare {
  LiveTsCare._();

  static const _maxSaved = 200;

  /// Under this it wasn't a channel playing: a "not available" clip ends too.
  static const minPlayed = Duration(seconds: 10);

  static final _sound = <String>{};
  static final _asked = <String>{};
  static final _silent = <String>{};
  static final _ended = <String>{};
  static final _endedOn = <String, Set<String>>{};
  static StorageService? _storage;

  static void init(StorageService storage) {
    _storage = storage;
    _sound
      ..clear()
      ..addAll(storage.getMpvSoundFixes());
  }

  /// Whether the live stream [uri] goes through the relay.
  static bool wants(Uri uri) {
    if (!_mayBeTs(uri)) return false;
    final key = _key(uri);
    return _sound.contains(key) ||
        (_asked.contains(key) && !_silent.contains(key)) ||
        _ended.contains(key) ||
        (_endedOn[uri.host.toLowerCase()]?.length ?? 0) >= 2;
  }

  /// The stream at [url] plays without an audio track, or never started:
  /// true = open it again, now through the relay; false = it already came
  /// that way, or has no sound to find.
  static bool noteNoSound(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || !_mayBeTs(uri) || wants(uri)) return false;
    return _asked.add(_key(uri));
  }

  /// The relay read [uri]'s table of streams: [labelled] = it had a Dolby
  /// track mpv can't see by itself.
  static void soundChecked(Uri uri, {required bool labelled}) {
    final key = _key(uri);
    if (labelled) {
      _silent.remove(key);
    } else {
      _silent.add(key);
    }
    final changed = labelled
        ? _sound.add(key)
        // Its provider labels it now, or it never was that.
        : _sound.remove(key);
    if (!changed) return;
    while (_sound.length > _maxSaved) {
      _sound.remove(_sound.first);
    }
    _storage?.setMpvSoundFixes(_sound);
  }

  /// The provider closed the live stream at [url] after [played].
  static void noteEnded(String url, Duration played) {
    final uri = Uri.tryParse(url);
    if (uri == null || !_mayBeTs(uri) || played < minPlayed) return;
    final key = _key(uri);
    if (!_ended.add(key)) return;
    final on = _endedOn.putIfAbsent(uri.host.toLowerCase(), () => {})..add(key);
    debugPrint('LiveTsCare: the provider closed a channel after '
        '${played.inSeconds} s: it reconnects inside the relay from now on'
        '${on.length == 2 ? ', every live channel of this server too' : ''}');
  }

  static bool _mayBeTs(Uri uri) {
    final path = uri.path.toLowerCase();
    return (uri.isScheme('http') || uri.isScheme('https')) &&
        uri.host.isNotEmpty &&
        !path.endsWith('.m3u8') &&
        !path.endsWith('.mpd');
  }

  /// Addresses hold the login: only a hash is kept.
  static String _key(Uri uri) =>
      sha256.convert(utf8.encode(uri.toString())).toString().substring(0, 16);

  @visibleForTesting
  static void debugReset() {
    _sound.clear();
    _asked.clear();
    _silent.clear();
    _ended.clear();
    _endedOn.clear();
    _storage = null;
  }
}

/// One live stream a player opened through the relay with [LiveTsCare].
class LiveTsOpen {
  LiveTsOpen(this.name);

  /// For Send log.
  final String name;

  /// The player moved on (another channel, Back): no new connection for it.
  bool left = false;
}
