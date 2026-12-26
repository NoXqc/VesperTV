// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

// Manage > See and control from anywhere while the household's sync lives on
// the viewer's own server (owner, 2026-12-26: sync on their Tuliprox, "as if
// I'm at work and my wife wants me to find something for her"): the request
// goes through the "doorbell" on VesperTV's relay. Real relay.py twice: our
// relay, and one standing in for the Tuliprox.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/cloud_sync.dart';
import 'package:nox_iptv/services/cloud_sync_service.dart';
import 'package:nox_iptv/services/cloud_transfer.dart';
import 'package:nox_iptv/services/phone_pairing_service.dart'
    show kRelayAppHeaders;
import 'package:nox_iptv/services/play_on_tv/play_on_tv_protocol.dart';
import 'package:nox_iptv/services/play_on_tv/play_on_tv_receiver.dart';
import 'package:nox_iptv/services/play_on_tv/play_on_tv_sender.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MemoryStore implements SyncStore {
  SyncState? state;
  @override
  Future<SyncState?> load() async => state;
  @override
  Future<void> save(SyncState? s) async => state = s;
}

class _DirStorage extends StorageService {
  _DirStorage(this.dir);
  final Directory dir;
  @override
  Future<String?> cacheFilePath(String name) async {
    final f = File('${dir.path}/$name.json');
    return await f.exists() ? f.path : null;
  }

  @override
  Future<void> writeCacheFile(String name, String content) =>
      File('${dir.path}/$name.json').writeAsString(content);

  @override
  Future<void> deleteCacheFile(String name) async {
    final f = File('${dir.path}/$name.json');
    if (await f.exists()) await f.delete();
  }
}

class _NoTrust implements PlayOnTvTrust {
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const relayPort = 18971, tpxPort = 18972;
  final relays = <Process>[];
  final vaults = <Directory>[];
  var ready = false;
  const tpx = SyncServer('http://127.0.0.1:$tpxPort/api/sync',
      tuliprox: true, base: 'http://127.0.0.1:$tpxPort', user: 'u', pass: 'p');

  Future<bool> startRelay(int port) async {
    final vault = await Directory.systemTemp.createTemp('doorbell_vault');
    vaults.add(vault);
    for (final exe in ['python3', 'python']) {
      try {
        relays.add(await Process.start(exe, [
          'tools/pair_relay/relay.py'
        ], environment: {
          'PAIR_PORT': '$port',
          'PAIR_PAGE': 'assets/pair/pair.html',
          'PAIR_VAULT_DIR': vault.path,
        }));
        break;
      } on ProcessException {
        continue;
      }
    }
    for (var n = 0; n < 50; n++) {
      try {
        (await Socket.connect('127.0.0.1', port)).destroy();
        return true;
      } catch (_) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    }
    return false;
  }

  setUpAll(() async {
    HttpOverrides.global = null;
    ready = await startRelay(relayPort) && await startRelay(tpxPort);
    cloudTransferBase = 'http://127.0.0.1:$relayPort';
    SyncServer.authFor =
        (s, {bool fresh = false}) async => {'Authorization': 'Bearer t'};
  });

  tearDownAll(() async {
    SyncServer.authFor = null;
    for (final r in relays) {
      r.kill();
    }
    for (final v in vaults) {
      await v.delete(recursive: true);
    }
  });

