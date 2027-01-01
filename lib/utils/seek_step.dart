// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import '../l10n/l10n.dart';
import 'skip_step.dart';

/// How far a TV remote's Left / Right seek in a movie or an episode (Amr
/// Mondy, Discord, 2026-12-31): seconds on the picture with nothing on
/// screen, and the seek bar's own, longer step. Apart from [SkipStep], the
/// -10 / +10 buttons (owner: "it's the seek itself"). Until the viewer
/// picks one, each follows Skip buttons, as the seek bar always did. Set
/// from the StorageService at startup and on change.
class SeekStep {
  SeekStep._();

  /// Seconds for Left / Right on the picture; 0 = off.
  static const pictureChoices = [0, 5, 10, 15, 30, 60];

  /// Seconds for one press on the seek bar.
  static const barChoices = [10, 30, 60, 120, 300, 600];

  static int? _picture;
  static int? _bar;

  static int get picture => _picture ?? SkipStep.seconds;
  static int get bar => _bar ?? SkipStep.seconds;

  /// null (or a value this version doesn't know) = follow Skip buttons.
  static set pictureChoice(int? s) =>
      _picture = pictureChoices.contains(s) ? s : null;
  static set barChoice(int? s) => _bar = barChoices.contains(s) ? s : null;

  static bool get onPicture => picture > 0;
  static Duration get pictureTap => Duration(seconds: picture);
  static Duration get barTap => Duration(seconds: bar);

  /// "10 s", "5 min", "Off".
  static String label(int seconds) => seconds <= 0
      ? tr('Off')
      : seconds < 60
          ? tr('{seconds} s', {'seconds': '$seconds'})
          : tr('{min} min', {'min': '${seconds ~/ 60}'});
}
