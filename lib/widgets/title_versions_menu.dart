// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../l10n/l10n.dart';
import '../services/playlist_manager.dart';
import '../services/search_title_groups.dart';
import '../utils/display_title.dart';
import 'search_source_menu.dart';

/// The "Other versions" button's text: how many others there are.
String otherVersionsLabel(int versions) =>
    '${tr('Other versions')}  ·  ${versions - 1}';

/// OK on Other versions (`TitleVersions`): Search's "Choose a source" menu
/// with the quality, the category (and playlist, with several) and the
/// provider's own name of each. The one picked, or null (Back, or the one
/// already on the page).
Future<T?> pickTitleVersion<T>(
  BuildContext context, {
  required List<T> versions,
  required T current,
  required String Function(T) nameOf,
  required String Function(T) playlistOf,
  required String Function(T) categoryOf,
}) async {
  final playlists = {
    for (final p in context.read<PlaylistManager>().profiles) p.id: p.name,
  };
  final many = versions.map(playlistOf).toSet().length > 1;
  final index = await showSearchSourceMenu(
    context,
    title: cleanDisplayTitle(nameOf(current)),
    options: [
      for (final v in versions)
        SearchSourceOption(
          source: [
            if (many) playlists[playlistOf(v)] ?? 'IPTV',
            if (categoryOf(v).isNotEmpty) categoryOf(v),
          ].join('  ·  '),
          title: nameOf(v),
          quality: titleQualityOf(nameOf(v)).label,
          current: identical(v, current),
        ),
    ],
  );
  if (index == null || identical(versions[index], current)) return null;
  return versions[index];
}