  Future<(CloudSyncService, _MemoryStore)> device(String name) async {
    final temp = await Directory.systemTemp.createTemp('doorbell_');
    addTearDown(() => temp.delete(recursive: true));
    final storage = _DirStorage(temp);
    await storage.init();
    final store = _MemoryStore();
    final sync = CloudSyncService(storage, store: store);
    addTearDown(sync.dispose);
    await sync.init();
    return (sync, store);
  }

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    CloudSyncService.describe =
        () async => const SyncDeviceLabel(name: 'Box', kind: 'tv');
    addTearDown(() => CloudSyncService.playOnTvLabel = null);
  });

  test('a doorbell only on the viewer\'s own server', () async {
    if (!ready) return markTestSkipped('python not found');
    final (sync, _) = await device('Box');
    expect(await sync.doorbell(), isNull, reason: 'no sync');
    await sync.setUp();
    await sync.syncNow();
    expect((await sync.playOnTvAccess())!.relayRoot, isNotNull);
    expect(await sync.doorbell(), isNull,
        reason: 'VesperTV\'s relay passes messages on itself');

    await sync.moveTo(tpx);
    final home = (await sync.playOnTvAccess())!;
    expect(home.relayRoot, isNull);
    final bell = (await sync.doorbell())!;
    expect(bell.relayRoot, SyncServer.relayRoot);
    expect(bell.syncId, isNot(home.syncId));
    expect(bell.token, isNot(home.token));
    expect(bell.slot, home.slot, reason: 'the same place name');
    expect(bell.keys.key, home.keys.key, reason: 'sealed for the household');
    expect(await sync.doorbellOpen(), isEmpty, reason: 'nobody there yet');
  });

  test('away from home: the mother ship rings, the TV answers', () async {
    if (!ready) return markTestSkipped('python not found');
    final (sync, store) = await device('Work phone');
    await sync.setUp();
    await sync.makeMothership();
    await sync.syncNow();
    await sync.moveTo(tpx);
    final shipBell = (await sync.doorbell())!;
    final secret = store.state!.secret;

    // The TV of the same household: its own device id, same secret.
    final keys = await PlayOnTvSyncKeys.fromSecret(secret);
    final vault = await VaultKeys.fromMaster(
        await PlayOnTvSyncKeys.doorbellSecret(secret));
    final tvId = newSyncDeviceId();
    var taken = 0;
    final tvHome = PlayOnTvSyncAccess(
        syncId: 'on-the-tuliprox', token: 't', deviceId: tvId, keys: keys);
    final tvBell = PlayOnTvSyncAccess(
        syncId: vault.id,
        token: vault.token,
        deviceId: tvId,
        keys: keys,
        relayRoot: SyncServer.relayRoot,
        takePlace: () {
          taken++;
          return CloudSyncService.takeDoorbellPlace(vault, tvId);
        });
    expect(tvBell.syncId, shipBell.syncId, reason: 'both find it on their own');

    final got = <PlayOnTvMessage>[];
    final id = await PlayOnTvIdentity.fromSeed('tv-id', List.filled(32, 7));
    final tv = PlayOnTvReceiver(
      identity: () async => id,
      name: () => 'TV at home',
      features: () => [kManageFeature, kSyncNowFeature],
      trust: _NoTrust(),
      syncAccess: () async => tvHome,
      doorbell: () async => tvBell,
      handler: (m, {required via}) async {
        got.add(m);
        if (m.item.kind == PlayOnTvKind.sync) {
          return const PlayOnTvAnswer(PlayOnTvResult.syncedlater);
        }
        if (m.item.kind == PlayOnTvKind.live) {
          return const PlayOnTvAnswer(PlayOnTvResult.playing);
        }
        return PlayOnTvAnswer(PlayOnTvResult.session,
            code: '123456', publicKey: List.filled(32, 5), asks: true);
      },
      askAllow: (_) async => false,
      appHeaders: kRelayAppHeaders,
      discoveryPort: 0,
      httpPort: 0,
      bindAddress: InternetAddress.loopbackIPv4,
      log: (_) {},
    );
    addTearDown(tv.stop);

    PlayOnTvSender sender({List<String>? features}) => PlayOnTvSender(
          identity: () async =>
              PlayOnTvIdentity.fromSeed('ship', List.filled(32, 9)),
          name: () => 'Phone',
          syncAccess: sync.playOnTvAccess,
          doorbell: sync.doorbell,
          doorbellOpen: sync.doorbellOpen,
          probeTargets: () async => const [],
          // What the list holds before the TV's first note went up: no
          // address, no features.
          syncedDevices: () async => [
            PlayOnTvSyncedDevice(
                slot: tvHome.slot,
                name: 'TV at home',
                kind: 'tv',
                receiverId: features == null ? null : 'tv-id',
                features: features)
          ],
          appHeaders: kRelayAppHeaders,
          log: (_) {},
        );
    final ref = PlayOnTvManageRef(
        slot: shipBell.slot, publicKey: List.filled(32, 3), token: 'yes');

    // VesperTV closed there: said so, not a riddle.
    expect((await sender().askManage(tvHome.slot, ref)).result,
        PlayOnTvResult.offline);
    const tsn = PlayOnTvItem(kind: PlayOnTvKind.live, name: 'TSN');
    final phone = sender(features: [kDoorbellPlayFeature]);
    final closed = (await phone.targets()).single;
    expect(closed.reachable, isFalse);
    expect((await phone.send(closed, tsn)).result, PlayOnTvResult.offline);

    await tv.start();
    PlayOnTvAnswer? answer;
    for (var n = 0; n < 40; n++) {
      answer = await sender().askManage(tvHome.slot, ref);
      if (answer.result != PlayOnTvResult.offline) break;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    expect(answer!.result, PlayOnTvResult.session);
    expect(answer.code, '123456');
    expect(answer.asks, isTrue);
    expect(taken, 1, reason: 'one place, taken after the first refusal');
    expect(got.single.item.manage!.token, 'yes');

    // Settings changed for it from here: it syncs now too.
    expect(await sender(features: [kSyncNowFeature]).nudge({tvHome.slot}),
        {tvHome.slot: PlayOnTvResult.syncedlater});
    expect(got.removeLast().item.kind, PlayOnTvKind.sync);

    // Play on TV finds it open there and plays (owner, 2026-12-26: "I
    // thought we fixed that I could Play on TV through sync w/o being on
    // the same network").
    final found = (await phone.targets()).single;
    expect(found.name, 'TV at home');
    expect(found.relayOnline, isTrue);
    expect(found.onWifi, isFalse);
    expect((await phone.send(found, tsn)).result, PlayOnTvResult.playing);
    expect(got.last.item.name, 'TSN');

    // A TV before this took only Manage there: not offered.
    final before = (await sender(features: [kManageFeature]).targets()).single;
    expect(before.reachable, isFalse);
  }, timeout: const Timeout(Duration(seconds: 60)));

  test('Play on TV listening during a sync: the address goes up right after',
      () async {
    if (!ready) return markTestSkipped('python not found');
    final (sync, store) = await device('Box');
    await sync.setUp();
    await sync.moveTo(tpx);
    final running = sync.syncNow();
    // The label of this round is read before the TV listens.
    while (!sync.syncing) {
      await Future<void>.delayed(Duration.zero);
    }
    await Future<void>.delayed(Duration.zero);
    expect(sync.syncing, isTrue);
    CloudSyncService.playOnTvLabel = () => (
          id: 'tv-id',
          host: '192.168.1.20',
          port: 47632,
          features: const [kManageFeature]
        );
    await sync.refreshPlayOnTvLabel();
    await running;
    SyncDeviceLabel? label;
    for (var n = 0; n < 40 && label?.lanHost == null; n++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      // Another device's view: what the server holds.
      final client =
          await SyncClient.forSecret(store.state!.secret, server: tpx);
      label = (await client.devices()).devices.single.label;
      client.close();
    }
    expect(label?.lanHost, '192.168.1.20');
    expect(label?.playId, 'tv-id');
  });
}
