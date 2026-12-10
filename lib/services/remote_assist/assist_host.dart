// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

/// Mom's side of remote assistance (dev-notes/remote-assist.md): open a
/// session and show its code, ask Mom before anyone gets in, then send her
/// screen and take the helper's presses. Android only for now ([supported]):
/// presses are injected through the activity (RemoteAssistBridge.kt).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../app_log.dart';
import '../cloud_sync_service.dart' show describeSyncDevice;
import 'assist_crypto.dart';
import 'assist_relay.dart';

enum AssistHostState {
  idle,

  /// Asking the relay for a code.
  opening,

  /// Showing the code, nobody joined yet.
  waiting,

  /// Someone joined: "Let ... help you?".
  asking,

  /// A helper is connected.
  active,

  /// Over: see [AssistHost.endReason].
  ended,
}

enum AssistHostEnd {
  stopped,
  helperLeft,
  denied,
  timedOut,
  network,
  tooMany,
  busy,
  leftApp
}

/// What the host needs from the rest of the app (set once from main.dart).
class AssistHostHooks {
  const AssistHostHooks({
    required this.openHome,
    required this.playing,
    required this.reloadChannel,
    required this.collectLog,
  });

  /// The helper's Home key = VesperTV's Home page (never Android's home).
  final Future<void> Function() openHome;

  /// What plays now ("CBC Montréal"), for the helper's screen.
  final String? Function() playing;
  final Future<void> Function() reloadChannel;

  /// The redacted Send log text.
  final Future<String> Function() collectLog;
}

class AssistHost extends ChangeNotifier {
  AssistHost._({AssistRelay? relay}) : _relay = relay ?? AssistRelay();

  static final instance = AssistHost._();

  @visibleForTesting
  factory AssistHost.forTest({required AssistRelay relay}) =>
      AssistHost._(relay: relay);

  static const _channel = MethodChannel('vespertv/assist');

  /// Where the app's root is drawn (main.dart wraps the root in it): what
  /// the helper sees.
  static final captureKey = GlobalKey(debugLabel: 'remote-assist-capture');

  /// Mom's box can be helped from here (presses can be injected).
  static bool get supported => !kIsWeb && Platform.isAndroid;

  final AssistRelay _relay;
  AssistHostHooks? hooks;

  AssistHostState _state = AssistHostState.idle;
  AssistHostState get state => _state;
  AssistHostEnd? endReason;

  /// The code Mom reads out.
  String? code;

  /// The helper's name ("Dom's phone") and the check number.
  String? helperName;
  String? checkNumber;

  AssistKeys? _keys;
  AssistSeal? _seal;
  String? _sid, _token;
  int _generation = 0;
  Timer? _captureTimer;
  bool _capturing = false;
  int _lastFrameHash = 0;
  DateTime _lastFrameAt = DateTime.fromMillisecondsSinceEpoch(0);
  final _expectInjected = <int, DateTime>{};
  DateTime? _momBackDown;
  AppLifecycleListener? _lifecycle;

  bool get active => _state == AssistHostState.active;

  void _set(AssistHostState s) {
    _state = s;
    notifyListeners();
  }

  /// Opens a session and gets a code.
  Future<void> start() async {
    if (_state == AssistHostState.opening ||
        _state == AssistHostState.waiting ||
        _state == AssistHostState.asking ||
        _state == AssistHostState.active) {
      return;
    }
    final gen = ++_generation;
    code = helperName = checkNumber = null;
    endReason = null;
    _seal = null;
    _set(AssistHostState.opening);
    try {
      _keys = await AssistKeys.generate();
      final opened = await _relay.open(_keys!.publicKey);
      if (gen != _generation) return;
      _sid = opened.sid;
      _token = opened.token;
      code = opened.code;
      debugPrint('Assist: session open, waiting for a helper');
      _set(AssistHostState.waiting);
      unawaited(_pollLoop(gen));
    } on AssistRelayException catch (e) {
      if (gen != _generation) return;
      _finish(switch (e.problem) {
        AssistRelayProblem.tooMany => AssistHostEnd.tooMany,
        AssistRelayProblem.busy => AssistHostEnd.busy,
        _ => AssistHostEnd.network,
      });
    }
  }

  Future<void> _sendJson(Map<String, Object?> msg) async {
    final seal = _seal, sid = _sid, token = _token;
    if (seal == null || sid == null || token == null) return;
    await _relay.send(
        sid, token, await seal.sealJson(msg, AssistDirection.hostToHelper));
  }

