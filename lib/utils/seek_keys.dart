// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/services.dart';

import 'skip_step.dart';

/// A computer keyboard's skips on a movie, an episode or a recording, small
/// to large as in mpv, MPlayer and Kodi (Ruben2020, Discord, 2026-12-25):
/// Left / Right = the Skip buttons setting (10 s), Down / Up = [arrows],
/// Page Down / Page Up = [pages]. On a live channel those keys keep their
/// jobs (channels, side panel).
class SeekKeys {
  const SeekKeys({this.arrows = defaultArrows, this.pages = defaultPages});

  /// Seconds for Up / Down (Settings > Playback).
  final int arrows;

  /// Seconds for Page Up / Page Down.
  final int pages;

  static const arrowChoices = [30, 60, 120, 300];
  static const pageChoices = [300, 600, 900, 1800];
  static const defaultArrows = 60;
  static const defaultPages = 600;

  /// How far [key] moves (negative = back); null = not one of these keys.
  Duration? stepOf(LogicalKeyboardKey key) => switch (key) {
        LogicalKeyboardKey.arrowLeft => -SkipStep.tap,
        LogicalKeyboardKey.arrowRight => SkipStep.tap,
        LogicalKeyboardKey.arrowDown => Duration(seconds: -arrows),
        LogicalKeyboardKey.arrowUp => Duration(seconds: arrows),
        LogicalKeyboardKey.pageDown => Duration(seconds: -pages),
        LogicalKeyboardKey.pageUp => Duration(seconds: pages),
        _ => null,
      };

  /// Where a skip of [amount] from [from] lands in a title of [duration]
  /// (zero = not known). A jump of more than a skip button's stops
  /// [endRoom] before the end: ten minutes ahead in the last ten would
  /// close the title and forget its place.
  static Duration land(Duration from, Duration amount, Duration duration) {
    final target = from + amount;
    if (target < Duration.zero) return Duration.zero;
    if (duration <= Duration.zero) return target;
    if (amount > SkipStep.tap) {
      final last = duration - endRoom;
      if (target > last) return from > last ? from : last;
    }
    return target > duration ? duration : target;
  }

  static const endRoom = Duration(seconds: 10);
}
