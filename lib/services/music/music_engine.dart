// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';

import '../youtube_streams.dart';
import 'music_models.dart';

enum MusicRepeat { off, all, one }

/// What the player did: a song change, playing / paused, an error, a tick.
@immutable
class MusicEngineEvent {
  const MusicEngineEvent({
    required this.kind,
    this.index = -1,
    this.id,
    this.playing = false,
    this.playWhenReady = false,
    this.buffering = false,
    this.ended = false,
    this.position = Duration.zero,
    this.duration,
    this.error,
  });

  /// "song", "playing", "state", "tick", "error", "stopped", "open"...
  final String kind;
  final int index;
  final String? id;
  final bool playing;

  /// Playing or waiting to (buffering): the viewer pressed Play.
  final bool playWhenReady;
  final bool buffering;

  /// The queue ran out (repeat off).
  final bool ended;
  final Duration position;
  final Duration? duration;
  final String? error;

  static MusicEngineEvent fromAndroid(Map raw) {
    int? ms(Object? v) => v is num ? v.toInt() : null;
    final state = ms(raw['state']) ?? 1;
    final duration = ms(raw['durationMs']);
    return MusicEngineEvent(
      kind: '${raw['kind'] ?? 'state'}',
      index: ms(raw['index']) ?? -1,
      id: raw['id'] as String?,
      playing: raw['playing'] == true,
      playWhenReady: raw['playWhenReady'] == true,
      buffering: state == 2,
      ended: state == 4,
      position: Duration(milliseconds: math.max(0, ms(raw['positionMs']) ?? 0)),
      duration: duration == null || duration <= 0
          ? null
          : Duration(milliseconds: duration),
      error: raw['error'] as String?,
    );
  }
}

/// Plays V-Musik's queue: Android's media session (MusicService.kt) or mpv
/// on computers. [MusicPlayer] owns the queue; the engine mirrors it with
/// the same operations, so both keep the same indexes.
abstract class MusicEngine {
  Stream<MusicEngineEvent> get events;

  Future<void> setQueue(List<MusicTrack> songs, int index,
      {Duration position = Duration.zero, bool play = true});
  Future<void> insert(int index, List<MusicTrack> songs);

  /// Removes [from] (inclusive) to [to] (exclusive); never the playing song.
  Future<void> remove(int from, int to);
  Future<void> move(int from, int to);
  Future<void> skipTo(int index, {Duration position = Duration.zero});
  Future<void> play();
  Future<void> pause();
  Future<void> seek(Duration position);

  /// Opens the playing song again (its address asked again) after an error.
  Future<void> retry();
  Future<void> setRepeat(MusicRepeat mode);
  Future<void> setLevelling(bool on);

  /// Pause when the playing song ends (sleep timer: "End of this song").
  Future<void> setPauseAtEnd(bool on);
  Future<void> stop();
}

/// A song's sound for an engine: YouTube's audio-only HLS (all platforms).
typedef MusicResolver = Future<YouTubeAudioStream?> Function(String videoId);

/// Android: MusicService (a media session with its own ExoPlayer) through
/// `vespertv/music`. The service asks for each song's address when it opens
/// it ([MusicResolver]), on its loading thread.
class AndroidMusicEngine implements MusicEngine {
  AndroidMusicEngine({MusicResolver? resolve, MethodChannel? channel})
      : _resolve = resolve ?? YouTubeStreams.instance.resolveAudio,
        _channel = channel ?? const MethodChannel('vespertv/music') {
    _channel.setMethodCallHandler(_onCall);
  }

  final MusicResolver _resolve;
  final MethodChannel _channel;
  final _events = StreamController<MusicEngineEvent>.broadcast();

  @override
  Stream<MusicEngineEvent> get events => _events.stream;

  Future<Object?> _onCall(MethodCall call) async {
    switch (call.method) {
      case 'resolve':
        final id = '${call.arguments}';
        final audio = await _resolve(id);
        if (audio == null) return null;
        return {'url': audio.playlist.toString(), 'volume': audio.volume};
      case 'event':
        if (call.arguments is Map) {
          _events.add(MusicEngineEvent.fromAndroid(call.arguments as Map));
        }
        return null;
    }
    return null;
  }

