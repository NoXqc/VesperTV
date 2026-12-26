// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../../services/auto_start.dart';
import '../../services/music/music_rear_screen.dart';
import '../../widgets/top_notice_overlay.dart';
import 'music_settings_parts.dart';

/// V-Musik settings > Rear screen: only on a phone that has one
/// ([MusicRearScreen]).
class MusicRearSettingsScreen extends StatefulWidget {
  const MusicRearSettingsScreen({super.key});

  @override
  State<MusicRearSettingsScreen> createState() =>
      _MusicRearSettingsScreenState();
}

class _MusicRearSettingsScreenState extends State<MusicRearSettingsScreen> {
  late final AppLifecycleListener _back;

  @override
  void initState() {
    super.initState();
    unawaited(MusicRearScreen.instance.checkAllowed());
    // Back from Android's Display over other apps page.
    _back = AppLifecycleListener(
        onResume: () => unawaited(MusicRearScreen.instance.checkAllowed()));
  }

  @override
  void dispose() {
    _back.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final rear = MusicRearScreen.instance;
    return ListenableBuilder(
      listenable: rear,
      builder: (context, _) => MusicSettingsPage(
        title: tr('Rear screen'),
        children: [
          MusicSettingsCard(
            id: 'rear-screen',
            icon: Icons.mobile_screen_share,
            title: tr('Rear screen'),
            subtitle: tr('The small screen on the back of this phone'),
            initiallyOpen: true,
            children: [
              MusicSettingSwitch(
                title: tr('Show the song on the rear screen'),
                subtitle: tr(
                    'While music plays: the cover, the lyrics and the buttons. It can only open while the phone is unlocked. Swipe up on it to close it.'),
                value: rear.on,
                onChanged: (on) => unawaited(rear.setOn(on)),
              ),
              // Also for a song sent there from the player, with the first
              // switch off.
              MusicSettingSwitch(
                title: tr('Also when the phone is locked'),
                subtitle: tr(
                    'Wake the rear screen to change the song without unlocking the phone. Android must allow "Display over other apps" for VesperTV.'),
                value: rear.locked,
                onChanged: (on) => unawaited(rear.setLocked(on)),
              ),
              if (rear.locked && rear.needsPermission)
                MusicSettingLink(
                  icon: Icons.lock_open,
                  title: tr('Allow Display over other apps'),
                  subtitle: tr(
                      'Until then the song leaves the rear screen when the phone locks.'),
                  onTap: () => unawaited(AutoStart.openOverlaySettings()),
                ),
              if (rear.locked)
                MusicSettingSwitch(
                  title: tr('Keep it lit while music plays'),
                  subtitle: tr(
                      'After the power button the rear screen goes dark for a second, then the song comes back. It goes dark when you pause. Uses more battery.'),
                  value: rear.lit,
                  onChanged: (on) => unawaited(rear.setLit(on)),
                ),
              MusicSettingLink(
                icon: rear.there ? Icons.close : Icons.mobile_screen_share,
                title: rear.there
                    ? tr('Take off the rear screen')
                    : tr('Send to rear screen'),
                subtitle: tr(
                    "The same button is in V-Musik's player. The song stays there until you take it off, also with the first switch off."),
                onTap: () => unawaited(sendToRearScreen()),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// V-Musik's player and its settings: the song goes to the rear screen, or
/// off it again.
Future<void> sendToRearScreen() async {
  final rear = MusicRearScreen.instance;
  if (rear.there) return rear.takeBack();
  TopNotice.show(switch (await rear.send()) {
    MusicRearResult.shown => tr('Look at the back of the phone.'),
    MusicRearResult.noSong => tr('Play a song first.'),
    MusicRearResult.refused =>
      tr("This phone didn't let V-Musik open on its rear screen."),
  });
}
