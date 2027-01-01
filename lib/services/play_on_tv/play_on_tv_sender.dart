// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'play_on_tv_protocol.dart';
import 'play_on_tv_receiver.dart' show isLocalAddress;

/// A TV the phone can send to: found on the Wi-Fi ([address]), on the sync
/// ([slot]), or both (same [id]).
class PlayOnTvTv {
  PlayOnTvTv({
    required this.name,
    this.kind = 'tv',
    this.id,
    this.address,
    this.port,
    this.slot,
    this.synced = false,
    this.relayOnline = false,
    this.syncTag = '',
    this.features,
  });

  String name;
  String kind;

  /// Its Play on TV id (null: a synced TV whose label doesn't have one, a
  /// build without Play on TV).
  String? id;

  /// Where its Wi-Fi server answers: found by discovery, or from its sync
  /// label (tried, maybe stale).
  InternetAddress? address;
  int? port;

  /// It answered on the Wi-Fi just now: the discovery probe, or its last
  /// known address.
  bool onWifi = false;

  /// Its place on this phone's sync (relay path).
  String? slot;

  /// The sync [slot] is on: the household's, or a profile's own sync this
  /// phone and the TV are both on (null = the household's, as before).
  PlayOnTvSyncAccess? via;

  /// On this phone's sync (its label, or its Wi-Fi tag matched).
  bool synced;

  /// The relay says VesperTV is open there with Play on TV on.
  bool relayOnline;
  String syncTag;

  /// What it takes, from its Wi-Fi answer or its sync label.
  List<String>? features;

  bool get playsMusic => features?.contains(kPlayOnTvMusicFeature) ?? false;

  /// Something can reach it now (a sync TV not open is listed, dimmed).
  bool get reachable => onWifi || relayOnline;

  String get key => id ?? slot ?? '${address?.address}:$port';
}

/// A synced device as Devices on this sync lists it, for [PlayOnTvSender].
class PlayOnTvSyncedDevice {
  const PlayOnTvSyncedDevice({
    required this.slot,
    required this.name,
    required this.kind,
    this.receiverId,
    this.lanHost,
    this.lanPort,
    this.features,
    this.online = false,
  });
  final String slot, name, kind;
  final String? receiverId, lanHost;
  final int? lanPort;
  final List<String>? features;
  final bool online;
}

/// The phone half of Play on TV: finds TVs (UDP probe on the Wi-Fi + the
/// sync's devices) and sends a message to one: straight over the Wi-Fi
/// first, through the relay when that fails and the TV is on the sync.
class PlayOnTvSender {
  PlayOnTvSender({
    required this.identity,
    required this.name,
    required this.syncAccess,
    required this.syncedDevices,
    this.profileAccesses = _noAccesses,
    this.syncedDevicesOn,
    this.doorbell,
    this.doorbellOpen,
    required this.appHeaders,
    this.discoveryPort = kPlayOnTvDiscoveryPort,
    this.probeTargets,
    http.Client? client,
    this.log = _print,
  }) : _client = client ?? http.Client();

  final Future<PlayOnTvIdentity> Function() identity;

  /// This phone's name on the TV's "Allow …?" question and notice.
  final String Function() name;
  final Future<PlayOnTvSyncAccess?> Function() syncAccess;
  final Future<List<PlayOnTvSyncedDevice>> Function() syncedDevices;

  /// The profile syncs this phone is on ([PlayOnTvSyncAccess.viewer] set)
  /// and the devices of one: TVs are looked for on each of them too (a
  /// phone with only a profile's own sync, cillfog 2026-12-18).
  final Future<List<PlayOnTvSyncAccess>> Function() profileAccesses;
  final Future<List<PlayOnTvSyncedDevice>> Function(PlayOnTvSyncAccess)?
      syncedDevicesOn;

  /// [PlayOnTvSyncAccess.doorbell] while the sync lives on the viewer's own
  /// server; null = none.
  final Future<PlayOnTvSyncAccess?> Function()? doorbell;

  /// The devices listening there now, by their place on the sync.
  final Future<Set<String>> Function()? doorbellOpen;
  final Map<String, String> appHeaders;
  final int discoveryPort;

  /// Where probes go (tests: loopback). Null = broadcast + this phone's
  /// /24 networks.
  final Future<List<InternetAddress>> Function()? probeTargets;
  final http.Client _client;
  final void Function(String line) log;

  static void _print(String line) => debugPrint(line);
  static Future<List<PlayOnTvSyncAccess>> _noAccesses() async => const [];

