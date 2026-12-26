// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/playlist_profile.dart';
import 'package:nox_iptv/models/xtream_series.dart';
import 'package:nox_iptv/services/play_on_tv/play_on_tv_protocol.dart';
import 'package:nox_iptv/services/play_on_tv/play_on_tv_receiver.dart';
import 'package:nox_iptv/services/play_on_tv/play_on_tv_resolve.dart';
import 'package:nox_iptv/services/play_on_tv/play_on_tv_sender.dart';

/// An Android phone and a Fire Stick (Discord, 2026-12-25): Update Content
/// was run on the phone only, and the first episode of a new series was sent
/// to the TV. The line under the TV's name said it wasn't open, which read as
/// a connection problem; after Update Content on the TV it played.
///
/// The phone and the TV here are the real sender and receiver over loopback
/// sockets, with a relay in memory; the TV looks things up with the real
/// [resolvePlayOnTv].
void main() {
  final secret = List<int>.generate(16, (i) => i * 3);
  final playlist = PlaylistProfile(
      id: 'tv-pl',
      name: 'My IPTV',
      mode: 'xtream',
      xtreamServer: 'http://line.example.tv:8080',
      xtreamUsername: 'bob',
      xtreamPassword: 'x',
      sortOrder: 0,
      createdAt: DateTime(2026));
  final episode = PlayOnTvItem(
      kind: PlayOnTvKind.episode,
      name: 'S01E01',
      playlist: playOnTvPlaylistRef(playlist),
      rawId: 'xt_ep_900',
      seriesId: 90,
      showName: 'Brand New Show',
      season: 1,
      episode: 1);

  late _Relay relay;
  late _Catalog catalog;
  late PlayOnTvReceiver tv;
  late List<PlayOnTvMessage> asked;
  late int udpPort;
  late PlayOnTvSyncAccess tvAccess, phoneAccess;

  Future<PlayOnTvSyncAccess> access(String device) async => PlayOnTvSyncAccess(
      syncId: 'sync',
      token: 'token',
      deviceId: device,
      keys: await PlayOnTvSyncKeys.fromSecret(secret),
      relayRoot: _Relay.root);

  setUp(() async {
    HttpOverrides.global = null;
    relay = _Relay();
    catalog = _Catalog([playlist]);
    asked = [];
    tvAccess = await access('tv-device-0001');
    phoneAccess = await access('phone-device-01');
    final socket =
        await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
    udpPort = socket.port;
    socket.close();
    tv = PlayOnTvReceiver(
      identity: () async =>
          PlayOnTvIdentity.fromSeed('tv-id-1', List.filled(32, 7)),
      name: () => 'Fire Stick',
      trust: _Trust(),
      syncAccess: () async => tvAccess,
      handler: (m, {required via}) async {
        asked.add(m);
        final found = await resolvePlayOnTv(m.item, catalog);
        return PlayOnTvAnswer(
            found == null ? PlayOnTvResult.missing : PlayOnTvResult.playing);
      },
      askAllow: (_) async => true,
      appHeaders: const {},
      discoveryPort: udpPort,
      httpPort: 0,
      bindAddress: InternetAddress.loopbackIPv4,
      client: relay,
      log: (_) {},
    );
  });
  tearDown(() async {
    catalog.release();
    relay.closed = true;
    await tv.stop();
  });

  /// [probePort]: where the phone's search goes (another port = the TV never
  /// hears it, a lost or blocked packet).
  PlayOnTvSender phone(
          {bool synced = true, int? probePort, http.Client? client}) =>
      PlayOnTvSender(
        identity: () async =>
            PlayOnTvIdentity.fromSeed('phone', List.filled(32, 9)),
        name: () => 'Pixel 8',
        syncAccess: () async => synced ? phoneAccess : null,
        syncedDevices: () async => [
          PlayOnTvSyncedDevice(
              slot: tvAccess.slot,
              name: 'Fire Stick',
              kind: 'tv',
              receiverId: 'tv-id-1',
              lanHost: '127.0.0.1',
              lanPort: tv.port,
              online: relay.online),
        ],
        appHeaders: const {},
        discoveryPort: probePort ?? udpPort,
        probeTargets: () async => [InternetAddress.loopbackIPv4],
        client: client ?? relay,
        log: (_) {},
      );

  Future<int> silentPort() async {
    final s = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(s.close);
    return s.port;
  }

  group("a new series the TV doesn't have yet", () {
    test('over the Wi-Fi, synced: missing, then playing once it is there',
        () async {
      relay.online = false;
      await tv.start();
      final sender = phone();
      final target = (await sender.targets()).single;
      expect(
          (await sender.send(target, episode)).result, PlayOnTvResult.missing);
      catalog.updateContent();
      expect(
          (await sender.send(target, episode)).result, PlayOnTvResult.playing);
    });

    test('over the Wi-Fi, not synced: missing', () async {
      relay.online = false;
      await tv.start();
      final sender = phone(synced: false);
      final target = (await sender.targets()).single;
      expect(
          (await sender.send(target, episode)).result, PlayOnTvResult.missing);
    });

    test('through the relay: missing', () async {
      await tv.start();
      final target =
          PlayOnTvTv(name: 'Fire Stick', slot: tvAccess.slot, synced: true)
            ..relayOnline = true;
      expect(
          (await phone().send(target, episode)).result, PlayOnTvResult.missing);
      expect(asked, hasLength(1));
    });
  });

  group('the TV is slow to look it up', () {
    test('on the Wi-Fi: never "not open" because the relay has no poll',
        () async {
      relay.online = false;
      await tv.start();
      catalog.hold();
      final sender = phone(client: _GivesUp(relay));
      final target = (await sender.discover()).single..slot = tvAccess.slot;
      final answer = await sender.send(target, episode);
      expect(asked, hasLength(1), reason: 'the TV did take it');
      expect(answer.result, isNot(PlayOnTvResult.offline));
      expect(answer.result, isNot(PlayOnTvResult.unreachable));
      expect(answer.result, PlayOnTvResult.noanswer);
    });

    test('not synced: never "couldn\'t reach" a TV that took it', () async {
      relay.online = false;
      await tv.start();
      catalog.hold();
      final sender = phone(synced: false, client: _GivesUp(relay));
      final target = (await sender.discover()).single;
      expect(
          (await sender.send(target, episode)).result, PlayOnTvResult.noanswer);
    });

    test('through the relay: no answer in time', () async {
      relay.wait = const Duration(milliseconds: 200);
      await tv.start();
      catalog.hold();
      final target =
          PlayOnTvTv(name: 'Fire Stick', slot: tvAccess.slot, synced: true)
            ..relayOnline = true;
      expect((await phone().send(target, episode)).result,
          PlayOnTvResult.noanswer);
    });

    test(
        'the same message again (an older phone tries the relay after the '
        'Wi-Fi) gets the first one\'s answer, and nothing is asked twice',
        () async {
      await tv.start();
      catalog.hold();
      final message = PlayOnTvMessage(item: episode, fromName: 'Pixel 8');
      final overWifi = _postLan(tv, phoneAccess, message);
      await _until(() => asked.isNotEmpty);
      final overRelay = relay.sendFrom(phoneAccess, tvAccess.slot, message);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      catalog.release();
      expect((await overWifi)['r'], 'missing');
      expect((await overRelay)['r'], 'missing');
      expect(asked, hasLength(1));
    });
  });

  group('the list, with VesperTV open on the TV', () {
    test("a linked TV that missed the phone's search isn't \"Not open now\"",
        () async {
      relay.online = false;
      await tv.start();
      final sender = phone(probePort: await silentPort());
      final target = (await sender.targets()).single;
      // It is open and answers there: what is sent gets the real answer.
      expect(
          (await sender.send(target, episode)).result, PlayOnTvResult.missing);
      expect(target.reachable, isTrue);
    });

    test('a linked TV with VesperTV closed stays "Not open now"', () async {
      relay.online = false;
      await tv.start();
      final sender = phone(probePort: await silentPort());
      final port = tv.port;
      await tv.stop();
      final closed = PlayOnTvSender(
        identity: sender.identity,
        name: sender.name,
        syncAccess: sender.syncAccess,
        syncedDevices: () async => [
          PlayOnTvSyncedDevice(
              slot: tvAccess.slot,
              name: 'Fire Stick',
              kind: 'tv',
              receiverId: 'tv-id-1',
              lanHost: '127.0.0.1',
              lanPort: port),
        ],
        appHeaders: const {},
        discoveryPort: sender.discoveryPort,
        probeTargets: sender.probeTargets,
        client: relay,
        log: (_) {},
      );
      expect((await closed.targets()).single.reachable, isFalse);
    });

    test("another TV at a linked TV's old address doesn't count", () async {
      relay.online = false;
      await tv.start();
      final sender = PlayOnTvSender(
        identity: () async =>
            PlayOnTvIdentity.fromSeed('phone', List.filled(32, 9)),
        name: () => 'Pixel 8',
        syncAccess: () async => phoneAccess,
        syncedDevices: () async => [
          PlayOnTvSyncedDevice(
              slot: 'bedroom',
              name: 'Bedroom',
              kind: 'tv',
              receiverId: 'tv-id-2',
              lanHost: '127.0.0.1',
              lanPort: tv.port),
        ],
        appHeaders: const {},
        discoveryPort: await silentPort(),
        probeTargets: () async => [InternetAddress.loopbackIPv4],
        client: relay,
        log: (_) {},
      );
      expect((await sender.targets()).single.reachable, isFalse);
    });
  });
}

