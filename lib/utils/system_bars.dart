// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/services.dart';

import '../services/device_memory_service.dart';

/// Android's status and navigation bars. A TV has none, so the TV version
/// never hides them; a box with a tablet's Android made a TV by choice
/// (Layout > TV) can have them, and they stayed over the full-screen picture:
/// there they are hidden everywhere (a swipe from the edge shows them).
class SystemBars {
  SystemBars._();

  /// How the bars are when nothing wants the whole screen.
  static SystemUiMode get usual => DeviceTypeService.byChoice
      ? SystemUiMode.immersiveSticky
      : SystemUiMode.edgeToEdge;

  /// At launch, once the device is known. Every other device: untouched.
  static Future<void> atLaunch() async {
    if (DeviceTypeService.byChoice) {
      await SystemChrome.setEnabledSystemUIMode(usual);
    }
  }
}
