// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

/// Settings > Appearance > Theme > Theme brightness (owner, 2026-12-26: "the
/// deep blue looks nice on TV A but looks too light on TV B and I'd like it
/// darker there"). How light this device draws a look's ground, in percent of
/// how it was made: 100 = as made, less = darker, more = lighter.
///
/// Kept on the device, never per profile, synced or transferred: it is about
/// this screen. Each ground keeps its own, by its key ('vesper.blue',
/// 'filament.midnight', 'dunes.night_tan', 'frost'): what is right for one
/// is not for another.
///
/// Only the ground follows (and what is filled with its colour: the glass,
/// the guide's blocks, the pill). Text, focus, the accent and the sand stay.
/// The grounds' own colours are read through [on], their pictures through
/// [filter], so whatever draws a ground follows by itself. What keeps
/// something made from one compares or keys by [percentOf] / [version].
library;

import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/painting.dart';

abstract final class ThemeLight {
  static const min = 10, max = 150, step = 10, asMade = 100;

  /// The slider's stops.
  static final stops = [
    for (var p = min; p <= max; p += step) p,
  ];

  /// Frost's key: it has one ground, in the viewer's colours.
  static const frost = 'frost';

  static Map<String, int> _percent = const {};

  /// Goes up with every change: for an inherited scope over a ground.
  static int get version => _version;
  static int _version = 0;

  static int percentOf(String key) =>
      _percent.isEmpty ? asMade : _percent[key] ?? asMade;

  /// [percent] for the ground [key], on the nearest stop. Gives what to save
  /// (null = every ground as made). Through `AppPreferences.setThemeLight`.
  static String? set(String key, int percent) {
    final p = ((percent / step).round() * step).clamp(min, max);
    _percent = {
      for (final e in _percent.entries)
        if (e.key != key) e.key: e.value,
      if (p != asMade) key: p,
    };
    _version++;
    return _percent.isEmpty ? null : jsonEncode(_percent);
  }

  /// What [set] gave; anything else = as made.
  static void load(String? json) {
    final read = <String, int>{};
    try {
      if (jsonDecode(json ?? '{}') case final Map<String, Object?> saved) {
        for (final e in saved.entries) {
          if (e.value case final num p when p >= min && p <= max) {
            read[e.key] = p.round();
          }
        }
      }
    } catch (_) {
      // Not ours: as made.
    }
    _percent = read;
    _version++;
  }

  /// A ground's colour as this device draws it: every channel by the same
  /// factor, so the hue stays.
  static Color on(String key, Color made) {
    final p = percentOf(key);
    if (p == asMade) return made;
    double by(double channel) => math.min(1.0, channel * p / 100);
    return Color.from(
        alpha: made.a, red: by(made.r), green: by(made.g), blue: by(made.b));
  }

  /// The same for a ground that is a picture, with [dim] of black over it:
  /// a colour and how to blend it as the picture is drawn (no layer of its
  /// own). Null = the picture as it is.
  static ({Color color, BlendMode mode})? filter(String key,
      {double dim = 0}) {
    final f = percentOf(key) / 100 * (1 - dim);
    if ((f - 1).abs() < 0.001) return null;
    if (f < 1) {
      return (
        color: const Color(0xFF000000).withValues(alpha: 1 - f),
        mode: BlendMode.srcATop
      );
    }
    // Dodge divides by 1 - the colour: times f.
    final v = 1 - 1 / f;
    return (
      color: Color.from(alpha: 1, red: v, green: v, blue: v),
      mode: BlendMode.colorDodge
    );
  }
}
