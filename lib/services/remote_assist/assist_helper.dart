// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

/// The helper's side of remote assistance (dev-notes/remote-assist.md): join
/// with the code Mom reads out, show the check number, then follow her
/// screen and send presses and clicks. The screen (screens/remote_assist/)
/// only draws this session's state and calls [sendKey] / [sendTap] /
/// [sendScroll] / [sendText] / [sendAction].
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'assist_crypto.dart';
import 'assist_relay.dart';

enum AssistHelperState {
  idle,

  /// Asking the relay for the code.
  joining,

  /// Joined: Mom's box is asking her "Let ... help you?".
  waitingForOk,

  /// Mom said yes: frames arrive, presses go through.
  connected,

  /// Over: see [AssistHelperSession.endReason].
  ended,
}

enum AssistEndReason {
  left,
  denied,
  hostLeft,
  timedOut,
  network,
  noCode,
  tooMany,
  busy,

  // The mother ship's Manage only ([AssistHelperSession.connect]):

  /// VesperTV isn't open on that TV.
  notOpen,

  /// Neither the Wi-Fi nor the sync reached it.
  unreachable,

  /// Its VesperTV can't be managed: an older build, or not an Android box.
  cannot,

  /// It doesn't know this device as the mother ship (yet).
  notMothership,

  /// It still waits for someone to pick a profile there.
  notReady,
}

/// What a TV answered the mother ship ([AssistHelperSession.connect]): the
/// session to join, or why not.
class AssistInvite {
  const AssistInvite(
      {required String this.code,
      required List<int> this.hostKey,
      this.asks = false})
      : problem = null;
  const AssistInvite.no(AssistEndReason this.problem)
      : code = null,
        hostKey = null,
        asks = false;

  final String? code;
  final List<int>? hostKey;

  /// Someone there is asked first (only the first time).
  final bool asks;
  final AssistEndReason? problem;
}

/// One screen of Mom's VesperTV.
class AssistScreen {
  AssistScreen(
      {required this.jpeg,
      required this.width,
      required this.height,
      this.playing,
      this.route});
  final Uint8List jpeg;
  final int width, height;

  /// What Mom's box is playing ("CBC Montréal"), if anything.
  final String? playing;
  final String? route;
}

/// A quick action's answer.
class AssistActionResult {
  AssistActionResult(this.id, this.action, this.ok, this.text);
  final int id;
  final String action;
  final bool ok;

  /// e.g. the log code for Send log.
  final String? text;
}

class AssistHelperSession extends ChangeNotifier {
  AssistHelperSession({AssistRelay? relay}) : _relay = relay ?? AssistRelay();

  final AssistRelay _relay;

  AssistHelperState _state = AssistHelperState.idle;
  AssistHelperState get state => _state;
  AssistEndReason? endReason;

  /// Mom's box's name once she said yes.
  String? hostName;

  /// The 4-digit number to read to Mom (known right after joining).
  String? checkNumber;

  /// Manage: someone there is being asked first ([AssistInvite.asks]).
  bool asksFirst = false;

  /// Manage: the TV's permission for the next times, when someone there
  /// just said yes.
  void Function(String token)? onGrant;

  /// Her newest screen.
  final screen = ValueNotifier<AssistScreen?>(null);

  final _results = StreamController<AssistActionResult>.broadcast();
  Stream<AssistActionResult> get results => _results.stream;

  String? _sid, _token;
  AssistSeal? _seal;
  int _nextAction = 1;
  final _pendingActions = <int, String>{};
  bool _closed = false;

  void _set(AssistHelperState s) {
    if (_closed) return;
    _state = s;
    notifyListeners();
  }

  void _endWith(AssistEndReason why) {
    if (_state == AssistHelperState.ended) return;
    endReason = why;
    debugPrint('Assist: helper session ended ($why)');
    _set(AssistHelperState.ended);
  }

