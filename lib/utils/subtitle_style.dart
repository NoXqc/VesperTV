import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import 'refined_finish.dart';

/// Subtitle background, colour and font (a user via the owner, 2026-11-29:
/// "customize subtitles? Such as font or removing the black box"). Settings >
/// Playback > Audio & subtitles and the player's Subtitles menu > Subtitle
/// style; device-only like the size ([AppPreferences.subtitleScale]).
///
/// Text subtitles and closed captions on every player: Android's
/// `SubtitleOverlay` and media_kit's `SubtitleView` (computers, iPhone,
/// Apple TV). Picture subtitles (DVB, PGS, VobSub) are images and keep their
/// own look. The ids are saved: never rename them.
@immutable
class SubtitleStyle {
  const SubtitleStyle(
      {this.background = 'box', this.colour = 'white', this.font = ''});

  /// 'box' (the black box, as before), 'faded' (a lighter one), 'outline'
  /// (no box, a black edge round the letters), 'shadow' (no box, a soft
  /// shadow).
  final String background;

  /// 'white', 'yellow', 'aqua', 'green'.
  final String colour;

  /// '' (the app's font), 'serif', 'mono'.
  final String font;

  /// (id, untranslated name), the default first.
  static const backgrounds = [
    ('box', 'Black box'),
    ('faded', 'Faded box'),
    ('outline', 'Outline only'),
    ('shadow', 'Shadow only'),
  ];
  static const colours = [
    ('white', 'White'),
    ('yellow', 'Yellow'),
    ('aqua', 'Aqua'),
    ('green', 'Green'),
  ];
  static const fonts = [
    ('', 'Default'),
    ('serif', 'Serif'),
    ('mono', 'Monospace'),
  ];

  /// The untranslated name of [id] in [choices]; the default's when unknown
  /// (a value from a newer app).
  static String nameOf(List<(String, String)> choices, String id) =>
      (choices.where((c) => c.$1 == id).firstOrNull ?? choices.first).$2;

  /// "Outline only · Yellow · Serif" for the player's menu row.
  String get summary => [
        tr(nameOf(backgrounds, background)),
        tr(nameOf(colours, colour)),
        tr(nameOf(fonts, font)),
      ].join(' · ');

  Color get textColour => switch (colour) {
        'yellow' => const Color(0xFFFFE14D),
        'aqua' => const Color(0xFF7FEFFF),
        'green' => const Color(0xFF8CFF8C),
        _ => Colors.white,
      };

  /// The box behind the text; null = no box.
  Color? get boxColour => switch (background) {
        'faded' => Colors.black.withValues(alpha: 0.28),
        'outline' || 'shadow' => null,
        _ => Colors.black.withValues(alpha: 0.55),
      };

  /// What keeps the letters readable without a (full) box: an edge drawn as
  /// eight shadows round each letter, about 1/16 of the text size.
  List<Shadow> shadowsFor(double fontSize) {
    switch (background) {
      case 'outline':
        final w = (fontSize / 16).clamp(1.0, 3.0);
        return [
          for (final (dx, dy) in const [
            (-1.0, -1.0), (0.0, -1.0), (1.0, -1.0), (1.0, 0.0), //
            (1.0, 1.0), (0.0, 1.0), (-1.0, 1.0), (-1.0, 0.0),
          ])
            Shadow(
                color: Colors.black,
                offset: Offset(dx * w, dy * w),
                blurRadius: w / 2),
        ];
      case 'shadow':
        final w = (fontSize / 14).clamp(1.5, 4.0);
        return [
          Shadow(
              color: Colors.black.withValues(alpha: 0.9),
              offset: Offset(w, w),
              blurRadius: w * 1.5),
          Shadow(color: Colors.black.withValues(alpha: 0.6), blurRadius: w * 3),
        ];
      case 'faded':
        return [
          Shadow(
              color: Colors.black.withValues(alpha: 0.7),
              blurRadius: (fontSize / 10).clamp(1.5, 4.0)),
        ];
      default:
        return const [];
    }
  }

  /// A font every device has under that name; null = the app's own. Android
  /// and Linux know the generic names; Apple and Windows need a real one.
  String? fontFamilyFor(TargetPlatform platform) {
    final generic = platform == TargetPlatform.android ||
        platform == TargetPlatform.linux ||
        platform == TargetPlatform.fuchsia;
    return switch (font) {
      'serif' => generic ? 'serif' : 'Georgia',
      'mono' => generic
          ? 'monospace'
          : platform == TargetPlatform.windows
              ? 'Consolas'
              : 'Menlo',
      _ => null,
    };
  }

  /// [base] in this style (colour, font, the edge or shadow). The box is the
  /// caller's: a decoration round the text (Android) or
  /// [TextStyle.backgroundColor] ([mediaKit]).
  TextStyle apply(TextStyle base, {TargetPlatform? platform}) => base.copyWith(
        color: textColour,
        fontFamily: fontFamilyFor(platform ?? defaultTargetPlatform),
        // Apple TV: the edge / shadow drawn sharp (GlassBlur).
        shadows: GlassBlur.shadows(shadowsFor(base.fontSize ?? 24)),
      );

  /// media_kit's `SubtitleView` style: its default (32 px, white on
  /// 0xaa000000 behind each line) in this style.
  TextStyle mediaKit({TargetPlatform? platform}) => apply(
        TextStyle(
          height: 1.4,
          fontSize: 32.0,
          letterSpacing: 0.0,
          wordSpacing: 0.0,
          fontWeight: font == '' ? FontWeight.normal : FontWeight.w500,
          backgroundColor: switch (background) {
            'faded' => const Color(0x48000000),
            'outline' || 'shadow' => Colors.transparent,
            _ => const Color(0xaa000000),
          },
        ),
        platform: platform,
      );

  @override
  bool operator ==(Object other) =>
      other is SubtitleStyle &&
      other.background == background &&
      other.colour == colour &&
      other.font == font;

  @override
  int get hashCode => Object.hash(background, colour, font);
}

/// How high subtitles sit (GitHub #52: "a big TV and the subtitles by
/// default sit way too up high"). Same places as the size and the style;
/// device-only. Text subtitles and closed captions on every player, and
/// Android's picture subtitles too (`SubtitleOverlay` draws them); mpv draws
/// its own pictures where the video has them. The ids are saved: never
/// rename them.
abstract final class SubtitlePosition {
  static const normal = 'normal';

  /// (id, untranslated name), from the bottom up.
  static const choices = [
    ('lowest', 'At the very bottom'),
    ('low', 'A little lower'),
    (normal, 'Normal'),
    ('high', 'Higher'),
    ('highest', 'Much higher'),
  ];

  /// The untranslated name of [id]; Normal when unknown.
  static String nameOf(String id) =>
      (choices.where((c) => c.$1 == id).firstOrNull ?? choices[2]).$2;

  /// How far above the bottom of a picture [height] high the subtitles sit;
  /// [base] is that player's Normal (each keeps the one it always had).
  static double bottomFor(String id,
          {required double base, required double height}) =>
      switch (id) {
        'lowest' => 6,
        'low' => base / 2,
        'high' => base + height * 0.1,
        'highest' => base + height * 0.2,
        _ => base,
      };

  /// media_kit's `SubtitleView` padding: its own, at this height. The view
  /// reads it once: give it a key with the position.
  static EdgeInsets mediaKit(String id, {required double height}) =>
      EdgeInsets.fromLTRB(16, 0, 16, bottomFor(id, base: 24, height: height));
}
