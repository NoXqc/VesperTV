// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter/material.dart';

import '../../services/box_in_use.dart';
import '../../services/family_photos/family_album.dart';
import '../../services/screen_saver_art.dart';
import '../../services/screen_saver_state.dart';
import '../../services/sleep_timer.dart';
import '../../services/user_activity.dart';
import '../../widgets/pin_pad.dart' show pinPadRoute;
import '../../widgets/vesper_keyboard.dart';
import 'family_awake.dart';
import 'family_show.dart';
import 'family_ui.dart' show familyAddRoute;

/// Whether the photos start by themselves now, and whether the TV's own
/// screen saver is held back for them: only facts in, no clock and no
/// widgets, so every rule has its test.
@immutable
class FamilyShowRules {
  const FamilyShowRules({
    required this.idleMinutes,
    this.photos = true,
    this.foreground = true,
    this.playing = false,
    this.blocked = false,
    this.showing = false,
    this.asleep = false,
    required this.quiet,
  });

  /// Settings: "When nothing plays", 0 = off.
  final int idleMinutes;

  /// The album has at least one, or there are pictures of films to show.
  final bool photos;
  final bool foreground;

  /// A player, Multiview, music or a recording.
  final bool playing;

  /// A question, the PIN pad, Who's watching or a keyboard is open.
  final bool blocked;
  final bool showing;

  /// The Sleep timer stopped playback and nobody touched the remote since:
  /// the viewer sleeps, the TV should too.
  final bool asleep;

  /// How long nothing played and nobody pressed anything.
  final Duration quiet;

  /// The TV is kept on for the photos at most this long after the last key,
  /// waiting and showing together.
  static const longest = Duration(hours: 2);

  /// No TV's own screen saver comes sooner than this after a key: until then
  /// nothing has to be held back.
  static const soon = Duration(seconds: 45);

  bool get _may =>
      idleMinutes > 0 &&
      photos &&
      foreground &&
      !playing &&
      !blocked &&
      !showing &&
      !asleep &&
      // The clock was set back: no idea how long it was quiet.
      !quiet.isNegative &&
      quiet < longest;

  bool get start => _may && quiet >= Duration(minutes: idleMinutes);

  bool get keepAwake => _may && !start && quiet >= soon;

  /// How long the photos may then stay.
  Duration get limit => longest - quiet;
}

/// Starts [FamilyShow] by itself: after the Sleep timer stopped playback,
/// and when nothing plays and nobody touches the remote.
///
/// Nothing runs for a viewer who doesn't use it: no timer while "When
/// nothing plays" is off or there is nothing to show.
class FamilyShowStarter with WidgetsBindingObserver {
  FamilyShowStarter({
    required this.navigatorKey,
    required this.afterSleepMinutes,
    required this.idleMinutes,
    this.photosOn,
    this.art,
    this.onOpen,
    this.changes,
    this.blocked,
    FamilyAlbum? album,
    FamilyAwake? awake,
    @visibleForTesting DateTime Function()? now,
    @visibleForTesting Future<void> Function(Duration limit)? show,
  })  : _album = album ?? FamilyAlbum.instance,
        _awake = awake ?? FamilyAwake.instance,
        _now = now ?? DateTime.now,
        _show = show;

  final GlobalKey<NavigatorState> navigatorKey;

  /// Settings, read each time they matter. 0 = off.
  final int Function() afterSleepMinutes;
  final int Function() idleMinutes;

  /// What it shows: the album (null = yes), and the pictures of films and
  /// shows while this gives somebody to get them from.
  final bool Function()? photosOn;
  final ScreenSaverArt? Function()? art;
  final void Function(NavigatorState navigator, SaverTitle title)? onOpen;

  /// Says that one of them may have changed.
  final Listenable? changes;

  /// Something else in the app must stay on screen (Who's watching).
  final bool Function()? blocked;

