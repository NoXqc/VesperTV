// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../l10n/l10n.dart';
import '../../utils/app_store.dart';
import '../../utils/build_safe_notifier.dart';
import '../youtube_streams.dart';
import 'music_models.dart';
import 'music_player.dart';
import 'music_sound.dart';

/// The kept files' names: the same rules as `MusicSongFiles` in
/// MusicDownloads.kt.
abstract final class MusicSongFiles {
  static final _size = RegExp(r'=w\d+-h\d+');

  /// A song's files (`<name>.aac`, `<name>.m3u8`): ids differ by upper and
  /// lower case alone, some file systems don't.
  static String songName(String videoId) => [
        for (final b in utf8.encode(videoId)) b.toRadixString(16).padLeft(2, '0')
      ].join();

  /// A cover's file, the same for every size asked of it.
  static String coverName(String url) =>
      '${sha256.convert(utf8.encode(url.replaceFirst(_size, ''))).toString().substring(0, 32)}.jpg';
}

/// What the phone is connected to: [online] = Android reached the internet
/// through it, [wifi] = Wi-Fi or a cable, also under a VPN.
typedef MusicNetwork = ({bool online, bool wifi});

/// A song that didn't come: `cancelled`, `unsupported`, `http`, `space` or
/// `network`.
class MusicSaveFailed implements Exception {
  const MusicSaveFailed(this.code, [this.status]);

  final String code;
  final String? status;

  @override
  String toString() =>
      'MusicSaveFailed($code${status == null ? '' : ' $status'})';
}

/// The phone's side of the downloads (MusicDownloads.kt).
abstract interface class MusicDownloadPort {
  /// [onStop]: the notification's Stop.
  void listen(
      {required void Function(MusicNetwork now) onNetwork,
      required void Function() onStop});

  /// Where the songs are, made if needed.
  Future<String> folder();

  /// Free bytes on the phone, -1 = unknown.
  Future<int> free();

  /// Null = unknown.
  Future<MusicNetwork?> network();

  /// Fetches one song into the folder: its size, or [MusicSaveFailed].
  Future<int> save({required String name, required Uri playlist, String? art});

  Future<void> cancel();

  /// The notification that keeps the downloads going with the screen off.
  Future<void> show(
      {required String title,
      required String text,
      required int done,
      required int total});

  Future<void> hide();
}

/// MethodChannel `vespertv/music_downloads`.
class AndroidMusicDownloadPort implements MusicDownloadPort {
  static const _channel = MethodChannel('vespertv/music_downloads');

  static MusicNetwork? _networkOf(Object? raw) => raw is Map
      ? (online: raw['online'] == true, wifi: raw['wifi'] == true)
      : null;

  @override
  void listen(
      {required void Function(MusicNetwork now) onNetwork,
      required void Function() onStop}) {
    // One handler for the app's life (CLAUDE.md §10).
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'network':
          if (_networkOf(call.arguments) case final now?) onNetwork(now);
        case 'stop':
          onStop();
      }
      return null;
    });
  }

  @override
  Future<String> folder() async =>
      (await _channel.invokeMethod<String>('folder'))!;

  @override
  Future<int> free() async => await _ask<int>('free') ?? -1;

  @override
  Future<MusicNetwork?> network() async =>
      _networkOf(await _ask<Object>('network'));

  @override
  Future<int> save(
      {required String name, required Uri playlist, String? art}) async {
    try {
      final saved = await _channel.invokeMapMethod<String, Object?>(
          'save', {'name': name, 'url': playlist.toString(), 'art': art});
      return (saved?['bytes'] as num?)?.toInt() ?? 0;
    } on PlatformException catch (e) {
      throw MusicSaveFailed(e.code, e.message);
    }
  }

  @override
  Future<void> cancel() => _ask<void>('cancel');

  @override
  Future<void> show(
          {required String title,
          required String text,
          required int done,
          required int total}) =>
      _ask<bool>('keep', {
        'title': title,
        'text': text,
        'done': done,
        'total': total,
        'stop': tr('Stop'),
        'channel': tr('V-Musik downloads'),
      });

  @override
  Future<void> hide() => _ask<void>('release');

  Future<T?> _ask<T>(String method, [Object? args]) async {
    try {
      return await _channel.invokeMethod<T>(method, args);
    } on PlatformException catch (e) {
      debugPrint('MusicDownloads: $method failed: ${e.message}');
    } on MissingPluginException {
      // Not on this device.
    }
    return null;
  }
}

/// One song kept on the phone.
@immutable
class MusicKeptSong {
  const MusicKeptSong(
      {required this.track,
      required this.bytes,
      required this.gainDb,
      required this.at,
      required this.owners});

