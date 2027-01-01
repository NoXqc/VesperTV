// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

// LOG-KYJKSN (2026-12-31): an iPhone with every favourite and own group of
// its household and no playlist at all. A join writes favourites at once;
// the playlists and profiles wait for a restart in the sync's own file,
// which Stop syncing deleted.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/playlist_profile.dart';
import 'package:nox_iptv/services/cloud_sync.dart';
import 'package:nox_iptv/services/cloud_sync_service.dart';
import 'package:nox_iptv/services/cloud_transfer.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/sync_parts.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MemoryStore implements SyncStore {
  SyncState? state;
  @override
  Future<SyncState?> load() async => state;
  @override
  Future<void> save(SyncState? s) async => state = s;
}

/// The household's TV.
class _Device implements SyncData {
  _Device(this.values);
  final Map<String, Object?> values;
  final store = _MemoryStore();
  late final engine = SyncEngine(store, this);

  @override
  Future<Map<String, Object?>> exportForSync() async => {...values};

  @override
  Future<void> applySyncChanges(
      Map<String, Object?> changed, Set<String> removed) async {
    values
      ..removeWhere((k, _) => removed.contains(k))
      ..addAll(changed);
  }

  List<String> get playlists => [
        for (final p in jsonDecode(
            ((values[AppConstants.keyPlaylists] as Map?)?['v'] ?? '[]')
                as String) as List)
          '${(p as Map)['id']}'
      ];
}

Map<String, Object?> l(List<String> v) => {'t': 'l', 'v': v};
Map<String, Object?> s(Object v) => {'t': 's', 'v': jsonEncode(v)};