  final FamilyAlbum _album;
  final FamilyAwake _awake;
  final DateTime Function() _now;
  final Future<void> Function(Duration limit)? _show;

  static const every = Duration(seconds: 15);

  Timer? _timer;
  late DateTime _since = _now();
  DateTime? _sleptAt;
  bool _shown = false, _looking = false, _over = false, _getting = false;

  /// Once, at the app root, after the Sleep timer has its `onExpire`.
  static FamilyShowStarter begin({
    required GlobalKey<NavigatorState> navigatorKey,
    required int Function() afterSleepMinutes,
    required int Function() idleMinutes,
    bool Function()? photosOn,
    ScreenSaverArt? Function()? art,
    void Function(NavigatorState navigator, SaverTitle title)? onOpen,
    Listenable? changes,
    bool Function()? blocked,
  }) =>
      FamilyShowStarter(
        navigatorKey: navigatorKey,
        afterSleepMinutes: afterSleepMinutes,
        idleMinutes: idleMinutes,
        photosOn: photosOn,
        art: art,
        onOpen: onOpen,
        changes: changes,
        blocked: blocked,
      )..attach();

  void attach() {
    WidgetsBinding.instance.addObserver(this);
    SleepTimer.instance.onStopped = sleepTimerStopped;
    _album.addListener(_arm);
    changes?.addListener(_arm);
    if (afterSleepMinutes() > 0 || idleMinutes() > 0) unawaited(_album.load());
    _arm();
  }

  void dispose() {
    _over = true;
    WidgetsBinding.instance.removeObserver(this);
    if (SleepTimer.instance.onStopped == sleepTimerStopped) {
      SleepTimer.instance.onStopped = null;
    }
    _album.removeListener(_arm);
    changes?.removeListener(_arm);
    _timer?.cancel();
    _awake.release(this);
  }

  bool get _foreground {
    final state = WidgetsBinding.instance.lifecycleState;
    return state == null || state == AppLifecycleState.resumed;
  }

  bool get _photos => (photosOn?.call() ?? true) && !_album.isEmpty;

  /// There is something to show.
  bool get _has => _photos || (art?.call()?.mayHave ?? false);