  final MusicTrack track;
  final int bytes;

  /// As [MusicAudioStream.gainDb].
  final double gainDb;
  final DateTime at;

  /// The profiles that keep it; true = picked by itself, false = it came
  /// with an album or a playlist.
  final Map<String, bool> owners;

  MusicKeptSong withOwners(Map<String, bool> owners) => MusicKeptSong(
      track: track, bytes: bytes, gainDb: gainDb, at: at, owners: owners);

  Map<String, Object?> toJson() => {
        't': track.toJson(),
        'b': bytes,
        if (gainDb != 0) 'g': gainDb,
        'at': at.millisecondsSinceEpoch ~/ 1000,
        'o': owners,
      };

  static MusicKeptSong? fromJson(Object? json) {
    if (json is! Map) return null;
    final track = MusicTrack.fromJson(json['t']);
    if (track == null) return null;
    return MusicKeptSong(
      track: track,
      bytes: (json['b'] as num?)?.toInt() ?? 0,
      gainDb: (json['g'] as num?)?.toDouble() ?? 0,
      at: DateTime.fromMillisecondsSinceEpoch(
          ((json['at'] as num?)?.toInt() ?? 0) * 1000),
      owners: {
        for (final e in ((json['o'] as Map?) ?? const {}).entries)
          '${e.key}': e.value == true
      },
    );
  }
}

/// An album, a playlist or Liked songs kept whole: its page opens without
/// internet.
@immutable
class MusicKeptList {
  const MusicKeptList(
      {required this.id,
      required this.title,
      required this.songs,
      this.page,
      this.owner = '',
      this.at});

  /// [likedId], [playlistId] or a page's own id.
  final String id;
  final String title;

  /// The service's page; null = one of the viewer's own lists.
  final MusicCollection? page;

  /// Its songs (video ids), in its order.
  final List<String> songs;
  final String owner;
  final DateTime? at;

  static const likedId = 'liked';
  static String playlistId(String id) => 'playlist:$id';

  /// The viewer's own playlist this is, or null.
  String? get ownPlaylist =>
      id.startsWith('playlist:') ? id.substring('playlist:'.length) : null;

  MusicKeptList _of(String owner, DateTime at) => MusicKeptList(
      id: id, title: title, songs: songs, page: page, owner: owner, at: at);

  Map<String, Object?> toJson() => {
        'id': id,
        'n': title,
        's': songs,
        'o': owner,
        if (page case final p?)
          'p': {
            'id': p.id,
            'k': p.kind.name,
            't': p.title,
            if (p.subtitle != null) 's': p.subtitle,
            if (p.thumbnail != null) 'th': p.thumbnail,
            if (p.params != null) 'pa': p.params,
          },
        if (at != null) 'at': at!.millisecondsSinceEpoch ~/ 1000,
      };

  static MusicKeptList? fromJson(Object? json) {
    if (json is! Map || json['id'] is! String) return null;
    final p = json['p'];
    final at = json['at'];
    return MusicKeptList(
      id: json['id'] as String,
      title: '${json['n'] ?? ''}',
      songs: [
        for (final s in (json['s'] as List?) ?? const [])
          if (s is String) s
      ],
      owner: '${json['o'] ?? ''}',
      at: at is int ? DateTime.fromMillisecondsSinceEpoch(at * 1000) : null,
      page: p is Map && p['id'] is String
          ? MusicCollection(
              id: p['id'] as String,
              kind: MusicCollectionKind.values
                      .where((k) => k.name == p['k'])
                      .firstOrNull ??
                  MusicCollectionKind.playlist,
              title: '${p['t'] ?? ''}',
              subtitle: p['s'] as String?,
              thumbnail: p['th'] as String?,
              params: p['pa'] as String?,
            )
          : null,
    );
  }
}

/// What the viewer sees of a song.
enum MusicKeepState { none, waiting, loading, kept }

/// Why the songs left are waiting.
enum MusicKeepWait {
  /// No internet at all.
  offline,

  /// On mobile data, with Wi-Fi only on.
  wifi,

  /// [MusicDownloads.limitMb] is reached.
  full,

  /// The phone itself is nearly full.
  space,

  /// The music service refuses for now: tried again at
  /// [MusicDownloads.retryAt].
  refused,
}

class _Job {
  _Job(this.track, this.owner, {required this.at, required this.direct});

  final MusicTrack track;
  final String owner;

  /// When it was asked for: the songs of one press stay together.
  final DateTime at;
  bool direct;
  int tries = 0;