  /// TVs on the Wi-Fi: every TV answering the probe within [wait].
  ///
  /// The iPhone crash right after this search (TestFlight 1245, App Store
  /// 1512) was in [targets], not here: see [_onSync].
  Future<List<PlayOnTvTv>> discover(
      {Duration wait = const Duration(milliseconds: 1500),
      String probe = PlayOnTvBeacon.playProbe}) async {
    final RawDatagramSocket socket;
    try {
      socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    } catch (e) {
      log('PlayOnTv: discovery failed (${e.runtimeType})');
      return <PlayOnTvTv>[];
    }
    final found = <String, PlayOnTvTv>{};
    void read() {
      // Every datagram waiting, not one per read event.
      for (var n = 0; n < 64; n++) {
        final Datagram? d;
        try {
          d = socket.receive();
        } catch (_) {
          return;
        }
        if (d == null) return;
        if (!isLocalAddress(d.address)) continue;
        final b = PlayOnTvBeacon.decode(d.data);
        if (b == null) continue;
        found[b.id] = PlayOnTvTv(
            name: b.name,
            kind: b.kind,
            id: b.id,
            address: d.address,
            port: b.port,
            syncTag: b.syncTag,
            features: b.features)
          ..onWifi = true;
      }
    }

    final sub = socket.listen((event) {
      if (event == RawSocketEvent.read) read();
      // An iPhone's refused broadcast can come back as a socket error.
    }, onError: (Object _) {});
    try {
      socket.broadcastEnabled = true;
    } catch (_) {
      // The sweep's unicast probes still go.
    }
    List<InternetAddress> targets;
    try {
      targets = await (probeTargets ?? _defaultTargets)();
    } catch (_) {
      targets = <InternetAddress>[];
    }
    await _sendProbes(socket, targets, PlayOnTvBeacon.probe(probe));
    await Future<void>.delayed(wait);
    await sub.cancel();
    socket.close();
    final tvs = found.values.toList();
    log('PlayOnTv: ${tvs.length} TV(s) answered on the Wi-Fi');
    return tvs;
  }

  /// One probe to each of [targets], a short breath every 32 packets so
  /// the send buffer stays free.
  Future<void> _sendProbes(RawDatagramSocket socket,
      List<InternetAddress> targets, List<int> probe) async {
    var sent = 0;
    for (final t in targets) {
      try {
        socket.send(probe, t, discoveryPort);
      } catch (_) {
        // iPhone: broadcasts need an entitlement we don't have; the
        // sweep's unicast probes still go.
      }
      if (++sent % 32 == 0) {
        await Future<void>.delayed(const Duration(milliseconds: 4));
      }
    }
  }

  /// Broadcast, the subnet broadcasts, and every address of this phone's
  /// /24 networks (an iPhone can't broadcast; some routers drop
  /// broadcasts between Wi-Fi and wired).
  static Future<List<InternetAddress>> _defaultTargets() async {
    final out = <InternetAddress>[InternetAddress('255.255.255.255')];
    final List<NetworkInterface> interfaces;
    try {
      interfaces = await NetworkInterface.list(
          includeLoopback: false, type: InternetAddressType.IPv4);
    } catch (_) {
      return out;
    }
    final nets = <String>{};
    for (final i in interfaces) {
      for (final a in i.addresses) {
        if (a.isLoopback || a.isLinkLocal || !isLocalAddress(a)) continue;
        final b = a.rawAddress;
        nets.add('${b[0]}.${b[1]}.${b[2]}|${b[3]}');
      }
    }
    // Two networks at most (Wi-Fi + Ethernet; a VPN's is skipped by
    // isLocalAddress unless private).
    for (final net in nets.take(2)) {
      final parts = net.split('|');
      out.add(InternetAddress('${parts[0]}.255'));
      for (var i = 1; i < 255; i++) {
        if ('$i' == parts[1]) continue;
        out.add(InternetAddress('${parts[0]}.$i'));
      }
    }
    return out;
  }

