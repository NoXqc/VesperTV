import 'package:flutter/foundation.dart';

import 'app_update_service.dart';
import 'storage_service.dart';

/// How a new version is announced (Settings > Backup & devices > When an
/// update is out; this device only). Reddit, 2026-12-31: "is there a way to stop the
/// update pop-up from showing? ... I have family members in another house
/// that use the app and are not tech-savvy. They get stuck when they see any
/// pop-up."
enum UpdateReminder {
  /// The window at launch (`widgets/update_prompt.dart`). The default.
  popup,

  /// No window: a gold dot on Settings ([WaitingUpdate]) and the version
  /// ready in Check for Updates.
  quiet;

  static UpdateReminder parse(String? saved) =>
      saved == quiet.name ? quiet : popup;
}

/// The version a Quiet device hasn't installed yet. Everything that leads to
/// Check for Updates shows a gold dot while there is one
/// (`widgets/update_dot.dart`).
class WaitingUpdate {
  WaitingUpdate._();

  static final ValueNotifier<UpdateInfo?> notifier = ValueNotifier(null);

  static UpdateInfo? get value => notifier.value;

  /// The newest version a check of this run found, Pop-up or not: the dot
  /// shows as soon as it is picked.
  static UpdateInfo? _found;

  /// Settings' row: saved, and the dot at once, or gone with Pop-up.
  static Future<void> setReminder(StorageService storage, String saved) async {
    await storage.setUpdateReminder(UpdateReminder.parse(saved).name);
    note(storage, _found);
  }

  /// Tests, with LaunchUpdate.reset.
  static void reset() => notifier.value = _found = null;

  /// A check's answer ([update] null = up to date), or the reminder changed.
  /// Never on Pop-up, nor for the version the viewer skipped.
  static void note(StorageService? storage, UpdateInfo? update) {
    _found = update;
    final waits = update != null &&
        storage != null &&
        UpdateReminder.parse(storage.getUpdateReminder()) ==
            UpdateReminder.quiet &&
        storage.getSkippedUpdateVersion() != update.version;
    notifier.value = waits ? update : null;
  }
}
