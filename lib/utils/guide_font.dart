// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import 'subtitle_style.dart';

/// Settings > Appearance > Live TV > Guide text (Discord suggestion, 2026-12-26:
/// "change the guide font size ... a slider how the poster art is ... still
/// like to keep the normal view"; owner: "also add font style while at it").
///
/// The size, the typeface and bold of the channel names, programme titles
/// and hours in the Timeline guide, and of the Live guide's list. The rows
/// keep their height: a normal row holds two lines up to 160 %, a shorter one
/// goes down to one line ([fit]). The other writing (tabs, groups, the
/// preview's details) and Interface size are not touched; the two multiply.
///
/// [standard] is the guide as it was: [wear] gives every style back
/// untouched, so the looks (Dunes, Filament) keep their own typefaces.
@immutable
class GuideFont {
  const GuideFont(
      {this.percent = 100, this.font = '', this.bold = false});

  /// Text size in percent of the guide's own.
  final int percent;

  /// An id of [fonts]. Saved: never rename them.
  final String font;
  final bool bold;

  static const standard = GuideFont();
  static const minPercent = 80;
  static const maxPercent = 160;
  static const percentStep = 5;

  /// Every size the slider stops at.
  static final sizes = [
    for (var p = minPercent; p <= maxPercent; p += percentStep) p
  ];

  /// (id, untranslated name), the default first. Archivo and Jost are names.
  static const fonts = [
    ('', 'Default'),
    ('condensed', 'Condensed'),
    ('archivo', 'Archivo'),
    ('jost', 'Jost'),
    ('serif', 'Serif'),
    ('mono', 'Monospace'),
  ];

  bool get isStandard => this == standard;
  double get scale => percent / 100;

  /// [font]'s place in [fonts] (0 for one a newer app saved).
  int get fontIndex => math.max(0, fonts.indexWhere((f) => f.$1 == font));

  /// [font]'s untranslated name.
  String get fontName => fonts[fontIndex].$2;

  /// The typeface to ask for; null = the look's own.
  String? get family => switch (font) {
        'condensed' => 'RobotoCondensed',
        'archivo' => 'Archivo',
        'jost' => 'Jost',
        'mono' => 'VesperMono',
        'serif' =>
          const SubtitleStyle(font: 'serif').fontFamilyFor(defaultTargetPlatform),
        _ => null,
      };

  /// How much wider a digit is than in the default typeface (the box of the
  /// channel numbers).
  double get digitWidth => (font == 'mono' ? 1.2 : 1.0) * (bold ? 1.06 : 1.0);

  /// [style] in this font. [maxScale]: the most it may grow (the hours stand
  /// a fixed distance apart).
  TextStyle wear(TextStyle style, {double? maxScale}) {
    if (isStandard) return style;
    final grow = maxScale == null ? scale : math.min(scale, maxScale);
    final sized = style.copyWith(fontSize: (style.fontSize ?? 14) * grow);
    if (fontIndex == 0 && !bold) return sized;
    // The variable typefaces take their weight from the axis.
    var weight = (style.fontWeight ?? FontWeight.w400).value.toDouble();
    for (final v in style.fontVariations ?? const <FontVariation>[]) {
      if (v.axis == 'wght') weight = v.value;
    }
    if (bold) weight = math.max(weight, 700);
    return sized.copyWith(
      fontFamily: family,
      fontWeight: bold ? FontWeight.w700 : style.fontWeight,
      fontVariations: [FontVariation('wght', weight)],
    );
  }

  /// How a text of [fontSize] (drawn size) goes into [room] px of height:
  /// [maxLines] when they fit, a little tighter if need be, else fewer.
  /// `height` null = the usual line height ([natural]).
  static ({int lines, double? height}) fit(double fontSize, double room,
      {int maxLines = 2, double natural = 1.43}) {
    for (var lines = maxLines; lines > 1; lines--) {
      final height = room / (lines * fontSize);
      if (height >= natural) return (lines: lines, height: null);
      if (height >= _tightest) return (lines: lines, height: height);
    }
    final one = room / fontSize;
    return (lines: 1, height: one >= natural ? null : math.max(1.0, one));
  }

  /// Tighter than this, a "g" touches the line under it.
  static const _tightest = 1.15;

  GuideFont copyWith({int? percent, String? font, bool? bold}) => GuideFont(
        percent: _size(percent ?? this.percent),
        font: font ?? this.font,
        bold: bold ?? this.bold,
      );

  /// [value] on the slider: the nearest stop.
  static int _size(int value) =>
      ((value / percentStep).round() * percentStep)
          .clamp(minPercent, maxPercent);

  /// Stored as one small JSON object per profile; null / unreadable =
  /// [standard].
  static GuideFont decode(String? raw) {
    if (raw == null || raw.isEmpty) return standard;
    try {
      final map = jsonDecode(raw);
      if (map is! Map) return standard;
      final size = map['size'];
      final font = map['font'];
      return GuideFont(
        percent: size is int ? _size(size) : 100,
        font: font is String ? font : '',
        bold: map['bold'] == true,
      );
    } catch (_) {
      return standard;
    }
  }

  String encode() =>
      jsonEncode({'size': percent, 'font': font, 'bold': bold});

  @override
  bool operator ==(Object other) =>
      other is GuideFont &&
      other.percent == percent &&
      other.font == font &&
      other.bold == bold;

  @override
  int get hashCode => Object.hash(percent, font, bold);
}
