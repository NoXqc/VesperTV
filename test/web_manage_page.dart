// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

// The web page's side of Manage on the web, for tests: what
// tools/pair_relay/manage.html does in JavaScript.
import 'dart:convert';

import 'package:nox_iptv/services/web_manage/web_manage_crypto.dart';
import 'package:nox_iptv/services/web_manage/web_manage_host.dart';

class WebPage {
  WebPage(this._send, this.room);

  /// Straight to the mother ship, no relay.
  WebPage.to(WebManage host) : this((m) => host.handle(m), host.room);

  final Future<String> Function(String message) _send;
  final String room;

  /// Kept by the browser after the first login.
  String? id, secret;

  WebSession? session;
  int number = 0;

  Future<Map<String, dynamic>> raw(Object? message) async =>
      jsonDecode(await _send(jsonEncode(message))) as Map<String, dynamic>;

  /// The last message of a login: what the mother ship says of itself, or
  /// its refusal (`why`).
  Future<Map<String, dynamic>> login(String password,
      {String? code, String name = 'Chrome on Windows'}) async {
    final a = WebSrp.fromBytes(webRandom(32));
    final public = WebSrp.g.modPow(a, WebSrp.n);
    final A = WebSrp.pad(public);
    final salted = await raw({
      't': 'hello',
      'v': 1,
      'A': webB64(A),
      if (code != null)
        'code': code
      else ...{
        'id': id,
        'p': webB64(
            WebManage.browserProof(WebManage.browserKey(secret ?? ''), A)),
      }
    });
    if (salted['t'] != 'salt') return salted;
    final salt = webUnB64(salted['salt'])!;
    final iterations = salted['it'] as int;
    final b = WebSrp.fromBytes(webUnB64(salted['B'])!);
    final x = await WebPassword.number(password, salt, iterations);
    final u = WebSrp.u(public, b);
    final shared = ((b - WebSrp.k * WebSrp.verifier(x)) % WebSrp.n)
        .modPow(a + u * x, WebSrp.n);
    final s = await WebSession.derive(
        shared: shared,
        room: room,
        sid: salted['s'] as String,
        pagePublic: public,
        hostPublic: b,
        salt: salt,
        iterations: iterations);
    final done = await raw({
      't': 'prove',
      's': s.sid,
      'M': webB64(s.pageProof),
      'b': webB64(await s.seal({'name': name}, WebWay.toHost, 0)),
    });
    if (done['t'] != 'in') return done;
    if (!webSame(webUnB64(done['M'])!, s.hostProof)) {
      throw StateError('not the mother ship');
    }
    final about = (await s.open(webUnB64(done['b']), WebWay.toPage, 0))!;
    if (about['id'] case final String given) {
      id = given;
      secret = about['secret'] as String;
    }
    session = s;
    number = 0;
    return about;
  }

  /// One request of a logged-in page.
  Future<Map<String, dynamic>> ask(String method,
      [Map<String, Object?> params = const {}]) async {
    final n = ++number;
    final got = await raw({
      't': 'x',
      's': session!.sid,
      'n': n,
      'b': webB64(
          await session!.seal({'m': method, 'p': params}, WebWay.toHost, n)),
    });
    if (got['t'] != 'x') return got;
    return (await session!.open(webUnB64(got['b']), WebWay.toPage, n))!;
  }
}
