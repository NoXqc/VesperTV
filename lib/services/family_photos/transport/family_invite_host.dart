// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show debugPrint;

import '../../play_on_tv/play_on_tv_protocol.dart' show decodePlayOnTvB64;
import '../../remote_assist/assist_crypto.dart';
import '../../remote_assist/assist_relay.dart';
import '../family_post.dart';
import 'family_relay.dart';
import 'family_wire.dart';

/// One run of the code page on the TV: a 6-digit code that lets in one phone
/// from elsewhere. The session is Remote assistance's (its relay part, its
/// one-time X25519 keys), kept apart from it by its own address on the relay
/// and its own key label.
///
/// phone -> `hi` its name, its key, a promise of its random number
/// TV    -> `hey` the TV's name and random number
/// phone -> `me` the number it promised: both show [familyCheck]
/// TV    -> `yes` with the TV's card, or `no`
class FamilyInviteHost {
  FamilyInviteHost({
    required this.relay,
    required this.tvName,
    required this.letIn,
    required this.show,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final FamilyRelay relay;
  final String Function() tvName;

  /// The viewer said yes: saves the phone and gives the TV's card.
  final Future<FamilyCard> Function(String key, String name) letIn;
  final void Function(FamilyInvite state) show;
  final DateTime Function() _now;

  static const life = Duration(minutes: 10);

  AssistRelay get _line => relay.invites;

  FamilyInviteStage? _stage;
  AssistOpened? _session;
  bool _closed = false;
  Timer? _end;
  Completer<bool>? _answer;

  bool get _over => _closed || _session == null;

  void _set(FamilyInvite state) {
    if (_closed) return;
    _stage = state.stage;
    show(state);
  }

  Future<void> open() async {
    try {
      if (relay.gone) throw StateError('no photo part');
      final keys = await AssistKeys.generate();
      final opened = await _line.open(keys.publicKey);
      if (_closed) {
        unawaited(_line.end(opened.sid, opened.token));
        return;
      }
      _session = opened;
      _set(FamilyInvite(FamilyInviteStage.waiting,
          code: opened.code, expiresAt: _now().add(life)));
      _end = Timer(life, () {
        if (_stage == FamilyInviteStage.waiting) _finish();
      });
      debugPrint('FamilyPhotos: a code is on screen');
      unawaited(_talk(keys, opened));
    } catch (e) {
      debugPrint('FamilyPhotos: no code '
          '(${e is AssistRelayException ? e.problem.name : e.runtimeType})');
      _set(const FamilyInvite(FamilyInviteStage.unavailable));
    }
  }

  /// The viewer's answer.
  void answer(bool allow) {
    final answer = _answer;
    if (answer != null && !answer.isCompleted) answer.complete(allow);
  }

  void close() {
    _closed = true;
    _hangUp();
  }

  void _hangUp() {
    _end?.cancel();
    final s = _session;
    _session = null;
    if (s != null) unawaited(_line.end(s.sid, s.token));
  }

  /// Over without anybody let in.
  void _finish([String? why]) {
    if (_over) return;
    if (why != null) debugPrint('FamilyPhotos: the code is over ($why)');
    _hangUp();
    _set(const FamilyInvite(FamilyInviteStage.over));
  }

  Future<void> _talk(AssistKeys keys, AssistOpened session) async {
    AssistSeal? seal;
    var after = 0, failures = 0;
    ({String key, String name, String promise})? phone;
    final mine = familyRandom(16);

    Future<void> say(Map<String, Object?> message) async => _line.send(
        session.sid,
        session.token,
        await seal!.sealJson(message, AssistDirection.hostToHelper));

    while (!_over) {
      final AssistPollResult r;
      try {
        r = await _line.poll(session.sid, session.token, after);
      } on AssistRelayException catch (e) {
        if (_over) return;
        if (e.problem == AssistRelayProblem.ended || ++failures >= 4) {
          return _finish(e.problem.name);
        }
        await Future<void>.delayed(Duration(seconds: 2 * failures));
        continue;
      }
      if (_over) return;
      failures = 0;
      after = r.next;
      for (final m in r.messages) {
        if (m.isEmpty) {
          // Somebody typed the code: their key came along.
          final theirs = r.peerPublicKey;
          if (theirs != null && seal == null) {
            seal = await keys.shared(session.sid, theirs,
                label: kFamilyInviteLabel);
          }
          continue;
        }
        final message = await seal?.openJson(
            Uint8List.fromList(m), AssistDirection.helperToHost);
        if (_over) return;
        if (message == null) continue;
        if (message['t'] == 'hi' && phone == null) {
          final key = message['k'], promise = message['p'];
          final name = message['n'];
          if (key is! String ||
              promise is! String ||
              decodePlayOnTvB64(key)?.length != 32) {
            return _finish('not a phone');
          }
          final clean = familyText(name is String ? name : '', 40);
          phone = (
            key: key,
            name: clean.isEmpty ? 'Phone' : clean,
            promise: promise
          );
          try {
            await say({'t': 'hey', 'n': tvName(), 'x': familyB64(mine)});
          } on AssistRelayException catch (e) {
            return _finish(e.problem.name);
          }
        } else if (message['t'] == 'me' && phone != null && _answer == null) {
          final theirs = decodePlayOnTvB64(message['x']);
          if (theirs == null || familyPromise(theirs) != phone.promise) {
            return _finish('the two sides don\'t match');
          }
          _answer = Completer<bool>();
          _set(FamilyInvite(FamilyInviteStage.asking,
              name: phone.name, check: familyCheck(seal!.key, theirs, mine)));
          final who = phone;
          unawaited(_answer!.future
              .then((yes) => _decided(yes, who.key, who.name, say)));
        }
      }
      if (r.ended) return _finish('the phone left');
    }
  }

  Future<void> _decided(bool yes, String key, String name,
      Future<void> Function(Map<String, Object?>) say) async {
    if (_over) return;
    try {
      if (yes) {
        final card = await letIn(key, name);
        await say({'t': 'yes', 'c': card.toJson()});
        if (_over) return;
        _hangUp();
        _set(FamilyInvite(FamilyInviteStage.done, name: name));
      } else {
        await say({'t': 'no'});
        _finish('the viewer said no');
      }
    } on AssistRelayException catch (e) {
      _finish(e.problem.name);
    }
  }
}

/// The phone's half: types a TV's code.
class FamilyInviteGuest {
  FamilyInviteGuest(this.relay);
  final FamilyRelay relay;

  AssistRelay get _line => relay.invites;
  AssistJoined? _session;
  bool _cancelled = false;

  /// The longest the phone waits for the TV's viewer.
  static const patience = Duration(minutes: 3);

  void cancel() {
    _cancelled = true;
    _hangUp();
  }

  void _hangUp() {
    final s = _session;
    _session = null;
    if (s != null) unawaited(_line.end(s.sid, s.token));
  }

  Future<(FamilyJoinResult, FamilyCard?)> join(String code,
      {required String myKey,
      required String myName,
      void Function(String tvName, String check)? onCheck}) async {
    if (relay.gone) return (FamilyJoinResult.unavailable, null);
    try {
      final result = await _join(code, myKey, myName, onCheck);
      debugPrint('FamilyPhotos: a code was typed: ${result.$1.name}');
      return result;
    } on AssistRelayException catch (e) {
      debugPrint('FamilyPhotos: a code was typed: ${e.problem.name}');
      return (
        switch (e.problem) {
          _ when _cancelled => FamilyJoinResult.noAnswer,
          AssistRelayProblem.noCode => FamilyJoinResult.wrongCode,
          AssistRelayProblem.ended => FamilyJoinResult.noAnswer,
          _ => FamilyJoinResult.unavailable,
        },
        null
      );
    } finally {
      _hangUp();
    }
  }

  Future<(FamilyJoinResult, FamilyCard?)> _join(
      String code,
      String myKey,
      String myName,
      void Function(String tvName, String check)? onCheck) async {
    const nobody = (FamilyJoinResult.noAnswer, null);
    final keys = await AssistKeys.generate();
    final joined = await _line.join(code, keys.publicKey);
    _session = joined;
    if (_cancelled) return nobody;
    final seal = await keys.shared(joined.sid, joined.hostPublicKey,
        label: kFamilyInviteLabel);
    Future<void> say(Map<String, Object?> message) async => _line.send(
        joined.sid,
        joined.token,
        await seal.sealJson(message, AssistDirection.helperToHost));

    final mine = familyRandom(16);
    await say({'t': 'hi', 'n': myName, 'k': myKey, 'p': familyPromise(mine)});
    final until = DateTime.now().add(patience);
    var after = 0, failures = 0;
    var met = false;
    while (!_cancelled && DateTime.now().isBefore(until)) {
      final AssistPollResult r;
      try {
        r = await _line.poll(joined.sid, joined.token, after);
        failures = 0;
      } on AssistRelayException catch (e) {
        if (e.problem == AssistRelayProblem.ended || ++failures >= 4) rethrow;
        await Future<void>.delayed(Duration(seconds: 2 * failures));
        continue;
      }
      after = r.next;
      for (final m in r.messages) {
        if (_cancelled) return nobody;
        final message = await seal.openJson(m, AssistDirection.hostToHelper);
        switch (message?['t']) {
          case 'hey' when !met:
            final theirs = decodePlayOnTvB64(message!['x']);
            if (theirs == null || theirs.length != 16) return nobody;
            met = true;
            final name = message['n'];
            await say({'t': 'me', 'x': familyB64(mine)});
            onCheck?.call(familyText(name is String ? name : 'TV', 60),
                familyCheck(seal.key, mine, theirs));
          case 'yes' when met:
            final card = FamilyCard.fromJson(message!['c']);
            return card == null ? nobody : (FamilyJoinResult.joined, card);
          case 'no':
            return (FamilyJoinResult.refused, null);
        }
      }
      if (r.ended) return nobody;
    }
    return nobody;
  }
}

/// Six digits out of whatever was typed ("482 913"); null = not a code.
String? familyCode(String typed) {
  final digits = typed.replaceAll(RegExp(r'\D'), '');
  return digits.length == 6 && ascii.encode(digits).length == 6 ? digits : null;
}
