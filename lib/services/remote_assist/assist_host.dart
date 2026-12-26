// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

/// Mom's side of remote assistance (dev-notes/remote-assist.md): open a
/// session and show its code, ask Mom before anyone gets in, then send her
/// screen and take the helper's presses and clicks. Android only for now
/// ([supported]): they are injected through the activity
/// (RemoteAssistBridge.kt).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../app_log.dart';
import '../held_key_swallow.dart';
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
    required this.runRemoteAction,
    required this.playing,
    required this.reloadChannel,
    required this.collectLog,
    this.isTelevision,
  });

  /// Runs one of VesperTV's own remote actions ('home', 'guide',
  /// 'play_pause', 'rewind', 'fast_forward': RemoteButtons). The helper's
  /// Home / Guide / media keys go there instead of Android, which could
  /// hand them to the system or another app (Home = Android's home, Guide =
  /// the box's firmware TV app on the Homatics, media keys = another app's
  /// player).
  final Future<void> Function(String action) runRemoteAction;

  /// A TV box (a remote with a Back to hold); else the banner says where
  /// Stop is.
  final bool Function()? isTelevision;

  /// What plays now ("CBC Montréal"), for the helper's screen.
  final String? Function() playing;
  final Future<void> Function() reloadChannel;

  /// The redacted Send log text.
  final Future<String> Function() collectLog;
}

/// A session the sync's mother ship asked for (services/manage/): no code
/// to read out, no check number. Only the holder of [helperKey] gets in.
class AssistManagedRequest {
  const AssistManagedRequest({
    required this.name,
    required this.helperKey,
    required this.ask,
    this.grant,
  });

  /// The mother ship's name ("Dom's box").
  final String name;
  final List<int> helperKey;

  /// The question on this screen, once the mother ship is in the session:
  /// true = yes, false = no, null = no answer. Null when someone here
  /// already said yes to it.
  final Future<bool?> Function()? ask;

  /// Made and saved when [ask] is answered yes: the mother ship's permission
  /// from then on, sent to it in the sealed session.
  final Future<String> Function()? grant;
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
  static bool get supported =>
      debugSupported ?? (!kIsWeb && Platform.isAndroid);

  /// Tests: pretend this platform can (true) or can't (false) be helped.
  @visibleForTesting
  static bool? debugSupported;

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

  /// Set while the session is one the mother ship asked for.
  AssistManagedRequest? _managed;
  bool get managed => _managed != null;
  Timer? _joinTimer;

  AssistKeys? _keys;
  AssistSeal? _seal;
  String? _sid, _token;
  int _generation = 0;
  Timer? _captureTimer;
  bool _capturing = false;
  bool _accepting = false;
  int _lastFrameHash = 0;
  DateTime _lastFrameAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// The last frame sent, sent again as the 5 s keyframe (no new capture).
  Map<String, Object?>? _lastFrame;

  /// Flutter drew a frame since the last capture: a still screen is never
  /// captured again (each capture renders the root offscreen and reads it
  /// back, raster work the Homatics feels). Full-screen video on the native
  /// surface draws no Flutter frames, so it costs nothing either.
  static bool _drewFrame = true;
  static bool _frameWatch = false;

  static void _watchFrames() {
    if (_frameWatch) return;
    _frameWatch = true;
    SchedulerBinding.instance
        .addPersistentFrameCallback((_) => _drewFrame = true);
  }

  final _expectInjected = <int, DateTime>{};
  DateTime? _momBackDown;
  AppLifecycleListener? _lifecycle;

  bool get active => _state == AssistHostState.active;

  void _set(AssistHostState s) {
    _state = s;
    notifyListeners();
  }

  bool get _inSession =>
      _state == AssistHostState.opening ||
      _state == AssistHostState.waiting ||
      _state == AssistHostState.asking ||
      _state == AssistHostState.active;

  /// How long the mother ship has to come in once its session is open.
  @visibleForTesting
  static const managedJoinTime = Duration(seconds: 60);

  /// Opens a session for the mother ship. Its code and this side's key go
  /// back in the sealed answer; null = a session is already on, or the
  /// relay didn't answer.
  Future<({String code, List<int> publicKey})?> startManaged(
      AssistManagedRequest request) async {
    if (_inSession) return null;
    await start(request);
    final opened = code, keys = _keys;
    if (_state != AssistHostState.waiting ||
        !identical(_managed, request) ||
        opened == null ||
        keys == null) {
      return null;
    }
    final gen = _generation;
    _joinTimer = Timer(managedJoinTime, () {
      if (gen == _generation && _state == AssistHostState.waiting) {
        unawaited(stop(AssistHostEnd.timedOut));
      }
    });
    return (code: opened, publicKey: keys.publicKey);
  }

