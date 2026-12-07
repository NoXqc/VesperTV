// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../youtube_streams.dart' show YouTubeAudioStream;
import 'music_catalog.dart';
import 'music_library.dart';
import 'music_models.dart';
import 'music_player.dart';
import 'music_wire.dart';

/// V-Musik's music from a V-Musik server: a box or computer at home with
/// V-Musik settings > V-Musik server on, added in Media Hub as a Jellyfin
/// server (owner, 2026-12-06: "They log that login into media hub jellyfin
/// server and media hub shows a new media tab for music"). Apple builds'
/// only music ([MusicCatalog.current]); dev-notes/vmusik-server.md.
///
/// Asks the box's `/VesperMusic/v1/` calls with the Jellyfin token Media Hub
/// signed in with; songs play from the box's own copy
/// (`/Audio/<id>/main.m3u8`, [audio]), since the music's links only answer
/// the address that asked for them.
class ServerMusicCatalog implements MusicCatalog {
  ServerMusicCatalog({
    required String base,
    required this.token,
    this.name = '',
    String deviceId = 'vespertv',
    http.Client? client,
    DateTime Function()? now,
  })  : base = base.endsWith('/') ? base.substring(0, base.length - 1) : base,
        _deviceId = deviceId,
        _client = client ?? http.Client(),
        _now = now ?? DateTime.now;

  /// The server Apple's V-Musik asks now (Media Hub's enabled V-Musik server
  /// for the profile in use), or null.
  static ServerMusicCatalog? get active => changes.value;

  /// [active], for the tab and screens that follow it.
  static final changes = ValueNotifier<ServerMusicCatalog?>(null);

  /// Makes [catalog] the one asked (null: none); the same server and token
  /// keep the one already in use (its kept song addresses).
  static void use(ServerMusicCatalog? catalog) {
    final now = changes.value;
    if (catalog != null &&
        now != null &&
        now.base == catalog.base &&
        now.token == catalog.token) {
      return;
    }
    changes.value = catalog;
    // Whether the box's profile is signed in (Home, Library, likes).
    if (catalog != null) unawaited(catalog.info());
  }

  /// The app root's wiring on Apple: a song liked in V-Musik is liked on
  /// the box's account too, a counted play goes into its history (the box's
  /// own History switch decides), when the box's profile is signed in.
  static void wireAccount() {
    MusicLibrary.onLiked = (track, liked) {
      final box = active;
      if (box == null || !box.signedIn) return;
      unawaited(box
          .rate(track.videoId, like: liked)
          .catchError((Object e) => debugPrint('MusicServer: like not sent')));
    };
    MusicPlayer.onPlayCounted = (song) {
      final box = active;
      if (box == null || !box.signedIn) return;
      unawaited(box.addToHistory(song.videoId));
    };
  }

  /// The server's address as Media Hub keeps it (`http://host:8097`).
  final String base;
  final String token;

  /// The server's name ("V-Musik (Living room)").
  final String name;

  final String _deviceId;
  final http.Client _client;
  final DateTime Function() _now;

  /// What the server said last: its profile has a signed-in account.
  bool _signedIn = false;

  /// The box refused this sign-in (a New password there): V-Musik's screens
  /// say to add it again in Media Hub.
  bool signedOut = false;

  static const _timeout = Duration(seconds: 15);

  @override
  bool get signedIn => _signedIn;

  Map<String, String> get _headers => {
        'authorization': 'MediaBrowser Client="VesperTV", Device="VesperTV", '
            'DeviceId="$_deviceId", Version="1", Token="$token"',
        'x-emby-token': token,
        'accept': 'application/json',
      };

  Uri _uri(String path, [Map<String, String>? query]) {
    final uri = Uri.parse('$base/VesperMusic/v1/$path');
    return query == null || query.isEmpty
        ? uri
        : uri.replace(queryParameters: query);
  }