  Future<void> _pollLoop(int gen) async {
    var after = 0, failures = 0;
    while (gen == _generation &&
        _state != AssistHostState.ended &&
        _state != AssistHostState.idle) {
      try {
        final r = await _relay.poll(_sid!, _token!, after);
        if (gen != _generation) return;
        failures = 0;
        after = r.next;
        for (final m in r.messages) {
          if (m.isEmpty) {
            // someone joined: their key rides along
            final pk = r.peerPublicKey;
            if (pk != null && _seal == null) {
              _seal = await _keys!.shared(_sid!, pk);
              checkNumber = _seal!.checkNumber;
            }
            continue;
          }
          final msg = await _seal?.openJson(m, AssistDirection.helperToHost);
          if (msg != null) await _onMessage(msg);
          if (gen != _generation) return;
        }
        if (r.ended) return _finish(AssistHostEnd.helperLeft);
      } on AssistRelayException catch (e) {
        if (gen != _generation) return;
        if (e.problem == AssistRelayProblem.ended) {
          return _finish(_state == AssistHostState.waiting
              ? AssistHostEnd.timedOut
              : AssistHostEnd.helperLeft);
        }
        if (++failures >= 4) return _finish(AssistHostEnd.network);
        await Future<void>.delayed(Duration(seconds: 2 * failures));
      }
    }
  }

  Future<void> _onMessage(Map<String, Object?> msg) async {
    switch (msg['t']) {
      case 'hi':
        if (_state != AssistHostState.waiting) return;
        final name = (msg['name'] as String?)?.trim();
        helperName = (name == null || name.isEmpty)
            ? null
            : (name.length > 40 ? name.substring(0, 40) : name);
        debugPrint('Assist: a helper joined, asking the viewer');
        _set(AssistHostState.asking);
      case 'key':
        if (!active) return;
        final code = (msg['code'] as num?)?.toInt() ?? -1;
        final hold = ((msg['hold'] as num?)?.toInt() ?? 0).clamp(0, 5000);
        if (!AssistKeyCodes.allowed.contains(code)) return;
        await _injectKey(code, hold);
      case 'text':
        if (!active) return;
        final v = msg['v'];
        if (v is String && v.isNotEmpty) {
          _typeText(v.length > 500 ? v.substring(0, 500) : v);
        }
      case 'action':
        if (!active) return;
        await _runAction(
            (msg['id'] as num?)?.toInt() ?? 0, msg['a'] as String?);
      case 'bye':
        _finish(AssistHostEnd.helperLeft);
    }
  }

  /// Mom pressed OK on "Let ... help you?".
  Future<void> accept() async {
    if (_state != AssistHostState.asking || _seal == null) return;
    String name = '';
    try {
      name = (await describeSyncDevice()).name;
    } catch (_) {}
    try {
      await _sendJson({'t': 'hello', 'name': name, 'check': checkNumber});
    } on AssistRelayException catch (_) {
      return _finish(AssistHostEnd.network);
    }
    debugPrint('Assist: helping session started');
    _set(AssistHostState.active);
    HardwareKeyboard.instance.addHandler(_onMomKey);
    _lifecycle =
        AppLifecycleListener(onHide: () => stop(AssistHostEnd.leftApp));
    _lastFrameHash = 0;
    _captureTimer = Timer.periodic(
        const Duration(milliseconds: 350), (_) => _captureOnce());
  }

  /// Mom said no.
  Future<void> deny() async {
    if (_state != AssistHostState.asking) return;
    try {
      await _sendJson({'t': 'denied'});
    } catch (_) {}
    await stop(AssistHostEnd.denied);
  }

  /// Ends the session (Mom's Stop, hold Back, leaving the screen before
  /// anyone joined, leaving VesperTV).
  Future<void> stop([AssistHostEnd why = AssistHostEnd.stopped]) async {
    if (_state == AssistHostState.idle || _state == AssistHostState.ended) {
      return;
    }
    final sid = _sid, token = _token;
    if (active) {
      try {
        await _sendJson({'t': 'bye'});
      } catch (_) {}
    }
    if (sid != null && token != null) unawaited(_relay.end(sid, token));
    _finish(why);
  }

  void _finish(AssistHostEnd why) {
    if (_state == AssistHostState.ended || _state == AssistHostState.idle) {
      return;
    }
    _generation++;
    _captureTimer?.cancel();
    _captureTimer = null;
    HardwareKeyboard.instance.removeHandler(_onMomKey);
    _lifecycle?.dispose();
    _lifecycle = null;
    _seal = null;
    _sid = _token = null;
    endReason = why;
    debugPrint('Assist: session ended ($why)');
    _set(AssistHostState.ended);
  }

  /// Back to idle (the screen shows "Get a code" again).
  void reset() {
    if (_state == AssistHostState.ended) _set(AssistHostState.idle);
  }

  // ---------------------------------------------------------------- input

  Future<void> _injectKey(int code, int holdMs) async {
    if (code == AssistKeyCodes.home) {
      await hooks?.openHome();
      return;
    }
    _expectInjected[code] =
        DateTime.now().add(Duration(milliseconds: holdMs + 600));
    try {
      await _channel.invokeMethod<void>('key', {'code': code, 'hold': holdMs});
    } on MissingPluginException {
      // not on Android: nothing to inject with
    } on PlatformException catch (e) {
      debugPrint('Assist: key $code not injected (${e.code})');
    }
  }

