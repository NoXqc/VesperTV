// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nox_iptv/models/archive_models.dart';
import 'package:nox_iptv/services/music/music_catalog.dart';
import 'package:nox_iptv/services/music/music_server_catalog.dart';

/// A V-Musik server with two addresses (owner, 2026-12-07: the home address
/// is useless away from home, the Tailscale one works there): the iPhone
/// moves to whichever answers, and learns the box's other addresses.
const _home = 'http://10.0.0.64:8097';
const _tailscale = 'http://100.101.1.2:8097';

void main() {
  /// [up]: the addresses that answer now; [addrs]: what the box's `info`
  /// names. Counts every request per address.
  ({http.Client client, Map<String, int> asked}) box(Set<String> up,
      {List<String> addrs = const []}) {
    final asked = <String, int>{};
    final client = MockClient((request) async {
      final at = '${request.url.scheme}://${request.url.host}:'
          '${request.url.port}';
      asked[at] = (asked[at] ?? 0) + 1;
      if (!up.contains(at)) throw const SocketException('No route to host');
      final path = request.url.pathSegments.last;
      final body = switch (path) {
        'info' => {'v': 1, 'signedIn': false, 'addrs': addrs},
        _ => {'sh': []},
      };
      return http.Response(jsonEncode(body), 200);
    });
    return (client: client, asked: asked);
  }

  test('away from home: the home address gives no answer, Tailscale does',
      () async {
    final b = box({_tailscale});
    final music = ServerMusicCatalog(
        base: _home, token: 't', others: [_tailscale], client: b.client);
    expect(await music.home(), isEmpty);
    expect(music.base, _tailscale);
    // The next request goes straight there.
    await music.charts();
    expect(b.asked[_home], 1);
  });

  test('one address only: no answer = V-Musik says so, nothing else asked',
      () async {
    final b = box({});
    final music = ServerMusicCatalog(base: _home, token: 't', client: b.client);
    await expectLater(music.home(), throwsA(isA<MusicUnavailable>()));
    expect(b.asked.keys, [_home]);
  });

  test('neither answers: unavailable', () async {
    final b = box({});
    final music = ServerMusicCatalog(
        base: _home, token: 't', others: [_tailscale], client: b.client);
    await expectLater(music.home(), throwsA(isA<MusicUnavailable>()));
    expect(music.base, _home);
  });

  test('the box names its Tailscale address: kept without typing', () async {
    final b = box({_home}, addrs: [_home, _tailscale]);
    List<String>? kept;
    final music = ServerMusicCatalog(
        base: _home,
        token: 't',
        client: b.client,
        onAddresses: (others) => kept = others);
    await music.info();
    expect(kept, [_tailscale]);
    expect(music.addresses, [_home, _tailscale]);
    // Named again: nothing new to keep.
    kept = null;
    await music.info();
    expect(kept, isNull);
  });

  test('back home: the first address that answers on resume', () async {
    final up = {_tailscale};
    final b = box(up);
    final music = ServerMusicCatalog(
        base: _home, token: 't', others: [_tailscale], client: b.client);
    await music.home();
    expect(music.base, _tailscale);
    // Tailscale off at home: only the home address answers.
    up
      ..clear()
      ..add(_home);
    await music.recheck();
    expect(music.base, _home);
  });

  test('a typed address gets http:// and the first address\'s port', () {
    String? n(String typed) =>
        ServerMusicCatalog.normalizeAddress(typed, like: _home);
    expect(n('100.101.1.2'), _tailscale);
    expect(n(' 100.101.1.2:9000 '), 'http://100.101.1.2:9000');
    expect(n('box.tail1234.ts.net'), 'http://box.tail1234.ts.net:8097');
    expect(n('https://music.example/'), 'https://music.example:8097');
    expect(n(''), isNull);
    expect(n('ftp://x'), isNull);
  });

  test('the source keeps its addresses (and older ones have none)', () {
    const login = MediaServerLogin(
        kind: MediaServerKind.jellyfin,
        userId: 'u',
        token: 't',
        deviceId: 'd',
        music: true,
        addresses: [_tailscale]);
    final back =
        MediaServerLogin.fromJson(jsonDecode(jsonEncode(login.toJson())))!;
    expect(back.addresses, [_tailscale]);
    expect(back.withTokens('t2', null).addresses, [_tailscale]);
    expect(
        MediaServerLogin.fromJson(
                {'kind': 'jellyfin', 'userId': 'u', 'token': 't'})!
            .addresses,
        isEmpty);
  });
}
