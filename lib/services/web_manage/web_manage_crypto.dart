// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

/// The keys of Manage on the web (dev-notes/web-manage.md "The password").
///
/// The page and the mother ship prove to each other that they know the same
/// password without ever sending it (SRP-6a, RFC 5054's 2048-bit group with
/// SHA-256): the mother ship keeps only a salt and a verifier, the relay in
/// between sees numbers it can't test a guess on. Both end up with the same
/// session key, and everything after is sealed with it (AES-256-GCM).
///
/// The page has the same math in tools/pair_relay/manage.html; both are held
/// together by tools/pair_relay/web_vectors.json.
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as hash;
import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart' show compute;

String webB64(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');

/// [text] as bytes; null when it isn't base64url.
Uint8List? webUnB64(Object? text) {
  if (text is! String) return null;
  try {
    return base64Url.decode(text + '=' * ((4 - text.length % 4) % 4));
  } on FormatException {
    return null;
  }
}

Uint8List webRandom(int length) {
  final rng = Random.secure();
  return Uint8List.fromList(
      List<int>.generate(length, (_) => rng.nextInt(256)));
}

/// Two texts compared without stopping at the first difference.
bool webSame(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a[i] ^ b[i];
  }
  return diff == 0;
}

/// SRP-6a's numbers.
class WebSrp {
  WebSrp._();

  /// RFC 5054, 2048-bit group.
  static final BigInt n = BigInt.parse(
      'AC6BDB41324A9A9BF166DE5E1389582FAF72B6651987EE07FC3192943DB56050'
      'A37329CBB4A099ED8193E0757767A13DD52312AB4B03310DCD7F48A9DA04FD50'
      'E8083969EDB767B0CF6095179A163AB3661A05FBD5FAAAE82918A9962F0B93B8'
      '55F97993EC975EEAA80D740ADBF4FF747359D041D5C33EA71D281E446B14773B'
      'CA97B43A23FB801676BD207A436C6481F1D2B9078717461A5B9D32E688F87748'
      '544523B524B0D57D5EA77A2775D2ECFA032CFBDBF52FB3786160279004E57AE6'
      'AF874E7303CE53299CCC041C7BC308D82A5698F3A8D0C38271AE35F8E9DBFBB6'
      '94B5C803D89F7AE435DE236D525F54759B65E372FCD68EF20FA7111F9E4AFF73',
      radix: 16);
  static final BigInt g = BigInt.two;
  static const width = 256;

  static BigInt fromBytes(List<int> bytes) {
    final hex = StringBuffer('0');
    for (final b in bytes) {
      hex.write(b.toRadixString(16).padLeft(2, '0'));
    }
    return BigInt.parse(hex.toString(), radix: 16);
  }

  /// [v] as [width] bytes, zeros in front.
  static Uint8List pad(BigInt v, [int width = WebSrp.width]) {
    final hex = v.toRadixString(16).padLeft(width * 2, '0');
    return Uint8List.fromList([
      for (var i = 0; i < hex.length; i += 2)
        int.parse(hex.substring(i, i + 2), radix: 16)
    ]);
  }

  static final BigInt k = _h([pad(n), pad(g)]);

  static BigInt _h(List<List<int>> parts) =>
      fromBytes(hash.sha256.convert([for (final p in parts) ...p]).bytes);

  static BigInt u(BigInt a, BigInt b) => _h([pad(a), pad(b)]);

  static BigInt verifier(BigInt x, {BigInt? mod, BigInt? gen}) =>
      (gen ?? g).modPow(x, mod ?? n);

  /// The mother ship's public number for its secret [b].
  static BigInt hostPublic(BigInt v, BigInt b,
      {BigInt? mod, BigInt? gen, BigInt? mult}) {
    final m = mod ?? n;
    return ((mult ?? k) * v + (gen ?? g).modPow(b, m)) % m;
  }

  /// What both sides share, on the mother ship. Null for a page's number
  /// that would make it known to anyone.
  static BigInt? hostSecret(BigInt pagePublic, BigInt v, BigInt b, BigInt u,
      {BigInt? mod}) {
    final m = mod ?? n;
    if (pagePublic % m == BigInt.zero || u == BigInt.zero) return null;
    return (pagePublic * v.modPow(u, m)).modPow(b, m);
  }
}

/// What the mother ship keeps of the password: enough to check it, not
/// enough to know it.
class WebPassword {
  const WebPassword(
      {required this.salt, required this.iterations, required this.verifier});

  final Uint8List salt;
  final int iterations;
  final BigInt verifier;

  /// Slow on purpose: what a stolen verifier costs per guess. ~1 s on a TV
  /// box, once, when the password is made; the page's browser does it faster.
  static const iterationsNow = 210000;
  static const minLength = 8;

  /// The number the password stands for (the page's `passwordNumber`).
  static Future<BigInt> number(
      String password, List<int> salt, int iterations) async {
    final key = await Pbkdf2(
            macAlgorithm: Hmac.sha256(), iterations: iterations, bits: 256)
        .deriveKey(secretKey: SecretKey(utf8.encode(password)), nonce: salt);
    return WebSrp.fromBytes(await key.extractBytes());
  }

  static Future<WebPassword> make(String password,
      {int iterations = iterationsNow}) async {
    final salt = webRandom(16);
    final v = await compute(_verifierOf, (password, salt, iterations));
    return WebPassword(salt: salt, iterations: iterations, verifier: v);
  }

  static Future<BigInt> _verifierOf((String, Uint8List, int) a) async =>
      WebSrp.verifier(await number(a.$1, a.$2, a.$3));

