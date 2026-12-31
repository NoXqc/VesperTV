// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../../services/family_photos/family_photo_settings.dart';
import '../../services/screen_saver_art.dart';
import '../../services/screen_saver_settings.dart';
import '../../widgets/sleep_timer_picker.dart';
import '../settings/settings_catalog.dart';
import 'screen_saver_open.dart';

/// The screen saver's settings: Settings > Appearance > Size, language &
/// clock, and the same rows on the Family photos page. [amongOthers]: no
/// title of its own over them, so the first row carries the name.
SettingsSection screenSaverSection(VoidCallback refresh,
    {bool amongOthers = false}) {
  final saver = ScreenSaverSettings.instance;
  final photos = FamilyPhotos.instance.takes;
  String off(int minutes, String Function(int) on) =>
      minutes == 0 ? tr('Off') : on(minutes);
  return SettingsSection(title: tr('Screen saver'), [
    SettingsChoice(
        id: 'screen_saver',
        icon: Icons.wallpaper,
        title: amongOthers ? tr('Screen saver') : tr('What it shows'),
        help: tr(
            'Pictures over the whole screen while VesperTV is open and nothing plays: movie and show art from your Media Hub, or your family\'s photos. OK opens the title on screen, any other button closes it.'),
        options: [
          SettingsOption(ScreenSaverPictures.off.name, tr('Off')),
          if (photos)
            SettingsOption(
                ScreenSaverPictures.photos.name, tr('Family photos')),
          SettingsOption(ScreenSaverPictures.art.name, tr('Movie & show art')),
          if (photos)
            SettingsOption(ScreenSaverPictures.both.name, tr('Photos and art')),
        ],
        selected: saver.pictures.name,
        onPick: (v) async {
          ScreenSaverArt.instance?.lookAgain();
          await saver.setPictures(ScreenSaverPictures.values.byName(v));
          refresh();
        }),
    if (saver.on) ...[
      SettingsChoice(
          id: 'screen_saver_idle',
          indent: amongOthers,
          icon: Icons.slideshow_outlined,
          title: tr('When nothing plays'),
          help: tr(
              'Starts when nothing plays and nobody touched the remote for this long. Any button ends it.'),
          options: [
            for (final m in ScreenSaverSettings.idleChoices)
              SettingsOption(
                  '$m',
                  off(
                      m,
                      (m) => tr('After {time}',
                          {'time': sleepTimerMinutesLabel(m)}))),
          ],
          selected: '${saver.idleMinutes}',
          onPick: (v) async {
            await saver.setIdleMinutes(int.parse(v));
            refresh();
          }),
      SettingsChoice(
          id: 'screen_saver_after_sleep',
          indent: amongOthers,
          icon: Icons.bedtime_outlined,
          title: tr('After the Sleep timer'),
          help: tr(
              'When the Sleep timer stops the picture, the screen saver runs for this long. Then the TV may go to sleep.'),
          options: [
            for (final m in ScreenSaverSettings.afterSleepChoices)
              SettingsOption('$m', off(m, sleepTimerMinutesLabel)),
          ],
          selected: '${saver.afterSleepMinutes}',
          onPick: (v) async {
            await saver.setAfterSleepMinutes(int.parse(v));
            refresh();
          }),
      SettingsAction(
          id: 'screen_saver_now',
          indent: amongOthers,
          icon: Icons.play_arrow_outlined,
          title: tr('Start it now'),
          help: tr('See how it looks. Any button ends it.'),
          run: (context) =>
              startScreenSaverNow(Navigator.of(context, rootNavigator: true))),
    ],
  ]);
}
