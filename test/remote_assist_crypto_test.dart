import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/remote_assist/assist_crypto.dart';

void main() {
  const sid = '0123456789abcdef0123456789abcdef';

  test('both sides derive the same key and check number', () async {
    final host = await AssistKeys.generate();
    final helper = await AssistKeys.generate();
    final a = await host.shared(sid, helper.publicKey);
    final b = await helper.shared(sid, host.publicKey);
    expect(a.key, b.key);
    expect(a.checkNumber, b.checkNumber);
    expect(a.checkNumber, matches(RegExp(r'^\d{4}$')));
  });

  test('a message opens only on the other side, in its direction', () async {
    final host = await AssistKeys.generate();
    final helper = await AssistKeys.generate();
    final a = await host.shared(sid, helper.publicKey);
    final b = await helper.shared(sid, host.publicKey);
    final sealed = await a
        .sealJson({'t': 'hello', 'name': 'Box'}, AssistDirection.hostToHelper);
    expect(await b.openJson(sealed, AssistDirection.hostToHelper),
        {'t': 'hello', 'name': 'Box'});
    // replayed back the other way: refused
    expect(await a.openJson(sealed, AssistDirection.helperToHost), isNull);
    // damaged: refused
    final bad = [...sealed]..[20] ^= 1;
    expect(await b.open(bad, AssistDirection.hostToHelper), isNull);
  });

  test('another session id gives another key', () async {
    final host = await AssistKeys.generate();
    final helper = await AssistKeys.generate();
    final a = await host.shared(sid, helper.publicKey);
    final c = await host.shared('f' * 32, helper.publicKey);
    expect(a.key, isNot(c.key));
    expect(assistUnB64(assistB64(utf8.encode('abc'))), utf8.encode('abc'));
  });
}