Future<void> _until(bool Function() done) async {
  for (var i = 0; i < 200 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  expect(done(), isTrue);
}

/// What a phone of the TV's sync posts over the Wi-Fi.
Future<Map> _postLan(PlayOnTvReceiver tv, PlayOnTvSyncAccess phone,
    PlayOnTvMessage message) async {
  final base = 'http://127.0.0.1:${tv.port}/vtv-play/';
  final hello = jsonDecode((await http.get(Uri.parse('${base}hello'))).body);
  final c = hello['c'] as String;
  final res = await http.post(Uri.parse('${base}send'),
      body: jsonEncode({
        'm': 'sync',
        'c': c,
        'b': await sealPlayOnTvJson(phone.keys.key, message.toJson(),
            PlayOnTvAad.lan('sync', 'tv-id-1', c)),
      }));
  return jsonDecode(res.body) as Map;
}

/// The phone's wait over the Wi-Fi running out: the TV gets the message, the
/// phone stops waiting.
class _GivesUp extends http.BaseClient {
  _GivesUp(this._inner);
  final http.Client _inner;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (!request.url.path.endsWith('/vtv-play/send')) {
      return _inner.send(request);
    }
    unawaited(
        _inner.send(request).then((r) => r.stream.drain<void>()).catchError((
              Object _,
            ) {}));
    await Future<void>.delayed(const Duration(milliseconds: 300));
    throw TimeoutException('waited long enough');
  }
}

