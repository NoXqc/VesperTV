// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart' as hash;
import 'package:http/http.dart' as http;

import '../phone_pairing_service.dart' show kPairRelayBase, kRelayAppHeaders;

/// The relay said no.
class WebRelayProblem implements Exception {
  WebRelayProblem(this.status);
  final int status;
  @override
  String toString() => 'WebRelayProblem($status)';
}

/// The mother ship's side of tools/pair_relay/web_link.py. [secret] is the
/// room's: only its hash is known to the page.
class WebRelay {
  WebRelay(this.secret, {http.Client? client, String base = kPairRelayBase})
      : _client = client ?? http.Client(),
        _base = base;

  final String secret;
  final http.Client _client;
  final String _base;

  /// The room the page asks in.
  static String roomOf(String secret) =>
      hash.sha256.convert(utf8.encode(secret)).toString().substring(0, 32);

  /// What the browser's address bar gets.
  static String get address => kPairRelayBase.startsWith('https://')
      ? '${Uri.parse(kPairRelayBase).host}/manage'
      : '$kPairRelayBase/manage';

  Map<String, String> get _headers => {
        ...kRelayAppHeaders,
        'X-Web-Room': secret,
        'content-type': 'application/json',
      };

  Future<http.Response> _post(String path, [Object? body]) async {
    final r = await _client
        .post(Uri.parse('$_base/api/web/host/$path'),
            headers: _headers, body: body == null ? null : jsonEncode(body))
        .timeout(const Duration(seconds: 20));
    if (r.statusCode >= 300) throw WebRelayProblem(r.statusCode);
    return r;
  }

  /// A new code; the one before stops working.
  Future<({String code, Duration life})> code() async {
    final got = jsonDecode((await _post('code')).body);
    return (
      code: got['code'] as String,
      life: Duration(seconds: (got['life'] as num).toInt())
    );
  }

  Future<void> dropCode() => _post('nocode');

  /// The next question, or null after ~25 quiet seconds.
  Future<({String id, String message})?> poll() async {
    final r = await _client
        .get(Uri.parse('$_base/api/web/host/poll'), headers: _headers)
        .timeout(const Duration(seconds: 40));
    if (r.statusCode == 204) return null;
    if (r.statusCode != 200) throw WebRelayProblem(r.statusCode);
    final got = jsonDecode(utf8.decode(r.bodyBytes));
    return (id: got['id'] as String, message: got['m'] as String);
  }

  Future<void> reply(String id, String message) =>
      _post('reply', {'id': id, 'm': message});

  void close() => _client.close();
}
