// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

/// The app's big looks as the first-setup walkthrough and its phone page
/// offer them (owner, 2026-12-25: "Is the setup walkthrough updated with all
/// our aesthetic changes"). Settings > Appearance > Theme has a row for each;
/// here they are one choice, picked with `AppPreferences.setLook`. A new look
/// goes in here too, or a new user never hears of it.
library;

import 'package:flutter/painting.dart';

import '../l10n/l10n.dart';
import '../services/supporters_lounge.dart';
import 'constants.dart';
import 'dunes.dart';
import 'filament.dart';
import 'vesper_sky.dart';

/// One of a look's own colours (its saved id, its name, a dot of it).
class LookVersion {
  const LookVersion(this.id, this.label, this.dot);
  final String id;
  final String label;
  final Color dot;
}

enum AppLook {
  /// No look on: OLED black or not, as the viewer had it.
  standard('standard', [Color(0xFF000000), Color(0xFF2A2A2A)]),
  vesper('vesper', [Color(0xFF0C2E63), Color(0xFF020716)], first: 'blue'),
  frost('frost', [Color(0xFF6B7C93), Color(0xFF3A2F4A)]),
  filament('filament', [Color(0xFF0B0B0A), Color(0xFFF2EEE3)], first: 'black'),
  dunes('dunes', [Color(0xFF120B05), Color(0xFFDCBD8E)], first: 'night_tan'),

  /// Four in one (owner, 2026-12-30: "a Hero theme where the shades would be
  /// different super hero colours and details without showing their symbol
  /// or anything"): `HeroLook`. Saved where the Vesper theme's colour is.
  hero('hero', [Color(0xFFA5141C), Color(0xFF9DF24C)], first: 'ink'),

  /// The supporters' own (owner, 2026-12-30: "a theme for them isn't a
  /// *feature* it's simply cosmetic"): the Vesper theme under a galaxy, a
  /// nebula, northern lights or a black hole. Only with a code from the lounge
  /// ([offered]); saved where the Vesper theme's colour is.
  cosmos('cosmos', [Color(0xFF1C0A2E), Color(0xFFFFA938)], first: 'gold_dust');

  const AppLook(this.id, this.swatch, {this.first = ''});

  /// What setup and its phone page call it. Never rename.
  final String id;

  /// Two colours for the phone page's tile.
  final List<Color> swatch;

  /// The version a first pick gets; '' = it has none.
  final String first;

  /// The ones this device can put on: setup and its phone page don't offer
  /// the supporters' without a code. Settings shows it with a lock. A phone
  /// held upright gets them all: some are only their ground there, and
  /// [lineFor] says so (Filament was left out once, owner, 2026-12-30:
  /// "filaments was missing on the walkthrough").
  static List<AppLook> get offered => [
        for (final l in values)
          if (l != cosmos || SupportersLounge.instance.unlocked) l,
      ];

  static AppLook? of(String id) {
    for (final l in values) {
      if (l.id == id) return l;
    }
    return null;
  }

  String get label => switch (this) {
        standard => tr('Standard'),
        vesper => tr('Vesper theme'),
        frost => tr('Frost theme'),
        filament => tr('Filament'),
        dunes => tr('Dunes'),
        hero => tr('Hero'),
        cosmos => tr('Cosmos'),
      };

  /// One line about it. [upright]: on a phone held upright, where there is no
  /// remote and nothing turns to sand.
  String lineFor({bool upright = false}) => switch (this) {
        standard => tr('Black, with outlines in your colour.'),
        vesper => tr(
            'A night sky with golden stars, and now and then a shooting star.'),
        frost => tr('Frosted glass over a soft glow in your colours.'),
        filament when upright => tr(
            'A plain dark colour. Its thin lines and big type are for TVs and computers.'),
        filament => tr(
            'Thin lines and big type, with a light that runs to what you are on.'),
        dunes when upright => tr('A desert at night, behind every page.'),
        dunes => tr(
            'A desert at night: what you are on is a strip of sand, and the wind takes its end.'),
        hero when upright => tr(
            'Ink and webs, red and gold armour, a storm or cracked rock, behind every page.'),
        hero => tr(
            'Four looks: ink and webs, red and gold armour, thunder, or cracked rock. Each one comes alive when you stop.'),
        cosmos => tr(
            "The supporters' own: a galaxy in gold dust, a nebula, northern lights or a black hole that moves."),
      };

  /// Its colours, in Settings' order and words.
  List<LookVersion> get versions {
    // "Oxblood (very dark red)": the dot shows the rest.
    String short(String s) => s.split(' (').first;
    return switch (this) {
      standard || frost => const [],
      vesper => [
          for (final g in VesperGround.values)
            if (!g.cosmos && g.hero == null)
              LookVersion(
                  g.id,
                  switch (g) {
                    VesperGround.black => tr('OLED black'),
                    VesperGround.oxblood =>
                      short(tr('Oxblood (very dark red)')),
                    VesperGround.forest =>
                      short(tr('Forest (very dark green)')),
                    _ => tr('Deep blue'),
                  },
                  g.glow),
        ],
      filament => [
          for (final g in FilamentGround.values)
            LookVersion(
                g.id,
                switch (g) {
                  FilamentGround.black => tr('Black'),
                  FilamentGround.oxblood =>
                    short(tr('Oxblood (very dark red)')),
                  FilamentGround.forest =>
                    short(tr('Forest (very dark green)')),
                  FilamentGround.midnight =>
                    short(tr('Midnight (very dark blue)')),
                },
                g.glow),
        ],
      dunes => [
          for (final d in DunesLook.values)
            LookVersion(
                d.id,
                switch (d) {
                  DunesLook.nightTan => tr('Night, tan sand'),
                  DunesLook.nightBlue => tr('Night, blue sand'),
                  DunesLook.nightWhite => tr('Night, white sand'),
                  DunesLook.blackSun => tr('Black sun, white sand'),
                },
                d == DunesLook.blackSun ? const Color(0xFF000000) : d.grain),
        ],
      hero => [
          for (final p in AppConstants.heroPalettes)
            LookVersion(
                p.id,
                tr(p.label),
                // Armour's gold is Dunes' and Cosmos' too: its red.
                p.id == 'armour' ? p.secondary : p.primary),
        ],
      cosmos => [
          for (final p in AppConstants.supporterPalettes)
            LookVersion(p.id, tr(p.label), p.primary),
        ],
    };
  }

  /// [version] when this look has it, else [first].
  String known(String version) =>
      versions.any((v) => v.id == version) ? version : first;
}