  /// The timer runs only while it can lead to something.
  void _arm() {
    if (_over) return;
    if (idleMinutes() > 0 && !_album.loaded) unawaited(_album.load());
    final wanted =
        idleMinutes() > 0 && (_photos || art?.call() != null) && _foreground;
    if (!wanted) {
      _timer?.cancel();
      _timer = null;
      _awake.release(this);
    } else if (_timer == null) {
      _since = _now();
      _timer = Timer.periodic(every, (_) => unawaited(look()));
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Back in the app: that was somebody, though no key of theirs came here.
    if (state == AppLifecycleState.resumed) {
      _since = _now();
      _sleptAt = null;
    }
    _arm();
  }

  // ---------------------------------------------------------- the Sleep timer

  Future<void> sleepTimerStopped() async {
    _sleptAt = _now();
    _awake.release(this);
    final minutes = afterSleepMinutes();
    if (minutes <= 0 || _over) return;
    await _album.load();
    // Somebody is there again: no.
    bool still() => !rules().playing && _sleptAt != null;
    if (!_has || !_foreground || _blocked || _showing) return;
    await _start(Duration(minutes: minutes), still);
  }

  // ------------------------------------------------------------ nothing plays

  bool get _showing => _shown || _getting || ScreenSaver.up;

  FamilyShowRules rules() {
    final now = _now();
    final input = UserActivity.lastInput;
    if (input != null && input.isAfter(_since)) _since = input;
    final slept = _sleptAt;
    if (slept != null && input != null && input.isAfter(slept)) {
      _sleptAt = null;
    }
    final playing = BoxInUse.reasonOf(
          player: (BoxInUse.playerOpen?.call() ?? false) ||
              BoxInUse.playerScreens > 0,
          multiview: BoxInUse.multiviewOpen > 0,
          music: BoxInUse.musicPlaying?.call() ?? false,
          recording: BoxInUse.recordingNow?.call() ?? false,
          lastInput: null,
          now: now,
        ) !=
        null;
    // A film that ended starts the wait, not the photos at once.
    if (playing) _since = now;
    return FamilyShowRules(
      idleMinutes: idleMinutes(),
      photos: _has,
      foreground: _foreground,
      playing: playing,
      blocked: _blocked,
      showing: _showing,
      asleep: _sleptAt != null,
      quiet: now.difference(_since),
    );
  }

  /// One look every [every].
  @visibleForTesting
  Future<void> look() async {
    // While the pictures come the TV is held on, whatever the rules say.
    if (_looking || _over || _getting) return;
    _looking = true;
    try {
      var r = rules();
      if ((r.keepAwake || r.start) &&
          !_awake.held &&
          await _awake.someoneElse()) {
        // Something this doesn't know keeps the screen on: it is looked at.
        _since = _now();
        return;
      }
      r = rules();
      if (r.start) {
        final limit = r.limit;
        debugPrint('FamilyPhotos: nothing played for '
            '${r.quiet.inMinutes} min');
        // Not waited for: it ends when somebody comes.
        unawaited(_start(limit, () => rules().start));
      } else if (r.keepAwake) {
        _awake.hold(this);
      } else {
        _awake.release(this);
      }
    } finally {
      _looking = false;
    }
  }

  /// [still]: asked again once the pictures are there (they may come from
  /// the network, and somebody may have taken the remote meanwhile).
  Future<void> _start(Duration limit, bool Function() still) async {
    if (_showing) return;
    final from = art?.call();
    var titles = const <SaverTitle>[];
    if (from != null) {
      _getting = true;
      // After the Sleep timer nothing else keeps the TV on while the
      // pictures come.
      _awake.hold(this);
      try {
        titles = await from.gather();
      } finally {
        _getting = false;
      }
      final nothing = titles.isEmpty && !_photos;
      if (nothing) _since = _now(); // not again in 15 seconds
      if (nothing ||
          _over ||
          !_foreground ||
          _blocked ||
          ScreenSaver.up ||
          !still()) {
        _awake.release(this);
        return;
      }
    }
    _shown = true;
    try {
      final show = _show;
      if (show != null) {
        await show(limit);
      } else {
        final nav = navigatorKey.currentState;
        if (nav != null) {
          final shown = FamilyShow.start(nav,
              album: _album,
              photos: photosOn?.call() ?? true ? null : const [],
              titles: titles,
              art: from,
              onOpen: onOpen,
              limit: limit);
          // The show holds the screen on itself from its first moment: let
          // go of ours once it does.
          Timer(const Duration(seconds: 2), () => _awake.release(this));
          await shown;
        }
      }
    } finally {
      _shown = false;
    }
  }

  // ----------------------------------------------------------- what is on top

  bool get _blocked {
    if (blocked?.call() ?? false) return true;
    if (VesperKeyboard.isOpen || _typing) return true;
    final nav = navigatorKey.currentState;
    if (nav == null) return true; // the splash, Who's watching
    final top = topRoute(nav);
    final name = top?.settings.name;
    // Add pictures from phone: its code is being scanned, or a phone sends.
    return top is PopupRoute || name == pinPadRoute || name == familyAddRoute;
  }

  /// The system's keyboard: a field that takes letters has the focus.
  static bool get _typing {
    final context = FocusManager.instance.primaryFocus?.context;
    if (context == null || !context.mounted) return false;
    final field = context.findAncestorStateOfType<EditableTextState>();
    return field != null && !field.widget.readOnly;
  }

  /// The route on top, which Navigator doesn't tell: popUntil asks about it
  /// first and pops nothing when the answer is yes.
  static Route<dynamic>? topRoute(NavigatorState nav) {
    Route<dynamic>? top;
    nav.popUntil((route) {
      top = route;
      return true;
    });
    return top;
  }
}