  static Map<String, Object?> _song(MusicTrack t) => {
        'id': t.videoId,
        'title': t.title,
        'artist': t.artistLine,
        'album': t.album,
        'art': t.thumbnailAt(544),
      };

  Future<void> _call(String method, [Map<String, Object?>? args]) async {
    try {
      await _channel.invokeMethod<void>(method, args);
    } on PlatformException catch (e) {
      debugPrint('Music: $method failed: ${e.message}');
    } on MissingPluginException {
      debugPrint('Music: no player on this device ($method)');
    }
  }

  @override
  Future<void> setQueue(List<MusicTrack> songs, int index,
          {Duration position = Duration.zero, bool play = true}) =>
      _call('setQueue', {
        'songs': [for (final s in songs) _song(s)],
        'index': index,
        'positionMs': position.inMilliseconds,
        'play': play,
      });

  @override
  Future<void> insert(int index, List<MusicTrack> songs) => _call('insert', {
        'index': index,
        'songs': [for (final s in songs) _song(s)],
      });

  @override
  Future<void> remove(int from, int to) =>
      _call('remove', {'from': from, 'to': to});

  @override
  Future<void> move(int from, int to) =>
      _call('move', {'from': from, 'to': to});

  @override
  Future<void> skipTo(int index, {Duration position = Duration.zero}) =>
      _call('skipTo', {'index': index, 'positionMs': position.inMilliseconds});

  @override
  Future<void> play() => _call('play');

  @override
  Future<void> pause() => _call('pause');

  @override
  Future<void> seek(Duration position) =>
      _call('seek', {'positionMs': position.inMilliseconds});

  @override
  Future<void> retry() => _call('retry');

  @override
  Future<void> setRepeat(MusicRepeat mode) =>
      _call('repeat', {'mode': mode.name});

  @override
  Future<void> setLevelling(bool on) => _call('levelling', {'on': on});

  @override
  Future<void> setPauseAtEnd(bool on) => _call('pauseAtEnd', {'on': on});

  @override
  Future<void> stop() => _call('stop');
}

/// Computers: one mpv player (media_kit) for the songs, apart from the video
/// players. mpv plays one song at a time: this engine keeps the list and
/// opens the next one when a song ends (looked up ahead while it plays).
class MpvMusicEngine implements MusicEngine {
  MpvMusicEngine({MusicResolver? resolve})
      : _resolve = resolve ?? YouTubeStreams.instance.resolveAudio;

  final MusicResolver _resolve;
  final _events = StreamController<MusicEngineEvent>.broadcast();
  Player? _player;
  final _subs = <StreamSubscription<Object?>>[];
  var _songs = <MusicTrack>[];
  var _index = -1;
  var _repeat = MusicRepeat.off;
  var _levelling = true;
  var _pauseAtEnd = false;
  double _gain = 1;
  var _playWhenReady = false;
  var _ended = false;
  int _opening = 0;
  DateTime _lastTick = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  Stream<MusicEngineEvent> get events => _events.stream;

  Player get _mpv {
    final existing = _player;
    if (existing != null) return existing;
    final p =
        Player(configuration: const PlayerConfiguration(title: 'V-Musik'));
    _subs
      ..add(p.stream.playing.listen((_) => _emit('playing')))
      ..add(p.stream.buffering.listen((_) => _emit('state')))
      ..add(p.stream.completed.listen((done) {
        if (done) unawaited(_songEnded());
      }))
      ..add(p.stream.position.listen((_) {
        final now = DateTime.now();
        if (now.difference(_lastTick) < const Duration(seconds: 1)) return;
        _lastTick = now;
        _emit('tick');
      }))
      ..add(p.stream.error.listen((e) => _emit('error', error: e)));
    return _player = p;
  }

  void _emit(String kind, {String? error}) {
    final p = _player;
    _events.add(MusicEngineEvent(
      kind: kind,
      index: _index,
      id: _index >= 0 && _index < _songs.length ? _songs[_index].videoId : null,
      playing: p?.state.playing ?? false,
      playWhenReady: _playWhenReady,
      buffering: p?.state.buffering ?? false,
      ended: _ended,
      position: p?.state.position ?? Duration.zero,
      duration: (p?.state.duration ?? Duration.zero) > Duration.zero
          ? p!.state.duration
          : null,
      error: error,
    ));
  }