  Map<String, Object?> toJson() => {
        't': track.toJson(),
        'o': owner,
        'at': at.millisecondsSinceEpoch ~/ 1000,
        if (direct) 'd': true
      };

  static _Job? fromJson(Object? json) {
    if (json is! Map) return null;
    final track = MusicTrack.fromJson(json['t']);
    return track == null
        ? null
        : _Job(track, '${json['o'] ?? ''}',
            at: DateTime.fromMillisecondsSinceEpoch(
                ((json['at'] as num?)?.toInt() ?? 0) * 1000),
            direct: json['d'] == true);
  }
}

enum _Outcome { done, cancelled, failed, never, refused }

/// V-Musik without internet (owner, 2026-12-25: "offline listening. Which
/// probably means downloading songs"): songs kept on an Android phone.
///
/// The listener picks a song, an album, a playlist or Liked songs; they come
/// one at a time, with a rest between two (the service refuses a device that
/// asks for a lot), on Wi-Fi unless the listener says otherwise, up to
/// [limitMb]. A kept song plays from the phone everywhere V-Musik plays it
/// ([audio], through `resolveMusicAudio`), and the player falls back on them
/// when the signal goes ([MusicSavedSongs]).
///
/// The songs stay inside the app: never exported, synced, sent to another
/// device or in a backup. Everything about them is in one file beside them
/// (`index.json`), per profile; a song two profiles keep is there once.
///
/// [instance] is null wherever there is none of this: Apple, computers, TVs.
class MusicDownloads extends ChangeNotifier
    with BuildSafeNotifier
    implements MusicSavedSongs {
  MusicDownloads({
    MusicDownloadPort? port,
    Future<MusicAudioStream?> Function(String videoId)? resolve,
    void Function(String videoId)? forget,
    bool Function()? refused,
    bool Function()? saver,
    required String Function() viewer,
    DateTime Function()? now,
    this.rest = const Duration(seconds: 4),
  })  : _port = port ?? AndroidMusicDownloadPort(),
        _resolve = resolve ?? _service,
        _forget = forget ?? _forgetService,
        _refused = refused ?? _serviceRefuses,
        _saver = saver ?? (() => MusicSound.instance.dataSaver),
        _viewer = viewer,
        _now = now ?? DateTime.now;

  /// Never on Apple: the App Store build leaves all of this out.
  static MusicDownloads? get instance => kAppStoreBinary ? null : _instance;
  static set instance(MusicDownloads? downloads) => _instance = downloads;
  static MusicDownloads? _instance;

  // The service itself, never `resolveMusicAudio`: that one answers with the
  // kept song.
  static Future<MusicAudioStream?> _service(String id) => kAppStoreBinary
      ? Future.value()
      : YouTubeStreams.instance.resolveAudio(id);
  static void _forgetService(String id) {
    if (!kAppStoreBinary) YouTubeStreams.instance.forgetAudio(id);
  }

  static bool _serviceRefuses() =>
      !kAppStoreBinary && YouTubeStreams.instance.botCheck;

  final MusicDownloadPort _port;
  final Future<MusicAudioStream?> Function(String videoId) _resolve;
  final void Function(String videoId) _forget;
  final bool Function() _refused;
  final bool Function() _saver;
  final String Function() _viewer;
  final DateTime Function() _now;

  /// Between two songs.
  final Duration rest;

  /// Choices for [limitMb]; 0 = no limit.
  static const limits = [500, 1000, 2000, 5000, 10000, 0];

  /// Left free on the phone, whatever [limitMb] says.
  static const keepFree = 500 * 1024 * 1024;

  /// A song that failed this often is given up.
  static const _maxTries = 2;

  /// Songs failing one after the other before a pause.
  static const _maxFailedInRow = 3;

  final _songs = <String, MusicKeptSong>{};
  var _lists = <MusicKeptList>[];
  final _queue = <_Job>[];

  /// Cover files and their sizes.
  final _covers = <String, int>{};
  final _coverNames = <String, String>{};

  /// Kept songs whose file didn't play: streamed for the rest of this run.
  final _doubted = <String>{};

  String _folder = '';
  final _ready = Completer<void>();
  bool _readOnly = false;
  bool _disposed = false;

  bool _wifiOnly = true;
  int _limitMb = 2000;
  bool _paused = false;

  _Job? _current;
  bool _running = false, _again = false;
  int _done = 0, _gaveUp = 0;
  int _failedInRow = 0, _pauses = 0;
  MusicKeepWait? _wait;
  MusicKeepWait _laterWhy = MusicKeepWait.refused;
  DateTime? _retryAt;
  Timer? _retry;
  bool? _wasOnline;

  /// The songs are known (at once after a start: a small file).
  Future<void> get ready => _ready.future;

  // --- What is kept ----------------------------------------------------------

  @override
  bool has(String videoId) =>
      _songs.containsKey(videoId) && !_doubted.contains(videoId);

  /// This profile's songs, the newest first.
  List<MusicKeptSong> get songs {
    final me = _viewer();
    final mine = [
      for (final s in _songs.values)
        if (s.owners.containsKey(me)) s
    ];
    final place = {for (final (i, s) in mine.indexed) s: i};
    // An album asked for at once keeps its order.
    return mine
      ..sort((a, b) {
        final newest = b.at.compareTo(a.at);
        return newest != 0 ? newest : place[a]!.compareTo(place[b]!);
      });
  }

  @override
  List<MusicTrack> get tracks => [for (final s in songs) s.track];

  /// This profile's albums and playlists, the newest first; one with none of
  /// its songs here yet isn't shown.
  List<MusicKeptList> get lists {
    final me = _viewer();
    return [
      for (final l in _lists.reversed)
        if (l.owner == me && l.songs.any(_mine)) l
    ];
  }

  /// The list with [id] ([MusicKeptList.id]) as this profile keeps it.
  MusicKeptList? listOf(String id) {
    final me = _viewer();
    return _lists.where((l) => l.owner == me && l.id == id).firstOrNull;
  }

  /// [list]'s songs that are here.
  List<MusicTrack> tracksOf(MusicKeptList list) => [
        for (final id in list.songs)
          if (_mine(id)) _songs[id]!.track
      ];

  bool _mine(String id) => _songs[id]?.owners.containsKey(_viewer()) ?? false;

  MusicKeepState stateOf(String videoId) {
    if (_mine(videoId)) return MusicKeepState.kept;
    final me = _viewer();
    final current = _current;
    if (current != null &&
        current.track.videoId == videoId &&
        current.owner == me) {
      return MusicKeepState.loading;
    }
    return _queue.any((j) => j.track.videoId == videoId && j.owner == me)
        ? MusicKeepState.waiting
        : MusicKeepState.none;
  }

  /// How many of [ids] are here, and how many are on their way.
  ({int kept, int waiting}) progressOf(Iterable<String> ids) {
    final me = _viewer();
    final wanted = ids.toSet();
    return (
      kept: wanted.where(_mine).length,
      waiting: {
        for (final j in _queue)
          if (j.owner == me && wanted.contains(j.track.videoId))
            j.track.videoId
      }.length,
    );
  }

  /// Every profile's songs and covers.
  int get usedBytes =>
      _songs.values.fold<int>(0, (sum, s) => sum + s.bytes) +
      _covers.values.fold<int>(0, (sum, b) => sum + b);

  /// Songs of every profile.
  int get count => _songs.length;

  /// [url]'s cover, when a kept song brought it along (544 px).
  File? coverOf(String? url) {
    if (url == null || _covers.isEmpty) return null;
    if (_coverNames.length > 2000) _coverNames.clear();
    final name = _coverNames[url] ??= MusicSongFiles.coverName(url);
    return _covers.containsKey(name) ? File('$_folder/covers/$name') : null;
  }

  /// What a kept song plays from, or null: streamed.
  Future<MusicAudioStream?> audio(String videoId) async {
    await ready;
    final song = _songs[videoId];
    if (song == null || _doubted.contains(videoId)) return null;
    return MusicAudioStream(
      playlist: Uri.file('$_folder/${MusicSongFiles.songName(videoId)}.m3u8'),
      until: _now().add(const Duration(days: 365)),
      gainDb: song.gainDb,
      duration: song.track.duration,
    );
  }

  /// A kept song failed to play: the next try streams it.
  void doubt(String videoId) {
    if (_songs.containsKey(videoId) && _doubted.add(videoId)) {
      debugPrint('MusicDownloads: the kept copy of $videoId failed, streaming');
    }
  }

  @override
  Future<bool> offline() async {
    final now = await _port.network();
    return now != null && !now.online;
  }

  // --- Settings --------------------------------------------------------------

  bool get wifiOnly => _wifiOnly;
  int get limitMb => _limitMb;

  void setWifiOnly(bool on) {
    if (_wifiOnly == on) return;
    _wifiOnly = on;
    _changed();
  }

  void setLimitMb(int mb) {
    if (_limitMb == mb) return;
    _limitMb = mb;
    _changed();
  }

  // --- The work --------------------------------------------------------------

  /// Songs still to come (every profile's).
  int get waiting => _queue.length;

  /// Of the songs asked for since the queue was last empty.
  int get batchDone => _done;
  int get batchTotal => _done + _queue.length;

  /// Stopped by the listener.
  bool get paused => _paused && _queue.isNotEmpty;

  bool get working => _current != null;

  /// Why nothing comes now, while [waiting] says some should.
  MusicKeepWait? get wait => _queue.isEmpty || _paused ? null : _wait;
  DateTime? get retryAt => _retryAt;

  /// What [songs] will take: the sound's bit rate, 4 minutes for an unknown
  /// length.
  int estimate(Iterable<MusicTrack> songs) {
    final rate = _saver() ? 7000 : 17500;
    return songs.fold<int>(
        0,
        (sum, t) =>
            sum + rate * (t.duration ?? const Duration(minutes: 4)).inSeconds);
  }

  /// Keeps [songs] ([list]: the album or playlist they are). How many were
  /// asked for now (the others are here or on their way).
  Future<int> keep(List<MusicTrack> songs, {MusicKeptList? list}) async {
    await ready;
    if (_readOnly) return 0;
    final me = _viewer();
    final direct = list == null;
    if (list != null) {
      _lists.removeWhere((l) => l.owner == me && l.id == list.id);
      _lists.add(list._of(me, _now()));
    }
    var asked = 0;
    // Whole seconds, as they are saved.
    final at = DateTime.fromMillisecondsSinceEpoch(
        _now().millisecondsSinceEpoch ~/ 1000 * 1000);
    for (final track in songs) {
      final id = track.videoId;
      final here = _songs[id];
      if (here != null) {
        _songs[id] = here.withOwners(
            {...here.owners, me: direct || (here.owners[me] ?? false)});
        continue;
      }
      final coming = _queue
          .where((j) => j.track.videoId == id && j.owner == me)
          .firstOrNull;
      if (coming != null) {
        coming.direct |= direct;
        continue;
      }
      _queue.add(_Job(track, me, at: at, direct: direct));
      asked++;
    }
    if (asked > 0) {
      _paused = false;
      // The listener asked: one try now, whatever the last answer was.
      _retryAt = null;
    }
    _changed();
    return asked;
  }

  /// The song goes, also when an album kept it.
  Future<void> removeSong(String videoId) async {
    await ready;
    final me = _viewer();
    _dropJobs((j) => j.owner == me && j.track.videoId == videoId);
    await _disown(videoId, me);
    _changed();
  }

  /// The album or playlist goes, with the songs nothing else keeps.
  Future<void> removeList(String id) async {
    await ready;
    final me = _viewer();
    final gone = listOf(id);
    if (gone == null) return;
    _lists.removeWhere((l) => l.owner == me && l.id == id);
    final others = {
      for (final l in _lists)
        if (l.owner == me) ...l.songs
    };
    final free = gone.songs.toSet().difference(others);
    _dropJobs(
        (j) => j.owner == me && !j.direct && free.contains(j.track.videoId));
    for (final s in free) {
      if (_songs[s]?.owners[me] == false) await _disown(s, me);
    }
    _changed();
  }

  /// A deleted profile's songs go with it.
  Future<void> removeViewer(String viewer) async {
    await ready;
    if (_readOnly) return;
    _dropJobs((j) => j.owner == viewer);
    _lists.removeWhere((l) => l.owner == viewer);
    for (final id in [..._songs.keys]) {
      await _disown(id, viewer);
    }
    _changed();
  }

  /// Every song of every profile, and what was on its way. The settings stay.
  Future<void> removeAll() async {
    await ready;
    if (_readOnly) return;
    _dropJobs((_) => true);
    _songs.clear();
    _lists = [];
    _covers.clear();
    _doubted.clear();
    _done = _gaveUp = 0;
    _paused = false;
    await _sweep();
    _changed();
  }

  /// The listener's Stop: what is left stays, for [resume].
  void pause() {
    if (_paused || _queue.isEmpty) return;
    _paused = true;
    if (_current != null) unawaited(_port.cancel());
    _changed();
  }

  void resume() {
    _paused = false;
    _retryAt = null;
    _changed();
  }

  /// Why a song wouldn't come right now, or null: on its way.
  Future<MusicKeepWait?> whyNotNow() async =>
      _queue.isEmpty ? null : await _mayRun(_queue.first.track);

  /// Gives up on what is still to come of the album or playlist [id]; the
  /// songs that are here stay.
  void stopList(String id) {
    final me = _viewer();
    final songs = listOf(id)?.songs.toSet() ?? const <String>{};
    _dropJobs((j) => j.owner == me && songs.contains(j.track.videoId));
    if (!songs.any(_mine)) {
      _lists.removeWhere((l) => l.owner == me && l.id == id);
    }
    _changed();
  }

  /// Gives up on what is still to come.
  void cancelWaiting() {
    _dropJobs((_) => true);
    _paused = false;
    // An album whose songs never came is no album here.
    _lists.removeWhere((l) => !l.songs.any(_songs.containsKey));
    _changed();
  }

  /// Another profile: its own songs.
  void viewerChanged() => notifyListeners();

  void _dropJobs(bool Function(_Job j) which) {
    _queue.removeWhere(which);
    final current = _current;
    if (current != null && !_queue.contains(current)) {
      unawaited(_port.cancel());
    }
  }

  Future<void> _disown(String id, String owner) async {
    final song = _songs[id];
    if (song == null || !song.owners.containsKey(owner)) return;
    final left = {...song.owners}..remove(owner);
    if (left.isNotEmpty) {
      _songs[id] = song.withOwners(left);
      return;
    }
    _songs.remove(id);
    _doubted.remove(id);
    final name = MusicSongFiles.songName(id);
    await _delete('$name.m3u8');
    await _delete('$name.aac');
    final art = song.track.thumbnail;
    if (art == null) return;
    final cover = MusicSongFiles.coverName(art);
    final used = _songs.values.any((s) {
      final t = s.track.thumbnail;
      return t != null && MusicSongFiles.coverName(t) == cover;
    });
    if (!used && _covers.remove(cover) != null) await _delete('covers/$cover');
  }

  Future<void> _delete(String name) async {
    try {
      await File('$_folder/$name').delete();
    } on FileSystemException {
      // Gone already.
    }
  }

  void _changed() {
    unawaited(_save());
    notifyListeners();
    _start();
  }

  void _start() {
    if (_readOnly || _disposed || !_ready.isCompleted) return;
    if (_running) {
      _again = true;
      return;
    }
    unawaited(_run());
  }

  Future<void> _run() async {
    _running = true;
    do {
      _again = false;
      var shown = false;
      while (!_disposed && !_paused && _queue.isNotEmpty) {
        final wait = await _mayRun(_queue.first.track);
        if (_queue.isEmpty || _paused || _disposed) break;
        if (wait != _wait) {
          _wait = wait;
          if (wait != null) debugPrint('MusicDownloads: waiting (${wait.name})');
          notifyListeners();
        }
        if (wait != null) break;
        final job = _current = _queue.first;
        shown = true;
        await _port.show(
            title: tr('Downloading songs'),
            text: '${job.track.title} · ${_done + 1} / $batchTotal',
            done: _done,
            total: batchTotal);
        notifyListeners();
        final outcome = await _fetch(job);
        _current = null;
        await _settle(job, outcome);
        if (_disposed) break;
        notifyListeners();
        if (_queue.isNotEmpty && !_paused) await Future<void>.delayed(rest);
      }
      if (shown) await _port.hide();
    } while (_again && !_disposed);
    _running = false;
    if (_queue.isEmpty && !_disposed) _finished();
  }

  /// Null = now.
  Future<MusicKeepWait?> _mayRun(MusicTrack next) async {
    if (_retryAt?.isAfter(_now()) ?? false) return _laterWhy;
    _retryAt = null;
    final net = await _port.network();
    if (net != null) {
      if (!net.online && !net.wifi) return MusicKeepWait.offline;
      if (_wifiOnly && !net.wifi) return MusicKeepWait.wifi;
    }
    if (_limitMb > 0 && usedBytes + estimate([next]) > _limitMb * 1000 * 1000) {
      return MusicKeepWait.full;
    }
    final free = await _port.free();
    if (free >= 0 && free < keepFree) return MusicKeepWait.space;
    return null;
  }

  Future<_Outcome> _fetch(_Job job) async {
    final track = job.track;
    final id = track.videoId;
    if (_songs[id] case final here?) {
      _own(here, job);
      return _Outcome.done;
    }
    try {
      final audio = await _resolve(id);
      if (_paused || !_queue.contains(job)) return _Outcome.cancelled;
      if (audio == null) {
        if (_refused()) return _Outcome.refused;
        _forget(id);
        return _Outcome.failed;
      }
      final art = track.thumbnailAt(544);
      final bytes = await _port.save(
          name: MusicSongFiles.songName(id),
          playlist: audio.playlistFor(saver: _saver()),
          art: art);
      if (art != null) {
        final cover = MusicSongFiles.coverName(art);
        final file = File('$_folder/covers/$cover');
        if (await file.exists()) _covers[cover] = await file.length();
      }
      final song = MusicKeptSong(
          track: track.withDuration(audio.duration),
          bytes: bytes,
          gainDb: audio.gainDb,
          at: job.at,
          owners: const {});
      if (!_queue.contains(job)) {
        // Taken off the list while its last piece came.
        if (!_songs.containsKey(id)) {
          _songs[id] = song.withOwners({job.owner: job.direct});
          await _disown(id, job.owner);
        }
        return _Outcome.cancelled;
      }
      _doubted.remove(id);
      _own(song, job);
      return _Outcome.done;
    } on MusicSaveFailed catch (e) {
      if (e.code != 'cancelled') debugPrint('MusicDownloads: $id: $e');
      if (e.code == 'http') _forget(id);
      return switch (e.code) {
        'cancelled' => _Outcome.cancelled,
        'unsupported' => _Outcome.never,
        _ => _Outcome.failed,
      };
    } catch (e) {
      debugPrint('MusicDownloads: $id: ${e.runtimeType}');
      return _Outcome.failed;
    }
  }

  void _own(MusicKeptSong song, _Job job) {
    final id = song.track.videoId;
    final owners = {...song.owners};
    // Every profile that waits for it.
    for (final j in [job, ..._queue]) {
      if (j.track.videoId != id) continue;
      owners[j.owner] = j.direct || (owners[j.owner] ?? false);
    }
    _songs[id] = song.withOwners(owners);
  }

  Future<void> _settle(_Job job, _Outcome outcome) async {
    switch (outcome) {
      case _Outcome.done:
        final before = _queue.length;
        _queue.removeWhere((j) => j.track.videoId == job.track.videoId);
        _done += before - _queue.length;
        _failedInRow = _pauses = 0;
      case _Outcome.cancelled:
        break;
      case _Outcome.never:
        _giveUp(job);
      case _Outcome.refused:
        _tryLater(MusicKeepWait.refused);
      case _Outcome.failed:
        final net = await _port.network();
        if (net != null && !net.online) {
          // Not the song's fault. A Wi-Fi without internet: later.
          if (net.wifi) _tryLater(MusicKeepWait.offline);
          break;
        }
        job.tries++;
        _failedInRow++;
        if (job.tries >= _maxTries) {
          _giveUp(job);
        } else if (_queue.remove(job)) {
          _queue.add(job);
        }
        if (_failedInRow >= _maxFailedInRow && _queue.isNotEmpty) {
          _tryLater(MusicKeepWait.refused);
        }
    }
    await _save();
  }

  void _giveUp(_Job job) {
    if (_queue.remove(job)) _gaveUp++;
  }

  /// Refused, or several failures in a row: 10 minutes, then longer.
  void _tryLater(MusicKeepWait why) {
    final minutes = const [10, 20, 40, 60][math.min(_pauses++, 3)];
    _failedInRow = 0;
    _laterWhy = why;
    _retryAt = _now().add(Duration(minutes: minutes));
    _retry?.cancel();
    _retry = Timer(Duration(minutes: minutes, seconds: 1), _start);
  }

  void _finished() {
    _failedInRow = 0;
    if (_done == 0 && _gaveUp == 0) return;
    final done = _done, gaveUp = _gaveUp;
    _done = _gaveUp = 0;
    debugPrint('MusicDownloads: finished, $done here, $gaveUp not');
    final lines = [
      if (done > 0)
        trPlural(done, '{n} song downloaded', '{n} songs downloaded'),
      if (gaveUp > 0)
        trPlural(gaveUp, "{n} song couldn't be downloaded",
            "{n} songs couldn't be downloaded"),
    ];
    MusicPlayer.notice?.call('${lines.join('. ')}.');
    notifyListeners();
  }

  // --- The file beside the songs ---------------------------------------------

  /// Reads what is kept, then carries on with what was still to come.
  /// [readOnly]: V-Musik's own Dart in the car (`musicCarMain`): it plays
  /// them, the app keeps them.
  Future<void> load({bool readOnly = false}) async {
    _readOnly = readOnly;
    try {
      _folder = await _port.folder();
      final file = File('$_folder/index.json');
      Object? json;
      if (await file.exists()) {
        try {
          json = jsonDecode(await file.readAsString());
        } on FormatException {
          debugPrint('MusicDownloads: the list is damaged, starting over');
        }
      }
      if (json is Map) await _read(json);
      if (!readOnly) await _sweep();
      if (_songs.isNotEmpty || _queue.isNotEmpty) {
        debugPrint('MusicDownloads: ${_songs.length} songs, '
            '${usedBytes ~/ 1000000} MB, ${_queue.length} to come');
      }
    } catch (e) {
      debugPrint('MusicDownloads: not read (${e.runtimeType})');
      // Nothing is written over what couldn't be read.
      _readOnly = true;
    }
    _port.listen(onNetwork: _networkChanged, onStop: pause);
    if (!_ready.isCompleted) _ready.complete();
    notifyListeners();
    _start();
  }

  /// The songs' folder, `covers/` included: each file with its name.
  Stream<({File file, String name, bool cover})> _files() async* {
    await for (final f in Directory(_folder).list(recursive: true)) {
      if (f is! File) continue;
      final path = f.path.replaceAll(r'\', '/');
      yield (
        file: f,
        name: path.substring(path.lastIndexOf('/') + 1),
        cover: path.contains('/covers/'),
      );
    }
  }

  Future<void> _read(Map json) async {
    final here = <String>{};
    await for (final f in _files()) {
      if (f.cover) {
        _covers[f.name] = await f.file.length();
      } else {
        here.add(f.name);
      }
    }
    for (final raw in (json['songs'] as List?) ?? const []) {
      final song = MusicKeptSong.fromJson(raw);
      if (song == null || song.owners.isEmpty) continue;
      final name = MusicSongFiles.songName(song.track.videoId);
      if (!here.contains('$name.aac') || !here.contains('$name.m3u8')) continue;
      _songs[song.track.videoId] = song;
    }
    _lists = [
      for (final raw in (json['lists'] as List?) ?? const [])
        if (MusicKeptList.fromJson(raw) case final list?) list
    ];
    _queue.addAll([
      for (final raw in (json['queue'] as List?) ?? const [])
        if (_Job.fromJson(raw) case final job?) job
    ]);
    final settings = json['settings'];
    if (settings is Map) {
      _wifiOnly = settings['wifi'] != false;
      final limit = settings['limit'];
      if (limit is int && limits.contains(limit)) _limitMb = limit;
    }
    _paused = json['paused'] == true;
  }

  /// Files no kept song owns: half a song from a closed app, a removed one.
  Future<void> _sweep() async {
    final names = {
      'index.json',
      'index.json.part',
      for (final id in _songs.keys) ...[
        '${MusicSongFiles.songName(id)}.aac',
        '${MusicSongFiles.songName(id)}.m3u8',
      ],
    };
    final covers = {
      for (final s in _songs.values)
        if (s.track.thumbnail case final t?) MusicSongFiles.coverName(t)
    };
    try {
      await for (final f in _files()) {
        if ((f.cover ? covers : names).contains(f.name)) continue;
        if (f.cover) _covers.remove(f.name);
        await _delete(f.cover ? 'covers/${f.name}' : f.name);
      }
    } on FileSystemException catch (e) {
      debugPrint(
          'MusicDownloads: leftovers not looked for (${e.osError?.errorCode})');
    }
  }

  void _networkChanged(MusicNetwork now) {
    // Off the Wi-Fi in the middle of a song: it starts again on the next.
    if (_current != null && _wifiOnly && !now.wifi) unawaited(_port.cancel());
    final back = now.online && _wasOnline == false;
    _wasOnline = now.online;
    if (back && _laterWhy == MusicKeepWait.offline) _retryAt = null;
    if (_queue.isNotEmpty) _start();
  }

  Future<void>? _saving;
  bool _saveAgain = false;

  /// Whole or not at all: written beside the old one, then put in its place.
  Future<void> _save() {
    if (_readOnly || _folder.isEmpty) return Future.value();
    if (_saving case final saving?) {
      _saveAgain = true;
      return saving;
    }
    return _saving = () async {
      do {
        _saveAgain = false;
        final text = jsonEncode({
          'v': 1,
          'settings': {'wifi': _wifiOnly, 'limit': _limitMb},
          if (_paused) 'paused': true,
          'songs': [for (final s in _songs.values) s.toJson()],
          'lists': [for (final l in _lists) l.toJson()],
          'queue': [for (final j in _queue) j.toJson()],
        });
        try {
          final part = File('$_folder/index.json.part');
          await part.writeAsString(text, flush: true);
          await part.rename('$_folder/index.json');
        } on FileSystemException catch (e) {
          debugPrint(
              'MusicDownloads: list not saved (${e.osError?.errorCode})');
        }
      } while (_saveAgain);
      _saving = null;
    }();
  }

  /// Nothing under way any more.
  @visibleForTesting
  Future<void> debugSettled() async {
    while (_running || _saving != null) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _retry?.cancel();
    super.dispose();
  }
}