  Object? _answer(http.Response response, String path) {
    final signed = response.headers['x-vesper-signed-in'];
    if (signed != null) _signedIn = signed == '1';
    if (response.statusCode == 200) {
      signedOut = false;
      try {
        return jsonDecode(utf8.decode(response.bodyBytes));
      } catch (_) {
        throw const MusicUnavailable('unreadable');
      }
    }
    debugPrint('MusicServer: $path HTTP ${response.statusCode}');
    if (response.statusCode == 401) {
      signedOut = true;
      throw const MusicUnavailable('signed out');
    }
    throw MusicUnavailable('HTTP ${response.statusCode}');
  }

  Future<Object?> _get(String path,
      [Map<String, String>? query, Duration timeout = _timeout]) async {
    final http.Response response;
    try {
      response = await _client
          .get(_uri(path, query), headers: _headers)
          .timeout(timeout);
    } on MusicUnavailable {
      rethrow;
    } catch (e) {
      debugPrint('MusicServer: $path failed (${e.runtimeType})');
      throw const MusicUnavailable('no connection');
    }
    return _answer(response, path);
  }

  Future<Object?> _post(String path, Map<String, Object?> body) async {
    final http.Response response;
    try {
      response = await _client
          .post(_uri(path),
              headers: {..._headers, 'content-type': 'application/json'},
              body: jsonEncode(body))
          .timeout(_timeout);
    } catch (e) {
      debugPrint('MusicServer: $path failed (${e.runtimeType})');
      throw const MusicUnavailable('no connection');
    }
    return _answer(response, path);
  }

  static Map _map(Object? json) => json is Map ? json : const {};

  /// The server's own description (version, signed in, kids profile), or
  /// null when it isn't a V-Musik server.
  Future<Map?> info() async {
    try {
      final json = await _get('info');
      return json is Map ? json : null;
    } on MusicUnavailable {
      return null;
    }
  }

  @override
  Future<MusicSearchResults> search(String query) async =>
      MusicWire.searchFrom(await _get('search', {'q': query}));

  @override
  Future<MusicSearchResults> searchFiltered(
          String query, String params) async =>
      MusicWire.searchFrom(
          await _get('search', {'q': query, 'params': params}));

  @override
  Future<List<MusicTrack>> searchSongs(String query) async =>
      MusicWire.tracksFrom(_map(await _get('songs', {'q': query}))['tr']);

  @override
  Future<({List<String> words, List<Object> items})> suggestions(
      String input) async {
    final json = _map(await _get('suggest', {'q': input}));
    return (
      words: [
        for (final w in (json['w'] is List ? json['w'] as List : const []))
          if (w is String) w,
      ],
      items: MusicWire.itemsFrom(json['items']),
    );
  }

  @override
  Future<List<MusicShelf>> home() async =>
      MusicWire.shelvesFrom(_map(await _get('home'))['sh']);

  @override
  Future<List<MusicShelf>> charts() async =>
      MusicWire.shelvesFrom(_map(await _get('charts'))['sh']);

  @override
  Future<List<MusicShelf>> newReleases() async =>
      MusicWire.shelvesFrom(_map(await _get('new'))['sh']);

  @override
  Future<List<MusicCollection>> moods() async =>
      MusicWire.collectionsFrom(_map(await _get('moods'))['items']);

  @override
  Future<MusicPage> page(String id, {String? params}) async {
    final page = MusicWire.pageFrom(
        await _get('page', {'id': id, if (params != null) 'params': params}));
    if (page == null) throw const MusicUnavailable('unreadable');
    return page;
  }

  @override
  Future<({List<MusicTrack> tracks, String? continuation})> more(
      String continuation,
      {MusicPage? page}) async {
    final json = _map(await _get('more', {
      'c': continuation,
      if (page != null) 'page': page.id,
    }));
    final next = json['c'];
    return (
      tracks: MusicWire.tracksFrom(json['tr']),
      continuation: next is String && next.isNotEmpty ? next : null,
    );
  }

  @override
  Future<MusicRadio> radio(String videoId,
          {String? playlistId, String? params}) async =>
      MusicWire.radioFrom(await _get('radio', {
        'v': videoId,
        if (playlistId != null) 'pl': playlistId,
        if (params != null) 'params': params,
      }));

  @override
  Future<MusicRadio> radioMore(String continuation,
          {String? playlistId}) async =>
      MusicWire.radioFrom(await _get('radio', {
        'c': continuation,
        if (playlistId != null) 'pl': playlistId,
      }));

