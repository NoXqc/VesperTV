// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// A phone's screen brightness while the full-screen player shows (owner,
/// 2026-12-31: "add a brightness setting. Perhaps a slider that appears with
/// the tap options"). Channel `vespertv/brightness`: Android
/// PlayerBrightness.kt (VesperTV's own window only), iPhone / iPad
/// VesperBrightness in AppDelegate.swift (iOS has one brightness for the
/// whole phone: put back on leaving the app). Never asked on a TV box, a
/// computer or Apple TV.
///
/// The viewer's level ([level]) belongs to the player: leaving it
/// ([close]) gives the phone its own brightness back. The next channel or
/// movie opens with that level again for [keepFor], so zapping in the dark
/// doesn't light up the room; after that it is forgotten (yesterday
/// evening's level is no good on a sunny morning).
class ScreenBrightness extends ChangeNotifier {
  @visibleForTesting
  ScreenBrightness({this.now = DateTime.now}) {
    // One handler for the app's life.
    _channel.setMethodCallHandler(_onNative);
  }

  static final ScreenBrightness instance = ScreenBrightness();

  static const _channel = MethodChannel('vespertv/brightness');
  static const keepFor = Duration(hours: 1);

  final DateTime Function() now;

  int _players = 0;
  DateTime? _left;
  AppLifecycleListener? _lifecycle;

  /// The viewer's own level (0..1), null = the phone's.
  double? get level => _level;
  double? _level;

  /// What the slider shows; null = this device can't (nothing is drawn).
  double? get shown => _level ?? _phone;
  double? _phone;

  /// A full-screen player shows (its [PlayerBrightness] is on the page).
  void open() {
    if (++_players > 1) return;
    _lifecycle ??= AppLifecycleListener(
      onHide: () => _left = now(),
      onShow: () {
        if (_wasLong()) reset();
      },
    );
    if (_wasLong()) _level = null;
    if (_level case final level?) {
      _send(level);
    } else {
      unawaited(refresh());
    }
  }

  /// The player is gone. Another one opening in the same frame (the next
  /// title's page over this one) keeps the level without a flash.
  void close() {
    if (_players == 0 || --_players > 0) return;
    scheduleMicrotask(() {
      if (_players > 0) return;
      _lifecycle?.dispose();
      _lifecycle = null;
      _left = now();
      _release();
    });
  }

  /// Whether the player was last seen more than [keepFor] ago.
  bool _wasLong() {
    final left = _left;
    _left = null;
    return left != null && now().difference(left) >= keepFor;
  }

  /// The phone's own brightness, for where the slider starts.
  Future<void> refresh() async {
    if (_level != null) return;
    double? phone;
    try {
      phone = await _channel.invokeMethod<double>('get');
    } on MissingPluginException {
      phone = null;
    } on PlatformException catch (e) {
      debugPrint('ScreenBrightness: not read (${e.code})');
    }
    if (_level != null || phone == _phone) return;
    _phone = phone;
    notifyListeners();
  }

  void set(double level) {
    final next = level.clamp(0.0, 1.0);
    if (next == _level) return;
    _level = next;
    _send(next);
    notifyListeners();
  }

  /// Back to the phone's own brightness (automatic when it is).
  void reset() {
    if (_level == null) return;
    _level = null;
    _release();
    notifyListeners();
    unawaited(refresh());
  }

  /// One call at a time, the newest level next: a finger sends more levels
  /// than a window takes.
  double? _next;
  bool _busy = false;
  double? _sent;

  void _send(double level) {
    _next = level;
    if (!_busy) unawaited(_drain());
  }

  Future<void> _drain() async {
    _busy = true;
    while (_next != null) {
      final level = _next!;
      _next = null;
      if (_sent != null && (level - _sent!).abs() < 0.002) continue;
      _sent = level;
      await _call('set', {'level': level});
    }
    _busy = false;
  }

  void _release() {
    _next = null;
    if (_sent == null) return;
    _sent = null;
    unawaited(_call('release'));
  }

  Future<void> _call(String method, [Object? arguments]) async {
    try {
      await _channel.invokeMethod<void>(method, arguments);
    } on MissingPluginException {
      // Nothing to set here.
    } on PlatformException catch (e) {
      debugPrint('ScreenBrightness: $method failed (${e.code})');
    }
  }

  /// iPhone: the viewer moved the phone's own brightness (Control Centre)
  /// while VesperTV was behind it: theirs counts, ours is dropped.
  Future<void> _onNative(MethodCall call) async {
    if (call.method != 'changed') return;
    _level = null;
    _next = null;
    _sent = null;
    if (call.arguments case final num phone) _phone = phone.toDouble();
    notifyListeners();
  }
}
