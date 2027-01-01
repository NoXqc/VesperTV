// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

// Manage on the web: the password's math (services/web_manage/
// web_manage_crypto.dart) against RFC 5054's own numbers, and the vectors
// the web page's JavaScript must give too.
//
// tools/pair_relay/web_vectors.json is read by tools/pair_relay/
// test_manage_page.mjs. After a deliberate protocol change:
//   WEB_VECTORS_WRITE=1 flutter test test/web_manage_crypto_test.dart
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/web_manage/web_manage_crypto.dart';
import 'package:nox_iptv/services/web_manage/web_manage_host.dart';

BigInt _n(String hex) =>
    BigInt.parse(hex.replaceAll(RegExp(r'\s'), ''), radix: 16);

void main() {
  test('SRP-6a gives RFC 5054 Appendix B\'s numbers', () {
    final mod = _n('''
      EEAF0AB9 ADB38DD6 9C33F80A FA8FC5E8 60726187 75FF3C0B 9EA2314C
      9C256576 D674DF74 96EA81D3 383B4813 D692C6E0 E0D5D8E2 50B98BE4
      8E495C1D 6089DAD1 5DC7D7B4 6154D6B6 CE8EF4AD 69B15D49 82559B29
      7BCF1885 C529F566 660E57EC 68EDBC3C 05726CC0 2FD4CBF4 976EAA9A
      FD5138FE 8376435B 9FC61D2F C0EB06E3''');
    final k = _n('7556AA04 5AEF2CDD 07ABAF0F 665C3E81 8913186F');
    final x = _n('94B7555A ABE9127C C58CCF49 93DB6CF8 4D16C124');
    final b = _n('''
      E487CB59 D31AC550 471E81F0 0F6928E0 1DDA08E9 74A004F4 9E61F5D1
      05284D20''');
    final u = _n('CE38B959 3487DA98 554ED47D 70A7AE5F 462EF019');
    final v = WebSrp.verifier(x, mod: mod, gen: BigInt.two);
    expect(v, _n('''
      7E273DE8 696FFC4F 4E337D05 B4B375BE B0DDE156 9E8FA00A 9886D812
      9BADA1F1 822223CA 1A605B53 0E379BA4 729FDC59 F105B478 7E5186F5
      C671085A 1447B52A 48CF1970 B4FB6F84 00BBF4CE BFBB1681 52E08AB5
      EA53D15C 1AFF87B2 B9DA6E04 E058AD51 CC72BFC9 033B564E 26480D78
      E955A5E2 9E7AB245 DB2BE315 E2099AFB'''));
    expect(WebSrp.hostPublic(v, b, mod: mod, gen: BigInt.two, mult: k), _n('''
      BD0C6151 2C692C0C B6D041FA 01BB152D 4916A1E7 7AF46AE1 05393011
      BAF38964 DC46A067 0DD125B9 5A981652 236F99D9 B681CBF8 7837EC99
      6C6DA044 53728610 D0C6DDB5 8B318885 D7D82C7F 8DEB75CE 7BD4FBAA
      37089E6F 9C6059F3 88838E7A 00030B33 1EB76840 910440B1 B27AAEAE
      EB4012B7 D7665238 A8E3FB00 4B117B58'''));
    final a = _n('''
      61D5E490 F6F1B795 47B0704C 436F523D D0E560F0 C64115BB 72557EC4
      4352E890 3211C046 92272D8B 2D1A5358 A2CF1B6E 0BFCF99F 921530EC
      8E393561 79EAE45E 42BA92AE ACED8251 71E1E8B9 AF6D9C03 E1327F44
      BE087EF0 6530E69F 66615261 EEF54073 CA11CF58 58F0EDFD FE15EFEA
      B349EF5D 76988A36 72FAC47B 0769447B''');
    expect(WebSrp.hostSecret(a, v, b, u, mod: mod), _n('''
      B0DC82BA BCF30674 AE450C02 87745E79 90A3381F 63B387AA F271A10D
      233861E3 59B48220 F7C4693C 9AE12B0A 6F67809F 0876E2D0 13800D6C
      41BB59B6 D5979B5C 00A172B4 A2A5903A 0BDCAF8A 709585EB 2AFAFA8F
      3499B200 210DCC1F 10EB3394 3CD67FC8 8A2F39A4 BE5BEC4E C0A3212D
      C346D7E4 74B29EDE 8A469FFE CA686E5A'''));
  });

  test('a page\'s number that would give the key away is refused', () async {
    final password = await WebPassword.make('a long password', iterations: 10);
    for (final bad in [BigInt.zero, WebSrp.n]) {
      expect(
          await WebHandshake.start(
              password: password, room: 'r', pagePublic: WebSrp.pad(bad)),
          isNull);
    }
  });

  test('the web page computes the same (web_vectors.json)', () async {
    const password = 'Étoile du soir 2026';
    const room = '0123456789abcdef0123456789abcdef';
    const sid = '00112233445566778899aabbccddeeff';
    const iterations = 1000;
    final salt = Uint8List.fromList(List.generate(16, (i) => 200 + i));
    final a = WebSrp.fromBytes(List.generate(32, (i) => i + 1));
    final b = WebSrp.fromBytes(List.generate(32, (i) => 0xA0 + i));
    final x = await WebPassword.number(password, salt, iterations);
    final v = WebSrp.verifier(x);
    final pagePublic = WebSrp.g.modPow(a, WebSrp.n);
    final hostPublic = WebSrp.hostPublic(v, b);
    final u = WebSrp.u(pagePublic, hostPublic);
    final shared = WebSrp.hostSecret(pagePublic, v, b, u)!;
    // The page's own way to the same secret.
    final gx = WebSrp.g.modPow(x, WebSrp.n);
    expect(
        ((hostPublic - WebSrp.k * gx) % WebSrp.n).modPow(a + u * x, WebSrp.n),
        shared);
    final session = await WebSession.derive(
        shared: shared,
        room: room,
        sid: sid,
        pagePublic: pagePublic,
        hostPublic: hostPublic,
        salt: salt,
        iterations: iterations);

    const secret = 'the browser keeps this one';
    const toHost = {'m': 'overview', 'p': <String, Object?>{}};
    const toPage = {'ship': 'Salon de Mamie é', 'max': 6};
    final file = File('tools/pair_relay/web_vectors.json');
    if (Platform.environment['WEB_VECTORS_WRITE'] == '1') {
      file.writeAsStringSync('${const JsonEncoder.withIndent('  ').convert({
            'password': password,
            'room': room,
            'sid': sid,
            'iterations': iterations,
            'salt': webB64(salt),
            'a': webB64(WebSrp.pad(a, 32)),
            'A': webB64(WebSrp.pad(pagePublic)),
            'B': webB64(WebSrp.pad(hostPublic)),
            'k': webB64(WebSrp.pad(WebSrp.k, 32)),
            'u': webB64(WebSrp.pad(u, 32)),
            'x': webB64(WebSrp.pad(x, 32)),
            'S': webB64(WebSrp.pad(shared)),
            'pageProof': webB64(session.pageProof),
            'hostProof': webB64(session.hostProof),
            'browserSecret': secret,
            'browserProof': webB64(WebManage.browserProof(
                WebManage.browserKey(secret), WebSrp.pad(pagePublic))),
            'toHost': toHost,
            'toHostNumber': 1,
            'toHostSealed':
                webB64(await session.seal(toHost, WebWay.toHost, 1)),
            'toPage': toPage,
            'toPageNumber': 1,
            'toPageSealed':
                webB64(await session.seal(toPage, WebWay.toPage, 1)),
          })}\n');
    }
    final j = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
    expect(j['password'], password);
    expect(j['A'], webB64(WebSrp.pad(pagePublic)));
    expect(j['B'], webB64(WebSrp.pad(hostPublic)));
    expect(j['k'], webB64(WebSrp.pad(WebSrp.k, 32)));
    expect(j['u'], webB64(WebSrp.pad(u, 32)));
    expect(j['x'], webB64(WebSrp.pad(x, 32)));
    expect(j['S'], webB64(WebSrp.pad(shared)));
    expect(j['pageProof'], webB64(session.pageProof));
    expect(j['hostProof'], webB64(session.hostProof));
    expect(
        j['browserProof'],
        webB64(WebManage.browserProof(
            WebManage.browserKey(secret), WebSrp.pad(pagePublic))));
    expect(await session.open(webUnB64(j['toHostSealed']), WebWay.toHost, 1),
        toHost);
    expect(await session.open(webUnB64(j['toPageSealed']), WebWay.toPage, 1),
        toPage);
  });

  test('a sealed message only opens its own way, with its own number',
      () async {
    final session = await WebSession.derive(
        shared: BigInt.from(5),
        room: 'r',
        sid: 's',
        pagePublic: BigInt.two,
        hostPublic: BigInt.from(3),
        salt: List.filled(16, 1),
        iterations: 10);
    final box = await session.seal({'a': 1}, WebWay.toHost, 4);
    expect(await session.open(box, WebWay.toHost, 4), {'a': 1});
    expect(await session.open(box, WebWay.toHost, 5), isNull);
    expect(await session.open(box, WebWay.toPage, 4), isNull);
    expect(await session.open([...box]..[20] ^= 1, WebWay.toHost, 4), isNull);
    expect(await session.open([1, 2, 3], WebWay.toHost, 4), isNull);
    expect(await session.open(null, WebWay.toHost, 4), isNull);
  });

  test('what is kept of a password doesn\'t hold it', () async {
    final p = await WebPassword.make('correct horse', iterations: 10);
    final kept = jsonEncode(p.toJson());
    expect(kept, isNot(contains('correct')));
    final back = WebPassword.fromJson(jsonDecode(kept))!;
    expect(back.verifier, p.verifier);
    expect(back.salt, p.salt);
    expect(WebPassword.fromJson({'salt': 'x'}), isNull);
  });
}
