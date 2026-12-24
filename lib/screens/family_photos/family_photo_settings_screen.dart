// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../l10n/l10n.dart';
import '../../services/family_photos/family_album.dart';
import '../../services/family_photos/family_photo_settings.dart';
import '../../services/family_photos/family_post.dart';
import '../../services/home_rows.dart';
import '../../services/storage_service.dart';
import '../../utils/tv_theme.dart';
import '../../widgets/glass_menu.dart';
import '../../widgets/settings_scaffold.dart';
import '../../widgets/sleep_timer_picker.dart';
import '../../widgets/tv_dialog_option.dart';
import '../settings/settings_catalog.dart';
import '../settings/settings_menu_screen.dart';
import 'family_invite_dialog.dart';

/// Family photos' settings: the one switch, when the show starts, the
/// pop-up, who can send, the row on Home and the room photos take. Opened
/// from the album and from Settings > Backup & devices.
class FamilyPhotoSettingsScreen extends StatefulWidget {
  const FamilyPhotoSettingsScreen({super.key});

  @override
  State<FamilyPhotoSettingsScreen> createState() =>
      _FamilyPhotoSettingsScreenState();
}

class _FamilyPhotoSettingsScreenState extends State<FamilyPhotoSettingsScreen> {
  final _help = ValueNotifier<String?>(null);
  final _first = FocusNode();