  Future<void> _open(int index,
      {Duration position = Duration.zero, bool play = true}) async {
    if (index < 0 || index >= _songs.length) return;
    final ticket = ++_opening;
    _index = index;
    _ended = false;
    _playWhenReady = play;
    _emit('song');
    final song = _songs[index];
    final audio = await _resolve(song.videoId);
    if (ticket != _opening) return;
    if (audio == null) {
      _emit('error', error: 'no address for ${song.videoId}');
      return;
    }
    _gain = audio.volume;
    final mpv = _mpv;
    await mpv.setVolume(100 * (_levelling ? _gain : 1));
    await mpv.open(
        Media(audio.playlist.toString(),
            start: position > Duration.zero ? position : null),
        play: play);
    _emit('state');
    // The next song's address while this one plays.
    if (index + 1 < _songs.length) {
      unawaited(_resolve(_songs[index + 1].videoId));
    }
  }

  Future<void> _songEnded() async {
    if (_pauseAtEnd) {
      // The next song waits, paused at its start (as ExoPlayer does).
      _pauseAtEnd = false;
      final next = _repeat == MusicRepeat.one
          ? _index
          : _index + 1 < _songs.length
              ? _index + 1
              : 0;
      await _open(next, play: false);
      return;
    }
    switch (_repeat) {
      case MusicRepeat.one:
        await _open(_index);
      case MusicRepeat.all:
        await _open(_index + 1 < _songs.length ? _index + 1 : 0);
      case MusicRepeat.off:
        if (_index + 1 < _songs.length) {
          await _open(_index + 1);
        } else {
          _ended = true;
          _playWhenReady = false;
          _emit('state');
        }
    }
  }

  @override
  Future<void> setQueue(List<MusicTrack> songs, int index,
      {Duration position = Duration.zero, bool play = true}) async {
    _songs = List.of(songs);
    await _open(index, position: position, play: play);
  }

  @override
  Future<void> insert(int index, List<MusicTrack> songs) async {
    final at = index.clamp(0, _songs.length);
    _songs.insertAll(at, songs);
    if (at <= _index) _index += songs.length;
  }

  @override
  Future<void> remove(int from, int to) async {
    final end = math.min(to, _songs.length);
    if (from >= end) return;
    _songs.removeRange(from, end);
    if (_index >= end) {
      _index -= end - from;
    } else if (_index >= from) {
      // The playing song itself: MusicPlayer never asks for that.
      _index = from.clamp(0, math.max(0, _songs.length - 1));
    }
  }

  @override
  Future<void> move(int from, int to) async {
    if (from < 0 || from >= _songs.length || to < 0 || to >= _songs.length) {
      return;
    }
    final song = _songs.removeAt(from);
    _songs.insert(to, song);
    if (_index == from) {
      _index = to;
    } else if (from < _index && to >= _index) {
      _index--;
    } else if (from > _index && to <= _index) {
      _index++;
    }
  }

  @override
  Future<void> skipTo(int index, {Duration position = Duration.zero}) =>
      _open(index, position: position);

  @override
  Future<void> play() async {
    _playWhenReady = true;
    if (_ended) return _open(_index);
    await _player?.play();
  }

  @override
  Future<void> pause() async {
    _playWhenReady = false;
    await _player?.pause();
  }

  @override
  Future<void> seek(Duration position) async => _player?.seek(position);

  @override
  Future<void> retry() =>
      _open(_index, position: _player?.state.position ?? Duration.zero);

  @override
  Future<void> setRepeat(MusicRepeat mode) async => _repeat = mode;

  @override
  Future<void> setPauseAtEnd(bool on) async => _pauseAtEnd = on;

  @override
  Future<void> setLevelling(bool on) async {
    _levelling = on;
    await _player?.setVolume(100 * (on ? _gain : 1));
  }

  @override
  Future<void> stop() async {
    _opening++;
    _playWhenReady = false;
    final p = _player;
    _player = null;
    for (final s in _subs) {
      await s.cancel();
    }
    _subs.clear();
    await p?.dispose();
    _events.add(const MusicEngineEvent(kind: 'stopped'));
  }
}
