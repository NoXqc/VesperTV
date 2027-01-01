// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../utils/desktop_platform.dart';
import 'tv_canvas.dart';

/// Settings > Appearance > Size, language & clock > Zoom (computers): the
/// whole app drawn bigger, as [TvCanvas] does on Apple TV.
///
/// A computer on a living-room TV draws everything at a desk's size
/// (GitHub #93: text and posters far too small on Linux, with Interface size
/// Large, Guide text 160 % and GTK scaling all tried). 100 % unless picked:
/// then the app lays out and paints as if this widget weren't there.
class AppZoom extends StatelessWidget {
  const AppZoom({super.key, required this.child});

  final Widget child;

  /// As big as on an Android TV box, whatever the screen's size.
  static const String tvBox = 'tv';
  static const String none = '100';
  static const List<String> choices = [
    none,
    '125',
    '150',
    '175',
    '200',
    '250',
    tvBox,
  ];

  /// The viewer's choice. Set from the saved one before the first frame
  /// (main.dart), then by Settings ([AppPreferences.setAppZoom]).
  static final ValueNotifier<String> choice = ValueNotifier(none);

  static bool get supported => isDesktopTarget;

  /// How much bigger than laid out the app is drawn now; 1 everywhere but on
  /// a zoomed computer. For a rule about the screen itself ("a phone is under
  /// 600"): a zoomed 1080p one lays out 540 high, as a TV box does.
  static double get drawn => _drawn;
  static double _drawn = 1;

  static String valid(String? saved) => choices.contains(saved) ? saved! : none;

  /// The most a screen takes: a TV box's 960x540, which every screen was laid
  /// out for, is never cut. A small window isn't zoomed at all.
  static double limit(Size screen) =>
      math.max(1, math.min(screen.width / 960, screen.height / 540));

  static double scaleFor(Size screen, String choice) {
    final most = limit(screen);
    if (choice == tvBox) return most;
    return math.min(most, (int.tryParse(choice) ?? 100) / 100);
  }

  @override
  Widget build(BuildContext context) {
    // The same widgets at every zoom, 100 % included: without them there, a
    // change (or a window made small) would start the whole app again.
    return ValueListenableBuilder<String>(
      valueListenable: choice,
      child: child,
      builder: (context, choice, child) {
        final mq = MediaQuery.of(context);
        final scale = _drawn = scaleFor(mq.size, choice);
        final size = mq.size / scale;
        return FittedBox(
          fit: BoxFit.fill,
          alignment: Alignment.topLeft,
          child: SizedBox.fromSize(
            size: size,
            child: MediaQuery(
              data: scale == 1
                  ? mq
                  : mq.copyWith(
                      size: size,
                      devicePixelRatio: mq.devicePixelRatio * scale,
                      padding: mq.padding / scale,
                      viewPadding: mq.viewPadding / scale,
                      viewInsets: mq.viewInsets / scale,
                      systemGestureInsets: mq.systemGestureInsets / scale,
                    ),
              child: child!,
            ),
          ),
        );
      },
    );
  }
}
