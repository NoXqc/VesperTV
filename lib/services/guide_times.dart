// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../models/playlist_profile.dart';
import 'playlists_here.dart';
import 'storage_service.dart';

/// The guide links of the playlists the profile in use shows ([own]) and of
/// every playlist this device reads guides for ([all]).
typedef ProfileGuides = ({Set<String> own, Set<String> all});

/// When each TV guide was last read on this device, and which guides are the
/// profile's own.
///
/// A guide update read the guide of every playlist any profile on the device
/// uses, one after the other (owner's Homatics, 2026-12-23: "5 EPG update?
/// Only one active playlist", ~10 minutes), on one time for all of them. Now
/// an update while someone watches reads the guides of the playlists their
/// profile shows. The others keep their programmes and are read while nobody
/// uses the device (`ContentDue.guidesDue`), when their profile comes on, or
/// after [othersLeftFor] (`EpgService`).
///
/// Per guide link, kept by a hash of it (the link holds the login). This
/// device only: never synced, transferred or backed up, like
/// `getEpgLastUpdated`.
class GuideTimes {
  GuideTimes(this._storage);

  final StorageService _storage;

  /// Another profile's guide joins an update while someone watches once it
  /// was not read for this long (a device that is never at rest), so
  /// channels that only get programmes from it don't run dry.
  static const othersLeftFor = Duration(days: 1);

  /// A guide that failed is not tried again before this, outside the
  /// profile's own retries (`EpgService`).
  static const retryAfter = Duration(hours: 3);

  static String keyOf(String url) =>
      sha1.convert(utf8.encode(url)).toString().substring(0, 16);

  /// Link hash -> [last read, last failed try] in ms (0 = never); null
  /// before the first update of a build that keeps them.
  Map<String, List<int>>? _read() {
    final raw = _storage.getGuideTimes();
    if (raw == null) return null;
    try {
      return (jsonDecode(raw) as Map<String, dynamic>).map((k, v) =>
          MapEntry(k, [for (final n in v as List) (n as num).toInt()]));
    } catch (_) {
      return {};
    }
  }

  static DateTime? _at(int? ms) =>
      ms == null || ms <= 0 ? null : DateTime.fromMillisecondsSinceEpoch(ms);

  /// When [url] last loaded; null = never here. Before the first update of
  /// a build that keeps them, every guide was read at the device's one time.
  DateTime? loaded(String url) {
    final all = _read();
    if (all == null) return _storage.getEpgLastUpdated();
    return _at(all[keyOf(url)]?.first);
  }

  /// When [url] last failed, if it did not load since.
  DateTime? failed(String url) {
    final entry = _read()?[keyOf(url)];
    if (entry == null || entry.length < 2 || entry[1] <= entry[0]) return null;
    return _at(entry[1]);
  }

  /// When [url] was last read or tried; null = never.
  DateTime? seen(String url) => failed(url) ?? loaded(url);

  /// Saves a read ([loaded]) or a failed try ([failed]) at [at].
  /// [all]: every guide link in use, the rest is forgotten; null = unknown,
  /// everything stays.
  Future<void> mark(
      {Iterable<String> loaded = const [],
      Iterable<String> failed = const [],
      required DateTime at,
      Iterable<String>? all}) async {
    var times = _read();
    if (times == null) {
      // The first time: what the one device-wide time said about them.
      final before = _storage.getEpgLastUpdated()?.millisecondsSinceEpoch;
      times = {
        if (before != null)
          for (final url in all ?? const <String>[]) keyOf(url): [before, 0]
      };
    }
    final ms = at.millisecondsSinceEpoch;
    for (final url in loaded) {
      times[keyOf(url)] = [ms, 0];
    }
    for (final url in failed) {
      times[keyOf(url)] = [times[keyOf(url)]?.first ?? 0, ms];
    }
    if (all != null) {
      final keep = {
        for (final url in [...all, ...loaded, ...failed]) keyOf(url)
      };
      times.removeWhere((key, _) => !keep.contains(key));
    }
    await _storage.setGuideTimes(jsonEncode(times));
  }

  /// Whether another profile's guide [url] joins an update while someone
  /// watches: never read here, or not for [othersLeftFor] ([interval] when
  /// that is longer).
  bool leftBehind(String url, DateTime now, Duration interval) {
    final tried = failed(url);
    if (tried != null && now.difference(tried) < retryAfter) return false;
    final at = loaded(url);
    if (at == null) return true;
    return now.difference(at) >=
        (interval > othersLeftFor ? interval : othersLeftFor);
  }

  /// The guides of [shown] (the playlists a profile shows) among those of
  /// [here] (every playlist this device uses). A shown playlist without a
  /// guide of its own = every guide is the profile's: its channels may live
  /// on another playlist's (same channel ids).
  static ProfileGuides of(
      {required Iterable<PlaylistProfile> shown,
      required Iterable<PlaylistProfile> here}) {
    Iterable<String> guides(PlaylistProfile p) =>
        p.guideUrls.where((url) => url.isNotEmpty);
    final all = {for (final p in here) ...guides(p)};
    return (
      own: shown.any((p) => guides(p).isEmpty)
          ? all
          : {for (final p in shown) ...guides(p)}.intersection(all),
      all: all,
    );
  }

  /// [of] for the profile in use, from the saved setup alone (the closed
  /// app's job, `ContentDue`).
  static ProfileGuides ofDevice(StorageService storage) {
    final here = [
      for (final p in storage.getPlaylists())
        if (PlaylistsHere.used(storage, p)) p
    ];
    final active = storage.getActiveViewerId();
    final off = storage.getPlaylistsOff();
    return of(
        shown: here.where((p) =>
            !off.contains(p.id) && (p.owner == null || p.owner == active)),
        here: here);
  }
}
