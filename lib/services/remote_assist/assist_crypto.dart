// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

/// Remote assistance's keys and seals (dev-notes/remote-assist.md "Crypto"):
/// each side makes a fresh X25519 key pair per session, both derive the same
/// AES-256-GCM key, and every message / frame is sealed with it. The relay
/// only ever carries sealed bytes. Both screens show a 4-digit check number
/// made from the key, so a relay that swapped keys would be caught.
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as hash;
import 'package:cryptography/cryptography.dart';

/// Which way a sealed message travels (part of its AAD, so one side's
/// messages can never be replayed back to it as the other's).
enum AssistDirection {
  /// Mom's box to the helper.
  hostToHelper('h2c'),

  /// The helper to Mom's box.
  helperToHost('c2h');

  const AssistDirection(this.wire);
  final String wire;
}

String assistB64(List<int> bytes) =>
    base64Url.encode(bytes).replaceAll('=', '');

Uint8List assistUnB64(String text) =>
    base64Url.decode(text + '=' * ((4 - text.length % 4) % 4));

/// One side's key pair for one session.
class AssistKeys {
  AssistKeys._(this._pair, this.publicKey);

  final SimpleKeyPair _pair;

  /// 32 bytes, sent to the relay.
  final Uint8List publicKey;

  static Future<AssistKeys> generate() async {
    final pair = await X25519().newKeyPair();
    final pub = await pair.extractPublicKey();
    return AssistKeys._(pair, Uint8List.fromList(pub.bytes));
  }

  /// The session key shared with the other side's [peerPublicKey]. [label]:
  /// what it is for (Family photos' codes have their own).
  Future<AssistSeal> shared(String sid, List<int> peerPublicKey,
      {String label = 'vespertv-assist-v1'}) async {
    final secret = await X25519().sharedSecretKey(
      keyPair: _pair,
      remotePublicKey: SimplePublicKey(peerPublicKey, type: KeyPairType.x25519),
    );
    final key = await Hkdf(hmac: Hmac.sha256(), outputLength: 32).deriveKey(
      secretKey: secret,
      nonce: _hex(sid),
      info: utf8.encode(label),
    );
    return AssistSeal(sid, Uint8List.fromList(await key.extractBytes()));
  }

  static List<int> _hex(String sid) => [
        for (var i = 0; i + 1 < sid.length; i += 2)
          int.parse(sid.substring(i, i + 2), radix: 16)
      ];
}

/// Seals and opens one session's messages.
class AssistSeal {
  AssistSeal(this.sid, this.key);

  final String sid;
  final Uint8List key;

  static final _aes = AesGcm.with256bits();
  static final _rng = Random.secure();

  /// The 4-digit number both screens show.
  String get checkNumber {
    final d = hash.sha256.convert([...key, ...utf8.encode('check')]).bytes;
    return (((d[0] << 8) | d[1]) % 10000).toString().padLeft(4, '0');
  }

  List<int> _aad(AssistDirection dir) => utf8.encode('assist|$sid|${dir.wire}');

  /// nonce(12) || ciphertext || tag(16).
  Future<Uint8List> seal(List<int> plain, AssistDirection dir) async {
    final nonce = List<int>.generate(12, (_) => _rng.nextInt(256));
    final box = await _aes.encrypt(plain,
        secretKey: SecretKey(key), nonce: nonce, aad: _aad(dir));
    return Uint8List.fromList(
        [...box.nonce, ...box.cipherText, ...box.mac.bytes]);
  }

  /// The plain bytes, or null when they weren't sealed by the other side of
  /// this session (wrong key, wrong direction, damaged).
  Future<Uint8List?> open(List<int> sealed, AssistDirection dir) async {
    if (sealed.length < 28) return null;
    try {
      final plain = await _aes.decrypt(
        SecretBox(sealed.sublist(12, sealed.length - 16),
            nonce: sealed.sublist(0, 12),
            mac: Mac(sealed.sublist(sealed.length - 16))),
        secretKey: SecretKey(key),
        aad: _aad(dir),
      );
      return Uint8List.fromList(plain);
    } catch (_) {
      return null;
    }
  }

  Future<Uint8List> sealJson(Map<String, Object?> msg, AssistDirection dir) =>
      seal(utf8.encode(jsonEncode(msg)), dir);

  Future<Map<String, Object?>?> openJson(
      List<int> sealed, AssistDirection dir) async {
    final plain = await open(sealed, dir);
    if (plain == null) return null;
    try {
      final obj = jsonDecode(utf8.decode(plain));
      return obj is Map<String, Object?> ? obj : null;
    } catch (_) {
      return null;
    }
  }
}

/// The Android key codes a helper may send (dev-notes/remote-assist.md);
/// the host refuses anything else.
abstract final class AssistKeyCodes {
  static const home = 3,
      back = 4,
      up = 19,
      down = 20,
      left = 21,
      right = 22,
      center = 23,
      enter = 66,
      del = 67,
      menu = 82,
      playPause = 85,
      rewind = 89,
      fastForward = 90,
      channelUp = 166,
      channelDown = 167,
      guide = 172;
  static const digits = [7, 8, 9, 10, 11, 12, 13, 14, 15, 16];

  static const allowed = {
    home,
    back,
    up,
    down,
    left,
    right,
    center,
    enter,
    del,
    menu,
    playPause,
    rewind,
    fastForward,
    channelUp,
    channelDown,
    guide,
    ...digits,
  };
}

/// Quick actions a helper can ask for.
abstract final class AssistActions {
  static const sendLog = 'send_log', reloadChannel = 'reload_channel';
  static const all = {sendLog, reloadChannel};
}
