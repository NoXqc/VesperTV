import 'package:flutter/material.dart';

/// The app's one gold: Dark / Gold, Filament's light,
/// the Vesper theme's stars, the gold tags, stars, ticks and frames.
/// Owner, 2026-12-23: "match the others themes gold accent with the
/// filaments gold ... Oxblood and Black looks golder while the other looks
/// more yellow ... The whole gold accent in general". Before: C9A355 (Dark /
/// Gold, tan on a TV), F0C75E, F2C45A, E9C46A, D4AF37 and Material's amber.
/// The logo, the splash and the website keep the logo's own golds; warnings
/// keep their amber.
const vesperGold = Color(0xFFFFA938);

/// Platinum's saved id. Ivory took its place (owner, 2026-12-29); this is still
/// what an install from before Dark / Gold was the first look has when it
/// never picked a colour (`AppPreferences._paletteOf` reads it).
const platinumId = 'minimal';

/// The light behind what the remote is on, for a palette that has one
/// (`utils/eclipse_glow.dart`): the ring, its bright spot, the halo next to
/// the box and further out.
class RimLight {
  const RimLight(
      {required this.ring,
      required this.spot,
      required this.near,
      required this.far,
      this.sheen});

  final Color ring, spot, near, far;

  /// The shade on both sides of the bright spot, for a ring as bright as the
  /// spot itself (Ivory: silver on white, like light on polished metal).
  final Color? sheen;

  @override
  bool operator ==(Object other) =>
      other is RimLight &&
      other.ring == ring &&
      other.spot == spot &&
      other.near == near &&
      other.far == far &&
      other.sheen == sheen;

  @override
  int get hashCode => Object.hash(ring, spot, near, far, sheen);
}

/// A curated duo-tone accent pair for the TV UI — deliberately two distinct
/// hues (primary + secondary) rather than Material's single-seed tonal
/// ramp, which can't represent "purple *and* magenta" as two intentional
/// accents at once.
class CyberpunkPalette {
  const CyberpunkPalette({
    required this.id,
    required this.label,
    required this.primary,
    required this.secondary,
    this.highlight,
    this.trueBlack = false,
    this.vivid = false,
    this.surface,
    this.rimLight,
  });

  /// Eclipse and Ivory: what the remote is on is lit from behind (a ring of
  /// light and a halo, `utils/eclipse_glow.dart`) instead of the accent
  /// sheen. Null for every other palette.
  final RimLight? rimLight;

  /// A seeded duo-tone palette (gradient background like Neon Purple) whose
  /// [primary] is used as-is instead of `ColorScheme.fromSeed`'s tone — the
  /// seeded tone of a neon green is a soft mint. Dark text sits on it.
  final bool vivid;

  /// A hand-built scheme on these surfaces (Graphite: charcoal), like
  /// [trueBlack] on black: the accent stays as given, nothing seeded.
  final Color? surface;

  /// Its colours as a swatch.
  List<Color> get swatch => [primary, secondary];

  /// Stored in prefs — stable even if [label] wording changes later.
  final String id;
  final String label;

  /// Focus border/gradient/text accent, and the wordmark's first colour.
  final Color primary;

  /// Gradient partner, badges, secondary glow — and, for a [highlight]
  /// palette (currently only Habs), the dedicated icon/symbol-glyph
  /// accent (`ColorScheme.tertiary`), kept deliberately distinct from
  /// [primary] so icons read as the palette's *other* brand color while
  /// the border/gradient/text stays on [primary] — confirmed directly:
  /// "the symbols and logos blue."
  final Color secondary;

  /// Optional third color for palettes that need one — always the middle
  /// stop of the wordmark and swatch gradients. Habs uses white here so
  /// the wordmark itself is red, white and blue — but, unlike an earlier
  /// version of this palette, [highlight] no longer replaces the theme's
  /// own `ColorScheme.primary`/`.tertiary` (the focus border/gradient/
  /// text every screen reads): that made the gradient-sheen focus
  /// treatment blend toward white instead of Habs' actual red, and read
  /// as "a lot of white" generally. [primary] now drives the focus
  /// border/gradient/text directly for every palette, [highlight] stays
  /// purely the wordmark/swatch decoration. Null for every palette that
  /// doesn't need a third color.
  final Color? highlight;

  /// True for palettes whose own accent needs to survive untouched — a
  /// saturated metallic color (gold) gets muted toward olive by
  /// `ColorScheme.fromSeed`'s HCT tonal derivation in dark mode, so its
  /// scheme is built by hand (see [buildPaletteColorScheme]). Also
  /// swaps the duo-tone gradient background ([SettingsGradientBackground])
  /// for flat OLED black instead of a heavy accent-to-black wash.
  /// [highlight] stays the wordmark's for these palettes
  /// (gold has no second brand color to diverge the icon accent toward —
  /// see [highlight]'s own doc comment) — confirmed directly on real
  /// hardware that a pale highlight painted as a wide solid fill (the
  /// selected tab, every simultaneous "now playing" guide badge) reads
  /// as a washed-out "Game Boy" tint rather than gold, so [primary] — the
  /// more saturated base tone — fills every one of those roles instead.
  final bool trueBlack;
}
