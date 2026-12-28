// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../l10n/l10n.dart';
import '../../services/app_preferences.dart';
import '../../utils/group_colors.dart';
import '../../utils/guide_font.dart';
import '../../widgets/mode_button.dart';
import '../../widgets/settings_scaffold.dart';
import '../../widgets/settings_step_row.dart';
import '../tv_home_screen.dart' show GuideFontPreview;

/// Settings > Appearance > Live TV > Guide text: everything about the guide's
/// writing in one place (owner, 2026-12-26: "Guide font and colour should be
/// in the same customize windows"): text size, font and bold ([GuideFont])
/// and the colour ([guideTextColorOf]). The viewer's own guide rows at the
/// top follow each step at once, and so does the guide: nothing to apply.
/// Left / Right change a row; Up / Down always leave it.
class GuideFontScreen extends StatelessWidget {
  const GuideFontScreen({super.key});

  static const _keys = 'guide-font';

  /// The colours in order: saved id + name ([guideTextColorOf]).
  static final colors = <(String, String)>[
    ('', 'Default'),
    ('accent', 'Theme match'),
    for (final c in GroupColor.presets) (c.id, c.name),
  ];

  /// What the Settings row says: only what isn't the usual.
  static String? summary(AppPreferences prefs) {
    final font = prefs.guideFont;
    final color = colorOf(prefs);
    final parts = [
      if (font.percent != GuideFont.standard.percent)
        tr('{percent}%', {'percent': '${font.percent}'}),
      if (font.fontIndex != 0) tr(font.fontName),
      if (font.bold) tr('Bold'),
      if (color > 0) tr(colors[color].$2),
    ];
    return parts.isEmpty ? null : parts.join(' · ');
  }

  /// The colour in use, as an index of [colors] (an unknown id = Default).
  static int colorOf(AppPreferences prefs) =>
      math.max(0, colors.indexWhere((c) => c.$1 == prefs.guideTextColor));

  @override
  Widget build(BuildContext context) {
    final prefs = context.watch<AppPreferences>();
    final font = prefs.guideFont;
    void set(GuideFont value) => prefs.setGuideFont(value);
    final color = colorOf(prefs);
    final scheme = Theme.of(context).colorScheme;
    return SettingsScaffold(
      title: tr('Guide text'),
      wide: true,
      body: LayoutBuilder(builder: (context, box) {
        // About half the page, at least two rows.
        var rows = 2;
        while (rows < 5 &&
            GuideFontPreview.heightOf(prefs, rows + 1) <=
                box.maxHeight * 0.52) {
          rows++;
        }
        final side = box.maxWidth < 600 ? 12.0 : 24.0;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(side, 0, side, 12),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.35),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: GuideFontPreview(key: ValueKey(rows), rows: rows),
              ),
            ),
            Expanded(
              child: ListView(
                padding: EdgeInsets.fromLTRB(side, 0, side, 24),
                children: [
                  SettingsStepRow(
                    id: 'size',
                    keyPrefix: _keys,
                    title: tr('Text size'),
                    value: tr('{percent}%', {'percent': '${font.percent}'}),
                    step: GuideFont.sizes.indexOf(font.percent),
                    count: GuideFont.sizes.length,
                    autofocus: true,
                    onStep: (s) =>
                        set(font.copyWith(percent: GuideFont.sizes[s])),
                  ),
                  SettingsStepRow(
                    id: 'font',
                    keyPrefix: _keys,
                    title: tr('Font'),
                    value: tr(font.fontName),
                    step: font.fontIndex,
                    count: GuideFont.fonts.length,
                    onStep: (s) =>
                        set(font.copyWith(font: GuideFont.fonts[s].$1)),
                  ),
                  SettingsSwitchRow(
                    id: 'bold',
                    keyPrefix: _keys,
                    title: tr('Bold'),
                    value: font.bold,
                    onChanged: (v) => set(font.copyWith(bold: v)),
                  ),
                  SettingsStepRow(
                    id: 'color',
                    keyPrefix: _keys,
                    title: tr('Colour'),
                    value: tr(colors[color].$2),
                    step: color,
                    count: colors.length,
                    colors: [
                      for (final c in colors)
                        guideTextColorOf(c.$1, scheme) ??
                            prefs.dunesOn?.ink ??
                            Colors.white,
                    ],
                    onStep: (s) => prefs.setGuideTextColor(colors[s].$1),
                  ),
                  ModeButton(
                    key: const ValueKey('$_keys-reset'),
                    icon: Icons.restart_alt,
                    label: tr('Reset to default'),
                    selected: false,
                    onTap: () {
                      set(GuideFont.standard);
                      prefs.setGuideTextColor('');
                    },
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 12, 4, 0),
                    child: Text(
                      tr('The rows keep their height. With bigger text, long channel names fit better with Condensed or a wider Channel name width. The colour is for the Timeline guide. Just for this profile.'),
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
