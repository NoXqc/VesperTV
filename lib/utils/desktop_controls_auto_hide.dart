import 'dart:async';

import 'package:flutter/widgets.dart';

/// Auto-hide timer for the desktop full-screen player controls (`!_touch && !_tv`).
///
/// The bar starts visible when entering full screen (from the guide's preview
/// or directly), hides automatically after [delay] (3 s) while playback is
/// playing, and reappears only on an explicit click (or keyboard/remote
/// shortcut), never on mouse hover/movement.
///
/// Interacting with the controls (pointer down/drag on a button or slider, or
/// a key while the bar has focus) resets the timer. While the mouse is over
/// the controls ([DesktopControlsHold]) they stay; the countdown starts again
/// when it leaves (a Windows viewer, 2026-12-25). While a modal route or
/// source drawer is open over the player, hiding is deferred until it closes.
/// While paused, the bar stays visible and re-arms as soon as playback resumes.
class DesktopControlsAutoHide {
  DesktopControlsAutoHide({
    required this.onHide,
    required this.isPlaying,
    required this.isObstructed,
    this.delay = const Duration(seconds: 3),
  });

  /// Invoked when the controls should hide.
  final void Function() onHide;

  /// Whether playback is currently playing (controls stay visible while paused).
  final bool Function() isPlaying;

  /// Whether a modal route or drawer covers the player (defers hiding).
  final bool Function() isObstructed;

  /// How long the controls remain visible before hiding automatically.
  final Duration delay;

  Timer? _timer;
  bool _disposed = false;
  int _activePointers = 0;

  /// The parts of the controls the mouse is over.
  final Set<Object> _mouseOver = {};

  /// The controls came up by themselves (the player opened, a channel zap)
  /// and the mouse hasn't moved on them since: one left lying where the bar
  /// comes up would keep it over the picture for good.
  bool _mouseResting = true;

  /// Whether a countdown timer is currently scheduled.
  bool get isArmed => _timer != null;

  /// Starts or restarts the hide countdown while [controlsVisible] is true.
  void arm({required bool controlsVisible}) {
    _cancelTimer();
    if (_disposed || !controlsVisible || _held) return;
    _timer = Timer(delay, _onTimeout);
  }

  bool get _held => _activePointers > 0 || _mouseOver.isNotEmpty;

  /// Cancels any pending countdown and clears tracked pointer holds (call when
  /// the controls are hidden or dismissed).
  void cancel() {
    _cancelTimer();
    _activePointers = 0;
    _mouseResting = false;
  }

  /// The controls are about to come up without the viewer asking for them:
  /// a mouse lying there doesn't hold them until it moves.
  void ignoreRestingMouse() => _mouseResting = true;

  /// The mouse is over [part] of the controls: they stay. [moved] = it moved
  /// there, not the controls coming up under it.
  void mouseOver(Object part, {required bool moved}) {
    if (_disposed) return;
    if (moved) _mouseResting = false;
    if (_mouseResting || !_mouseOver.add(part)) return;
    _cancelTimer();
  }

  /// The mouse left [part], or [part] is gone: the countdown starts again.
  void mouseLeft(Object part, {required bool controlsVisible}) {
    if (_mouseOver.remove(part)) arm(controlsVisible: controlsVisible);
  }

  /// Pauses auto-hide while a mouse button is held down on the control bar
  /// (e.g. clicking a button or dragging the volume/seek slider).
  void pointerDown({required bool controlsVisible}) {
    if (_disposed || !controlsVisible) return;
    _activePointers++;
    _cancelTimer();
  }

  /// Resumes the hide countdown once all held pointers on the control bar are
  /// released.
  void pointerUp({required bool controlsVisible}) {
    if (_activePointers > 0) _activePointers--;
    if (_activePointers == 0) arm(controlsVisible: controlsVisible);
  }

  /// Reacts to playback play/pause transitions: pausing cancels the countdown
  /// so the bar stays up; resuming starts a fresh countdown if none is running.
  void onPlayingChanged(bool playing, {required bool controlsVisible}) {
    if (_disposed) return;
    if (!playing) {
      _cancelTimer();
      return;
    }
    if (controlsVisible && _timer == null) {
      arm(controlsVisible: true);
    }
  }

  /// Permanently stops the timer when the screen disposes.
  void dispose() {
    _disposed = true;
    cancel();
  }

  void _cancelTimer() {
    _timer?.cancel();
    _timer = null;
  }

  void _onTimeout() {
    _timer = null;
    if (_disposed || _held) return;
    if (!isPlaying()) return;
    if (isObstructed()) {
      _timer = Timer(delay, _onTimeout);
      return;
    }
    onHide();
  }
}

/// A part of the desktop controls (the bar, the row with Back, the side
/// panel's tab): a mouse on it, or a button held down on it, keeps the
/// controls up ([DesktopControlsAutoHide]).
class DesktopControlsHold extends StatefulWidget {
  const DesktopControlsHold(
      {super.key,
      required this.autoHide,
      required this.controlsVisible,
      required this.child});

  final DesktopControlsAutoHide autoHide;
  final bool Function() controlsVisible;
  final Widget child;

  @override
  State<DesktopControlsHold> createState() => _DesktopControlsHoldState();
}

class _DesktopControlsHoldState extends State<DesktopControlsHold> {
  void _left() => widget.autoHide
      .mouseLeft(this, controlsVisible: widget.controlsVisible());

  void _up() =>
      widget.autoHide.pointerUp(controlsVisible: widget.controlsVisible());

  @override
  void dispose() {
    // A MouseRegion that goes away never says the mouse left it.
    _left();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MouseRegion(
        opaque: false,
        onEnter: (_) => widget.autoHide.mouseOver(this, moved: false),
        onHover: (_) => widget.autoHide.mouseOver(this, moved: true),
        onExit: (_) => _left(),
        child: Listener(
          onPointerDown: (_) => widget.autoHide
              .pointerDown(controlsVisible: widget.controlsVisible()),
          onPointerUp: (_) => _up(),
          onPointerCancel: (_) => _up(),
          child: widget.child,
        ),
      );
}
