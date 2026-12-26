// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../l10n/l10n.dart';
import '../../services/family_photos/family_album.dart';
import '../../services/family_photos/family_photo.dart';
import '../../services/family_photos/family_photo_settings.dart';
import '../../services/viewer_profile_service.dart';
import 'family_add_screen.dart';
import 'family_album_screen.dart';
import 'family_photo_settings_screen.dart';
import 'family_photo_view.dart';
import 'send_photo_screen.dart';

/// Family photos, from More, a tab, Home or the phone's menu: the album on
/// a TV or computer, Send a photo on a phone.
Future<void> openFamilyPhotos(BuildContext context) async {
  if (!FamilyPhotos.instance.on) return openFamilyPhotoSettings(context);
  final post = FamilyPhotos.instance.post;
  if (!FamilyPhotos.keepsAlbum && post == null) {
    return openFamilyPhotoSettings(context);
  }
  await Navigator.of(context).push(_album(context));
}

Route<void> _album(BuildContext context) => MaterialPageRoute<void>(
    settings: const RouteSettings(name: 'family-album'),
    builder: (context) => FamilyPhotos.keepsAlbum
        ? FamilyAlbumScreen(
            kids: _kids(context),
            onAdd: FamilyPhotos.instance.door == null
                ? null
                : () => unawaited(openFamilyAdd(context)),
            onSettings: () => unawaited(_albumSettings(context)))
        : SendPhotoScreen(post: FamilyPhotos.instance.post!));

/// The album's Settings button. Family photos turned off there: the album
/// under it goes too.
Future<void> _albumSettings(BuildContext album) async {
  await openFamilyPhotoSettings(album);
  if (!album.mounted || FamilyPhotos.instance.on) return;
  if (ModalRoute.of(album)?.isCurrent ?? false) Navigator.of(album).pop();
}

Future<void> openFamilyPhotoSettings(BuildContext context) =>
    Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => const FamilyPhotoSettingsScreen()));

/// Add pictures from phone: the QR code.
Future<void> openFamilyAdd(BuildContext context) async {
  final photos = FamilyPhotos.instance;
  final door = photos.door;
  if (door == null || !photos.takes) return;
  await Navigator.of(context).push(FamilyAddScreen.route(door));
}

bool _kids(BuildContext context) =>
    context.read<ViewerProfileService?>()?.active.isRestricted ?? false;

/// One photo of the album, full screen (a card on Home).
Future<void> openFamilyPhoto(BuildContext context, FamilyPhoto photo) {
  final nav = Navigator.of(context);
  final album = FamilyAlbum.instance;
  return nav.push(FamilyPhotoView.route(
      album: album,
      ids: [for (final p in album.photos) p.id],
      at: photo.id,
      kids: _kids(context),
      onAlbum: () => nav.pushReplacement(_album(context))));
}

/// The pop-up's Look now: the new photos, [photo] first. Done when the
/// viewer is back, from the album too when they went on to it.
Future<void> lookAtNewPhotos(NavigatorState nav, FamilyPhoto photo) async {
  Future<void>? album;
  final route = FamilyPhotoView.newOnes(FamilyAlbum.instance,
      at: photo.id,
      kids: _kids(nav.context),
      onAlbum: () => album = nav.pushReplacement(_album(nav.context)));
  if (route == null) return;
  await nav.push(route);
  await album;
}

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
          final scheme = Theme.of(context).colorScheme;
          return Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(
                color: scheme.primary, borderRadius: BorderRadius.circular(9)),
            child: Text(tr('{n} new', {'n': n}),
                style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: scheme.onPrimary)),
          );
        },
      );
}