  /// Joins Mom's session. [myName] is shown to her ("Dom's phone").
  Future<void> join(String code, String myName) async {
    if (_state != AssistHelperState.idle) return;
    _set(AssistHelperState.joining);
    try {
      final keys = await AssistKeys.generate();
      final joined = await _relay.join(code.trim(), keys.publicKey);
      _sid = joined.sid;
      _token = joined.token;
      _seal = await keys.shared(joined.sid, joined.hostPublicKey);
      checkNumber = _seal!.checkNumber;
      await _sendJson({'t': 'hi', 'name': myName});
      debugPrint('Assist: joined a session, waiting for the host to accept');
      _set(AssistHelperState.waitingForOk);
      unawaited(_pollLoop());
    } on AssistRelayException catch (e) {
      _endWith(switch (e.problem) {
        AssistRelayProblem.noCode => AssistEndReason.noCode,
        AssistRelayProblem.tooMany => AssistEndReason.tooMany,
        AssistRelayProblem.busy => AssistEndReason.busy,
        _ => AssistEndReason.network,
      });
    }
  }

  /// The mother ship's way in (Manage): no code to type. [invite] sends this
  /// session's key to the TV through the sync and brings back the code and
  /// the TV's own key, which must be the one the relay hands out.
  Future<void> connect(
      Future<AssistInvite> Function(List<int> publicKey) invite,
      String myName) async {
    if (_state != AssistHelperState.idle) return;
    _set(AssistHelperState.joining);
    try {
      final keys = await AssistKeys.generate();
      final AssistInvite asked;
      try {
        asked = await invite(keys.publicKey);
      } catch (e) {
        debugPrint('Assist: the TV couldn\'t be asked (${e.runtimeType})');
        return _endWith(AssistEndReason.unreachable);
      }
      if (_closed || _state != AssistHelperState.joining) return;
      final problem = asked.problem;
      if (problem != null) return _endWith(problem);
      asksFirst = asked.asks;
      final joined = await _relay.join(asked.code!, keys.publicKey);
      _sid = joined.sid;
      _token = joined.token;
      if (!listEquals(joined.hostPublicKey, asked.hostKey)) {
        debugPrint('Assist: not that TV\'s session, left');
        unawaited(_relay.end(joined.sid, joined.token));
        _sid = _token = null;
        return _endWith(AssistEndReason.network);
      }
      _seal = await keys.shared(joined.sid, joined.hostPublicKey);
      // Left while it was joining: the TV hears nothing more.
      if (_closed || _state != AssistHelperState.joining) {
        unawaited(_relay.end(joined.sid, joined.token));
        return;
      }
      await _sendJson({'t': 'hi', 'name': myName});
      debugPrint('Assist: in the TV\'s session'
          '${asksFirst ? ', someone there is asked' : ''}');
      _set(AssistHelperState.waitingForOk);
      unawaited(_pollLoop());
    } on AssistRelayException catch (e) {
      _endWith(switch (e.problem) {
        AssistRelayProblem.tooMany => AssistEndReason.tooMany,
        AssistRelayProblem.busy => AssistEndReason.busy,
        _ => AssistEndReason.network,
      });
    }
  }

  Future<void> _sendJson(Map<String, Object?> msg) async {
    final seal = _seal, sid = _sid, token = _token;
    if (seal == null || sid == null || token == null) return;
    await _relay.send(
        sid, token, await seal.sealJson(msg, AssistDirection.helperToHost));
  }

  Future<void> _pollLoop() async {
    var after = 0, failures = 0;
    while (!_closed && _state != AssistHelperState.ended) {
      try {
        final r = await _relay.poll(_sid!, _token!, after);
        failures = 0;
        after = r.next;
        for (final m in r.messages) {
          if (m.isEmpty) continue;
          final msg = await _seal!.openJson(m, AssistDirection.hostToHelper);
          if (msg != null) _onMessage(msg);
        }
        if (r.ended) return _endWith(AssistEndReason.hostLeft);
      } on AssistRelayException catch (e) {
        if (e.problem == AssistRelayProblem.ended) {
          return _endWith(AssistEndReason.hostLeft);
        }
        if (++failures >= 4) return _endWith(AssistEndReason.network);
        await Future<void>.delayed(Duration(seconds: 2 * failures));
      }
    }
  }

  void _onMessage(Map<String, Object?> msg) {
    switch (msg['t']) {
      case 'hello':
        hostName = msg['name'] as String?;
        if (msg['grant'] case final String token when token.isNotEmpty) {
          onGrant?.call(token);
        }
        if (_state == AssistHelperState.waitingForOk) {
          debugPrint('Assist: the host accepted');
          _set(AssistHelperState.connected);
          unawaited(_frameLoop());
        }
      case 'denied':
        _endWith(AssistEndReason.denied);
      case 'bye':
        _endWith(AssistEndReason.hostLeft);
      case 'result':
        final id = (msg['id'] as num?)?.toInt() ?? 0;
        _results.add(AssistActionResult(id, _pendingActions.remove(id) ?? '',
            msg['ok'] == true, msg['text'] as String?));
    }
  }

