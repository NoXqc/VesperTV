import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/remote_assist/assist_crypto.dart';

/// Interop vectors for the web helper page (tools/pair_relay/assist.html,
/// checked by tools/pair_relay/test_assist_page.mjs): two fixed X25519 seeds,
/// the key both derive, the check number and two sealed messages with fixed
/// nonces. The vectors file is what the page's JavaScript must reproduce; this
/// test makes the Dart code produce / open exactly the same bytes.
/// Rewrite the file after a deliberate protocol change:
///   ASSIST_VECTORS_WRITE=1 flutter test test/assist_web_vectors_test.dart
void main() {
  const sid = '00112233445566778899aabbccddeeff';
  final helperSeed = List<int>.generate(32, (i) => i + 1);
  final hostSeed = List<int>.generate(32, (i) => 0xA0 + i);
  const c2hText = '{"t":"key","code":23,"hold":800}';
  const h2cText = '{"t":"hello","name":"Salon de Mamie é","check":"0000"}';
  final c2hNonce = List<int>.generate(12, (i) => i);
  final h2cNonce = List<int>.generate(12, (i) => 100 + i);

  String hex(List<int> b) =>
      b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

  Future<Map<String, Object?>> build() async {
    final x = X25519();
    final helper = await x.newKeyPairFromSeed(helperSeed);
    final host = await x.newKeyPairFromSeed(hostSeed);
    final helperPub = (await helper.extractPublicKey()).bytes;
    final hostPub = (await host.extractPublicKey()).bytes;
    // The same derivation as AssistKeys.shared (assist_crypto.dart).
    final secret = await x.sharedSecretKey(
        keyPair: helper,
        remotePublicKey: SimplePublicKey(hostPub, type: KeyPairType.x25519));
    final key = await Hkdf(hmac: Hmac.sha256(), outputLength: 32).deriveKey(
      secretKey: secret,
      nonce: [
        for (var i = 0; i < sid.length; i += 2)
          int.parse(sid.substring(i, i + 2), radix: 16)
      ],
      info: utf8.encode('vespertv-assist-v1'),
    );
    final keyBytes = await key.extractBytes();
    final seal = AssistSeal(sid, Uint8List.fromList(keyBytes));
    final aes = AesGcm.with256bits();
    Future<String> sealed(String text, List<int> nonce, String dir) async {
      final box = await aes.encrypt(utf8.encode(text),
          secretKey: SecretKey(keyBytes),
          nonce: nonce,
          aad: utf8.encode('assist|$sid|$dir'));
      return assistB64([...box.nonce, ...box.cipherText, ...box.mac.bytes]);
    }

    return {
      'sid': sid,
      'helperSeed': hex(helperSeed),
      'hostSeed': hex(hostSeed),
      'helperPublic': assistB64(helperPub),
      'hostPublic': assistB64(hostPub),
      'sharedKey': hex(keyBytes),
      'check': seal.checkNumber,
      'c2h': {
        'nonce': hex(c2hNonce),
        'plain': c2hText,
        'sealed': await sealed(c2hText, c2hNonce, 'c2h'),
      },
      'h2c': {
        'nonce': hex(h2cNonce),
        'plain': h2cText,
        'sealed': await sealed(h2cText, h2cNonce, 'h2c'),
      },
    };
  }

  final file = File('tools/pair_relay/assist_vectors.json');

  test('the vectors file is what the Dart code makes', () async {
    final made = await build();
    if (Platform.environment['ASSIST_VECTORS_WRITE'] == '1') {
      file.writeAsStringSync(
          '${const JsonEncoder.withIndent('  ').convert(made)}\n');
    }
    expect(jsonDecode(file.readAsStringSync()), made);
  });

  test(
      "AssistSeal opens the vectors' sealed messages and refuses the wrong way",
      () async {
    final v = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
    final seal =
        AssistSeal(sid, Uint8List.fromList(hexBytes(v['sharedKey'] as String)));
    expect(seal.checkNumber, v['check']);
    final c2h = assistUnB64((v['c2h'] as Map)['sealed'] as String);
    final h2c = assistUnB64((v['h2c'] as Map)['sealed'] as String);
    expect(utf8.decode((await seal.open(c2h, AssistDirection.helperToHost))!),
        c2hText);
    expect(utf8.decode((await seal.open(h2c, AssistDirection.hostToHelper))!),
        h2cText);
    expect(await seal.open(c2h, AssistDirection.hostToHelper), isNull);
    expect(await seal.open(h2c, AssistDirection.helperToHost), isNull);
  });
}

List<int> hexBytes(String h) => [
      for (var i = 0; i < h.length; i += 2)
        int.parse(h.substring(i, i + 2), radix: 16)
    ];
