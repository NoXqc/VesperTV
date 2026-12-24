// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../l10n/l10n.dart';
import '../../services/app_preferences.dart';
import '../../services/archive_service.dart';
import '../../services/family_photos/family_album.dart';
import '../../services/screen_saver_art.dart';
import '../../services/screen_saver_settings.dart';
import '../../widgets/top_notice_overlay.dart';
import '../archive_playback.dart' show openArchiveTitlePage;
import '../search_screen.dart';
import 'family_show.dart';

/// OK on a film or show of the screen saver: its page in the Media Hub, or
/// Search for a popular one when nothing in the Media Hub can play it.
void openSaverTitle(NavigatorState navigator, SaverTitle title) {
  final context = navigator.context;
  final source = context.read<AppPreferences>().hideArchive
      ? null
      : context.read<ArchiveService>().titleSource(title.source.manifestUrl);
  if (source != null) {
    unawaited(openArchiveTitlePage(context, source, title.meta));
    return;
  }
  unawaited(navigator.push(MaterialPageRoute<void>(
      builder: (_) =>
          SearchScreen(initialScope: 'TV', initialQuery: title.meta.name))));
}

bool _starting = false;

/// Settings > Screen saver > Start it now: what the settings say, without a
/// limit. Says so when there is nothing to show.
Future<void> startScreenSaverNow(NavigatorState navigator) async {
  if (_starting) return;
  _starting = true;
  final settings = ScreenSaverSettings.instance;
  final art = settings.art ? ScreenSaverArt.instance : null;
  final wait = tr('Getting the pictures…');
  Timer? slow;
  try {
    var titles = const <SaverTitle>[];
    if (art != null) {
      slow = Timer(const Duration(milliseconds: 700),
          () => TopNotice.show(wait, duration: const Duration(seconds: 60)));
      art.lookAgain();
      titles = await art.gather();
      slow.cancel();
      TopNotice.hide(wait);
    }
    final album = FamilyAlbum.instance;
    await album.load();
    if (!navigator.mounted) return;
    if (titles.isEmpty && (!settings.photos || album.isEmpty)) {
      TopNotice.show(settings.art
          ? tr('No pictures yet: add a Media Hub source or your TMDB key.')
          : tr('No photos yet'));
      return;
    }
    unawaited(FamilyShow.start(navigator,
        photos: settings.photos ? null : const [],
        titles: titles,
        art: art,
        onOpen: openSaverTitle));
  } finally {
    slow?.cancel();
    _starting = false;
  }
}
