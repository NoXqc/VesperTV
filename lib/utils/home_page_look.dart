// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:convert';

// Settings > Appearance > Home (owner, 2026-12-29: "more option to customize
// the home page"): its layout, what is behind the rows, how big they are.

/// Home layout. TVs, computers and tablets; a phone always has the rows.
enum HomeLayout {
  /// The words on top, every row under them.
  rows,

  /// The picture fills the screen, one row along the bottom.
  full;

  static HomeLayout decode(String? id) =>
      values.where((v) => v.name == id).firstOrNull ?? rows;
}

/// Full picture: what Down from the first row does (owner: "show row by row
/// when going down from the first one or then show all the rows").
enum HomeDown {
  /// The next row takes the first one's place.
  one,

  /// The page with every row; Up on the first row = the picture again.
  all;

  static HomeDown decode(String? id) =>
      values.where((v) => v.name == id).firstOrNull ?? one;
}

/// What is behind Home.
enum HomeBackground {
  /// The card the remote is on (its picture, the teams' colours, the
  /// channel's), else the wallpaper.
  focus,

  /// A slideshow of movie and show art.
  titles,

  /// The viewer's own pictures, one after the other.
  wallpapers,

  /// The photos family sent to this TV.
  photos,

  /// The theme's own ground and nothing over it: no card's picture, no
  /// wallpaper (owner, 2026-12-31: the black hole was "nice", then "the
  /// movies backdrop appeared"). The usual look has none: plain black.
  theme;

  static HomeBackground decode(String? id) =>
      values.where((v) => v.name == id).firstOrNull ?? focus;
}

/// How big Home's rows are, on top of the posters' own size (`PosterLook`):
/// one size for all, and a row's own. Rows by `_HomeRow.id`.
class HomeRowSizes {
  const HomeRowSizes({this.all = standard, this.own = const {}});

  static const standard = 'standard';

  /// Saved ids and what they multiply. Never rename one. 1.0 = the rows as
  /// they were until 1.0.80; all a size down since (owner, 2026-12-29: "I
  /// would make the Small as standard. Everything a size down").
  static const steps = {
    'small': 0.6,
    standard: 0.75,
    'large': 1.0,
    'xlarge': 1.25,
  };

  final String all;
  final Map<String, String> own;

  String sizeOf(String row) => own[row] ?? all;
  double of(String row) => steps[sizeOf(row)] ?? steps[standard]!;

  HomeRowSizes withAll(String size) => HomeRowSizes(all: size, own: own);

  /// [size] null = like all the rows.
  HomeRowSizes withRow(String row, String? size) => HomeRowSizes(all: all, own: {
        for (final e in own.entries)
          if (e.key != row) e.key: e.value,
        if (size != null) row: size,
      });

  static HomeRowSizes decode(String? raw) {
    if (raw == null) return const HomeRowSizes();
    try {
      final json = jsonDecode(raw);
      if (json is! Map) return const HomeRowSizes();
      final all = json['all'], own = json['rows'];
      return HomeRowSizes(
          all: steps.containsKey(all) ? all as String : standard,
          own: {
            if (own is Map)
              for (final e in own.entries)
                if (steps.containsKey(e.value)) '${e.key}': e.value as String,
          });
    } on FormatException {
      return const HomeRowSizes();
    }
  }

  String encode() => jsonEncode({'all': all, if (own.isNotEmpty) 'rows': own});
}

/// [HomeRowSizes.steps] in words (untranslated).
const homeRowSizeLabels = {
  'small': 'Small',
  HomeRowSizes.standard: 'Standard',
  'large': 'Large',
  'xlarge': 'Extra large',
};
