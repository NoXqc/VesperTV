// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'storage_service.dart';
import 'watch_providers.dart';

/// The streaming services' logos in the viewer's country, for the own
/// Movies / TV Shows groups' icons (`GroupIcon`). TMDB's provider list, read
/// with the viewer's own key and kept on this device for 30 days; the
/// pictures themselves need no key.
class StreamingLogos extends ChangeNotifier {
  StreamingLogos(
      {required this.storage, required this.providers, DateTime Function()? now})
      : _now = now ?? DateTime.now;

  /// The app's (main.dart); null in tests that don't set one.
  static StreamingLogos? instance;

  final StorageService storage;
  final WatchProviders providers;
  final DateTime Function() _now;

  static const keepFor = Duration(days: 30);
  static const retryAfter = Duration(minutes: 10);

  List<ServiceLogo> _logos = const [];
  Map<String, String> _byName = const {};
  bool _read = false;
  DateTime? _at;
  DateTime? _triedAt;
  String? _country;
  Future<void>? _loading;

  /// Most popular first (TMDB's order), one per service.
  List<ServiceLogo> get all => _logos;

  bool get hasKey => providers.hasKey;
  bool get loading => _loading != null;

  /// The logo file of service [name] ("Netflix", "Disney Plus"), or null.
  String? pathOf(String name) =>
      _byName[StreamingBrands.fold(StreamingBrands.brand(name))];

  void _use(List<ServiceLogo> logos) {
    _logos = logos;
    _byName = {
      for (final l in logos.reversed) StreamingBrands.fold(l.name): l.path
    };
  }

  void _readSaved() {
    if (_read) return;
    _read = true;
    try {
      final d = jsonDecode(storage.getStreamingLogos() ?? 'null');
      if (d is! Map) return;
      _at = DateTime.fromMillisecondsSinceEpoch(d['at'] as int);
      _country = d['c'] as String?;
      _use([
        for (final l in d['l'] as List)
          (name: (l as List)[0] as String, path: l[1] as String)
      ]);
    } catch (e) {
      debugPrint('StreamingLogos: saved list unreadable ($e)');
      _at = null;
    }
  }

  /// The saved list, read again from TMDB when it is old, another country's
  /// or missing. Never throws; a failure is tried again after [retryAfter].
  Future<void> ensure() {
    _readSaved();
    final country = WatchProviders.country();
    final now = _now();
    final at = _at;
    if (at != null && _country == country && now.difference(at) < keepFor) {
      return Future.value();
    }
    if (!hasKey) return Future.value();
    final tried = _triedAt;
    if (_loading == null &&
        tried != null &&
        now.difference(tried) < retryAfter) {
      return Future.value();
    }
    return _loading ??= _load(country).whenComplete(() {
      _loading = null;
      notifyListeners();
    });
  }

  Future<void> _load(String country) async {
    _triedAt = _now();
    try {
      final logos = await providers.serviceLogos(country);
      if (logos.isEmpty) return;
      _use(logos);
      _at = _now();
      _country = country;
      await storage.setStreamingLogos(jsonEncode({
        'at': _at!.millisecondsSinceEpoch,
        'c': country,
        'l': [
          for (final l in logos) [l.name, l.path]
        ],
      }));
    } catch (e) {
      // Never the exception's own text: it can hold the request's address
      // with the viewer's key.
      debugPrint('StreamingLogos: list not read (${e.runtimeType})');
    }
  }
}
