// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:convert';

/// What one theme (Settings > Appearance > Theme) keeps for itself. Owner,
/// 2026-12-29: "If I use vesper theme in deep blue with gold accent BUT
/// filament in black with eclipse. If I switch between the two I shouldn't
/// have to change the accent."
///
/// The theme in use has its values in their usual keys; these are the ones
/// the others had when they were left (`AppPreferences.setTheme`).
class ThemeOwn {
  const ThemeOwn(
      {this.shade = '',
      required this.palette,
      required this.quiet,
      required this.lines});

  /// `AppPreferences.lookVersion`; '' = a theme without shades.
  final String shade;

  /// Theme color: a `CyberpunkPalette` id.
  final String palette;

  /// Focus style Quiet.
  final bool quiet;

  /// Column lines, as `AppPreferences.columnLines`.
  final String lines;

  Map<String, dynamic> _toJson() => {
        if (shade.isNotEmpty) 'shade': shade,
        'palette': palette,
        'quiet': quiet,
        'lines': lines,
      };

  static ThemeOwn? _of(Object? json) => switch (json) {
        {
          'palette': final String palette,
          'quiet': final bool quiet,
          'lines': final String lines,
        } =>
          ThemeOwn(
              shade: json['shade'] is String ? json['shade'] as String : '',
              palette: palette,
              quiet: quiet,
              lines: lines),
        _ => null,
      };

  /// By theme id (`AppPreferences.themeId`); anything unreadable is left out.
  static Map<String, ThemeOwn> decode(String? raw) {
    if (raw == null) return {};
    try {
      final json = jsonDecode(raw);
      if (json is! Map) return {};
      return {
        for (final e in json.entries)
          if (_of(e.value) case final own?) '${e.key}': own,
      };
    } on FormatException {
      return {};
    }
  }

  static String encode(Map<String, ThemeOwn> all) =>
      jsonEncode({for (final e in all.entries) e.key: e.value._toJson()});
}