  /// Mom's own Back held 3 s stops helping (an injected Back is the
  /// helper's: it never stops it).
  bool _onMomKey(KeyEvent event) {
    if (!active) return false;
    final key = event.logicalKey;
    if (key != LogicalKeyboardKey.goBack && key != LogicalKeyboardKey.escape) {
      return false;
    }
    final injectedUntil = _expectInjected[AssistKeyCodes.back];
    if (injectedUntil != null && DateTime.now().isBefore(injectedUntil)) {
      return false;
    }
    if (event is KeyDownEvent) {
      _momBackDown = DateTime.now();
    } else if (event is KeyRepeatEvent) {
      final down = _momBackDown;
      if (down != null &&
          DateTime.now().difference(down) >= const Duration(seconds: 3)) {
        _momBackDown = null;
        unawaited(stop());
        return true;
      }
    } else if (event is KeyUpEvent) {
      _momBackDown = null;
    }
    return false;
  }

  /// Types into the focused field, as the keyboard would.
  void _typeText(String text) {
    final ctx = FocusManager.instance.primaryFocus?.context;
    EditableTextState? field;
    if (ctx != null) {
      field = ctx.findAncestorStateOfType<EditableTextState>();
      if (field == null) {
        void visit(Element e) {
          if (field != null) return;
          if (e is StatefulElement && e.state is EditableTextState) {
            field = e.state as EditableTextState;
            return;
          }
          e.visitChildren(visit);
        }

        (ctx as Element).visitChildren(visit);
      }
    }
    final f = field;
    if (f == null) {
      debugPrint('Assist: text with no field focused');
      return;
    }
    final value = f.textEditingValue;
    final sel = value.selection.isValid
        ? value.selection
        : TextSelection.collapsed(offset: value.text.length);
    final next = value.text.replaceRange(sel.start, sel.end, text);
    f.userUpdateTextEditingValue(
      TextEditingValue(
          text: next,
          selection: TextSelection.collapsed(offset: sel.start + text.length)),
      SelectionChangedCause.keyboard,
    );
  }

  Future<void> _runAction(int id, String? action) async {
    var ok = false;
    String? text;
    try {
      switch (action) {
        case AssistActions.sendLog:
          final logText = await hooks!.collectLog();
          final code = AppLog.newCode();
          await AppLog.send(code, logText);
          ok = true;
          text = code;
        case AssistActions.reloadChannel:
          // Answered at once: a reload waits on the provider (up to its
          // timeouts) and the helper sees the result on the screen anyway.
          unawaited(hooks!.reloadChannel().catchError((Object e) {
            debugPrint('Assist: reload failed ($e)');
          }));
          ok = true;
      }
    } catch (e) {
      text = '$e'.length > 80 ? '$e'.substring(0, 80) : '$e';
    }
    try {
      await _sendJson({'t': 'result', 'id': id, 'ok': ok, 'text': text});
    } catch (_) {}
  }

  // ---------------------------------------------------------------- screen

  Future<void> _captureOnce() async {
    if (!active || _capturing) return;
    final boundary = captureKey.currentContext?.findRenderObject();
    if (boundary is! RenderRepaintBoundary || !boundary.hasSize) return;
    _capturing = true;
    final gen = _generation;
    try {
      final size = boundary.size;
      if (size.width <= 0 || size.height <= 0) return;
      final ratio = (960 / size.width).clamp(0.1, 1.0);
      final image = await boundary.toImage(pixelRatio: ratio);
      final w = image.width, h = image.height;
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      image.dispose();
      if (data == null || gen != _generation) return;
      final bytes = data.buffer.asUint8List();
      final sig = _sample(bytes);
      final now = DateTime.now();
      if (sig == _lastFrameHash &&
          now.difference(_lastFrameAt) < const Duration(seconds: 5)) {
        return;
      }
      final jpeg = await _jpeg(bytes, w, h);
      if (jpeg == null || gen != _generation) return;
      final sealed = await _seal!.sealJson({
        'w': w,
        'h': h,
        'jpg': base64Encode(jpeg),
        'playing': hooks?.playing(),
      }, AssistDirection.hostToHelper);
      final sent = await _relay.postFrame(_sid!, _token!, sealed);
      if (sent) {
        _lastFrameHash = sig;
        _lastFrameAt = now;
      }
    } on AssistRelayException catch (e) {
      if (e.problem == AssistRelayProblem.ended) {
        _finish(AssistHostEnd.helperLeft);
      }
    } catch (e) {
      debugPrint('Assist: frame skipped ($e)');
    } finally {
      _capturing = false;
    }
  }

  /// A cheap fingerprint of the frame (every 61st byte).
  static int _sample(Uint8List b) {
    var h = 17;
    for (var i = 0; i < b.length; i += 61) {
      h = (h * 31 + b[i]) & 0x3fffffff;
    }
    return h;
  }

  static Future<Uint8List?> _jpeg(Uint8List rgba, int w, int h) async {
    try {
      return await _channel.invokeMethod<Uint8List>(
          'encodeJpeg', {'rgba': rgba, 'w': w, 'h': h, 'q': 60});
    } on MissingPluginException {
      return null;
    }
  }
}
