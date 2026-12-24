// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../phone_pairing_service.dart' show kPairRelayBase, kRelayAppHeaders;
import '../../remote_assist/assist_relay.dart';

/// What the TV's poll brought.
sealed class FamilyTake {
  const FamilyTake();
}

class FamilyTaken extends FamilyTake {
  const FamilyTaken(this.id, this.sealed);
  final String id;
  final Uint8List sealed;
}

/// Nothing for now: ask again after [wait].
class FamilyNothing extends FamilyTake {
  const FamilyNothing([this.wait = Duration.zero]);
  final Duration wait;
}

/// No answer (no internet): the poll backs off.
class FamilyTakeFailed extends FamilyTake {
  const FamilyTakeFailed();
}

enum FamilySent {
  answered,

  /// VesperTV isn't open there.
  off,

  /// The TV took it and gave no answer.
  noAnswer,

  /// The relay is full, or this phone sent a lot.
  busy,

  /// No internet, or not VesperTV's server.
  unreachable,
}

/// The photo part of VesperTV's relay (tools/pair_relay/photo_link.py): it
/// passes sealed bytes from a phone to a TV and keeps nothing.
///
/// A relay without these routes (not updated yet, a fork's own) answers
/// 404 / 405 without our error header: [gone] from then on, until the next
/// start. Photos then travel over the Wi-Fi only, and nothing says so but
/// one line in the log.
class FamilyRelay {
  FamilyRelay({
    http.Client? client,
    String base = kPairRelayBase,
    this.headers = kRelayAppHeaders,
  })  : _client = client ?? http.Client(),
        _base = base;

  /// One for the whole app: what it learns about the relay holds for both
  /// sides.
  static final FamilyRelay shared = FamilyRelay();

  final http.Client _client;
  final String _base;
  final Map<String, String> headers;

  /// The code page's sessions, on the same server.
  late final AssistRelay invites =
      AssistRelay(client: _client, base: _base, root: '/api/photo');

  bool _gone = false;
  bool get gone => _gone;

  static const _error = 'x-photo-error';

  Uri _u(String path) => Uri.parse('$_base/api/photo/$path');

  bool _missing(http.Response r) {
    if (r.headers[_error] != null) return false;
    if (r.statusCode != 404 && r.statusCode != 405 && r.statusCode != 413) {
      return false;
    }
    if (!_gone) {
      debugPrint('FamilyPhotos: the server has no photo part '
          '(${r.statusCode}): Wi-Fi only');
    }
    return _gone = true;
  }

  /// The TV waits (up to 50 s) for something left at its place.
  Future<FamilyTake> take(String token) async {
    if (_gone) return const FamilyNothing();
    try {
      final r = await _client.get(_u('take'), headers: {
        ...headers,
        'X-Photo-Token': token
      }).timeout(const Duration(seconds: 90));
      if (_missing(r)) return const FamilyNothing();
      switch (r.statusCode) {
        case 200:
          final id = r.headers['x-photo-message'];
          return id == null
              ? const FamilyTakeFailed()
              : FamilyTaken(id, r.bodyBytes);
        case 204:
          return const FamilyNothing();
        case 429 || 503:
          return const FamilyNothing(Duration(minutes: 1));
      }
      return const FamilyTakeFailed();
    } catch (_) {
      return const FamilyTakeFailed();
    }
  }

  /// The TV's sealed answer to message [id].
  Future<void> answer(String token, String id, Uint8List sealed) async {
    try {
      await _client
          .post(_u('answer'),
              headers: {
                ...headers,
                'X-Photo-Token': token,
                'X-Photo-Message': id,
                'content-type': 'application/octet-stream',
              },
              body: sealed)
          .timeout(const Duration(seconds: 20));
    } catch (e) {
      debugPrint('FamilyPhotos: the answer did not get through '
          '(${e.runtimeType})');
    }
  }

  /// A phone leaves [sealed] at [place] and waits for the TV's answer.
  Future<(FamilySent, Uint8List?)> send(
      String place, String id, Uint8List sealed) async {
    if (_gone) return (FamilySent.unreachable, null);
    try {
      final r = await _client
          .post(_u('to/$place'),
              headers: {
                ...headers,
                'X-Photo-Message': id,
                'content-type': 'application/octet-stream',
              },
              body: sealed)
          // A slow phone line, then 30 s for the TV to take it and 45 s for
          // its answer.
          .timeout(const Duration(seconds: 180));
      if (_missing(r)) return (FamilySent.unreachable, null);
      return switch (r.statusCode) {
        200 => (FamilySent.answered, r.bodyBytes),
        409 => (FamilySent.off, null),
        504 when r.headers[_error] != null => (FamilySent.noAnswer, null),
        429 || 503 => (FamilySent.busy, null),
        _ => (FamilySent.unreachable, null),
      };
    } catch (_) {
      return (FamilySent.unreachable, null);
    }
  }

  /// Which of [places] have VesperTV open now; null = couldn't ask.
  Future<Set<String>?> on(Iterable<String> places) async {
    final list = places.take(20).toList();
    if (_gone) return null;
    if (list.isEmpty) return const {};
    try {
      final r = await _client
          .post(_u('on'),
              headers: {...headers, 'content-type': 'application/json'},
              body: jsonEncode({'p': list}))
          .timeout(const Duration(seconds: 8));
      if (_missing(r) || r.statusCode != 200) return null;
      final on = (jsonDecode(r.body) as Map)['on'];
      return {
        if (on is List)
          for (final p in on)
            if (p is String) p,
      };
    } catch (_) {
      return null;
    }
  }
}
