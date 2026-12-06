// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter/foundation.dart';

import 'music_library.dart';
import 'music_models.dart';
import 'music_player.dart';
import 'ytm_account.dart';
import 'ytm_client.dart';

/// The signed-in account's own YouTube Music library, for V-Musik's Library:
/// its playlists (Liked Music among them), saved albums and followed
/// artists. Kept 10 minutes per sign-in.
class YtmLibrary extends ChangeNotifier {
  YtmLibrary({
    YtmClient? ytm,
    YtmSignIn? Function()? account,
    DateTime Function()? now,
  })  : _ytm = ytm,
        _account = account ?? (() => YtmAccounts.instance.active),
        _now = now ?? DateTime.now;

  static final instance = YtmLibrary();

  final YtmClient? _ytm;
  final YtmSignIn? Function() _account;
  final DateTime Function() _now;

  List<MusicCollection> playlists = const [];
  List<MusicCollection> albums = const [];
  List<MusicCollection> artists = const [];
  bool loading = false;

  /// A list YouTube Music didn't give (the others still show).
  bool failed = false;

  String? _owner;
  DateTime? _at;

  YtmClient get _client => _ytm ?? YtmClient.instance;

  bool get isEmpty => playlists.isEmpty && albums.isEmpty && artists.isEmpty;

  Future<void> load({bool refresh = false}) async {
    final account = _account();
    if (account == null) {
      if (_owner != null || !isEmpty) {
        _clear();
        notifyListeners();
      }
      return;
    }
    final at = _at;
    final fresh = _owner == account.key &&
        at != null &&
        _now().difference(at) < const Duration(minutes: 10);
    if ((fresh && !refresh) || loading) return;
    if (_owner != account.key) _clear();
    loading = true;
    failed = false;
    notifyListeners();
    Future<List<MusicCollection>> list(
        String browseId, MusicCollectionKind kind) async {
      try {
        return [
          for (final item in await _client.library(browseId))
            // "Episodes for later" (podcasts) isn't music.
            if (item is MusicCollection &&
                item.kind == kind &&
                item.id != 'VLSE')
              item
        ];
      } on MusicUnavailable {
        failed = true;
        return const [];
      }
    }

    final lists = await Future.wait([
      list('FEmusic_liked_playlists', MusicCollectionKind.playlist),
      list('FEmusic_liked_albums', MusicCollectionKind.album),
      list('FEmusic_library_corpus_artists', MusicCollectionKind.artist),
    ]);
    loading = false;
    // Another sign-in (or none) while it loaded: its own load comes next.
    if (_account()?.key != account.key) {
      notifyListeners();
      return;
    }
    playlists = lists[0];
    albums = lists[1];
    artists = lists[2];
    _owner = account.key;
    _at = _now();
    notifyListeners();
  }

  void _clear() {
    playlists = const [];
    albums = const [];
    artists = const [];
    _owner = null;
    _at = null;
  }
}

/// The app root's wiring of the YouTube Music sign-in (main.dart): the
/// profile in use, a song liked in V-Musik liked on the account too, a
/// counted play in the account's history (when the viewer leaves it on).
void wireYouTubeMusicAccount(String Function() viewer) {
  YtmAccounts.instance.viewer = viewer;
  unawaited(YtmAccounts.instance.load());
  MusicLibrary.onLiked = (track, liked) {
    if (YtmAccounts.instance.active == null) return;
    unawaited(_quietly(
        'like', () => YtmClient.instance.rate(track.videoId, like: liked)));
  };
  MusicPlayer.onPlayCounted = (song) {
    if (YtmAccounts.instance.active?.history != true) return;
    unawaited(_quietly(
        'history', () => YtmClient.instance.addToHistory(song.videoId)));
  };
}

Future<void> _quietly(String what, Future<void> Function() run) async {
  try {
    await run();
  } catch (e) {
    debugPrint('Music: YouTube Music $what not sent ($e)');
  }
}
