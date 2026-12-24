// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../../services/family_photos/family_album.dart';
import '../../services/family_photos/family_photo.dart';
import '../../services/family_photos/family_photo_settings.dart';
import 'family_photo_settings_screen.dart';

/// Family photos, from More, a tab, Home or the phone's menu: the album on
/// a TV or computer, Send a photo on a phone.
Future<void> openFamilyPhotos(BuildContext context) =>
    Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => const FamilyPhotoSettingsScreen()));

/// One photo of the album, full screen (a card on Home, the pop-up).
Future<void> openFamilyPhoto(BuildContext context, FamilyPhoto photo) =>
    openFamilyPhotos(context);

/// "3 new" at the end of the entry in More; nothing when all were seen.
class FamilyPhotosNew extends StatelessWidget {
  const FamilyPhotosNew({super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: FamilyAlbum.instance,
        builder: (context, _) {
          final n =
              FamilyPhotos.instance.on ? FamilyAlbum.instance.freshCount : 0;
          if (n == 0) return const SizedBox.shrink();
          final accent = Theme.of(context).colorScheme.primary;
          return Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(
                color: accent, borderRadius: BorderRadius.circular(9)),
            child: Text(tr('{n} new', {'n': n}),
                style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: Theme.of(context).colorScheme.onPrimary)),
          );
        },
      );
}
