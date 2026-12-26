// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

// Manage > See and control: the mother ship asks a TV of its sync, someone
// there says yes once, and only that device gets into the session
// (dev-notes/manage-device.md).

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:nox_iptv/services/cloud_sync_service.dart';
import 'package:nox_iptv/services/manage/manage_host.dart';
import 'package:nox_iptv/services/manage/manage_link.dart';
import 'package:nox_iptv/services/play_on_tv/play_on_tv_protocol.dart';
import 'package:nox_iptv/services/play_on_tv/play_on_tv_receiver.dart';
import 'package:nox_iptv/services/play_on_tv/play_on_tv_sender.dart';
import 'package:nox_iptv/services/remote_assist/assist_crypto.dart';
import 'package:nox_iptv/services/remote_assist/assist_helper.dart';
import 'package:nox_iptv/services/remote_assist/assist_host.dart';
import 'package:nox_iptv/services/remote_assist/assist_relay.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/sync_device_choice.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The relay's sessions in memory, both sides on it.
class _Relay extends AssistRelay {
  _Relay() : super(base: 'http://unused');
  var _n = 0;
  final sessions = <String, _Session>{};

  /// Hands out another host key at the next join (a relay that lies).
  List<int>? otherHostKey;

  String _sid(int n) => n.toRadixString(16).padLeft(32, '0');

  @override
  Future<AssistOpened> open(List<int> publicKey) async {
    final sid = _sid(++_n);
    final s = sessions[sid] = _Session('${100000 + _n}', publicKey);
    return AssistOpened(s.code, sid, 'host');
  }

  @override
  Future<AssistJoined> join(String code, List<int> publicKey) async {
    for (final e in sessions.entries) {
      final s = e.value;
      if (s.code != code || s.helperKey != null || s.ended) continue;
      s.helperKey = Uint8List.fromList(publicKey);
      s.toHost.add(Uint8List(0));
      s.wake();
      return AssistJoined(
          e.key, 'helper', Uint8List.fromList(otherHostKey ?? s.hostKey));
    }
    throw AssistRelayException(AssistRelayProblem.noCode);
  }

  @override
  Future<AssistPollResult> poll(String sid, String token, int after) async {
    final s = sessions[sid]!;
    final list = token == 'host' ? s.toHost : s.toHelper;
    while (list.length <= after && !s.ended) {
      await s.changed.future;
    }
    return AssistPollResult(
        next: list.length,
        messages: list.sublist(after),
        peer: s.helperKey != null,
        ended: s.ended,
        peerPublicKey: token == 'host' ? s.helperKey : null);
  }

  @override
  Future<void> send(String sid, String token, Uint8List sealed) async {
    final s = sessions[sid]!;
    (token == 'host' ? s.toHelper : s.toHost).add(sealed);
    s.wake();
  }

  @override
  Future<bool> postFrame(String sid, String token, Uint8List sealed) async =>
      true;

  @override
  Future<AssistFrame?> frame(String sid, String token, int after) async {
    await sessions[sid]!.over.future;
    return null;
  }

  @override
  Future<void> end(String sid, String token) async {
    final s = sessions[sid]!..ended = true;
    if (!s.over.isCompleted) s.over.complete();
    s.wake();
  }
}

class _Session {
  _Session(this.code, this.hostKey);
  final String code;
  final List<int> hostKey;
  Uint8List? helperKey;
  final toHost = <Uint8List>[], toHelper = <Uint8List>[];
  bool ended = false;
  final over = Completer<void>();
  var changed = Completer<void>();
  void wake() {
    final c = changed;
    changed = Completer<void>();
    c.complete();
  }
}

class _Sync extends CloudSyncService {
  _Sync(super.storage);
  String? ship;

  /// What the next sync brings.
  String? shipAfterSync;
  int syncs = 0;