  /// The TVs this phone can pick: the Wi-Fi's and the sync's, merged by id.
  /// [onUpdate] gets the list as each part arrives.
  Future<List<PlayOnTvTv>> targets(
      {void Function(List<PlayOnTvTv>)? onUpdate}) async {
    final byKey = <String, PlayOnTvTv>{};
    final access = await syncAccess().catchError((Object _) => null);
    List<PlayOnTvTv> list() {
      final l = byKey.values.toList()
        ..sort((a, b) {
          if (a.reachable != b.reachable) return a.reachable ? -1 : 1;
          return a.name.toLowerCase().compareTo(b.name.toLowerCase());
        });
      return l;
    }

    void merge(PlayOnTvTv tv) {
      final existing = byKey[tv.key] ??
          (tv.id == null
              ? null
              : byKey.values.where((t) => t.id == tv.id).firstOrNull) ??
          // A synced TV whose label doesn't carry its id yet (it started
          // listening after its last sync) and the Wi-Fi TV of the same
          // sync with the same name: one TV.
          byKey.values
              .where((t) =>
                  t.synced &&
                  tv.synced &&
                  (t.slot == null) != (tv.slot == null) &&
                  (t.slot == null ? tv.id : t.id) == null &&
                  t.name.toLowerCase() == tv.name.toLowerCase())
              .firstOrNull;
      if (existing == null) {
        byKey[tv.key] = tv;
        return;
      }
      if (tv.onWifi) {
        existing
          ..onWifi = true
          ..address = tv.address
          ..port = tv.port
          ..syncTag = tv.syncTag
          ..features = tv.features;
      } else if (!existing.onWifi) {
        existing.features ??= tv.features;
      }
      // The relay path: the first sync that has it, or one where it is
      // open when the first one says it isn't (its slot and keys go
      // together).
      if (tv.slot != null &&
          (existing.slot == null ||
              (!existing.relayOnline &&
                  (tv.relayOnline ||
                      // The doorbell over a sync that passes nothing on:
                      // it knows "not open" from "can't reach".
                      (existing.via?.relayRoot == null &&
                          tv.via?.relayRoot != null))))) {
        existing
          ..slot = tv.slot
          ..via = tv.via;
      }
      existing
        ..synced = existing.synced || tv.synced
        ..relayOnline = existing.relayOnline || tv.relayOnline;
      if (tv.slot != null) existing.name = tv.name;
      if (existing.id == null && tv.id != null) existing.id = tv.id;
    }

    final wifi = discover();
    void mergeSynced(List<PlayOnTvSyncedDevice> devices, PlayOnTvSyncAccess? on,
        {Set<String>? open}) {
      for (final d in devices) {
        if (d.kind != 'tv' && d.kind != 'computer') continue;
        final host =
            d.lanHost == null ? null : InternetAddress.tryParse(d.lanHost!);
        merge(PlayOnTvTv(
            name: d.name,
            kind: d.kind,
            id: d.receiverId,
            address: host,
            port: d.lanPort,
            slot: d.slot,
            synced: true,
            features: d.features,
            relayOnline:
                (open?.contains(d.slot) ?? d.online) && on?.relayRoot != null)
          ..via = on);
      }
      onUpdate?.call(list());
    }

    final synced = access == null
        ? Future.value(const <PlayOnTvSyncedDevice>[])
        : syncedDevices().catchError((Object e) {
            log('PlayOnTv: sync devices unavailable (${e.runtimeType})');
            return const <PlayOnTvSyncedDevice>[];
          });
    // The sync's list first when it's quicker (the probe waits 1.5 s).
    final household = synced.then((devices) async {
      mergeSynced(devices, access);
      // On the viewer's own server: the TVs open at the doorbell.
      final at = [
        for (final d in devices)
          if (d.features?.contains(kDoorbellPlayFeature) ?? false) d
      ];
      if (access == null || access.relayRoot != null || at.isEmpty) return;
      try {
        final bell = await doorbell?.call();
        if (bell == null) return;
        mergeSynced(at, bell, open: await doorbellOpen?.call() ?? const {});
      } catch (e) {
        log('PlayOnTv: the doorbell unavailable (${e.runtimeType})');
      }
    });
    // Then each profile sync's (after the household's: a TV on both keeps
    // the household's path).
    final profiles = household.then((_) async {
      final listOf = syncedDevicesOn;
      if (listOf == null) return;
      List<PlayOnTvSyncAccess> all;
      try {
        all = await profileAccesses();
      } catch (_) {
        return;
      }
      for (final a in all) {
        if (a.syncId == access?.syncId) continue;
        try {
          mergeSynced(await listOf(a), a);
        } catch (e) {
          log('PlayOnTv: a profile sync\'s devices unavailable '
              '(${e.runtimeType})');
        }
      }
    });
    // The probe's answers in a local of their own before the loop.
    final onWifi = await wifi;
    for (final tv in onWifi) {
      if (_onSync(tv, access)) tv.synced = true;
      merge(tv);
    }
    await profiles;
    // A linked TV the probe didn't find may be open all the same (one lost
    // packet, a busy box, a router that keeps the probe from it): asked at
    // the address its label gives before the list says "Not open now". That
    // line sent a viewer looking for a connection problem while the TV
    // simply didn't have the new series (Discord, 2026-12-25).
    await Future.wait([
      for (final tv in byKey.values)
        if (!tv.reachable) _askIfOpen(tv),
    ]);
    final result = list();
    onUpdate?.call(result);
    log('PlayOnTv: ${result.length} TV(s): '
        '${result.where((t) => t.onWifi).length} on the Wi-Fi, '
        '${result.where((t) => t.slot != null).length} on the sync, '
        '${result.where((t) => t.relayOnline).length} open through the sync');
    return result;
  }

