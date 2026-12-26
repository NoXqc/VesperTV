// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../l10n/l10n.dart';
import '../../services/app_preferences.dart';
import '../../utils/theme_light.dart';
import '../../widgets/mode_button.dart';
import '../../widgets/settings_scaffold.dart';
import '../../widgets/settings_step_row.dart';
import '../walkthrough/steps/look_pictures.dart';

/// Settings > Appearance > Theme > Theme brightness ([ThemeLight]): the look
/// that's on, darker or lighter on this device. The page itself stands on the
/// look's ground and a small TV home shows the rest: both follow each step at
/// once, nothing to apply.
class ThemeLightScreen extends StatelessWidget {
  const ThemeLightScreen({super.key});

  static const _keys = 'theme-light';

  @override
  Widget build(BuildContext context) {
    final prefs = context.watch<AppPreferences>();
    final look = prefs.look;
    final version = look.versions
        .where((v) => v.id == prefs.lookVersion)
        .map((v) => v.label)
        .firstOrNull;
    final light = prefs.themeLight;
    return SettingsScaffold(
      title: tr('Theme brightness'),
      wide: true,
      body: LayoutBuilder(builder: (context, box) {
        final side = box.maxWidth < 600 ? 12.0 : 24.0;
        final height = math.min(
            box.maxHeight * 0.55, (box.maxWidth - 2 * side) * 9 / 16);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: SizedBox(
                height: height,
                child: AspectRatio(
                  aspectRatio: 16 / 9,
                  child: ExcludeSemantics(
                    child: RepaintBoundary(
                      child: LookPicture(
                          look: look,
                          version: prefs.lookVersion,
                          palette: prefs.palette),
                    ),
                  ),
                ),
              ),
            ),
            Expanded(
              child: ListView(
                padding: EdgeInsets.fromLTRB(side, 16, side, 24),
                children: [
                  SettingsStepRow(
                    id: 'step',
                    keyPrefix: _keys,
                    title:
                        [look.label, if (version != null) version].join(' · '),
                    value: tr('{percent}%', {'percent': '$light'}),
                    step: ThemeLight.stops.indexOf(light),
                    count: ThemeLight.stops.length,
                    autofocus: true,
                    onStep: (s) => prefs.setThemeLight(ThemeLight.stops[s]),
                  ),
                  ModeButton(
                    key: const ValueKey('$_keys-reset'),
                    icon: Icons.restart_alt,
                    label: tr('Reset to default'),
                    selected: false,
                    onTap: () => prefs.setThemeLight(ThemeLight.asMade),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 12, 4, 0),
                    child: Text(
                      tr('Only on this device: your other screens keep their own. Each theme colour remembers its own brightness.'),
                      style:
                          const TextStyle(color: Colors.white60, fontSize: 13),
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      }),
    );
  }
}
