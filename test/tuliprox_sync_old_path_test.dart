import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/cloud_sync.dart';
import 'package:nox_iptv/services/cloud_sync_service.dart';
import 'package:nox_iptv/services/cloud_transfer.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/tuliprox.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MemoryStore implements SyncStore {
  SyncState? state;
  @override
  Future<SyncState?> load() async => state;
  @override
  Future<void> save(SyncState? s) async => state = s;
}

/// A Tuliprox's sync routes: one store, reached on `/api/v1/me/sync` and,
/// while [hasOld], on `/api/v1/me/vesper-sync` too (3.3.23x..3.3.24x).
/// 3.4.0 took the old path away: its web part answers there, 404 to a read
/// and 405 to anything else, without reading the upload.
class _Tuliprox {
  late HttpServer _server;
  bool hasOld = true;
  bool hasNew = true;
  final seen = <String>[];
  final _blobs = <String, (int, Uint8List)>{};

  String get base => 'http://127.0.0.1:${_server.port}/admin';
  int versionOf(String id) => _blobs[id]?.$1 ?? 0;
  Iterable<int> get versions => _blobs.values.map((b) => b.$1);

  Future<void> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server.listen(_answer);
  }

  Future<void> stop() => _server.close(force: true);

  Future<void> _answer(HttpRequest req) async {
    final path = req.uri.path;
    final onNew = path.contains('${Tuliprox.syncRoutes}/');
    seen.add('${req.method} ${onNew ? 'new' : 'old'}'
        '${path.endsWith('/device') ? ' leave' : path.endsWith('/devices') ? ' devices' : ''}');
    final res = req.response;
    if (onNew ? !hasNew : !hasOld) {
      res.statusCode = req.method == 'GET' ? 404 : 405;
      await res.close();
      return;
    }
    final body = await req.fold(BytesBuilder(), (b, d) => b..add(d));
    final parts =
        path.split(onNew ? Tuliprox.syncRoutes : Tuliprox.oldSyncRoutes);
    final rest = parts.last.split('/').where((p) => p.isNotEmpty).toList();
    final id = rest.first;
    final (version, blob) = _blobs[id] ?? (0, Uint8List(0));
    if (rest.length > 1) {
      if (req.method == 'GET') {
        res.headers.contentType = ContentType.json;
        res.write(jsonEncode({'max': 0, 'devices': <Object>[]}));
      } else {
        res.statusCode = 204;
      }
    } else if (req.method == 'GET') {
      if (version == 0) {
        res.statusCode = 404;
      } else {
        res.headers.set('etag', '"$version"');
        if (req.headers.value('if-none-match') == '"$version"') {
          res.statusCode = 304;
        } else {
          res.add(blob);
        }
      }
    } else if (req.headers.value('if-match') != '"$version"') {
      res.statusCode = 412;
      res.headers.set('etag', '"$version"');
    } else {
      _blobs[id] = (version + 1, body.takeBytes());
      res.statusCode = 204;
      res.headers.set('etag', '"${version + 1}"');
    }
    await res.close();
  }
}

