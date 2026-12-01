import 'dart:async';

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

import 'cloud_sync.dart';
import 'cloud_transfer.dart' show CloudTransfer;
import 'device_memory_service.dart' show DeviceTypeService;
import 'device_transfer.dart' show TransferException;
import 'perf_diagnostics.dart';
import '../utils/constants.dart';
import '../utils/desktop_platform.dart' show isAppleTv;
import 'storage_service.dart';
import 'sync_merge.dart' show keepSyncListWhenMissing, syncViewerIds;

/// What Settings > Sync shows (dev-notes/cloud-sync.md).
enum SyncStatus {
  /// This device doesn't sync.
  off,

  /// Linked; [CloudSyncService.lastSync] says when it last worked.
  on,

  /// The sync code was reset on another device: link this one again.
  revoked,

  /// The sync already has [kSyncMaxDevices] devices, so this one was
  /// refused (joining, or its slot expired after 30 days unused). It
  /// doesn't sync; one of the others must stop syncing first, or it
  /// removes one in Devices on this sync ([CloudSyncService.canListDevices]).
  full,

  /// Another device removed this one in Devices on this sync: link it
  /// again to sync.
  removed,
}

/// This device as Devices on this sync shows it: the model on Android,
/// the computer's name, else the kind of device.
Future<SyncDeviceLabel> describeSyncDevice() async {
  var app = '';
  try {
    app = (await PackageInfo.fromPlatform()).version;
  } catch (_) {}
  if (isAppleTv) return SyncDeviceLabel(name: 'Apple TV', kind: 'tv', app: app);
  if (Platform.isAndroid) {
    Future<String> prop(String name) async {
      try {
        return '${(await Process.run('getprop', [name])).stdout}'.trim();
      } catch (_) {
        return '';
      }
    }

    final maker = await prop('ro.product.manufacturer');
    final model = await prop('ro.product.model');
    var tv = false;
    try {
      tv = await DeviceTypeService.isTelevision();
    } catch (_) {}
    return SyncDeviceLabel(
        name: syncDeviceName(maker, model,
            fallback: tv ? 'Android TV' : 'Android'),
        kind: tv ? 'tv' : 'phone',
        app: app);
  }
  if (Platform.isIOS) {
    return SyncDeviceLabel(name: 'iPhone / iPad', kind: 'phone', app: app);
  }
  final os = Platform.isWindows
      ? 'Windows'
      : Platform.isMacOS
          ? 'Mac'
          : Platform.isLinux
              ? 'Linux'
              : Platform.operatingSystem;
  var host = '';
  try {
    host = Platform.localHostname.split('.').first;
  } catch (_) {}
  return SyncDeviceLabel(
      name: host.isEmpty || host == 'localhost' ? os : '$os · $host',
      kind: 'computer',
      app: app);
}

/// "onn" + "onn 4K Pro Streaming Device" -> the model alone; a model
/// without its maker gets it in front ("Homatics Box R 4K Plus").
@visibleForTesting
String syncDeviceName(String maker, String model, {required String fallback}) {
  maker = maker.trim();
  model = model.trim();
  if (model.isEmpty) return maker.isEmpty ? fallback : maker;
  if (maker.isEmpty || model.toLowerCase().startsWith(maker.toLowerCase())) {
    return model;
  }
  return '${maker[0].toUpperCase()}${maker.substring(1)} $model';
}

/// The app's cloud sync: owns the [SyncEngine], keeps its state in the
/// support folder, and is what the Settings > Sync screen calls. Every
/// action throws [TransferException] when the relay can't be reached
/// (same errors and messages as Transfer).
///
/// When to sync (start, resume, after changes, every 5 minutes) and
/// applying other devices' changes to the running app are wired by the
/// app, not the screen.
class CloudSyncService extends ChangeNotifier {
  CloudSyncService(this._storage, {SyncStore? store}) : _store = store;

  final StorageService _storage;
  SyncStore? _store;
  SyncEngine? _engine;

  SyncStatus _status = SyncStatus.off;
  SyncStatus get status => _status;