  /// The TV's Wi-Fi tag is of this phone's sync.
  ///
  /// A function of its own, never folded into the loop of [targets]: there
  /// the release compiler read `access.keys`' tag key before the loop, ahead
  /// of the null check. With Sync off that reads through null, and iPhones,
  /// computers and 32-bit Android closed the app (dev-notes/
  /// aot-null-check.md; play_on_tv_compiled_test.dart).
  @pragma('vm:never-inline')
  static bool _onSync(PlayOnTvTv tv, PlayOnTvSyncAccess? access) {
    final id = tv.id;
    if (access == null || id == null || tv.syncTag.isEmpty) return false;
    return tv.syncTag == access.keys.tagFor(id);
  }

  /// [PlayOnTvTv.onWifi] when [tv] answers at its last known address.
  Future<void> _askIfOpen(PlayOnTvTv tv) async {
    if (tv.id == null || tv.address == null || tv.port == null) return;
    final hello = await _hello(tv);
    if (hello == null) return;
    tv
      ..onWifi = true
      ..features = playOnTvFeatures(hello['f']) ?? tv.features;
  }

  /// What the TV at [tv]'s address says about itself; null = nobody there,
  /// or another TV (a stale address from an old label).
  Future<Map<String, Object?>?> _hello(PlayOnTvTv tv) async {
    try {
      final res = await _client
          .get(_lan(tv, 'vtv-play/hello'))
          .timeout(const Duration(seconds: 3));
      if (res.statusCode != 200) return null;
      final hello = (jsonDecode(res.body) as Map).cast<String, Object?>();
      final id = hello['id'];
      if (id is! String || hello['c'] is! String) return null;
      return tv.id != null && tv.id != id ? null : hello;
    } catch (_) {
      return null;
    }
  }

  static Uri _lan(PlayOnTvTv tv, String path) => Uri(
      scheme: 'http', host: tv.address!.address, port: tv.port, path: '/$path');