  Map<String, Object> toJson() => {
        'salt': webB64(salt),
        'it': iterations,
        'v': webB64(WebSrp.pad(verifier)),
      };

  static WebPassword? fromJson(Object? json) {
    if (json is! Map) return null;
    final salt = webUnB64(json['salt']), v = webUnB64(json['v']);
    final it = json['it'];
    if (salt == null || v == null || it is! int || salt.length < 16) {
      return null;
    }
    return WebPassword(
        salt: salt, iterations: it, verifier: WebSrp.fromBytes(v));
  }
}

/// One login on the mother ship: its number is out, the page's proof isn't
/// in yet.
class WebHandshake {
  WebHandshake._(this.sid, this.hostPublic, this._pagePublic, this._secret,
      this._password, this._room);

  final String sid;
  final BigInt hostPublic;
  final BigInt _pagePublic, _secret;
  final WebPassword _password;
  final String _room;

  /// Null when [pagePublic] isn't a number the page may send.
  static Future<WebHandshake?> start(
      {required WebPassword password,
      required String room,
      required List<int> pagePublic}) async {
    final a = WebSrp.fromBytes(pagePublic);
    if (a % WebSrp.n == BigInt.zero || a >= WebSrp.n) return null;
    final b = WebSrp.fromBytes(webRandom(32));
    // Off the main thread: big numbers take a TV box ~0.1 s.
    final public = await compute(_public, (password.verifier, b));
    final sid = [
      for (final x in webRandom(16)) x.toRadixString(16).padLeft(2, '0')
    ].join();
    return WebHandshake._(sid, public, a, b, password, room);
  }

  static BigInt _public((BigInt, BigInt) a) => WebSrp.hostPublic(a.$1, a.$2);

  static BigInt? _shared((BigInt, BigInt, BigInt, BigInt) a) =>
      WebSrp.hostSecret(a.$1, a.$2, a.$3, a.$4);

  /// The session, when [proof] shows the page knows the password.
  Future<WebSession?> finish(List<int> proof) async {
    final s = await compute(_shared, (
      _pagePublic,
      _password.verifier,
      _secret,
      WebSrp.u(_pagePublic, hostPublic)
    ));
    if (s == null) return null;
    final session = await WebSession.derive(
        shared: s,
        room: _room,
        sid: sid,
        pagePublic: _pagePublic,
        hostPublic: hostPublic,
        salt: _password.salt,
        iterations: _password.iterations);
    return webSame(proof, session.pageProof) ? session : null;
  }
}

/// Which way a sealed message goes (part of what the seal covers).
enum WebWay {
  toHost('c2h'),
  toPage('h2c');

  const WebWay(this.wire);
  final String wire;
}

/// One login's key, and the messages sealed with it.
class WebSession {
  WebSession._(this.sid, this._key, this.pageProof, this.hostProof);

  final String sid;
  final Uint8List _key;

  /// What the page sends to show it has the key, and the mother ship's
  /// answer to it.
  final Uint8List pageProof, hostProof;

  static Future<WebSession> derive(
      {required BigInt shared,
      required String room,
      required String sid,
      required BigInt pagePublic,
      required BigInt hostPublic,
      required List<int> salt,
      required int iterations}) async {
    final transcript = hash.sha256.convert([
      ...utf8.encode('$label|$room|$sid|$iterations|'),
      ...WebSrp.pad(pagePublic),
      ...WebSrp.pad(hostPublic),
      ...salt,
    ]).bytes;
    final okm = await Hkdf(hmac: Hmac.sha256(), outputLength: 64).deriveKey(
        secretKey: SecretKey(WebSrp.pad(shared)),
        nonce: transcript,
        info: utf8.encode(label));
    final bytes = await okm.extractBytes();
    final confirm = hash.Hmac(hash.sha256, bytes.sublist(32));
    List<int> proof(String who) =>
        confirm.convert([...utf8.encode(who), ...transcript]).bytes;
    return WebSession._(sid, Uint8List.fromList(bytes.sublist(0, 32)),
        Uint8List.fromList(proof('page')), Uint8List.fromList(proof('ship')));
  }

  static const label = 'vespertv-web-v1';

  static final _aes = AesGcm.with256bits();

  List<int> _aad(WebWay way, int n) => utf8.encode('web|$sid|${way.wire}|$n');

  /// nonce(12) || ciphertext || tag(16). [n]: the message's number, the
  /// answer carries its question's.
  Future<Uint8List> seal(Object? json, WebWay way, int n) async {
    final box = await _aes.encrypt(utf8.encode(jsonEncode(json)),
        secretKey: SecretKey(_key), nonce: webRandom(12), aad: _aad(way, n));
    return Uint8List.fromList(
        [...box.nonce, ...box.cipherText, ...box.mac.bytes]);
  }

  /// What was sealed, or null when it wasn't by the other side of this
  /// session, that way, with that number.
  Future<Map<String, Object?>?> open(
      List<int>? sealed, WebWay way, int n) async {
    if (sealed == null || sealed.length < 28) return null;
    try {
      final plain = await _aes.decrypt(
          SecretBox(sealed.sublist(12, sealed.length - 16),
              nonce: sealed.sublist(0, 12),
              mac: Mac(sealed.sublist(sealed.length - 16))),
          secretKey: SecretKey(_key),
          aad: _aad(way, n));
      final obj = jsonDecode(utf8.decode(plain));
      return obj is Map ? obj.cast<String, Object?>() : null;
    } catch (_) {
      return null;
    }
  }
}