  @override
  void initState() {
    super.initState();
    if (FamilyPhotos.keepsAlbum) unawaited(FamilyAlbum.instance.load());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _first.requestFocus();
    });
  }

  @override
  void dispose() {
    _help.dispose();
    _first.dispose();
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  static String _off(int minutes, String Function(int) on) =>
      minutes == 0 ? tr('Off') : on(minutes);

  List<SettingsSection> _sections() {
    final photos = FamilyPhotos.instance;
    final album = FamilyAlbum.instance;
    final storage = context.read<StorageService>();
    return [
      SettingsSection([
        SettingsToggle(
            id: 'family_photos_on',
            icon: Icons.photo_library_outlined,
            title: tr('Family photos'),
            help: FamilyPhotos.keepsAlbum
                ? tr(
                    'Family can send photos to this TV from their phone. Off: nothing comes in, and the album, its show and its pop-up are gone. The photos already here stay saved.')
                : tr(
                    'Send photos from this phone to a TV with VesperTV. Off: it leaves the menu and nothing is sent.'),
            value: photos.on,
            onChanged: (v) => unawaited(photos.setOn(v))),
      ]),
      if (photos.takes) ...[
        SettingsSection(title: tr('The show'), [
          SettingsChoice(
              id: 'family_photos_after_sleep',
              icon: Icons.bedtime_outlined,
              title: tr('After the Sleep timer'),
              help: tr(
                  'When the Sleep timer stops the picture, your photos play for this long. Then the TV may go to sleep.'),
              options: [
                for (final m in FamilyPhotos.afterSleepChoices)
                  SettingsOption('$m', _off(m, sleepTimerMinutesLabel)),
              ],
              selected: '${photos.afterSleepMinutes}',
              onPick: (v) =>
                  unawaited(photos.setAfterSleepMinutes(int.parse(v)))),
          SettingsChoice(
              id: 'family_photos_idle',
              icon: Icons.slideshow_outlined,
              title: tr('When nothing plays'),
              help: tr(
                  'Your photos start when nothing plays and nobody touched the remote for this long. Any button ends them.'),
              options: [
                for (final m in FamilyPhotos.idleChoices)
                  SettingsOption(
                      '$m',
                      _off(
                          m,
                          (m) => tr('After {time}',
                              {'time': sleepTimerMinutesLabel(m)}))),
              ],
              selected: '${photos.idleMinutes}',
              onPick: (v) => unawaited(photos.setIdleMinutes(int.parse(v)))),
        ]),
        SettingsSection(title: tr('New photos'), [
          SettingsToggle(
              id: 'family_photos_popup',
              icon: Icons.mark_chat_unread_outlined,
              title: tr('Pop-up for a new photo'),
              help: tr(
                  'A small note at the bottom right says who sent a photo: look at it now, or later in the album. Off: it waits in the album, marked new.'),
              value: photos.popUp,
              onChanged: (v) => unawaited(photos.setPopUp(v))),
          SettingsToggle(
              id: 'family_photos_home',
              icon: Icons.home_outlined,
              title: tr('Row on Home'),
              help: tr(
                  'The latest photos in a row on Home. Just for this profile.'),
              value: !HomeRows.load(storage)
                  .hidden
                  .contains(HomeRowKind.familyPhotos),
              onChanged: (v) async {
                final rows = HomeRows.load(storage)
                  ..setHidden(HomeRowKind.familyPhotos, !v);
                await rows.save(storage);
                HomeRows.editedElsewhere.value++;
                _refresh();
              }),
          SettingsChoice(
              id: 'family_photos_keep',
              icon: Icons.sd_storage_outlined,
              title: tr('Room on this TV'),
              subtitle: tr('{n} photos, {size} MB', {
                'n': album.photos.length,
                'size': (album.bytesUsed / (1024 * 1024)).ceil(),
              }),
              help: tr(
                  'When the album is full, the oldest photos without a heart leave first.'),
              options: [
                for (final n in FamilyAlbum.keepChoices)
                  SettingsOption('$n', tr('Up to {n} photos', {'n': n})),
              ],
              selected: '${photos.keep}',
              onPick: (v) => unawaited(_setKeep(int.parse(v)))),
        ]),
        if (photos.door case final door?) _who(door),
      ],
    ];
  }

  /// Fewer than there are now: the ones that leave are gone for good.
  Future<void> _setKeep(int count) async {
    final leaving = FamilyAlbum.instance.photos.length - count;
    if (leaving > 0) {
      final yes = await _ask(
          tr('Keep up to {n} photos?', {'n': count}),
          trPlural(leaving, '{n} photo leaves this TV for good.',
              '{n} photos leave this TV for good.'),
          tr('Remove them'));
      if (!yes) return;
    }
    await FamilyPhotos.instance.setKeep(count);
    _refresh();
  }

  SettingsSection _who(FamilyPhotoDoor door) =>
      SettingsSection(title: tr('Who can send'), [
        for (final s in door.senders)
          SettingsAction(
              id: 'family_photos_sender_${s.key}',
              icon: Icons.person_outline,
              title: s.name,
              subtitle:
                  s.own ? tr('Your own device') : tr('Allowed on this TV'),
              help: tr(
                  'OK stops the photos of {name}. The ones already here stay.',
                  {'name': s.name}),
              run: (_) async {
                if (await _ask(
                    tr('Stop photos from {name}?', {'name': s.name}),
                    tr('To send again, {name} has to be let in again.',
                        {'name': s.name}),
                    tr('Stop their photos'))) {
                  await door.remove(s.key);
                }
              }),
        SettingsAction(
            id: 'family_photos_invite',
            icon: Icons.person_add_alt_1_outlined,
            title: tr('Let someone send photos'),
            help: tr(
                'Shows a code to give to family. They type it once in VesperTV on their phone, from anywhere.'),
            run: (context) => showFamilyInvite(context, door)),
      ]);

  Future<bool> _ask(String title, String body, String yes) async =>
      await showGlassMenu<bool>(
          context: context,
          builder: (context) =>
              GlassMenuDialog(maxWidth: 420, title: Text(title), children: [
                Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                    child: Text(body,
                        style: const TextStyle(color: Colors.white70))),
                TvDialogOption(
                    autofocus: true,
                    onPressed: () => Navigator.of(context).pop(false),
                    child: Text(tr('Cancel'))),
                TvDialogOption(
                    onPressed: () => Navigator.of(context).pop(true),
                    child: Text(yes)),
              ])) ??
      false;

  @override
  Widget build(BuildContext context) => withTvThemeIfNeeded(
      context,
      (context) => ListenableBuilder(
            listenable: Listenable.merge([
              FamilyPhotos.instance,
              FamilyAlbum.instance,
              if (FamilyPhotos.instance.door case final door?) door,
            ]),
            builder: (context, _) {
              var first = true;
              return SettingsScaffold(
                title: tr('Family photos'),
                body: Column(children: [
                  Expanded(
                    // Not lazy: the remote reaches every row.
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final section in _sections()) ...[
                            if (section.title case final title?)
                              SettingsSectionTitle(title),
                            for (final item in section.items)
                              SettingsItemTile(
                                key: ValueKey(item.id),
                                item: item,
                                refresh: _refresh,
                                help: _help,
                                focusNode: () {
                                  final node = first ? _first : null;
                                  first = false;
                                  return node;
                                }(),
                              ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  SettingsHelpStrip(help: _help),
                ]),
              );
            },
          ));
}
