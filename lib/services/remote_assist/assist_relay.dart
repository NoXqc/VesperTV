// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

/// Remote assistance's calls to the relay (tools/pair_relay/assist_link.py,
/// dev-notes/remote-assist.md "Relay"). Bodies are sealed by the callers
/// (assist_crypto.dart); this file only moves bytes.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../phone_pairing_service.dart' show kPairRelayBase, kRelayAppHeaders;
import 'assist_crypto.dart';

/// Why a relay call failed.
enum AssistRelayProblem {
  /// The code isn't open (wrong, used or expired).
  noCode,

  /// Too many tries from this network for now.
  tooMany,

  /// The relay is full or busy: try again in a minute.
  busy,

  /// The session is over (the other side or the time limit ended it).
  ended,

  /// No answer / a network error.
  network,
}

class AssistRelayException implements Exception {
  AssistRelayException(this.problem, [this.detail]);
  final AssistRelayProblem problem;
  final String? detail;
  @override
  String toString() =>
      'AssistRelayException($problem${detail == null ? '' : ': $detail'})';
}

class AssistOpened {
  AssistOpened(this.code, this.sid, this.token);
  final String code, sid, token;
}

class AssistJoined {
  AssistJoined(this.sid, this.token, this.hostPublicKey);
  final String sid, token;
  final Uint8List hostPublicKey;
}

class AssistPollResult {
  AssistPollResult({
    required this.next,
    required this.messages,
    required this.peer,
    required this.ended,
    this.peerPublicKey,
  });

  /// Pass as `after` on the next poll.
  final int next;

  /// Sealed messages in order; an empty one = "someone joined" (host only).
  final List<Uint8List> messages;

  /// The other side is connected.
  final bool peer;
  final bool ended;

  /// The helper's key (the host's polls, once joined).
  final Uint8List? peerPublicKey;
}

class AssistFrame {
  AssistFrame(this.seq, this.sealed);
  final int seq;
  final Uint8List sealed;
}

class AssistRelay {
  AssistRelay(
      {http.Client? client,
      String base = kPairRelayBase,
      this.root = '/api/assist'})
      : _client = client ?? http.Client(),
        _base = base;

  final http.Client _client;
  final String _base;

  /// Where the sessions live: Family photos' codes (`/api/photo`) are kept
  /// apart from Remote assistance's, one never opens the other.
  final String root;

  Uri _u(String path, [Map<String, String>? query]) =>
      Uri.parse('$_base$path').replace(queryParameters: query);

  Map<String, String> _h([String? token]) => {
        ...kRelayAppHeaders,
        if (token != null) 'X-Assist-Token': token,
      };

  Never _fail(http.Response r) {
    final why = r.headers['x-assist-error'];
    throw AssistRelayException(
      switch (r.statusCode) {
        404 when why == 'no-code' => AssistRelayProblem.noCode,
        404 || 410 => AssistRelayProblem.ended,
        429 => AssistRelayProblem.tooMany,
        503 => AssistRelayProblem.busy,
        _ => AssistRelayProblem.network,
      },
      'HTTP ${r.statusCode}${why == null ? '' : ' $why'}',
    );
  }

  Future<http.Response> _call(
      Future<http.Response> Function() run, Duration timeout) async {
    try {
      return await run().timeout(timeout);
    } on AssistRelayException {
      rethrow;
    } catch (e) {
      throw AssistRelayException(AssistRelayProblem.network, '$e');
    }
  }

  /// Mom's box: opens a session and gets its code.
  Future<AssistOpened> open(List<int> publicKey) async {
    final r = await _call(
        () => _client.post(_u('$root/open'),
            headers: {..._h(), 'content-type': 'application/json'},
            body: jsonEncode({'pk': assistB64(publicKey)})),
        const Duration(seconds: 15));
    if (r.statusCode != 200) _fail(r);
    final j = jsonDecode(r.body) as Map<String, dynamic>;
    return AssistOpened(
        j['code'] as String, j['sid'] as String, j['token'] as String);
  }

  /// The helper: joins with Mom's code.
  Future<AssistJoined> join(String code, List<int> publicKey) async {
    final r = await _call(
        () => _client.post(_u('$root/join'),
            headers: {..._h(), 'content-type': 'application/json'},
            body: jsonEncode({'code': code, 'pk': assistB64(publicKey)})),
        const Duration(seconds: 15));
    if (r.statusCode != 200) _fail(r);
    final j = jsonDecode(r.body) as Map<String, dynamic>;
    return AssistJoined(j['sid'] as String, j['token'] as String,
        assistUnB64(j['pk'] as String));
  }

  /// Waits (up to ~25 s) for messages from the other side.
  Future<AssistPollResult> poll(String sid, String token, int after) async {
    final r = await _call(
        () => _client.get(_u('$root/$sid/poll', {'after': '$after'}),
            headers: _h(token)),
        const Duration(seconds: 40));
    if (r.statusCode != 200) _fail(r);
    final j = jsonDecode(r.body) as Map<String, dynamic>;
    final pk = j['pk'];
    return AssistPollResult(
      next: (j['next'] as num).toInt(),
      messages: [for (final m in (j['m'] as List)) assistUnB64(m as String)],
      peer: j['peer'] == true,
      ended: j['ended'] == true,
      peerPublicKey: pk is String ? assistUnB64(pk) : null,
    );
  }

  /// One sealed message to the other side.
  Future<void> send(String sid, String token, Uint8List sealed) async {
    final r = await _call(
        () => _client.post(_u('$root/$sid/send'),
            headers: {..._h(token), 'content-type': 'application/octet-stream'},
            body: sealed),
        const Duration(seconds: 15));
    if (r.statusCode != 204) _fail(r);
  }

  /// Mom's box: the newest screen. False = too fast, skip this one.
  Future<bool> postFrame(String sid, String token, Uint8List sealed) async {
    final r = await _call(
        () => _client.post(_u('$root/$sid/frame'),
            headers: {..._h(token), 'content-type': 'application/octet-stream'},
            body: sealed),
        const Duration(seconds: 20));
    if (r.statusCode == 204) return true;
    if (r.statusCode == 429) return false;
    _fail(r);
  }

  /// The helper: waits (up to ~20 s) for a screen newer than [after]; null
  /// when none came.
  Future<AssistFrame?> frame(String sid, String token, int after) async {
    final r = await _call(
        () => _client.get(_u('$root/$sid/frame', {'after': '$after'}),
            headers: _h(token)),
        const Duration(seconds: 35));
    if (r.statusCode == 204) return null;
    if (r.statusCode != 200) _fail(r);
    return AssistFrame(
        int.tryParse(r.headers['x-assist-seq'] ?? '') ?? after + 1,
        r.bodyBytes);
  }

  /// Either side: ends the session (best effort).
  Future<void> end(String sid, String token) async {
    try {
      await _client
          .post(_u('$root/$sid/end'), headers: _h(token))
          .timeout(const Duration(seconds: 5));
    } catch (_) {}
  }

  void close() => _client.close();
}
