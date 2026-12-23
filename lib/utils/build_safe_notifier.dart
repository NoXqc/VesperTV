// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

/// For the services the whole app listens to (the providers in main.dart):
/// a change announced while a page is being built is told right after that
/// frame.
///
/// Told at once, a release build can lose it for good. The provider above
/// the page is marked "to build" after Flutter has passed it, is dropped
/// from the list with that mark still on, and from then on every change
/// finds it already marked: the whole app stops hearing the service until
/// it is started again. The player did (2026-12-23): a player page opened
/// on a channel it may not play (its playlist off for the profile, the last
/// channel hidden since, a PIN group) says so from its initState; the guide
/// then kept NOW PLAYING on the old channel and the preview empty over a
/// channel that plays. Debug builds report it as "markNeedsBuild() called
/// during build".
///
/// PlaylistManager has its own (it counts as well).
mixin BuildSafeNotifier on ChangeNotifier {
  bool _toldAfterFrame = false;
  bool _gone = false;
  static int _logged = 0;

  static bool get _building {
    try {
      return SchedulerBinding.instance.schedulerPhase ==
          SchedulerPhase.persistentCallbacks;
    } catch (_) {
      return false; // No binding (a plain Dart test).
    }
  }

  @override
  void notifyListeners() {
    if (!_building) {
      super.notifyListeners();
      return;
    }
    if (_toldAfterFrame) return;
    _toldAfterFrame = true;
    if (_logged++ < 10) {
      debugPrint('LateNotify: $runtimeType changed while a page was being '
          'built, told after the frame');
    }
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _toldAfterFrame = false;
      if (!_gone) super.notifyListeners();
    });
  }

  @override
  void dispose() {
    _gone = true;
    super.dispose();
  }
}
