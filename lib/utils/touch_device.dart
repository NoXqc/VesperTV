// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

import '../services/app_preferences.dart';
import 'desktop_platform.dart';

/// Tests: act as a phone (true) or a TV / computer (false); null = real.
@visibleForTesting
bool? debugTouchDevice;

/// Worked with a finger only: iPhone / iPad, or an Android device that isn't
/// a TV. No OK button, and on an iPhone no Back button either: hints say
/// "tap" and "hold", and every page needs its way back on screen.
bool isTouchDevice(BuildContext context) =>
    debugTouchDevice ??
    (isIosTarget ||
        (defaultTargetPlatform == TargetPlatform.android &&
            !(context.read<AppPreferences?>()?.isTelevision ?? false)));
