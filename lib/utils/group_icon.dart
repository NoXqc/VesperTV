// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/material.dart';

/// The icon of an own Movies / TV Shows group (`VodGroup.icon`; Kal-el23,
/// Discord, 2026-12-19: "an option to use the streaming service logo or just
/// the regular four squares?"). Saved as text:
/// - null: automatic, the logo of the streaming service the group is
///   (`StreamingLogos`), else [fallback];
/// - `sym:<id>`: one of [symbols];
/// - `tmdb:/<file>`: a service logo picked from TMDB's list;
/// - `https://…` / `http://…`: the viewer's own picture.
class GroupIcon {
  GroupIcon._();

  static const fallback = Icons.bookmarks_rounded;

  static const symbols = <String, IconData>{
    'bookmark': fallback,
    'grid': Icons.grid_view_rounded,
    'movie': Icons.movie_outlined,
    'tv': Icons.tv,
    'star': Icons.star_rounded,
    'heart': Icons.favorite_rounded,
    'fire': Icons.local_fire_department,
    'kids': Icons.child_care,
    'family': Icons.family_restroom,
    'comedy': Icons.theater_comedy,
    'music': Icons.music_note,
    'sports': Icons.sports_soccer,
    'documentary': Icons.public,
    'scifi': Icons.rocket_launch,
    'classic': Icons.local_movies,
    'award': Icons.emoji_events,
  };

  static const _symbol = 'sym:';
  static const _tmdb = 'tmdb:';
  static final _tmdbPath = RegExp(r'^/[A-Za-z0-9_\-]+\.(png|jpg|jpeg|webp)$');

  static String ofSymbol(String id) => '$_symbol$id';
  static String ofLogo(String path) => '$_tmdb$path';

  /// [raw] when it is an icon this build can draw, else null (automatic):
  /// a synced value from a newer build, or a link that isn't one.
  static String? clean(Object? raw) {
    if (raw is! String) return null;
    final text = raw.trim();
    if (text.startsWith(_symbol)) {
      return symbols.containsKey(text.substring(_symbol.length)) ? text : null;
    }
    if (text.startsWith(_tmdb)) {
      return _tmdbPath.hasMatch(text.substring(_tmdb.length)) ? text : null;
    }
    if (text.length > 600) return null;
    final uri = Uri.tryParse(text);
    final web = uri != null &&
        (uri.scheme == 'https' || uri.scheme == 'http') &&
        uri.host.contains('.');
    return web ? text : null;
  }

  static IconData? symbolOf(String? icon) =>
      icon != null && icon.startsWith(_symbol)
          ? symbols[icon.substring(_symbol.length)]
          : null;

  /// The picture [icon] names (null for a symbol / automatic).
  static String? urlOf(String? icon) {
    if (icon == null || icon.startsWith(_symbol)) return null;
    return icon.startsWith(_tmdb)
        ? logoUrl(icon.substring(_tmdb.length))
        : icon;
  }

  /// TMDB's 92 px logo (its smallest one that stays sharp on a 4K row).
  static String logoUrl(String path) => 'https://image.tmdb.org/t/p/w92$path';
}