/// tools/pair_relay/play_link.py in memory for one sync; anything else goes
/// to the network (loopback).
class _Relay extends http.BaseClient {
  static const root = 'https://relay.test/api/sync';
  final _network = http.Client();

  /// The TV's poll is known to the relay.
  bool online = true;
  bool closed = false;

  /// How long a phone waits for the TV's answer.
  Duration wait = const Duration(seconds: 10);
  final _queue = <({String id, List<int> body})>[];
  final _waiting = <String, Completer<List<int>>>{};
  int _next = 0;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (request.url.host != 'relay.test') return _network.send(request);
    final body = request is http.Request ? request.bodyBytes : const <int>[];
    final (status, bytes, headers) =
        await _answer(request.method, request.url, body);
    return http.StreamedResponse(Stream.value(bytes), status, headers: headers);
  }

  Future<(int, List<int>, Map<String, String>)> _answer(
      String method, Uri url, List<int> body) async {
    if (method == 'GET') {
      if (!online) {
        // Not a place of this sync: the TV's poll gives up.
        return (403, const <int>[], const <String, String>{});
      }
      for (var i = 0; i < 20 && _queue.isEmpty && !closed; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      if (_queue.isEmpty) return (204, const <int>[], const <String, String>{});
      final q = _queue.removeAt(0);
      return (
        200,
        utf8.encode(jsonEncode(
            {'id': q.id, 'from': 'phone', 'b': base64Url.encode(q.body)})),
        const <String, String>{}
      );
    }
    if (url.path.endsWith('/play/reply')) {
      final m = jsonDecode(utf8.decode(body)) as Map;
      _waiting[m['id']]
          ?.complete(base64Url.decode(base64Url.normalize(m['b'] as String)));
      return (204, const <int>[], const <String, String>{});
    }
    if (!online) return (409, const <int>[], {'x-play-error': 'offline'});
    final id = 'r${_next++}';
    final reply = _waiting[id] = Completer<List<int>>();
    _queue.add((id: id, body: body));
    try {
      return (200, await reply.future.timeout(wait), const <String, String>{});
    } on TimeoutException {
      return (504, const <int>[], {'x-play-error': 'no-answer'});
    } finally {
      _waiting.remove(id);
    }
  }

  /// A phone's message through the relay, and the TV's answer opened.
  Future<Map> sendFrom(
      PlayOnTvSyncAccess phone, String slot, PlayOnTvMessage message) async {
    final (status, bytes, _) = await _answer(
        'POST',
        Uri.parse('$root/${phone.syncId}/play/$slot'),
        await sealPlayOnTv(
            phone.keys.key,
            utf8.encode(jsonEncode(message.toJson())),
            PlayOnTvAad.relay(slot)));
    expect(status, 200);
    final clear = await openPlayOnTv(
        phone.keys.key, bytes, PlayOnTvAad.answer(message.id));
    return jsonDecode(utf8.decode(clear!)) as Map;
  }
}