  DateTime? _lastSync;
  DateTime? get lastSync => _lastSync;

  bool _syncing = false;
  bool get syncing => _syncing;

  /// Settings from other devices waiting for the next launch (playlists,
  /// Media Hub sources...): the Sync screen offers Restart now.
  bool _restartNeeded = false;
  bool get restartNeeded => _restartNeeded;

  /// The last sync's error, cleared by the next success.
  TransferException? _lastError;
  TransferException? get lastError => _lastError;

  /// The sync that refused this device for the limit (memory only, until
  /// the app closes): Devices on this sync can still list it and make
  /// room, then [joinAgain].
  ({List<int> secret, String? deviceId})? _refused;

  /// Whether Settings can show Devices on this sync.
  bool get canListDevices =>
      _status == SyncStatus.on ||
      (_status == SyncStatus.full && _refused != null);

  /// Tests: what [describeSyncDevice] gives.
  @visibleForTesting
  static Future<SyncDeviceLabel> Function() describe = describeSyncDevice;

  Future<String?>? _label;
  Future<String?> _deviceLabel() => _label ??= describe()
      .then<String?>((l) => l.encode())
      .catchError((Object _) => null);

  Future<SyncEngine> _ensureEngine() async {
    final existing = _engine;
    if (existing != null) return existing;
    _store ??= FileSyncStore(
        '${(await getApplicationSupportDirectory()).path}/cloud_sync.json');
    return _engine = SyncEngine(_store!, _StorageSyncData(_storage),
        newestFirst: isHistoryKey,
        keepWhenMissing: (key) {
          final viewers = {
            AppConstants.mainViewerId,
            for (final p in _storage.getViewerProfiles()) p.id,
          };
          return keepHistoryWhenMissing(key, viewers) ||
              keepSyncListWhenMissing(key, viewers);
        },
        keepWhenServerMissing: (key, server) =>
            keepSyncListWhenMissing(key, syncViewerIds(server)));
  }

  /// Reads the saved state; call once at startup.
  Future<void> init() async {
    final engine = await _ensureEngine();
    final state = await engine.store.load();
    _status = state == null ? SyncStatus.off : SyncStatus.on;
    _lastSync = state?.lastSync;
    notifyListeners();
  }

  /// First device: a new sync from this device's data.
  Future<void> setUp() async {
    final engine = await _ensureEngine();
    await engine.start(newSyncSecret());
    _status = SyncStatus.on;
    await syncNow();
  }

  /// Joins the sync a 16-digit link code points to (shown on a linked
  /// device). Throws [TransferException] (`notFound` = wrong or expired).
  Future<void> joinWithLinkCode(String code) async {
    final secret = await downloadSyncLink(code);
    await _join(secret);
  }

  /// Joins with a recovery code. False when the code isn't valid (typo);
  /// a valid code whose sync was deleted after 3 months unused starts a
  /// new one from this device.
  Future<bool> joinWithRecoveryCode(String code) async {
    final secret = parseSyncRecoveryCode(code);
    if (secret == null) return false;
    await _join(secret);
    return true;
  }

  /// Throws [SyncDeviceLimit] when the sync already has its devices
  /// (nothing is kept on this device then).
  Future<void> _join(List<int> secret) async {
    final engine = await _ensureEngine();
    await engine.start(secret);
    _status = SyncStatus.on;
    await syncNow();
    if (_status == SyncStatus.full) {
      throw const SyncDeviceLimit(kSyncMaxDevices);
    }
  }

  /// Devices on this sync: its places, most recently seen first, with the
  /// names the devices sealed. Throws [TransferException].
  Future<SyncDeviceSlots> devices() async {
    final who = await _devicesAccess();
    if (who == null) return const SyncDeviceSlots(kSyncMaxDevices, []);
    final label = await _deviceLabel();
    final client = await SyncClient.forSecret(who.secret,
        deviceId: who.deviceId, label: _status == SyncStatus.on ? label : null);
    try {
      return await client.devices();
    } on SyncRevoked {
      await _onRevokedOutsideSync();
      return const SyncDeviceSlots(kSyncMaxDevices, []);
    } finally {
      client.close();
    }
  }

