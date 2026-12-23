// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

/// Settings > Appearance > Theme > OLED black (owner, 2026-12-09, a photo of
/// the TV home: every row of the tabs and groups columns sat on a dark-blue
/// rounded box with a shadow). On, under this scope:
/// - the page background is pure black (`SettingsGradientBackground`);
/// - a row the remote isn't on has no fill, shadow or glass: the shared
///   rows read [of] for their unfocused fill, and `RefinedFinish.decorate`
///   gives an unfocused box back as it came (no bevel, tint or shadow);
/// - the tab pill (`PhonePillShell`) is black with its light edge.
/// The focused row keeps its whole highlight, a selected row its marker;
/// group colours and live styles still draw. Only the TV home sets it
/// (`TvHomeScreen`): Settings pages and dialogs keep their look.
library;

import 'package:flutter/widgets.dart';

class OledBlack extends InheritedWidget {
  const OledBlack({super.key, required this.on, required super.child});

  final bool on;

  /// Whether the scope above [context] is on (false without one).
  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<OledBlack>()?.on ?? false;

  @override
  bool updateShouldNotify(OledBlack oldWidget) => on != oldWidget.on;
}
