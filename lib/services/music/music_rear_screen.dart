// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../l10n/l10n.dart';
import '../auto_start.dart';
import '../storage_service.dart';
import 'music_lyrics.dart';
import 'music_models.dart';
import 'music_player.dart';

/// What "Send to rear screen" came to.
enum MusicRearResult { shown, noSong, refused }

/// V-Musik on the small screen on the back of a Xiaomi (owner, 2026-12-25).
///
/// The page is Android's own (RearMusicActivity.kt) and plays through the
/// music service, so it works with the phone locked; this only holds the
/// switches (V-Musik settings > Rear screen: off until turned on, this
/// phone's own), sends the song there from V-Musik's player ([send], also
/// with the switch off) and sends the playing song's timed lyrics while the
/// page shows. Nothing is looked up otherwise.
class MusicRearScreen extends ChangeNotifier {
  MusicRearScreen({
    StorageService? Function()? storage,
    MusicPlayer? player,
    Future<MusicLyrics?> Function(MusicTrack song)? lyrics,
    bool? supported,
  })  : _storage = storage ?? (() => MusicPlayer.storageHook),
        _given = player,
        _lyricsFor = lyrics ?? MusicLyricsService.instance.lyricsFor,
        _supported = supported ?? Platform.isAndroid;

  /// Swapped by tests.
  static MusicRearScreen instance = MusicRearScreen();

  static const _channel = MethodChannel('vespertv/music_rear');

  final StorageService? Function() _storage;
  final MusicPlayer? _given;
  final Future<MusicLyrics?> Function(MusicTrack song) _lyricsFor;
  final bool _supported;

  MusicPlayer get _player => _given ?? MusicPlayer.instance;

  /// This phone has a rear screen.
  bool available = false;

  bool _on = false;
  bool get on => _on;

  /// Also when the phone is locked: the page leaves before the rear screen
  /// sleeps and comes back when it wakes. Off until turned on.
  bool _locked = false;
  bool get locked => _locked;

  /// ... and lit again by itself after the power button, while music plays.
  /// Only with [locked].
  bool _lit = false;
  bool get lit => _lit;

  /// The song is on the rear screen, or waits there for that screen to wake.
  bool _there = false;
  bool get there => _there;

  /// Android lets it come back only with Display over other apps, which
  /// VesperTV doesn't have yet ([checkAllowed]).
  bool needsPermission = false;

  /// Once, at the app's start: has this phone the screen, and the switch.
  Future<void> load() async {
    if (!_supported) return;
    // For the app's life: Android says on its own when the page shows.
    _channel.setMethodCallHandler(_onCall);
    available = await _ask<bool>('available') ?? false;
    if (!available) return;
    _on = _storage()?.getMusicRearScreen() ?? false;
    _locked = _storage()?.getMusicRearLocked() ?? false;
    _lit = _storage()?.getMusicRearLit() ?? false;
    debugPrint('RearScreen: this phone has one, V-Musik on it '
        '${_on ? 'on' : 'off'}${_locked ? ', locked too' : ''}'
        '${_locked && _lit ? ', lit' : ''}');
    if (_on) await _push();
    notifyListeners();
  }

  Future<void> setOn(bool value) async {
    if (_on == value) return;
    _on = value;
    notifyListeners();
    await _storage()?.setMusicRearScreen(value);
    await _push();
  }

  Future<void> setLocked(bool value) async {
    if (_locked == value) return;
    _locked = value;
    notifyListeners();
    await _storage()?.setMusicRearLocked(value);
    await _push();
    await checkAllowed();
  }

  Future<void> setLit(bool value) async {
    if (_lit == value) return;
    _lit = value;
    notifyListeners();
    await _storage()?.setMusicRearLit(value);
    await _push();
  }

  /// Looks again whether Android allows it: the viewer may come from its page.
  Future<void> checkAllowed() async {
    final needs =
        _locked && (await AutoStart.status())?.overlay == false && _locked;
    if (needs == needsPermission) return;
    needsPermission = needs;
    notifyListeners();
  }

  /// Opens the page now, also with the song paused or the switch off. It
  /// stays until taken back, swiped away, or ten minutes without music.
  Future<MusicRearResult> send() async {
    // With the switch off Android hasn't heard of the others yet.
    await _push();
    return switch (await _ask<String>('show')) {
      'shown' => MusicRearResult.shown,
      'noSong' => MusicRearResult.noSong,
      _ => MusicRearResult.refused,
    };
  }

  /// Off the rear screen again.
  Future<void> takeBack() => _ask<void>('hide');

  Future<void> _push() => _ask<void>('set', {
        'on': _on,
        'locked': _locked,
        'lit': _locked && _lit,
        'labels': {
          'play': tr('Play'),
          'pause': tr('Pause'),
          'next': tr('Next song'),
          'previous': tr('Previous song'),
        },
      });

  bool _visible = false;

  /// The song whose lyrics were asked for.
  String? _asked;

  Future<Object?> _onCall(MethodCall call) async {
    if (call.method == 'there') {
      final there = call.arguments == true;
      if (there != _there) {
        _there = there;
        notifyListeners();
      }
      return null;
    }
    if (call.method != 'visible') return null;
    final visible = call.arguments == true;
    if (visible == _visible) return null;
    _visible = visible;
    if (visible) {
      _player.addListener(_follow);
      _asked = null;
      _follow();
    } else {
      _player.removeListener(_follow);
    }
    return null;
  }

  void _follow() {
    final song = _player.current;
    if (!_visible || song == null || song.videoId == _asked) return;
    _asked = song.videoId;
    unawaited(_sendLyrics(song));
  }

  Future<void> _sendLyrics(MusicTrack song) async {
    MusicLyrics? found;
    try {
      found = await _lyricsFor(song);
    } catch (e) {
      debugPrint('RearScreen: no lyrics for ${song.videoId}: $e');
    }
    // The next song came meanwhile: its own are on their way.
    if (!_visible || _asked != song.videoId || found == null || !found.timed) {
      return;
    }
    await _ask<void>('lyrics', {
      'id': song.videoId,
      'at': [for (final l in found.lines) l.at.inMilliseconds],
      'text': [for (final l in found.lines) l.text],
    });
  }

  Future<T?> _ask<T>(String method, [Object? args]) async {
    try {
      return await _channel.invokeMethod<T>(method, args);
    } on PlatformException catch (e) {
      debugPrint('RearScreen: $method failed: ${e.message}');
    } on MissingPluginException {
      // V-Musik's own Dart (Android Auto, the app closed): no page there.
    }
    return null;
  }

  @override
  void dispose() {
    _player.removeListener(_follow);
    super.dispose();
  }
}