  /// Frees another device's place ([SyncDeviceSlot.id]): it stops syncing
  /// at its next sync. Throws [TransferException].
  Future<void> removeDevice(String slot) async {
    final who = await _devicesAccess();
    if (who == null) return;
    final client = await SyncClient.forSecret(who.secret);
    try {
      await client.removeDevice(slot);
      debugPrint('Sync: removed a device from this sync');
    } on SyncRevoked {
      await _onRevokedOutsideSync();
    } finally {
      client.close();
    }
  }

  /// Joins the sync that refused this device again, once a place is free.
  /// Throws [SyncDeviceLimit] when it's still full.
  Future<void> joinAgain() async {
    final refused = _refused;
    if (refused == null) return;
    await _join(refused.secret);
  }

  Future<({List<int> secret, String? deviceId})?> _devicesAccess() async {
    if (_status == SyncStatus.full) return _refused;
    if (_status != SyncStatus.on) return null;
    final state = await (await _ensureEngine()).store.load();
    return state == null
        ? null
        : (secret: state.secret, deviceId: state.deviceId);
  }

  Future<void> _onRevokedOutsideSync() async {
    if (_status != SyncStatus.on) return;
    await (await _ensureEngine()).stop();
    _status = SyncStatus.revoked;
    notifyListeners();
  }

  /// A 16-digit code (10 minutes) for linking another device; null when
  /// this device doesn't sync.
  Future<CloudTransfer?> createLinkCode() async {
    final state = await (await _ensureEngine()).store.load();
    if (state == null) return null;
    return uploadSyncLink(state.secret);
  }

  /// The recovery code ("ABCD-EFGH-…"); null when not syncing. The screen
  /// asks for the profile PIN first when one is set.
  Future<String?> recoveryCode() async {
    final state = await (await _ensureEngine()).store.load();
    return state == null ? null : syncRecoveryCode(state.secret);
  }

  /// Reset sync code: a new secret holds the data from now on. The old
  /// one's encrypted data and device slots are removed from the server
  /// (only a small "reset" marker stays 30 days, so devices still on it
  /// stop and must be linked again). Returns the new recovery code.
  Future<String> resetCode() async {
    final engine = await _ensureEngine();
    final old = await engine.store.load();
    if (old != null) {
      final client =
          await SyncClient.forSecret(old.secret, deviceId: old.deviceId);
      try {
        await client.revoke();
      } finally {
        client.close();
      }
    }
    final secret = newSyncSecret();
    await engine.start(secret, deviceId: old?.deviceId);
    _status = SyncStatus.on;
    await syncNow();
    return syncRecoveryCode(secret);
  }

  /// Stops syncing on this device and frees its slot on the server; its
  /// data stays, the other devices keep syncing.
  Future<void> stop() async {
    await (await _ensureEngine()).stop(leave: true);
    _status = SyncStatus.off;
    _lastSync = null;
    _restartNeeded = false;
    _lastError = null;
    notifyListeners();
  }

