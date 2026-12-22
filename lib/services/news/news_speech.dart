// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/widgets.dart';

import '../storage_service.dart';
import '../vesper_ai/voice_input.dart';

/// News "Read it" (Kal-el23, Discord; owner 2026-12-16): a story read aloud
/// by the device's own text-to-speech (VoiceInput: Android's TextToSpeech,
/// AVSpeechSynthesizer on iPhone / Apple TV). One story at a time; it stops
/// on Stop, on leaving the page (or a page / player opening over it,
/// [NewsReadButton]), when the app leaves the screen and on a new Read it.
///
/// Android's TextToSpeech refuses text over getMaxSpeechInputLength (~4000
/// characters): the text goes as parts cut at sentence ends ([split]), queued
/// natively; Apple takes it whole. Send log `NewsSpeech:` lines, never the
/// story's words.
class NewsSpeech {
  NewsSpeech._();

  static final instance = NewsSpeech._();

  /// Under Android's limit (4000 on every engine seen), with room.
  static const maxPart = 3500;

  /// Smaller sentence-aligned chunks when reading a story aloud, so changing
  /// speed mid-story carries on from the part being read instead of the title.
  static const readPartMax = 350;

  /// Default reading speed (1x).
  static const double defaultRate = 1.0;

  /// Supported reading speeds (Settings > News > Reading speed, and the speed
  /// button beside Stop reading).
  static const List<double> speeds = [0.75, 1.0, 1.25, 1.5, 2.0, 3.0, 4.0];

  /// Formatted speed label: `"1x"`, `"0.75x"`, `"1.25x"`.
  static String speedLabel(double value) =>
      value == value.roundToDouble() ? '${value.round()}x' : '${value}x';

  /// Nearest supported value in [speeds], or [defaultRate].
  static double normalizeSpeed(double value) {
    for (final s in speeds) {
      if ((s - value).abs() < 0.01) return s;
    }
    return defaultRate;
  }

  /// Speed control is Android-only for now (iPhone / Apple TV ignore `rate`).
  static bool get supportsSpeed =>
      debugSupportsSpeed ?? (!kIsWeb && Platform.isAndroid);

  @visibleForTesting
  static bool? debugSupportsSpeed;

  /// Default for Settings > News > Keep reading in the background (phones).
  static const bool defaultBackground = true;

  /// Background reading with screen off / Home is Android phones only.
  static bool supportsBackground({required bool isTelevision}) {
    final override = debugSupportsBackground;
    if (override != null) return override && !isTelevision;
    return !kIsWeb && Platform.isAndroid && !isTelevision;
  }

  @visibleForTesting
  static bool? debugSupportsBackground;

  /// The key of the story being read now, or null.
  final ValueNotifier<String?> reading = ValueNotifier(null);

  /// Current reading speed (device-only, saved in [StorageService]).
  final ValueNotifier<double> rate = ValueNotifier(defaultRate);

  /// Keep reading with the screen off or after Home (Android phones only,
  /// device-only, on by default).
  final ValueNotifier<bool> background = ValueNotifier(defaultBackground);

  StorageService? _storage;
  bool _isTelevision = false;
  int _id = 0;
  List<String> _activeParts = const [];
  String? _activeLang;
  String? _activeTitle;
  String? _activeStopLabel;
  String? _activeChannelName;
  int _partBase = 0;
  int _currentPart = 0;
  AppLifecycleListener? _lifecycle;

  /// Whether reading should keep going when VesperTV leaves the screen.
  bool get canContinueInBackground =>
      supportsBackground(isTelevision: _isTelevision) && background.value;

  /// Tells [NewsSpeech] whether this device is a TV box (TV boxes always stop
  /// reading when VesperTV leaves the screen).
  void setTelevision(bool isTelevision) {
    _isTelevision = isTelevision;
  }

  /// Connects [storage] so the device's saved speed and background choice are
  /// loaded and updated.
  void attachStorage(StorageService? storage) {
    if (storage == null || identical(_storage, storage)) return;
    _storage = storage;
    rate.value = normalizeSpeed(storage.getNewsReadSpeed());
    background.value = storage.getNewsReadBackground();
  }

  /// Turns background reading on or off on this device.
  Future<void> setBackground(bool on, {StorageService? storage}) async {
    if (storage != null) _storage = storage;
    background.value = on;
    if (_storage != null) {
      await _storage!.setNewsReadBackground(on);
    }
  }

  /// Changes the reading speed, persists it on this device, and if a story is
  /// currently being read, continues from the part being spoken.
  Future<void> setRate(double next, {StorageService? storage}) async {
    final normalized = normalizeSpeed(next);
    if (storage != null) _storage = storage;
    final changed = (rate.value - normalized).abs() >= 0.001;
    rate.value = normalized;
    if (_storage != null) {
      await _storage!.setNewsReadSpeed(normalized);
    }
    if (!changed || reading.value == null) return;
    await _restartFromCurrentPart();
  }

  /// Where the device can read aloud.
  static bool get available => VoiceInput.speaks;

  /// [text] in parts of at most [max] characters, cut after a sentence end
  /// (., !, ?, …, a line break), else a word, else hard; trimmed, never empty.
  @visibleForTesting
  static List<String> split(String text, {int max = maxPart}) {
    final parts = <String>[];
    var rest = text.replaceAll(RegExp(r'[ \t]+'), ' ').trim();
    while (rest.isNotEmpty) {
      if (rest.length <= max) {
        parts.add(rest);
        break;
      }
      final window = rest.substring(0, max);
      var cut = -1;
      for (final m in RegExp(r'[.!?…]["»”’)\]]*\s|\n').allMatches(window)) {
        cut = m.end;
      }
      if (cut < max ~/ 3) {
        final space = window.lastIndexOf(' ');
        cut = space > max ~/ 3 ? space + 1 : max;
      }
      final part = rest.substring(0, cut).trim();
      if (part.isNotEmpty) parts.add(part);
      rest = rest.substring(cut).trim();
    }
    return parts;
  }