  @override
  Future<({String text, String? source})?> lyrics(String videoId) async {
    final json = await _get('lyrics', {'v': videoId});
    if (json is! Map || json['text'] is! String) return null;
    final source = json['source'];
    return (
      text: json['text'] as String,
      source: source is String && source.isNotEmpty ? source : null,
    );
  }

  @override
  Future<List<Object>> library(String browseId, {int pages = 3}) async =>
      MusicWire.itemsFrom(_map(
          await _get('library', {'id': browseId, 'pages': '$pages'}))['items']);

  @override
  Future<void> rate(String videoId, {required bool like}) =>
      _post('rate', {'v': videoId, 'like': like});

  @override
  Future<String?> createPlaylist(String title, List<String> videoIds,
      {String description = ''}) async {
    final json = _map(await _post('playlists',
        {'title': title, 'ids': videoIds, 'description': description}));
    final id = json['id'];
    return id is String && id.isNotEmpty ? id : null;
  }

  @override
  Future<void> addToPlaylist(String playlistId, List<String> videoIds) =>
      _post('playlists/add', {'id': playlistId, 'ids': videoIds});

  @override
  Future<void> addToHistory(String videoId) async {
    try {
      await _post('history', {'v': videoId});
    } on MusicUnavailable {
      // A counted play that didn't reach the box: nothing to tell.
    }
  }

  // --- The songs ---------------------------------------------------------------

  final _audio = <String, YouTubeAudioStream>{};
  final _audioMissUntil = <String, DateTime>{};
  final _audioPending = <String, Future<YouTubeAudioStream?>>{};

  /// What a player opens for [videoId]: the box's copy of the song (its HLS
  /// audio playlist, every piece fetched by the box), with the song's
  /// loudness levelling. Kept until shortly before the box's links run
  /// out; "none" 2 minutes; one lookup per song at a time.
  Future<YouTubeAudioStream?> audio(String videoId) {
    final kept = _audio[videoId];
    if (kept != null && kept.until.isAfter(_now())) return Future.value(kept);
    final miss = _audioMissUntil[videoId];
    if (miss != null && miss.isAfter(_now())) return Future.value();
    return _audioPending.putIfAbsent(videoId, () async {
      YouTubeAudioStream? stream;
      try {
        final json = _map(
            await _get('audio', {'v': videoId}, const Duration(seconds: 10)));
        stream = _streamOf(json);
      } on MusicUnavailable catch (e) {
        debugPrint('MusicServer: no audio for $videoId ($e)');
      }
      if (_audio.length >= 200) _audio.remove(_audio.keys.first);
      if (stream == null) {
        _audioMissUntil[videoId] = _now().add(const Duration(minutes: 2));
      } else {
        _audio[videoId] = stream;
        _audioMissUntil.remove(videoId);
      }
      return stream;
    }).whenComplete(() => _audioPending.remove(videoId));
  }

  /// The box's answer as what the players open: its playlist links with
  /// this sign-in's token (the players add no headers).
  YouTubeAudioStream? _streamOf(Map json) {
    Uri? link(Object? path) {
      if (path is! String || path.isEmpty) return null;
      final uri = Uri.parse('$base$path');
      return uri
          .replace(queryParameters: {...uri.queryParameters, 'api_key': token});
    }

    final playlist = link(json['u']);
    if (playlist == null) return null;
    final until = json['x'];
    final gain = json['g'];
    final seconds = json['d'];
    return YouTubeAudioStream(
      playlist: playlist,
      saverPlaylist: link(json['us']),
      until: until is int
          ? DateTime.fromMillisecondsSinceEpoch(until)
          : _now().add(const Duration(hours: 1)),
      gainDb: gain is num ? gain.toDouble() : 0,
      duration:
          seconds is int && seconds > 0 ? Duration(seconds: seconds) : null,
    );
  }

  /// A song whose copy stopped working: the next [audio] asks the box
  /// again. A song the box couldn't give stays missed its 2 minutes (the
  /// player's retry would wait another timeout on a box that's off).
  void forgetAudio(String videoId) {
    _audio.remove(videoId);
  }
}
