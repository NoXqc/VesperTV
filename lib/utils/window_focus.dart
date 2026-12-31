// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:ui' show ViewFocusEvent, ViewFocusState;

import 'package:flutter/widgets.dart';

import 'desktop_platform.dart';

/// Computers: whether the keyboard is in another window ([away]).
///
/// Flutter parks the focus then (nothing in the app has it) and gives it back
/// to the same widget with the window. A screen that looks after its own
/// focus must not hand it to something else in between: back from Alt+Tab
/// the guide's remote was on the TV tab (2026-12-28).
class WindowFocusWatch with WidgetsBindingObserver {
  WindowFocusWatch({required this.onBack});

  /// The keyboard is in the app's window again.
  final VoidCallback onBack;

  bool _viewAway = false;
  bool _lifecycleAway = false;

  bool get away => isDesktopTarget && (_viewAway || _lifecycleAway);

  void start() {
    _lifecycleAway = _isAway(WidgetsBinding.instance.lifecycleState);
    WidgetsBinding.instance.addObserver(this);
  }

  void stop() => WidgetsBinding.instance.removeObserver(this);

  static bool _isAway(AppLifecycleState? state) =>
      state != null && state != AppLifecycleState.resumed;

  @override
  void didChangeViewFocus(ViewFocusEvent event) =>
      _set(() => _viewAway = event.state == ViewFocusState.unfocused);

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) =>
      _set(() => _lifecycleAway = _isAway(state));

  void _set(VoidCallback change) {
    final before = away;
    change();
    if (before && !away) onBack();
  }
}