  @override
  SyncMothership? get mothership =>
      ship == null ? null : SyncMothership(ship!, 1);
  @override
  SyncDeviceChoice choiceOf(String slot) =>
      SyncDeviceChoice(name: slot == 'ship' ? "Dom's box" : '');
  @override
  Future<int> syncNow({bool pushLocal = true}) async {
    syncs++;
    ship = shipAfterSync ?? ship;
    return 0;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late StorageService storage;
  late _Relay relay;
  late AssistHost assist;
  late _Sync sync;
  late PlayOnTvReceiver tv;
  late PlayOnTvIdentity shipIdentity;
  late List<String> asked;
  var told = 0;
  late Future<bool?> Function(String name) answer;
  late bool canAsk, ready;
  late List<String> features;
  late PlayOnTvSyncAccess tvAccess, shipAccess;

  final secret = List<int>.generate(16, (i) => i * 3);
  Future<PlayOnTvSyncAccess> access(List<int> secret, String device,
          {String? viewer}) async =>
      PlayOnTvSyncAccess(
          syncId: 'sync',
          token: 'token',
          deviceId: device,
          viewer: viewer,
          keys: await PlayOnTvSyncKeys.fromSecret(secret));

  setUp(() async {
    HttpOverrides.global = null;
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('vespertv/assist'), (_) async => null);
    AssistHost.debugSupported = true;
    ManageHost.debugReset();
    storage = StorageService();
    await storage.init();
    relay = _Relay();
    assist = AssistHost.forTest(relay: relay);
    sync = _Sync(storage)..ship = 'ship';
    asked = [];
    told = 0;
    answer = (_) async => true;
    canAsk = ready = true;
    features = [kManageFeature];
    final host = ManageHost(
        storage: storage,
        sync: sync,
        assist: assist,
        ask: () => canAsk
            ? (name) {
                asked.add(name);
                return answer(name);
              }
            : null);
    tvAccess = await access(secret, 'tv-device');
    shipAccess = await access(secret, 'ship-device');
    shipIdentity = await PlayOnTvIdentity.fromSeed('ship', List.filled(32, 9));
    final tvIdentity =
        await PlayOnTvIdentity.fromSeed('tv-id', List.filled(32, 7));
    tv = PlayOnTvReceiver(
      identity: () async => tvIdentity,
      name: () => "Mom's TV",
      features: () => features,
      trust: _NoTrust(),
      syncAccess: () async => tvAccess,
      handler: (m, {required via}) async {
        if (m.item.kind != PlayOnTvKind.sync) return host.handle(m);
        told++;
        return const PlayOnTvAnswer(PlayOnTvResult.synced);
      },
      askAllow: (_) async => true,
      ready: () => ready,
      appHeaders: const {},
      discoveryPort: 0,
      httpPort: 0,
      bindAddress: InternetAddress.loopbackIPv4,
      log: (_) {},
    );
    await tv.start();
    addTearDown(() async {
      await assist.stop();
      await tv.stop();
      sync.dispose();
      AssistHost.debugSupported = null;
    });
  });

  PlayOnTvSender sender({PlayOnTvSyncAccess? on, bool listening = true}) =>
      PlayOnTvSender(
        identity: () async => shipIdentity,
        name: () => 'Box',
        syncAccess: () async => on ?? shipAccess,
        syncedDevices: () async => [
          PlayOnTvSyncedDevice(
              slot: 'tv',
              name: "Mom's TV",
              kind: 'tv',
              receiverId: listening ? 'tv-id' : null,
              lanHost: listening ? '127.0.0.1' : null,
              lanPort: listening ? tv.port : null,
              features: listening ? features : null)
        ],
        appHeaders: const {},
        log: (_) {},
      );

  Future<AssistHelperSession> connect({PlayOnTvSender? through}) async {
    final link = ManageLink(
        storage: storage,
        sender: through ?? sender(),
        ownSlot: 'ship',
        slot: 'tv');
    final session = AssistHelperSession(relay: relay)..onGrant = link.keep;
    addTearDown(session.dispose);
    await session.connect(link.invite, "Dom's box");
    return session;
  }

