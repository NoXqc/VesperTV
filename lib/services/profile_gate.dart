import 'dart:async';

import 'manage/managing.dart';

/// With Settings > Playlists & guide > Profiles > "Launch with profiles selector" on,
/// Back at the app's root returns to Who's watching instead of asking to
/// exit; Back there asks to exit (owner, 2026-10-29). Off = unchanged.
/// The app root (main.dart) registers how the selector is shown.
class ProfileGate {
  ProfileGate._();

  /// Set by the app root: Back at the app's root while a profile of another
  /// device is managed here (Manage) opens its page instead, whose Back is
  /// Done. True = handled.
  static bool Function()? managing;

  static bool Function()? _enabled;
  static Future<void> Function()? _show;

  static void register({
    required bool Function() enabled,
    required Future<void> Function() show,
  }) {
    _enabled = enabled;
    _show = show;
  }

  static void unregister() {
    _enabled = null;
    _show = null;
  }

  /// True when Back at the top screen would open the selector instead of
  /// leaving the app (Apple TV's Menu button: AppleTvMenu).
  static bool get wouldReturnToSelector =>
      Managing.on || (_show != null && (_enabled?.call() ?? false));

  /// True when Back was handled by opening the selector.
  static bool backToSelector() {
    if (managing?.call() ?? false) return true;
    final show = _show;
    if (show == null || !(_enabled?.call() ?? false)) return false;
    unawaited(show());
    return true;
  }
}