/// Tuliprox 3.4.0 (2026-12-20) removed the old sync path VesperTV's syncs
/// from before 2026-12-10 were saved on: "Your Tuliprox server isn't
/// reachable" from then on (uzumaki, LOG-PQTTZY).
void main() {
  late _Tuliprox tpx;
  late _MemoryStore store;
  late StorageService storage;
  late CloudSyncService service;

  /// What the server's capabilities offer the user now.
  String? offered;
  final secret = List<int>.generate(kSyncSecretLength, (i) => 3 * i);

  SyncServer at(String routes) => SyncServer('${tpx.base}$routes',
      tuliprox: true, base: tpx.base, user: 'viewer', pass: 'secret');

  setUp(() async {
    tpx = _Tuliprox();
    await tpx.start();
    offered = '/admin${Tuliprox.oldSyncRoutes}';
    SyncServer.authFor =
        (s, {bool fresh = false}) async => {'Authorization': 'Bearer t'};
    SyncClient.appVersion = '1.0.78';
    CloudSyncService.tuliproxSyncRoutes = (b, u, p) async => offered;
    SharedPreferences.setMockInitialValues({});
    storage = StorageService();
    await storage.init();
    store = _MemoryStore()
      ..state = SyncState(
          secret: secret,
          deviceId: 'dev0123456789abcd',
          server: at(Tuliprox.oldSyncRoutes));
    service = CloudSyncService(storage, store: store);
    await service.init();
  });

  tearDown(() async {
    SyncServer.authFor = null;
    CloudSyncService.tuliproxSyncRoutes = Tuliprox.instance.syncRoutesFor;
    await tpx.stop();
  });

  String root() => store.state!.server!.root;
  String newRoot() => '${tpx.base}${Tuliprox.syncRoutes}';
  String oldRoot() => '${tpx.base}${Tuliprox.oldSyncRoutes}';

  /// The note every device of a sync moved to a Tuliprox carries, written
  /// by the device that moved it: here before the rename.
  Future<void> writeOldNote() async {
    final id = (await VaultKeys.fromMaster(secret)).id;
    await storage.setSyncHome(
        jsonEncode({'id': id, 'server': at(Tuliprox.oldSyncRoutes).toJson()}));
  }

  test('the server drops the old path: the sync goes on at the new one',
      () async {
    await writeOldNote();
    await service.syncNow();
    expect(service.lastError, isNull);
    expect(tpx.versions, [1]);
    final base = store.state!.base!.values.keys.toSet();

    // The update to 3.4.0, and a change made here since.
    tpx.hasOld = false;
    offered = '/admin${Tuliprox.syncRoutes}';
    await storage.setFavorites({'p1::1'});
    await service.syncNow();
    expect(service.lastError, isNull);
    expect(tpx.versions, [2], reason: 'the change went up, over the same copy');
    expect(store.state!.base!.values.keys, containsAll(base));

    // The next app start keeps the new address.
    service = CloudSyncService(storage, store: store);
    await service.init();
    await service.syncNow();
    expect(service.lastError, isNull);
    expect(root(), newRoot());

    tpx.seen.clear();
    await service.syncNow();
    expect(service.lastError, isNull);
    expect(tpx.seen, everyElement(contains('new')),
        reason: 'the old path is not asked again');
  });

  test('an app start after the server dropped it (the launch\'s own sync)',
      () async {
    await service.syncNow();
    tpx.hasOld = false;
    offered = '/admin${Tuliprox.syncRoutes}';
    await service.syncNow(pushLocal: false);
    expect(service.lastError, isNull);
    expect(tpx.versions, [1], reason: 'nothing to read, nothing sent yet');
  });

  test('both paths there: the note\'s old path never sends a device back',
      () async {
    await writeOldNote();
    await service.syncNow();
    offered = '/admin${Tuliprox.syncRoutes}';
    service = CloudSyncService(storage, store: store);
    await service.init();
    await service.syncNow();
    expect(root(), newRoot());
    await service.syncNow();
    expect(root(), newRoot());
    expect(service.server!.root, newRoot());
    expect(tpx.seen, isNot(contains('DELETE new leave')),
        reason: 'its place on the server was given up at each move back');
  });

  test('a server with only the old path keeps it, also with no copy yet',
      () async {
    tpx.hasNew = false;
    await service.syncNow();
    expect(service.lastError, isNull);
    expect(root(), oldRoot());
    expect(tpx.seen, everyElement(contains('old')));
  });

  test('the server doesn\'t say where its sync is: nothing moves', () async {
    await service.syncNow();
    tpx.hasOld = false;
    offered = null;
    await storage.setFavorites({'p1::1'});
    await service.syncNow();
    expect(service.lastError, isNotNull);
    expect(root(), oldRoot());
    expect(tpx.versions, [1]);
    // And it is found once the server answers.
    offered = '/admin${Tuliprox.syncRoutes}';
    await service.syncNow();
    expect(service.lastError, isNull);
    expect(tpx.versions, [2]);
  });

  test('every request of a sync saved on the old path finds the new one',
      () async {
    // A shared profile's link keeps the address it was made with.
    tpx.hasOld = false;
    offered = '/admin${Tuliprox.syncRoutes}';
    Future<SyncClient> client() => SyncClient.forSecret(secret,
        deviceId: 'dev0123456789abcd', server: at(Tuliprox.oldSyncRoutes));
    for (final ask in <(String, Future<void> Function(SyncClient))>[
      ('read', (c) => c.fetch()),
      ('devices', (c) => c.devices()),
      ('leave', (c) => c.leave()),
      ('remove a device', (c) => c.removeDevice('slot')),
      ('reset', (c) => c.revoke()),
    ]) {
      tpx.seen.clear();
      final c = await client();
      await ask.$2(c);
      c.close();
      expect(tpx.seen.where((s) => s.contains('new')), isNotEmpty,
          reason: ask.$1);
      expect(tpx.seen.where((s) => s.contains('old')), hasLength(1),
          reason: '${ask.$1}: asked on the old path once');
    }
  });

  test('the old and the new path of one Tuliprox are the same place', () {
    expect(at(Tuliprox.oldSyncRoutes), at(Tuliprox.syncRoutes));
    expect(
        at(Tuliprox.oldSyncRoutes).hashCode, at(Tuliprox.syncRoutes).hashCode);
    expect(
        at(Tuliprox.syncRoutes),
        isNot(SyncServer('${tpx.base}${Tuliprox.syncRoutes}',
            tuliprox: true, base: tpx.base, user: 'other', pass: 'secret')));
    expect(const SyncServer('https://a/api/v1/me/sync'),
        isNot(const SyncServer('https://a/api/v1/me/vesper-sync')),
        reason: 'only a Tuliprox renamed its path');
  });
}