/// The TV's catalog: the new series is in it after [updateContent].
class _Catalog implements PlayOnTvCatalog {
  _Catalog(this.playlists);
  @override
  final List<PlaylistProfile> playlists;
  bool _updated = false;
  Completer<void>? _held;

  void updateContent() => _updated = true;

  /// Every lookup waits for [release] (a weak box, a busy database).
  void hold() => _held = Completer<void>();
  void release() {
    final held = _held;
    if (held != null && !held.isCompleted) held.complete();
  }

  List<XtreamSeries> get _shows => [
        if (_updated)
          XtreamSeries(
              seriesId: 90,
              playlistId: 'tv-pl',
              name: 'Brand New Show',
              categoryId: 'NEW'),
      ];

  @override
  Future<List<Channel>> live() async => const [];
  @override
  List<Channel> onDemand(String category) => const [];
  @override
  Future<Channel?> movie(String id) async => null;
  @override
  Future<List<Channel>> moviesNamed(String name) async => const [];

  @override
  Future<XtreamSeries?> show(String id) async {
    await _held?.future;
    return _shows.where((s) => s.id == id).firstOrNull;
  }

  @override
  Future<List<XtreamSeries>> showsNamed(String name) async => _shows;

  @override
  Future<PlayOnTvEpisodes> episodes(XtreamSeries show) async {
    final e = Channel(
        id: 'tv-pl::xt_ep_900',
        rawId: 'xt_ep_900',
        playlistId: 'tv-pl',
        name: 'S01E01',
        group: show.name,
        url: 'http://x/900',
        onDemand: true);
    return PlayOnTvEpisodes([e], {e.id: 1}, {e.id: 1});
  }
}

class _Trust implements PlayOnTvTrust {
  List<PlayOnTvAllowed> _allowed = [];
  @override
  List<PlayOnTvAllowed> load() => List.of(_allowed);
  @override
  Future<void> save(List<PlayOnTvAllowed> allowed) async => _allowed = allowed;
}