PlaylistProfile playlist(String id) => PlaylistProfile(
    id: id,
    name: id,
    mode: 'm3u',
    m3uUrl: 'http://example.com/$id.m3u',
    enabled: true,
    sortOrder: 0,
    createdAt: DateTime(2026));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Process? relay;
  Directory? vault;

  setUpAll(() async {
    HttpOverrides.global = null;
    vault = await Directory.systemTemp.createTemp('sync_vault');
    const port = 18957;
    for (final exe in ['python3', 'python']) {
      try {
        relay = await Process.start(exe, [
          'tools/pair_relay/relay.py'
        ], environment: {
          'PAIR_PORT': '$port',
          'PAIR_PAGE': 'assets/pair/pair.html',
          'PAIR_VAULT_DIR': vault!.path,
          'PAIR_SYNC_REQUIRE_DEVICE': '0',
        });
        break;
      } on ProcessException {
        continue;
      }
    }
    cloudTransferBase = 'http://127.0.0.1:$port';
    for (var n = 0; n < 50; n++) {
      try {
        final s = await Socket.connect('127.0.0.1', port);
        s.destroy();
        return;
      } catch (_) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    }
    relay?.kill();
    relay = null;
  });

  tearDownAll(() async {
    relay?.kill();
    await vault?.delete(recursive: true);
  });

  late StorageService storage;
  late _MemoryStore store;
  late Map<String?, _MemoryStore> left;

  CloudSyncService service() => CloudSyncService(storage,
      store: store, leftStore: (id) => left[id] ??= _MemoryStore());

  /// A TV with its playlist, and a new phone that joined it while running:
  /// favourites here, the playlist and the profiles wait for a restart.
  Future<(_Device, CloudSyncService, String)> joined() async {
    final tv = _Device({
      AppConstants.keyPlaylists: s([playlist('p1').toJson()]),
      AppConstants.keyViewerProfiles: s([
        {'id': 'main', 'name': 'Main'},
        {'id': 'kid', 'name': 'Kid', 'createdAt': 1}
      ]),
      AppConstants.keyFavorites: l(['p1::a', 'p1::b']),
      '${AppConstants.keySyncDevicePrefix}tv': s({'name': 'TV'}),
    });
    await tv.engine.start(newSyncSecret());
    await tv.engine.sync();
    final code = syncRecoveryCode(tv.store.state!.secret);
    SharedPreferences.setMockInitialValues({});
    storage = StorageService();
    await storage.init();
    store = _MemoryStore();
    left = {};
    final phone = service();
    await phone.init();
    phone.startAutomatic();
    await phone.joinWithRecoveryCode(code);
    expect(storage.getFavorites(), {'p1::a', 'p1::b'});
    expect(storage.getPlaylists(), isEmpty);
    expect(phone.restartNeeded, isTrue);
    return (tv, phone, code);
  }

  /// The next start: a new service over what is saved.
  Future<CloudSyncService> restart(CloudSyncService old) async {
    old.dispose();
    final next = service();
    await next.applyHeldBeforeLoad();
    await next.init();
    return next;
  }

  List<String> here() => [for (final p in storage.getPlaylists()) p.id];

  test('sync stopped before the restart: the playlist still comes', () async {
    if (relay == null) return markTestSkipped('python not found');
    final (_, phone, _) = await joined();
    await phone.stop();
    expect(phone.status, SyncStatus.off);
    expect(store.state, isNull);
    // The Sync page keeps asking for the restart, and says for what.
    expect(phone.restartNeeded, isTrue);
    expect(phone.waitingParts, containsAll(<SyncPart?>[SyncPart.playlists]));
    // No way back into the sync stays on the device, nor its notes.
    final kept = left[null]!.state!;
    expect(kept.secret, everyElement(0));
    expect(kept.deviceId, isNull);
    expect(
        {...kept.deferred.keys, ...kept.base!.values.keys}.any(isSyncNoteKey),
        isFalse);

    final next = await restart(phone);
    expect(here(), ['p1']);
    expect([for (final p in storage.getViewerProfiles()) p.id],
        containsAll(['kid']));
    expect(storage.getFavorites(), {'p1::a', 'p1::b'});
    expect(next.status, SyncStatus.off);
    expect(next.restartNeeded, isFalse);
    expect(left[null]!.state, isNull, reason: 'written once');

    // Deleted here afterwards: it stays deleted.
    await storage.setPlaylists([]);
    final again = await restart(next);
    expect(here(), isEmpty);
    again.dispose();
  });

  test('stopped, then a sync of its own (the iPhone in LOG-KYJKSN)', () async {
    if (relay == null) return markTestSkipped('python not found');
    final (tv, phone, _) = await joined();
    await phone.stop();
    await phone.setUp();
    expect(phone.restartNeeded, isTrue);
    final next = await restart(phone);
    expect(here(), ['p1']);
    // And up into its own sync.
    await next.syncNow();
    expect((store.state!.base!.values[AppConstants.keyPlaylists] as Map)['v'],
        contains('"p1"'));
    // The TV's sync is not touched.
    await tv.engine.sync();
    expect(tv.playlists, ['p1']);
    next.dispose();
  });

  test('stopped and joined again before the restart: one playlist', () async {
    if (relay == null) return markTestSkipped('python not found');
    final (tv, phone, code) = await joined();
    await phone.stop();
    await phone.joinWithRecoveryCode(code);
    final next = await restart(phone);
    expect(here(), ['p1']);
    await next.syncNow();
    await tv.engine.sync();
    expect(here(), ['p1']);
    expect(tv.playlists, ['p1']);
    next.dispose();
  });

  test('what was added here meanwhile stays', () async {
    if (relay == null) return markTestSkipped('python not found');
    final (_, phone, _) = await joined();
    await phone.stop();
    await storage.setPlaylists([playlist('mine')]);
    await storage.setFavorites({'p1::a', 'mine::x'});
    final next = await restart(phone);
    expect(here(), unorderedEquals(['p1', 'mine']));
    expect(storage.getFavorites(), {'p1::a', 'mine::x'});
    next.dispose();
  });

  test('two syncs stopped before one restart: both', () async {
    if (relay == null) return markTestSkipped('python not found');
    final (_, phone, _) = await joined();
    await phone.stop();
    final other = _Device({
      AppConstants.keyPlaylists: s([playlist('p2').toJson()]),
    });
    await other.engine.start(newSyncSecret());
    await other.engine.sync();
    await phone
        .joinWithRecoveryCode(syncRecoveryCode(other.store.state!.secret));
    await phone.stop();
    final next = await restart(phone);
    expect(here(), unorderedEquals(['p1', 'p2']));
    next.dispose();
  });

  test('a new sync code before the restart keeps it too', () async {
    if (relay == null) return markTestSkipped('python not found');
    final (_, phone, _) = await joined();
    await phone.resetCode();
    final next = await restart(phone);
    expect(here(), ['p1']);
    next.dispose();
  });

  test('a restore replaces the setup: nothing of the old sync over it',
      () async {
    if (relay == null) return markTestSkipped('python not found');
    final (_, phone, _) = await joined();
    await phone.stop();
    await phone.forgetLeft();
    expect(phone.restartNeeded, isFalse);
    final next = await restart(phone);
    expect(here(), isEmpty);
    next.dispose();
  });

  test('nothing waiting: nothing kept', () async {
    if (relay == null) return markTestSkipped('python not found');
    final (_, phone, _) = await joined();
    final next = await restart(phone);
    expect(here(), ['p1']);
    await next.stop();
    expect(left[null]?.state, isNull);
    expect(next.restartNeeded, isFalse);
    next.dispose();
  });

  test('the file on the device', () async {
    if (relay == null) return markTestSkipped('python not found');
    final (_, phone, _) = await joined();
    final dir = await Directory.systemTemp.createTemp('vesper_left_');
    addTearDown(() => dir.delete(recursive: true));
    final file = FileSyncStore('${dir.path}/cloud_sync_left.json');
    expect(file.exists, isFalse);
    final engine = SyncEngine(store, _Device(Map.of(storage.exportForSync())));
    final secret = base64Url.encode(store.state!.secret);
    expect(await engine.leaveHeld(file), contains(AppConstants.keyPlaylists));
    expect(file.exists, isTrue);
    expect(File(file.path).readAsStringSync(), isNot(contains(secret)));
    // Read by the next start.
    final data = _Device({});
    expect(
        await SyncEngine.applyLeft(FileSyncStore(file.path), data), isPositive);
    expect(data.playlists, ['p1']);
    expect(file.exists, isFalse);
    phone.dispose();
  });
}