  /// Opens a session and gets a code.
  Future<void> start([AssistManagedRequest? managed]) async {
    if (_inSession) return;
    final gen = ++_generation;
    _managed = managed;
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
            final wanted = _managed?.helperKey;
            if (pk != null && wanted != null && !listEquals(pk, wanted)) {
              // Someone else typed this session's code: nobody was given it.
              debugPrint('Assist: not the mother ship, session closed');
              await stop(AssistHostEnd.denied);
              return;
            }
            if (pk != null && _seal == null) {
              final seal = await _keys!.shared(_sid!, pk);
              if (gen != _generation) return;
              _seal = seal;
              checkNumber = seal.checkNumber;
            }
            continue;
          }
          final msg = await _seal?.openJson(m, AssistDirection.helperToHost);
          if (msg != null) await _onMessage(msg, gen);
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

  Future<void> _onMessage(Map<String, Object?> msg, int gen) async {
    switch (msg['t']) {
      case 'hi':
        if (_state != AssistHostState.waiting) return;
        final name = (msg['name'] as String?)?.trim();
        helperName = (name == null || name.isEmpty)
            ? null
            : (name.length > 40 ? name.substring(0, 40) : name);
        final request = _managed;
        if (request != null) {
          _joinTimer?.cancel();
          helperName = request.name;
          _set(AssistHostState.asking);
          // Not awaited: the poll goes on, so the mother ship leaving takes
          // the question down.
          unawaited(_askManaged(request, gen));
          return;
        }
        debugPrint('Assist: a helper joined, asking the viewer');
        _set(AssistHostState.asking);
      case 'key':
        if (!active) return;
        final code = (msg['code'] as num?)?.toInt() ?? -1;
        final hold = ((msg['hold'] as num?)?.toInt() ?? 0).clamp(0, 5000);
        if (!AssistKeyCodes.allowed.contains(code)) return;
        await _injectKey(code, hold);
        if (gen != _generation) return;
      case 'tap':
        if (!active) return;
        final at = _spot(msg);
        final hold = msg['hold'];
        if (at == null) return;
        await _injectPointer('tap', {
          'x': at.dx,
          'y': at.dy,
          'hold':
              hold is num && hold.isFinite ? hold.toInt().clamp(0, 5000) : 0,
        });
        if (gen != _generation) return;
      case 'scroll':
        if (!active) return;
        final at = _spot(msg);
        final dy = msg['dy'];
        if (at == null || dy is! num || !dy.isFinite) return;
        final notches = dy.toInt().clamp(-10, 10);
        if (notches == 0) return;
        await _injectPointer('scroll', {'x': at.dx, 'y': at.dy, 'dy': notches});
        if (gen != _generation) return;
      case 'text':
        if (!active) return;
        final v = msg['v'];
        if (v is String && v.isNotEmpty) {
          _typeText(v.length > 500 ? v.substring(0, 500) : v);
        }
      case 'action':
        if (!active) return;
        // Not awaited: Send log takes seconds, presses must not wait on it.
        unawaited(
            _runAction((msg['id'] as num?)?.toInt() ?? 0, msg['a'] as String?));
      case 'bye':
        _finish(AssistHostEnd.helperLeft);
    }
  }

  Future<void> _askManaged(AssistManagedRequest request, int gen) async {
    final ask = request.ask;
    if (ask == null) {
      debugPrint('Assist: the mother ship, allowed here before');
      return accept();
    }
    debugPrint('Assist: the mother ship joined, asking the viewer');
    bool? yes;
    try {
      yes = await ask();
    } catch (e) {
      debugPrint('Assist: the question failed (${e.runtimeType})');
    }
    if (gen != _generation || _state != AssistHostState.asking) return;
    if (yes == null) return stop(AssistHostEnd.timedOut);
    if (!yes) return deny();
    return accept(await request.grant?.call());
  }

  /// Mom pressed OK on "Let ... help you?". [grant]: the mother ship's
  /// permission, for its next times.
  Future<void> accept([String? grant]) async {
    // Once: the Homatics sends a late OK repeat ~420 ms after a press, and
    // a second run here would add a second key handler, lifecycle listener
    // and capture timer that the end never removes.
    if (_accepting || _state != AssistHostState.asking || _seal == null) {
      return;
    }
    _accepting = true;
    final gen = _generation;
    try {
      String name = '';
      try {
        name = (await describeSyncDevice()).name;
      } catch (_) {}
      if (gen != _generation) return;
      try {
        await _sendJson({
          't': 'hello',
          'name': name,
          'check': checkNumber,
          if (grant != null) 'grant': grant,
        });
      } on AssistRelayException catch (_) {
        if (gen == _generation) _finish(AssistHostEnd.network);
        return;
      }
      if (gen != _generation || _state != AssistHostState.asking) return;
      _startHelping();
    } finally {
      _accepting = false;
    }
  }

  void _startHelping() {
    debugPrint('Assist: helping session started');
    _set(AssistHostState.active);
    HardwareKeyboard.instance.addHandler(_onMomKey);
    _lifecycle =
        AppLifecycleListener(onHide: () => stop(AssistHostEnd.leftApp));
    _lastFrameHash = 0;
    _lastFrame = null;
    _drewFrame = true;
    _watchFrames();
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
    // Ended here at once: not one more press or frame while the bye is on
    // its way (a slow network held the helper's control up to 15 s).
    final seal = _seal, sid = _sid, token = _token, wasActive = active;
    _finish(why);
    if (sid == null || token == null) return;
    unawaited(() async {
      if (wasActive && seal != null) {
        try {
          await _relay.send(sid, token,
              await seal.sealJson({'t': 'bye'}, AssistDirection.hostToHelper));
        } catch (_) {}
      }
      try {
        await _relay.end(sid, token);
      } catch (_) {}
    }());
  }

