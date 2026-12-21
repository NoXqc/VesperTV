import 'dart:async';

/// Auto-hide timer for the desktop full-screen player controls (`!_touch && !_tv`).
///
/// The bar starts visible when entering full screen (from the guide's preview
/// or directly), hides automatically after [delay] (3 s) while playback is
/// playing, and reappears only on an explicit click (or keyboard/remote
/// shortcut), never on mouse hover/movement.
///
/// Interacting with the controls (pointer down/drag on a button or slider, or
/// a key while the bar has focus) resets the timer. While a modal route or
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

  /// Whether a countdown timer is currently scheduled.
  bool get isArmed => _timer != null;

  /// Starts or restarts the hide countdown while [controlsVisible] is true.
  void arm({required bool controlsVisible}) {
    _cancelTimer();
    if (_disposed || !controlsVisible || _activePointers > 0) return;
    _timer = Timer(delay, _onTimeout);
  }

  /// Cancels any pending countdown and clears tracked pointer holds (call when
  /// the controls are hidden or dismissed).
  void cancel() {
    _cancelTimer();
    _activePointers = 0;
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
    if (_disposed || _activePointers > 0) return;
    if (!isPlaying()) return;
    if (isObstructed()) {
      _timer = Timer(delay, _onTimeout);
      return;
    }
    onHide();
  }
}