  Future<void> until(bool Function() ok) async {
    for (var i = 0; i < 100 && !ok(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(ok(), isTrue);
  }

  test('asked once: yes connects, and the next time nobody is asked', () async {
    final first = await connect();
    expect(first.asksFirst, isTrue);
    await until(() => first.state == AssistHelperState.connected);
    expect(asked, ["Dom's box"], reason: 'the name the sync knows');
    expect(assist.active, isTrue);
    expect(assist.managed, isTrue);
    expect(assist.helperName, "Dom's box");
    // The TV keeps only a hash of what it gave.
    final token = storage.getManageTokens()!;
    final kept = ManageHost.allowed(storage).single;
    expect(kept.slot, 'ship');
    expect(token.contains(kept.tokenHash), isFalse);

    await first.leave();
    await until(() => assist.state == AssistHostState.ended);
    final again = await connect();
    await until(() => again.state == AssistHelperState.connected);
    expect(again.asksFirst, isFalse);
    expect(asked, hasLength(1));
  });

  test('no: nobody gets in, and it is not asked again at once', () async {
    answer = (_) async => false;
    final first = await connect();
    await until(() => first.state == AssistHelperState.ended);
    expect(first.endReason, AssistEndReason.denied);
    expect(ManageHost.allowed(storage), isEmpty);
    expect(storage.getManageTokens(), isNull);
    final again = await connect();
    expect(again.endReason, AssistEndReason.denied);
    expect(asked, hasLength(1));
  });

  test('no answer on the TV ends it, and the next try asks again', () async {
    answer = (_) async => null;
    final first = await connect();
    await until(() => first.state == AssistHelperState.ended);
    expect(ManageHost.allowed(storage), isEmpty);
    answer = (_) async => true;
    final again = await connect();
    await until(() => again.state == AssistHelperState.connected);
    expect(asked, hasLength(2));
  });

  test('only the mother ship; one named a moment ago after a sync', () async {
    sync.ship = 'someone else';
    final no = await connect();
    expect(no.endReason, AssistEndReason.notMothership);
    expect(sync.syncs, 1);
    expect(relay.sessions, isEmpty);
    sync.shipAfterSync = 'ship';
    final yes = await connect();
    await until(() => yes.state == AssistHelperState.connected);
  });

  test('a permission is its own device\'s: another mother ship asks', () async {
    final first = await connect();
    await until(() => first.state == AssistHelperState.connected);
    await first.leave();
    await until(() => assist.state == AssistHostState.ended);
    sync.ship = 'other';
    final link = ManageLink(
        storage: storage, sender: sender(), ownSlot: 'other', slot: 'tv');
    answer = (_) async => false;
    final session = AssistHelperSession(relay: relay);
    addTearDown(session.dispose);
    await session.connect(link.invite, 'Other');
    await until(() => session.state == AssistHelperState.ended);
    expect(asked, hasLength(2));
  });

  test('someone else typing the code: the session closes, nobody asked',
      () async {
    final keys = await AssistKeys.generate();
    final request = PlayOnTvManageRef(slot: 'ship', publicKey: keys.publicKey);
    final answer = await sender().askManage('tv', request);
    expect(answer.result, PlayOnTvResult.session);
    final stranger = AssistHelperSession(relay: relay);
    addTearDown(stranger.dispose);
    await stranger.join(answer.code!, 'Stranger');
    await until(() => assist.state == AssistHostState.ended);
    expect(asked, isEmpty);
    await until(() => stranger.state == AssistHelperState.ended);
    expect(stranger.screen.value, isNull);
  });

  test('a relay handing out another key: the mother ship leaves', () async {
    relay.otherHostKey = (await AssistKeys.generate()).publicKey;
    final session = await connect();
    expect(session.state, AssistHelperState.ended);
    expect(session.endReason, AssistEndReason.network);
    expect(asked, isEmpty);
  });

  test('a session already on, or an older VesperTV there', () async {
    final first = await connect();
    await until(() => first.state == AssistHelperState.connected);
    expect((await connect()).endReason, AssistEndReason.busy);
    expect(first.state, AssistHelperState.connected);
    features = ['music'];
    expect((await connect()).endReason, AssistEndReason.cannot);
    expect((await connect(through: sender(listening: false))).endReason,
        AssistEndReason.unreachable);
  });

  test("Who's watching: the first yes needs a profile, later ones don't",
      () async {
    canAsk = ready = false;
    expect((await connect()).endReason, AssistEndReason.notReady);
    canAsk = true;
    final first = await connect();
    await until(() => first.state == AssistHelperState.connected);
    await first.leave();
    await until(() => assist.state == AssistHostState.ended);
    canAsk = false;
    final again = await connect();
    await until(() => again.state == AssistHelperState.connected);
  });

  test('never by pairing: another sync\'s device is not even listened to',
      () async {
    final stranger = await access(List.filled(16, 1), 'x');
    final session = await connect(through: sender(on: stranger));
    expect(session.endReason, isNot(null));
    expect(session.state, AssistHelperState.ended);
    expect(asked, isEmpty);
    expect(relay.sessions, isEmpty);
  });

  test('settings just sent: the TV syncs now, also on Who\'s watching?',
      () async {
    features = [kManageFeature, kSyncNowFeature];
    ready = false;
    expect(await sender().nudge({'tv', 'gone'}), {'tv': PlayOnTvResult.synced});
    expect(told, 1);
    expect(await sender().nudge({}), isEmpty);
    // An older VesperTV there: not asked, it syncs on its own.
    features = [kManageFeature];
    expect(await sender().nudge({'tv'}), {'tv': PlayOnTvResult.update});
    // Another sync's device.
    features = [kSyncNowFeature];
    final stranger = await access(List.filled(16, 1), 'x');
    expect(await sender(on: stranger).nudge({'tv'}),
        {'tv': PlayOnTvResult.unreachable});
    expect(told, 1);
  });

  test('a phone allowed for Play on TV can\'t ask to manage', () async {
    final base = 'http://127.0.0.1:${tv.port}/vtv-play';
    final hello =
        jsonDecode((await http.get(Uri.parse('$base/hello'))).body) as Map;
    final key = await shipIdentity.pairKey(decodePlayOnTvB64(hello['pub'])!);
    final keys = await AssistKeys.generate();
    final message = PlayOnTvMessage(
        item: PlayOnTvItem(
            kind: PlayOnTvKind.manage,
            name: 'x',
            manage: PlayOnTvManageRef(slot: 'ship', publicKey: keys.publicKey)),
        fromName: 'Phone');
    final res = await http.post(Uri.parse('$base/send'),
        headers: {'content-type': 'application/json'},
        body: jsonEncode({
          'm': 'pair',
          'c': hello['c'],
          'pk': shipIdentity.publicKeyText,
          'b': await sealPlayOnTvJson(key, message.toJson(),
              PlayOnTvAad.lan('pair', 'tv-id', hello['c'] as String)),
        }));
    final answer = PlayOnTvAnswer.fromJson(jsonDecode(res.body));
    expect(answer.result, PlayOnTvResult.refused);
    expect(relay.sessions, isEmpty);
    expect(asked, isEmpty);
  });

  test('forgotten on the TV: it asks again', () async {
    final first = await connect();
    await until(() => first.state == AssistHelperState.connected);
    await first.leave();
    await until(() => assist.state == AssistHostState.ended);
    await ManageHost.forget(storage);
    final again = await connect();
    await until(() => again.state == AssistHelperState.connected);
    expect(asked, hasLength(2));
  });

  test('its keys never leave the device', () async {
    await storage.setManageAllowed('[]');
    await storage.setManageTokens('{"tv":"t"}');
    await storage.setManaging('{}');
    final synced = storage.exportForSync().keys;
    expect(synced.where((k) => k.contains('manag')), isEmpty);
  });
}

class _NoTrust implements PlayOnTvTrust {
  @override
  List<PlayOnTvAllowed> load() => [];
  @override
  Future<void> save(List<PlayOnTvAllowed> allowed) async {}
}