  void _finish(AssistHostEnd why) {
    if (_state == AssistHostState.ended || _state == AssistHostState.idle) {
      return;
    }
    _generation++;
    _managed = null;
    _joinTimer?.cancel();
    _joinTimer = null;
    _captureTimer?.cancel();
    _captureTimer = null;
    HardwareKeyboard.instance.removeHandler(_onMomKey);
    _lifecycle?.dispose();
    _lifecycle = null;
    _seal = null;
    _sid = _token = null;
    _lastFrame = null;
    endReason = why;
    debugPrint('Assist: session ended ($why)');
    _set(AssistHostState.ended);
  }

  /// Back to idle (the screen shows "Get a code" again).
  void reset() {
    if (_state == AssistHostState.ended) _set(AssistHostState.idle);
  }

  // ---------------------------------------------------------------- input

  static const _ownActions = {
    AssistKeyCodes.home: 'home',
    // VesperTV has no Menu-key menu (a remote's ☰ does nothing): the helper's
    // ☰ opens VesperTV's Settings, where most fixes are (owner, 2026-12-09:
    // "the hamburger doesn't do anything"). Hold menus: a long press on OK.
    AssistKeyCodes.menu: 'settings',
    AssistKeyCodes.guide: 'guide',
    AssistKeyCodes.playPause: 'play_pause',
    AssistKeyCodes.rewind: 'rewind',
    AssistKeyCodes.fastForward: 'fast_forward',
  };

  Future<void> _injectKey(int code, int holdMs) async {
    final action = _ownActions[code];
    if (action != null) {
      try {
        await hooks?.runRemoteAction(action);
      } catch (e) {
        debugPrint('Assist: $action failed ($e)');
      }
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

  /// Where a click is, as fractions of the frame; null for anything else.
  static Offset? _spot(Map<String, Object?> msg) {
    final x = msg['x'], y = msg['y'];
    if (x is! num || y is! num) return null;
    // Written this way round so NaN is refused too.
    if (!(x >= 0 && x <= 1 && y >= 0 && y <= 1)) return null;
    return Offset(x.toDouble(), y.toDouble());
  }

  /// A click or a wheel turn on VesperTV's own window.
  Future<void> _injectPointer(String method, Map<String, Object?> args) async {
    try {
      await _channel.invokeMethod<void>(method, args);
    } on MissingPluginException {
      // not on Android: nothing to inject with
    } on PlatformException catch (e) {
      debugPrint('Assist: $method not injected (${e.code})');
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
        // The release must not pop a page after the session ended.
        HeldKeySwallow.restOfPress(key);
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
    // Only the field that holds the focus itself (a gated TV field hands its
    // node to the TextField): never a field somewhere under a focused page.
    final f = FocusManager.instance.primaryFocus?.context
        ?.findAncestorStateOfType<EditableTextState>();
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
    final seal = _seal, sid = _sid, token = _token;
    if (seal == null || sid == null || token == null) return;
    final gen = _generation;
    final now = DateTime.now();
    final keyframeDue =
        now.difference(_lastFrameAt) >= const Duration(seconds: 5);
    if (!_drewFrame) {
      // Nothing new drawn: the last frame again now and then, for a helper
      // who joined late or lost one.
      final last = _lastFrame;
      if (!keyframeDue || last == null) return;
      _capturing = true;
      try {
        if (await _postFrame(seal, sid, token, last, gen)) _lastFrameAt = now;
      } finally {
        _capturing = false;
      }
      return;
    }
    final boundary = captureKey.currentContext?.findRenderObject();
    if (boundary is! RenderRepaintBoundary || !boundary.hasSize) return;
    _capturing = true;
    _drewFrame = false;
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
      if (sig == _lastFrameHash && !keyframeDue) return;
      final jpeg = await _jpeg(bytes, w, h);
      if (jpeg == null || gen != _generation) return;
      final frame = <String, Object?>{
        'w': w,
        'h': h,
        'jpg': base64Encode(jpeg),
        'playing': hooks?.playing(),
      };
      if (await _postFrame(seal, sid, token, frame, gen)) {
        _lastFrameHash = sig;
        _lastFrameAt = now;
        _lastFrame = frame;
      }
    } catch (e) {
      debugPrint('Assist: frame skipped ($e)');
    } finally {
      _capturing = false;
    }
  }

  Future<bool> _postFrame(AssistSeal seal, String sid, String token,
      Map<String, Object?> frame, int gen) async {
    try {
      final sealed = await seal.sealJson(frame, AssistDirection.hostToHelper);
      if (gen != _generation) return false;
      return await _relay.postFrame(sid, token, sealed);
    } on AssistRelayException catch (e) {
      if (e.problem == AssistRelayProblem.ended && gen == _generation) {
        _finish(AssistHostEnd.helperLeft);
      }
      return false;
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