  /// One sync now. Returns how many settings changed here from other
  /// devices (0 when not syncing or on error; see [lastError]).
  /// [pushLocal]: see [SyncEngine.sync] (false only before the services
  /// load, [syncBeforeLoad]).
  Future<int> syncNow({bool pushLocal = true}) async {
    if (_status != SyncStatus.on) return 0;
    final engine = await _ensureEngine();
    _syncing = true;
    _lastAttempt = DateTime.now();
    notifyListeners();
    final watch = Stopwatch()..start();
    try {
      engine.deviceLabel = await _deviceLabel();
      // Checked per key when the merge decides, so a sync that started
      // before the services loaded still holds what they now own.
      final result = await PerfDiagnostics.task(
          'sync',
          () => engine.sync(
              pushLocal: pushLocal,
              applyNow: (key) =>
                  !_appLoaded ||
                  _isFileKey(key) ||
                  StorageService.isLiveSyncKey(key)));
      _lastError = null;
      _lastSync = DateTime.now();
      _refused = null;
      if (result == null) return 0;
      _restartNeeded = _appLoaded && result.deferred > 0;
      debugPrint('Sync: ${result.pulled} in, ${result.deferred} held, '
          '${result.pushed ? 'pushed ${(result.bytes / 1024).round()} KB' : result.pushLater ? 'nothing new, own changes go up after launch' : 'nothing pushed'}'
          '${result.busy ? ', busy (retry later)' : ''}, '
          '${watch.elapsedMilliseconds} ms');
      if (_appLoaded && result.applied.isNotEmpty) {
        onApplied?.call(result.applied);
      }
      return result.pulled;
    } on SyncRevoked {
      debugPrint('Sync: code was reset on another device');
      await engine.stop();
      _status = SyncStatus.revoked;
      return 0;
    } on SyncDeviceLimit catch (e) {
      debugPrint('Sync: refused, the sync already has ${e.max} devices');
      final state = await engine.store.load();
      _refused = state == null
          ? null
          : (secret: state.secret, deviceId: state.deviceId);
      await engine.stop();
      _status = SyncStatus.full;
      return 0;
    } on SyncRemoved {
      debugPrint('Sync: removed on another device');
      await engine.stop();
      _status = SyncStatus.removed;
      _refused = null;
      return 0;
    } on TransferException catch (e) {
      debugPrint('Sync: failed (${e.kind.name}) after '
          '${watch.elapsedMilliseconds} ms');
      _lastError = e;
      return 0;
    } on SyncConflict {
      // Three uploads lost the race in a row: next sync tries again.
      debugPrint('Sync: lost the race 3 times, later');
      return 0;
    } finally {
      _syncing = false;
      notifyListeners();
    }
  }

  // ------------------------------------------------------------- lifecycle

  /// How long the splash waits for the sync before the services load.
  static const coldBudget = Duration(seconds: 4);

  /// Sync on its own every this long while the app is open.
  static const _every = Duration(minutes: 5);

  /// Changes noticed by [noteLocalChange] go up at most this often (watch
  /// positions change every few seconds while playing).
  static const _changeEvery = Duration(minutes: 2);

  bool _appLoaded = false;
  DateTime? _lastAttempt;
  Timer? _periodic;
  Timer? _changeTimer;

  /// Called with the keys a live sync wrote, so the app can reload what
  /// holds them (favourites, hidden groups, positions, palette).
  void Function(Set<String> keys)? onApplied;

  /// The sync before the services load (they read storage once): every
  /// key may be written here. Waits at most [coldBudget]; a slower sync
  /// keeps going and holds what the services own from then on.
  /// Pull only: this device's own changes wait for [pushPending].
  Future<void> syncBeforeLoad() async {
    if (_status != SyncStatus.on) return;
    await syncNow(pushLocal: false).timeout(coldBudget, onTimeout: () => 0);
  }

  /// Every launch, before the services load: writes what earlier syncs
  /// held for a launch (playlists, settings, editor changes; everything
  /// after a join that remapped ids) from this device's own sync file, no
  /// network ([SyncEngine.applyHeld]). With Fast startup nothing else did
  /// since 1.0.71, so those never arrived. Costs one file check when
  /// nothing is held ([FileSyncStore.hasHeld]).
  Future<void> applyHeldBeforeLoad() async {
    final engine = await _ensureEngine();
    final store = engine.store;
    if (store is FileSyncStore && !store.hasHeld()) return;
    final watch = Stopwatch()..start();
    await init();
    if (_status != SyncStatus.on) return;
    final result = await engine.applyHeld();
    if (store is FileSyncStore) store.markChecked();
    debugPrint('Sync: launch wrote ${result?.pulled ?? 0} held settings '
        'from this device\'s sync file, ${watch.elapsedMilliseconds} ms');
  }

  /// Fast startup: the launch doesn't wait for the server (the state file
  /// + the round trip cost ~1.8 s of every cold launch on the Homatics,
  /// owner 2026-11-19). Called once the services are loaded and [onApplied]
  /// is set: like the 5-minute sync, live-safe keys (favourites, hidden
  /// groups, positions, palette) apply now, the rest at the next launch.
  Future<void> initAndPullAfterLaunch() async {
    await init();
    if (_status != SyncStatus.on) return;
    _appLoaded = true;
    await syncNow(pushLocal: false);
  }

