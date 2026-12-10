import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/cloud_sync.dart';
import 'package:nox_iptv/services/cloud_sync_service.dart';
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

/// Tuliprox renamed its VesperTV sync (`/api/v1/me/vesper-sync` ->
/// `/api/v1/me/sync`, uzumaki 2026-12-10): a sync saved on the old path
/// moves to the new one when the server offers it, and comes back when the
/// new one fails.
void main() {
  late HttpServer server;
  late String base;
  late _MemoryStore store;
  late CloudSyncService service;
  final seen = <String>[];

  /// Paths under the new routes answer 500 (a broken new path).
  var newFails = false;

  /// What the server's capabilities offer the user.
  String? offered;

  setUp(() async {
    seen.clear();
    newFails = false;
    offered = null;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    base = 'http://127.0.0.1:${server.port}/admin';
    server.listen((req) async {
      seen.add('${req.method} ${req.uri.path}');
      await req.drain<void>();
      final onNew = req.uri.path.contains('${Tuliprox.syncRoutes}/');
      // Nothing stored yet (404) on both paths; the old one refuses uploads.
      req.response.statusCode = newFails && onNew
          ? 500
          : req.method == 'GET'
              ? 404
              : 500;
      await req.response.close();
    });
    SyncServer.authFor =
        (s, {bool fresh = false}) async => {'Authorization': 'Bearer t'};
    SyncClient.appVersion = '1.0.76';
    CloudSyncService.tuliproxSyncRoutes = (b, u, p) async {
      expect((b, u, p), (base, 'viewer', 'secret'));
      return offered;
    };
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService();
    await storage.init();
    store = _MemoryStore()
      ..state = SyncState(
          secret: List<int>.generate(kSyncSecretLength, (i) => 3 * i),
          deviceId: 'dev0123456789abcd',
          server: SyncServer('$base${Tuliprox.oldSyncRoutes}',
              tuliprox: true, base: base, user: 'viewer', pass: 'secret'));
    service = CloudSyncService(storage, store: store);
    await service.init();
  });

  tearDown(() async {
    SyncServer.authFor = null;
    CloudSyncService.tuliproxSyncRoutes = Tuliprox.instance.syncRoutesFor;
    await server.close(force: true);
  });

  String root() => store.state!.server!.root;

  test('a renamed server: the saved old path moves to the new one', () async {
    offered = '/admin${Tuliprox.syncRoutes}';
    await service.renameTuliproxRoot();
    expect(root(), '$base${Tuliprox.syncRoutes}');
    expect(store.state!.server!.user, 'viewer');
    expect(store.state!.secret, hasLength(kSyncSecretLength));
    expect(service.server?.root, root());
    expect(
        seen.where((s) => s.contains('${Tuliprox.syncRoutes}/')), hasLength(1),
        reason: 'the new path answered for this sync before the move');
  });

  test('a server with only the old names: kept', () async {
    offered = '/admin${Tuliprox.oldSyncRoutes}';
    await service.renameTuliproxRoot();
    expect(root(), '$base${Tuliprox.oldSyncRoutes}');
    expect(seen, isEmpty);
  });

  test('no sync offered any more: kept (never stranded)', () async {
    offered = null;
    await service.renameTuliproxRoot();
    expect(root(), '$base${Tuliprox.oldSyncRoutes}');
  });

  test('the new path failing before the move: kept', () async {
    offered = '/admin${Tuliprox.syncRoutes}';
    newFails = true;
    await service.renameTuliproxRoot();
    expect(root(), '$base${Tuliprox.oldSyncRoutes}');
  });

  test('a sync failing on the new path after the move: back on the old',
      () async {
    offered = '/admin${Tuliprox.syncRoutes}';
    await service.renameTuliproxRoot();
    expect(root(), '$base${Tuliprox.syncRoutes}');
    newFails = true;
    await service.syncNow();
    expect(root(), '$base${Tuliprox.oldSyncRoutes}');
    expect(seen.last, contains(Tuliprox.oldSyncRoutes),
        reason: 'the sync tried again on the old path');
  });
}