  /// The voice's language: the story's outlet's ([outletLang]), else its
  /// country's ([countryLang]); the app's own locale when it's that language
  /// ("fr" -> the app's "fr-CA"), else that two-letter code; nothing known =
  /// the app's ([VoiceInput.language]).
  static String languageFor(String? outletLang, String? countryLang) {
    final app = VoiceInput.language;
    String? pick(String? l) =>
        l == null || l.trim().isEmpty ? null : l.trim().toLowerCase();
    final lang = pick(outletLang) ?? pick(countryLang);
    if (lang == null) return app;
    final two = lang.split(RegExp('[-_]')).first;
    return app.toLowerCase().startsWith(two) ? app : lang;
  }

  /// Reads [text] aloud for story [key] (a running one stops first).
  Future<void> start(
    String key,
    String text, {
    required String lang,
    String? title,
    String? stopLabel,
    String? channelName,
  }) async {
    if (!available) return;
    if (reading.value != null) await stop('a new Read it');
    final parts = split(text, max: readPartMax);
    if (parts.isEmpty) return;
    final id = ++_id;
    _activeParts = parts;
    _activeLang = lang;
    _activeTitle = title;
    _activeStopLabel = stopLabel;
    _activeChannelName = channelName;
    _partBase = 0;
    _currentPart = 0;
    _attach();
    reading.value = key;
    final speed = rate.value;
    final bg = canContinueInBackground;
    debugPrint('NewsSpeech: start chars=${text.length} lang=$lang '
        'parts=${parts.length} rate=${speedLabel(speed)} bg=$bg');
    final ok = await VoiceInput.instance.speakNews(
      parts,
      lang: lang,
      id: id,
      rate: speed,
      background: bg,
      title: title,
      stopLabel: stopLabel,
      channelName: channelName,
    );
    if (!ok && _id == id) {
      reading.value = null;
      _clearActive();
      debugPrint('NewsSpeech: stopped (the device refused)');
    }
  }

  Future<void> _restartFromCurrentPart() async {
    final key = reading.value;
    final lang = _activeLang;
    if (key == null || lang == null || _activeParts.isEmpty) return;
    final from = _currentPart.clamp(0, _activeParts.length - 1);
    final remaining = _activeParts.sublist(from);
    _partBase = from;
    final id = ++_id;
    final speed = rate.value;
    final bg = canContinueInBackground;
    debugPrint('NewsSpeech: rate ${speedLabel(speed)} '
        'from part $from/${_activeParts.length}');
    final ok = await VoiceInput.instance.speakNews(
      remaining,
      lang: lang,
      id: id,
      rate: speed,
      background: bg,
      title: _activeTitle,
      stopLabel: _activeStopLabel,
      channelName: _activeChannelName,
    );
    if (!ok && _id == id) {
      reading.value = null;
      _clearActive();
      debugPrint('NewsSpeech: stopped (the device refused)');
    }
  }

  /// Stops what is being read ([why] for the Send log).
  Future<void> stop(String why) async {
    if (reading.value == null) return;
    _id++;
    reading.value = null;
    _clearActive();
    debugPrint('NewsSpeech: stopped ($why)');
    await VoiceInput.instance.stopSpeaking();
  }

  void _clearActive() {
    _activeParts = const [];
    _activeLang = null;
    _activeTitle = null;
    _activeStopLabel = null;
    _activeChannelName = null;
    _partBase = 0;
    _currentPart = 0;
  }

  void _attach() {
    if (_lifecycle != null) return;
    VoiceInput.instance.onSpeech = _onSpeech;
    _lifecycle = AppLifecycleListener(onHide: _onAppHide);
  }

  void _onAppHide() {
    if (reading.value == null) return;
    if (canContinueInBackground) {
      debugPrint('NewsSpeech: app left, continuing in background');
      return;
    }
    unawaited(stop('app left'));
  }

  /// Native: `part news <id> <partIndex>`, `finished news <id>` /
  /// `cancelled news <id>`.
  void _onSpeech(Object? event) {
    final text = '${event ?? ''}';
    final part = RegExp(r'^part news (\d+) (\d+)').firstMatch(text);
    if (part != null) {
      if (int.parse(part[1]!) == _id && reading.value != null) {
        final idx = _partBase + int.parse(part[2]!);
        if (idx >= 0 && idx < _activeParts.length) {
          _currentPart = idx;
        }
      }
      return;
    }
    final m = RegExp(r'^(finished|cancelled) news (\d+)').firstMatch(text);
    if (m == null || int.parse(m[2]!) != _id || reading.value == null) return;
    reading.value = null;
    _clearActive();
    debugPrint(m[1] == 'finished'
        ? 'NewsSpeech: done'
        : 'NewsSpeech: stopped (cut by the device)');
  }

  @visibleForTesting
  void debugSpeech(Object? event) => _onSpeech(event);

  @visibleForTesting
  void debugAppHide() => _onAppHide();

  @visibleForTesting
  int get debugId => _id;

  @visibleForTesting
  void debugReset() {
    _storage = null;
    _isTelevision = false;
    rate.value = defaultRate;
    background.value = defaultBackground;
    debugSupportsSpeed = null;
    debugSupportsBackground = null;
    _clearActive();
  }
}