  /// After the launch (main.dart, past StartupQuiet): sends what
  /// [syncBeforeLoad] left pending, if anything.
  Future<void> pushPending() async {
    if (_status != SyncStatus.on) return;
    final engine = await _ensureEngine();
    if (await PerfDiagnostics.task('sync', engine.hasLocalChanges)) {
      await syncNow();
    }
  }

  /// The services are up: from now on only live-safe keys are written,
  /// and sync runs on a timer, on resume and after changes.
  void startAutomatic() {
    _appLoaded = true;
    _periodic?.cancel();
    _periodic = Timer.periodic(_every, (_) => unawaited(syncNow()));
  }

  /// The app came back to the screen.
  void onResumed() {
    final last = _lastAttempt;
    if (last != null && DateTime.now().difference(last) < _changeEvery) {
      return;
    }
    unawaited(syncNow());
  }

  /// Something the user owns may have changed (favourites, positions…):
  /// syncs within [_changeEvery] if it really differs from the server's.
  void noteLocalChange() {
    if (_status != SyncStatus.on || _changeTimer != null) return;
    final last = _lastAttempt;
    final wait = last == null
        ? const Duration(seconds: 10)
        : _changeEvery - DateTime.now().difference(last);
    _changeTimer =
        Timer(wait.isNegative ? const Duration(seconds: 10) : wait, () async {
      _changeTimer = null;
      final engine = await _ensureEngine();
      if (await engine.hasLocalChanges()) await syncNow();
    });
  }

  @override
  void dispose() {
    _periodic?.cancel();
    _changeTimer?.cancel();
    super.dispose();
  }
}

/// Sync keys for files rather than prefs: `file:<cache name>`. Only the
/// Continue Watching histories (re-read by `PlaybackService.reloadForViewer`).
const _filePrefix = 'file:';

bool _isFileKey(String key) => key.startsWith(_filePrefix);

/// A Continue Watching file missing here is "unknown" (Android emptied the
/// cache folder: sync writes it back) only while its viewer still exists;
/// a deleted profile's file is a real removal, or the profile's history
/// would come back and stay on the server for good.
bool keepHistoryWhenMissing(String key, Set<String> viewerIds) {
  if (!_isFileKey(key)) return false;
  final name = key.substring(_filePrefix.length);
  const viewerPrefix = 'recently_played_vp_';
  return !name.startsWith(viewerPrefix) ||
      viewerIds.contains(name.substring(viewerPrefix.length));
}

/// Newest-first lists: Continue Watching and Media Hub Recently watched.
bool isHistoryKey(String key) =>
    _isFileKey(key) || key.startsWith(AppConstants.keyArchiveHistory);

class _StorageSyncData implements SyncData {
  _StorageSyncData(this.storage);
  final StorageService storage;

  @override
  Future<Map<String, Object?>> exportForSync() async => {
        ...storage.exportForSync(),
        for (final e in (await storage.recentlyPlayedFiles()).entries)
          '$_filePrefix${e.key}': {'t': 's', 'v': e.value},
      };

  @override
  Future<void> applySyncChanges(
      Map<String, Object?> changed, Set<String> removed) async {
    String? file(String key) {
      final name = key.substring(_filePrefix.length);
      return StorageService.isRecentlyPlayedFile(name) ? name : null;
    }

    for (final e in changed.entries) {
      if (!_isFileKey(e.key)) continue;
      final name = file(e.key);
      final v = e.value is Map ? (e.value as Map)['v'] : null;
      if (name != null && v is String) await storage.writeCacheFile(name, v);
    }
    for (final key in removed.where(_isFileKey)) {
      final name = file(key);
      if (name != null) await storage.deleteCacheFile(name);
    }
    await storage.applySyncChanges({
      for (final e in changed.entries)
        if (!_isFileKey(e.key)) e.key: e.value
    }, removed.where((k) => !_isFileKey(k)).toSet());
  }
}