  /// Sends [item] to [tv]. [asking] runs when the TV may be asking the
  /// viewer about this phone (no answer yet over the Wi-Fi, not synced).
  Future<PlayOnTvAnswer> send(PlayOnTvTv tv, PlayOnTvItem item,
      {int? positionMs, VoidCallback? asking}) async {
    final message =
        PlayOnTvMessage(item: item, fromName: name(), positionMs: positionMs);
    final access = await syncAccess().catchError((Object _) => null);
    if (tv.address != null && tv.port != null) {
      final answer = await _sendLan(tv, message, access, asking: asking);
      if (answer != null) {
        log('PlayOnTv: sent over the Wi-Fi: ${answer.result.name}');
        return answer;
      }
    }
    final root = access?.relayRoot;
    // Never sent to a TV that can't play it.
    if (item.kind == PlayOnTvKind.music && !tv.playsMusic) {
      return PlayOnTvAnswer(
          !tv.reachable ? PlayOnTvResult.offline : _noMusic(tv.features));
    }
    // Through the sync the TV was found on.
    final through = tv.via ?? access;
    final throughRoot = tv.via == null ? root : tv.via!.relayRoot;
    if (tv.slot != null && through != null && throughRoot != null) {
      final answer = await _sendRelay(tv.slot!, message, through, throughRoot);
      log('PlayOnTv: sent through the '
          '${through.doorbell ? 'doorbell' : through.viewer == null ? 'sync' : 'profile\'s sync'}: '
          '${answer.result.name}');
      return answer;
    }
    log('PlayOnTv: no way to reach the TV');
    return const PlayOnTvAnswer(PlayOnTvResult.unreachable);
  }

  /// Why a TV with [features] gets no music: an older build, or none.
  static PlayOnTvResult _noMusic(List<String>? features) =>
      features == null ? PlayOnTvResult.update : PlayOnTvResult.nomusic;

  /// Asks the synced TV at [slot] to be seen and controlled from here (the
  /// mother ship's Manage): over the Wi-Fi, else through the relay. Always
  /// sealed with the household's key, never by pairing.
  Future<PlayOnTvAnswer> askManage(String slot, PlayOnTvManageRef ref) async {
    final access = await syncAccess().catchError((Object _) => null);
    if (access == null) {
      return const PlayOnTvAnswer(PlayOnTvResult.unreachable);
    }
    final PlayOnTvSyncedDevice? d;
    try {
      d = (await syncedDevices()).where((d) => d.slot == slot).firstOrNull;
    } catch (e) {
      log('Manage: the sync\'s devices unavailable (${e.runtimeType})');
      return const PlayOnTvAnswer(PlayOnTvResult.unreachable);
    }
    if (d == null) return const PlayOnTvAnswer(PlayOnTvResult.unreachable);
    return _toSynced(
        d,
        PlayOnTvItem(kind: PlayOnTvKind.manage, name: d.name, manage: ref),
        access);
  }

  /// Tells the synced devices at [slots] that settings were just sent, so
  /// they sync now and not within five minutes (Manage). How each one
  /// answered; empty when nothing could be asked.
  Future<Map<String, PlayOnTvResult>> nudge(Set<String> slots) async {
    if (slots.isEmpty) return const {};
    try {
      final access = await syncAccess();
      if (access == null) return const {};
      final devices = [
        for (final d in await syncedDevices())
          if (slots.contains(d.slot)) d
      ];
      final answers = await Future.wait([
        for (final d in devices)
          // An older VesperTV, or Play on TV off there: not even asked.
          if (d.features?.contains(kSyncNowFeature) ?? false)
            _toSynced(
                d, PlayOnTvItem(kind: PlayOnTvKind.sync, name: d.name), access)
          else
            Future.value(const PlayOnTvAnswer(PlayOnTvResult.update))
      ]);
      return {
        for (final (i, d) in devices.indexed) d.slot: answers[i].result,
      };
    } catch (e) {
      log('Manage: nobody told to sync (${e.runtimeType})');
      return const {};
    }
  }

  /// [item] to a device of this household's sync: over the Wi-Fi, else
  /// through the relay (or the doorbell).
  Future<PlayOnTvAnswer> _toSynced(PlayOnTvSyncedDevice d, PlayOnTvItem item,
      PlayOnTvSyncAccess access) async {
    final message = PlayOnTvMessage(item: item, fromName: name());
    final what = item.kind.name;
    final host =
        d.lanHost == null ? null : InternetAddress.tryParse(d.lanHost!);
    if (host != null && d.lanPort != null) {
      final answer = await _sendLan(
          PlayOnTvTv(
              name: d.name, id: d.receiverId, address: host, port: d.lanPort),
          message,
          access);
      if (answer != null) {
        log('Manage: $what over the Wi-Fi: ${answer.result.name}');
        return answer;
      }
    }
    // A list without it is an older build or another kind of device. No
    // list: it joined moments ago (the relay knows whether it listens), or
    // Play on TV is off there.
    final listed = d.receiverId != null;
    if (listed && !(d.features?.contains(item.kind.feature) ?? false)) {
      return const PlayOnTvAnswer(PlayOnTvResult.update);
    }
    // A sync on the viewer's own server: through the doorbell.
    final through = access.relayRoot != null
        ? access
        : await doorbell?.call().catchError((Object _) => null);
    final root = through?.relayRoot;
    if (through == null || root == null) {
      log('Manage: $what, no way to reach it from here');
      return const PlayOnTvAnswer(PlayOnTvResult.unreachable);
    }
    final answer = await _sendRelay(d.slot, message, through, root);
    log('Manage: $what through ${through.doorbell ? 'the doorbell' : 'the '
        'sync'}: ${answer.result.name}');
    return answer;
  }

  /// Null when the Wi-Fi didn't reach the TV (the relay is tried next). A
  /// TV that took the message and is slow to answer is
  /// [PlayOnTvResult.noanswer]: the relay would call it "not open" or
  /// refuse the same message a second time.
  Future<PlayOnTvAnswer?> _sendLan(
      PlayOnTvTv tv, PlayOnTvMessage message, PlayOnTvSyncAccess? access,
      {VoidCallback? asking}) async {
    final hello = await _hello(tv);
    if (hello == null) return null;
    final id = hello['id'] as String, challenge = hello['c'] as String;
    // What it takes now, from the TV itself.
    if (message.item.kind == PlayOnTvKind.music) {
      final features = playOnTvFeatures(hello['f']);
      if (!(features?.contains(kPlayOnTvMusicFeature) ?? false)) {
        return PlayOnTvAnswer(_noMusic(features));
      }
    }
    final tag = hello['st'];
    final sync =
        access != null && tag is String && tag == access.keys.tagFor(id);
    if (message.item.kind.household) {
      // Another sync's TV at an old address: the relay finds the right one.
      if (!sync) return null;
      if (!(playOnTvFeatures(hello['f'])?.contains(message.item.kind.feature) ??
          false)) {
        return const PlayOnTvAnswer(PlayOnTvResult.update);
      }
    }
    final Map<String, Object?> body;
    if (sync) {
      body = {
        'm': 'sync',
        'c': challenge,
        'b': await sealPlayOnTvJson(access.keys.key, message.toJson(),
            PlayOnTvAad.lan('sync', id, challenge)),
      };
    } else {
      final tvKey = decodePlayOnTvB64(hello['pub']);
      if (tvKey == null || tvKey.length != 32) return null;
      final me = await identity();
      final key = await me.pairKey(tvKey);
      body = {
        'm': 'pair',
        'c': challenge,
        'pk': me.publicKeyText,
        'b': await sealPlayOnTvJson(
            key, message.toJson(), PlayOnTvAad.lan('pair', id, challenge)),
      };
    }
    // Not on the TV's sync: it may ask the viewer first (up to a minute).
    final hint = sync || asking == null
        ? null
        : Timer(const Duration(milliseconds: 1500), asking);
    try {
      final res = await _client
          .post(_lan(tv, 'vtv-play/send'),
              headers: {'content-type': 'application/json'},
              body: jsonEncode(body))
          .timeout(Duration(seconds: sync ? 30 : 80));
      if (res.statusCode != 200) return null;
      return PlayOnTvAnswer.fromJson(jsonDecode(res.body));
    } on TimeoutException {
      return const PlayOnTvAnswer(PlayOnTvResult.noanswer);
    } catch (_) {
      return null;
    } finally {
      hint?.cancel();
    }
  }

  Future<PlayOnTvAnswer> _sendRelay(String slot, PlayOnTvMessage message,
      PlayOnTvSyncAccess access, String root,
      {bool again = false}) async {
    try {
      final sealed = await sealPlayOnTv(access.keys.key,
          utf8.encode(jsonEncode(message.toJson())), PlayOnTvAad.relay(slot));
      final res = await _client
          .post(Uri.parse('$root/${access.syncId}/play/$slot'),
              headers: {
                ...access.headers(appHeaders),
                'content-type': 'application/octet-stream'
              },
              body: sealed)
          .timeout(const Duration(seconds: 70));
      if (res.statusCode == 200) {
        final clear = await openPlayOnTv(
            access.keys.key, res.bodyBytes, PlayOnTvAad.answer(message.id));
        if (clear == null) return const PlayOnTvAnswer(PlayOnTvResult.failed);
        return PlayOnTvAnswer.fromJson(jsonDecode(utf8.decode(clear)));
      }
      final why = res.headers['x-play-error'];
      if (res.statusCode == 409 && why == 'offline') {
        return const PlayOnTvAnswer(PlayOnTvResult.offline);
      }
      if (access.doorbell) {
        // No place on the doorbell: the TV never opened since it exists.
        if (res.statusCode == 409 && why == 'no-device') {
          return const PlayOnTvAnswer(PlayOnTvResult.offline);
        }
        // This device has none yet (or it lapsed): takes one, once.
        if ((res.statusCode == 403 || res.statusCode == 404) &&
            !again &&
            await access.takePlace!()) {
          return await _sendRelay(slot, message, access, root, again: true);
        }
        log('PlayOnTv: the doorbell answered ${res.statusCode}');
      }
      // The TV took it and gave no answer in time.
      if (res.statusCode == 504) {
        return const PlayOnTvAnswer(PlayOnTvResult.noanswer);
      }
      return const PlayOnTvAnswer(PlayOnTvResult.unreachable);
    } catch (_) {
      return const PlayOnTvAnswer(PlayOnTvResult.unreachable);
    }
  }
}