  Future<void> _frameLoop() async {
    var after = 0, failures = 0;
    while (!_closed && _state == AssistHelperState.connected) {
      try {
        final f = await _relay.frame(_sid!, _token!, after);
        failures = 0;
        if (f == null) continue;
        after = f.seq;
        final msg =
            await _seal!.openJson(f.sealed, AssistDirection.hostToHelper);
        final jpg = msg?['jpg'];
        if (msg == null || jpg is! String) continue;
        screen.value = AssistScreen(
          jpeg: base64Decode(jpg),
          width: (msg['w'] as num?)?.toInt() ?? 960,
          height: (msg['h'] as num?)?.toInt() ?? 540,
          playing: msg['playing'] as String?,
          route: msg['route'] as String?,
        );
      } on AssistRelayException catch (e) {
        if (e.problem == AssistRelayProblem.ended) {
          return _endWith(AssistEndReason.hostLeft);
        }
        if (++failures >= 4) return _endWith(AssistEndReason.network);
        await Future<void>.delayed(Duration(seconds: 2 * failures));
      }
    }
  }

  /// One press of an Android key code ([AssistKeyCodes]); [holdMs] > 0 = a
  /// long press.
  Future<void> sendKey(int code, {int holdMs = 0}) async {
    if (_state != AssistHelperState.connected ||
        !AssistKeyCodes.allowed.contains(code)) {
      return;
    }
    try {
      await _sendJson({'t': 'key', 'code': code, 'hold': holdMs});
    } on AssistRelayException catch (_) {}
  }

  /// A click on her screen at [x], [y] (fractions of the picture, 0..1);
  /// [holdMs] > 0 = a long press.
  Future<void> sendTap(double x, double y, {int holdMs = 0}) async {
    if (_state != AssistHelperState.connected || !_onScreen(x, y)) return;
    try {
      await _sendJson(
          {'t': 'tap', 'x': _round(x), 'y': _round(y), 'hold': holdMs});
    } on AssistRelayException catch (_) {}
  }

  /// The mouse wheel there: [notches], up negative.
  Future<void> sendScroll(double x, double y, int notches) async {
    if (_state != AssistHelperState.connected ||
        !_onScreen(x, y) ||
        notches == 0) {
      return;
    }
    try {
      await _sendJson({
        't': 'scroll',
        'x': _round(x),
        'y': _round(y),
        'dy': notches.clamp(-10, 10),
      });
    } on AssistRelayException catch (_) {}
  }

  static bool _onScreen(double x, double y) =>
      x >= 0 && x <= 1 && y >= 0 && y <= 1;

  static double _round(double v) => (v * 10000).roundToDouble() / 10000;

  /// Types [text] into the field Mom's box has focused.
  Future<void> sendText(String text) async {
    if (_state != AssistHelperState.connected || text.isEmpty) return;
    try {
      await _sendJson({
        't': 'text',
        'v': text.length > 500 ? text.substring(0, 500) : text
      });
    } on AssistRelayException catch (_) {}
  }

  /// Asks for a quick action ([AssistActions]); the answer comes on [results].
  Future<int?> sendAction(String action) async {
    if (_state != AssistHelperState.connected ||
        !AssistActions.all.contains(action)) {
      return null;
    }
    final id = _nextAction++;
    _pendingActions[id] = action;
    try {
      await _sendJson({'t': 'action', 'id': id, 'a': action});
      return id;
    } on AssistRelayException catch (_) {
      _pendingActions.remove(id);
      return null;
    }
  }

  /// The helper leaves.
  Future<void> leave() async {
    if (_sid != null && _token != null && _state != AssistHelperState.ended) {
      try {
        await _sendJson({'t': 'bye'});
      } catch (_) {}
      await _relay.end(_sid!, _token!);
    }
    _endWith(AssistEndReason.left);
  }

  @override
  void dispose() {
    if (_state != AssistHelperState.ended) unawaited(leave());
    _closed = true;
    _results.close();
    screen.dispose();
    super.dispose();
  }
}
