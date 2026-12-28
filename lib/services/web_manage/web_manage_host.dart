// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart' as hash;
import 'package:flutter/foundation.dart';

import '../../utils/build_safe_notifier.dart';
import '../app_preferences.dart';
import '../cloud_sync_service.dart';
import '../storage_service.dart';
import 'web_manage_crypto.dart';
import 'web_manage_relay.dart';

/// A browser that logged in with a code: from then on it asks for the
/// password alone.
class WebBrowser {
  const WebBrowser(
      {required this.id,
      required this.key,
      required this.name,
      required this.added,
      required this.last});

  final String id;

  /// SHA-256 of the secret the browser keeps.
  final String key;

  /// "Chrome on Windows", as the browser said it.
  final String name;
  final DateTime added, last;

  Map<String, Object> toJson() => {
        'i': id,
        'k': key,
        'n': name,
        'a': added.millisecondsSinceEpoch,
        'l': last.millisecondsSinceEpoch,
      };

  static WebBrowser? fromJson(Object? j) => j is Map &&
          j['i'] is String &&
          j['k'] is String &&
          j['a'] is int &&
          j['l'] is int
      ? WebBrowser(
          id: j['i'] as String,
          key: j['k'] as String,
          name: '${j['n'] ?? ''}',
          added: DateTime.fromMillisecondsSinceEpoch(j['a'] as int),
          last: DateTime.fromMillisecondsSinceEpoch(j['l'] as int))
      : null;
}

/// Answers the page's requests once it is logged in (WebManageApi; a fake in
/// tests).
abstract class WebManageHandler {
  /// The mother ship's name, for the page's header.
  Future<String> shipName();

  Future<Map<String, Object?>> handle(
      String method, Map<String, Object?> params);
}

/// **Manage on the web** (owner, 2026-12-28: "the Mothership is only the
/// passthrough"): the page at [WebRelay.address] asks this device, the
/// sync's mother ship, and this device answers and saves with the app's own
/// code. The page never opens the sync and takes no place on it; nothing
/// changes on this screen while it is used. dev-notes/web-manage.md.
///
/// This class is the door: the password, the one-time codes, the browsers
/// let in, the logins and their limit. What a logged-in page can do is
/// [WebManageHandler]. The relay is never trusted: a browser it doesn't know
/// needs a code this device is showing, a known one the secret it was given,
/// and both the password.
class WebManage extends ChangeNotifier with BuildSafeNotifier {
  WebManage._();
  static WebManage _shared = WebManage._();
  static WebManage get instance => _shared;
  @visibleForTesting
  static set instance(WebManage web) => _shared = web;

  @visibleForTesting
  WebManage.forTest(
      {this.newRelay = WebRelay.new,
      this.clock = DateTime.now,
      this.passwordIterations = WebPassword.iterationsNow});

  WebRelay Function(String secret) newRelay = WebRelay.new;
  DateTime Function() clock = DateTime.now;
  int passwordIterations = WebPassword.iterationsNow;

  StorageService? _storage;
  CloudSyncService? _sync;
  WebManageHandler? _handler;

  WebPassword? _password;
  String _roomSecret = '';
  List<WebBrowser> _browsers = const [];
  int _fails = 0;
  DateTime? _closedUntil;

  String? _code;
  DateTime? _codeUntil;
  int _wrongCodes = 0;

  /// The parental PIN ([_pinNow]) as it was when someone last gave it here.
  String? _pinGiven;

  /// When the relay last answered (null: not since the app started).
  DateTime? _lastContact;
  bool _trouble = false;

  // In the order they came: the oldest goes first.
  final _handshakes = <String, _Handshake>{};
  final _sessions = <String, _Session>{};

  static const maxBrowsers = 10;
  static const maxFails = 5;
  static const closedFor = Duration(minutes: 10);
  static const sessionIdle = Duration(minutes: 30);
  static const _handshakeLife = Duration(minutes: 2);
  static const _maxWrongCodes = 10;

  void attach(
      {required StorageService storage,
      required CloudSyncService sync,
      required WebManageHandler handler}) {
    _sync?.removeListener(_syncChanged);
    _storage = storage;
    _handler = handler;
    _sync = sync..addListener(_syncChanged);
    _read();
    _follow();
  }

  /// Settings > Sync shows the tab: only the mother ship has it. Music only
  /// loads no playlists to manage.
  bool get offered =>
      !AppPreferences.musicOnly &&
      _sync?.status == SyncStatus.on &&
      (_sync?.isMothership ?? false);

  bool get hasPassword => _password != null;
  List<WebBrowser> get browsers => List.unmodifiable(_browsers);

  /// The code to type on the page, while it works.
  String? get code {
    final until = _codeUntil;
    return until != null && clock().isBefore(until) ? _code : null;
  }

  DateTime? get codeUntil => code == null ? null : _codeUntil;

  /// The relay doesn't answer: no page can reach this device now.
  bool get trouble => _trouble;

  /// A page is logged in now.
  bool get inUse => _liveSessions.isNotEmpty;

  String? get _pinNow => switch (_storage?.getParentalPin()?['salt']) {
        final String salt => salt,
        _ => null,
      };

  /// A parental PIN was set (or changed) after the password was made: whoever
  /// made that one may be who the PIN is for. No page gets in until the PIN
  /// is given on this device.
  bool get pinOwed => hasPassword && _pinNow != null && _pinNow != _pinGiven;

  /// The tab asked for the parental PIN and it was right.
  Future<void> pinGiven() async {
    if (_pinGiven == _pinNow) return;
    _pinGiven = _pinNow;
    await _write();
    notifyListeners();
  }

  /// Too many wrong passwords: no login before this.
  DateTime? get closedUntil {
    final until = _closedUntil;
    return until != null && clock().isBefore(until) ? until : null;
  }

  Iterable<_Session> get _liveSessions =>
      _sessions.values.where((s) => clock().difference(s.last) < sessionIdle);

  // ------------------------------------------------------------ what is kept

  void _read() {
    _password = null;
    _roomSecret = '';
    _browsers = const [];
    _fails = 0;
    _closedUntil = null;
    _pinGiven = null;
    final raw = _storage?.getWebManage();
    if (raw == null) return;
    try {
      final j = jsonDecode(raw);
      if (j is! Map || j['room'] is! String) return;
      _password = WebPassword.fromJson(j['p']);
      _roomSecret = j['room'] as String;
      _browsers = [
        if (j['b'] case final List list)
          for (final b in list)
            if (WebBrowser.fromJson(b) case final browser?) browser
      ];
      _fails = j['f'] is int ? j['f'] as int : 0;
      if (j['pin'] case final String salt) _pinGiven = salt;
      if (j['u'] case final int until) {
        _closedUntil = DateTime.fromMillisecondsSinceEpoch(until);
      }
    } on FormatException {
      // As if none was made.
    }
  }

  Future<void> _write() async {
    final p = _password;
    await _storage?.setWebManage(p == null
        ? null
        : jsonEncode({
            'p': p.toJson(),
            'room': _roomSecret,
            'b': [for (final b in _browsers) b.toJson()],
            if (_fails > 0) 'f': _fails,
            if (_pinGiven != null) 'pin': _pinGiven,
            if (_closedUntil case final u?) 'u': u.millisecondsSinceEpoch,
          }));
  }

  /// A first password, or another one: every page has to log in again. The
  /// browsers let in stay.
  Future<void> setPassword(String password) async {
    final made =
        await WebPassword.make(password, iterations: passwordIterations);
    _password = made;
    if (_roomSecret.isEmpty) _roomSecret = webB64(webRandom(32));
    _fails = 0;
    _closedUntil = null;
    _handshakes.clear();
    _sessions.clear();
    await _write();
    debugPrint('WebManage: password set');
    _follow();
    notifyListeners();
  }

  /// No web page any more: password, browsers and room are gone.
  Future<void> turnOff() async {
    final relay = _relay;
    if (_code != null && relay != null) {
      unawaited(relay.dropCode().catchError((Object _) {}));
    }
    _password = null;
    _pinGiven = null;
    _roomSecret = '';
    _browsers = const [];
    _forgetCode();
    _handshakes.clear();
    _sessions.clear();
    await _write();
    debugPrint('WebManage: turned off');
    _follow();
    notifyListeners();
  }

  Future<void> removeBrowser(String id) async {
    _browsers = [
      for (final b in _browsers)
        if (b.id != id) b
    ];
    _sessions.removeWhere((_, s) => s.browser == id);
    _handshakes.removeWhere((_, h) => h.browser == id);
    await _write();
    notifyListeners();
  }

  /// A code for one browser, 10 minutes. False: the relay didn't answer.
  Future<bool> newCode() async {
    if (!offered || !hasPassword || pinOwed) return false;
    _follow();
    final relay = _relay ?? newRelay(_roomSecret);
    try {
      final got = await relay.code();
      _code = got.code;
      _codeUntil = clock().add(got.life);
      _wrongCodes = 0;
      _trouble = false;
      return true;
    } catch (e) {
      debugPrint('WebManage: no code ($e)');
      _trouble = true;
      return false;
    } finally {
      notifyListeners();
    }
  }

  void _forgetCode() {
    _code = null;
    _codeUntil = null;
    _wrongCodes = 0;
  }

  // ------------------------------------------------------------ the open door

  bool _paused = false;
  int _generation = 0;
  WebRelay? _relay;

  /// VesperTV went to the background / came back.
  void pause() {
    _paused = true;
    _follow();
  }

  void resume() {
    _paused = false;
    _follow();
  }

  bool _offeredBefore = false;

  void _syncChanged() {
    if (offered == _offeredBefore) return;
    _follow();
    notifyListeners();
  }

  /// Listens while there is something to answer: this device is the mother
  /// ship, a password exists and VesperTV is open.
  void _follow() {
    _offeredBefore = offered;
    if (!offered) _sessions.clear();
    final listen = offered && hasPassword && !_paused && _handler != null;
    final running = _relay;
    if (listen && running?.secret == _roomSecret) return;
    _generation++;
    _relay = null;
    running?.close();
    if (!listen) return;
    final relay = _relay = newRelay(_roomSecret);
    unawaited(_loop(relay, _generation));
  }

  @visibleForTesting
  static Duration Function(int failures) backOff =
      (failures) => Duration(seconds: min(60, 2 << min(failures, 5)));

  Future<void> _loop(WebRelay relay, int gen) async {
    var failures = 0;
    final seen = Queue<String>();
    while (gen == _generation) {
      try {
        final ask = await relay.poll();
        if (gen != _generation) return;
        failures = 0;
        _lastContact = clock();
        if (_trouble) {
          _trouble = false;
          notifyListeners();
        }
        // The same question again: the relay wasn't sure it arrived.
        if (ask != null && !seen.contains(ask.id)) {
          seen.addLast(ask.id);
          if (seen.length > 50) seen.removeFirst();
          unawaited(_answer(relay, ask.id, ask.message));
        }
      } catch (e) {
        if (gen != _generation) return;
        failures++;
        if (failures == 3 && !_trouble) {
          _trouble = true;
          debugPrint('WebManage: the relay doesn\'t answer ($e)');
          notifyListeners();
        }
        await Future<void>.delayed(backOff(failures));
      }
    }
  }

  /// When the relay last answered this device's poll.
  DateTime? get lastContact => _lastContact;

  Future<void> _answer(WebRelay relay, String id, String message) async {
    final answer = await handle(message);
    for (var i = 0; i < 3; i++) {
      try {
        await relay.reply(id, answer);
        return;
      } catch (e) {
        debugPrint('WebManage: an answer didn\'t go out ($e)');
        await Future<void>.delayed(backOff(i));
      }
    }
  }

  // -------------------------------------------------------------- the messages

  static String _no(String why, [Map<String, Object?> more = const {}]) =>
      jsonEncode({'t': 'no', 'why': why, ...more});

  /// One message from a page, and what it gets back.
  @visibleForTesting
  Future<String> handle(String message) async {
    if (!offered || _password == null) return _no('off');
    if (pinOwed) return _no('pin');
    final Object? m;
    try {
      m = jsonDecode(message);
    } on FormatException {
      return _no('bad');
    }
    if (m is! Map) return _no('bad');
    try {
      return switch (m['t']) {
        'hello' => await _hello(m),
        'prove' => await _prove(m),
        'x' => await _sealed(m),
        _ => _no('bad'),
      };
    } catch (e, st) {
      debugPrint('WebManage: a message failed: $e\n$st');
      return _no('bad');
    }
  }

  static const protocol = 1;

  /// Step 1: who asks (a code this device shows, or a browser it let in),
  /// and the page's number.
  Future<String> _hello(Map<Object?, Object?> m) async {
    if (m['v'] != protocol) return _no('old');
    final closed = closedUntil;
    if (closed != null) {
      return _no('wait', {'s': closed.difference(clock()).inSeconds + 1});
    }
    final a = webUnB64(m['A']);
    if (a == null || a.length != WebSrp.width) return _no('bad');
    String? browser;
    if (m['code'] case final String typed) {
      final now = code;
      if (now == null) return _no('code');
      if (!webSame(utf8.encode(typed), utf8.encode(now))) {
        // The relay takes a code once; more than a few here isn't a typo.
        if (++_wrongCodes >= _maxWrongCodes) {
          _forgetCode();
          notifyListeners();
        }
        return _no('code');
      }
    } else {
      final known = _browsers.where((b) => b.id == m['id']).firstOrNull;
      final proof = webUnB64(m['p']);
      if (known == null ||
          proof == null ||
          !webSame(proof, browserProof(known.key, a))) {
        return _no('browser');
      }
      browser = known.id;
    }
    final password = _password!;
    final shake =
        await WebHandshake.start(password: password, room: room, pagePublic: a);
    if (shake == null) return _no('bad');
    // Changed or turned off meanwhile.
    if (!identical(_password, password)) return _no('session');
    final now = clock();
    _handshakes.removeWhere((_, h) => now.difference(h.at) > _handshakeLife);
    while (_handshakes.length >= 5) {
      _handshakes.remove(_handshakes.keys.first);
    }
    _handshakes[shake.sid] = _Handshake(shake, password, browser, now);
    return jsonEncode({
      't': 'salt',
      's': shake.sid,
      'salt': webB64(password.salt),
      'it': password.iterations,
      'B': webB64(WebSrp.pad(shake.hostPublic)),
    });
  }

  String get room => WebRelay.roomOf(_roomSecret);

  /// What a browser let in shows for its page's number [a]: [key] is what
  /// this device keeps of its secret.
  static List<int> browserProof(String key, List<int> a) =>
      hash.Hmac(hash.sha256, webUnB64(key) ?? const [])
          .convert([...utf8.encode('${WebSession.label}|hello|'), ...a]).bytes;

  static String browserKey(String secret) =>
      webB64(hash.sha256.convert(utf8.encode(secret)).bytes);

  /// Step 2: the page shows it knows the password.
  Future<String> _prove(Map<Object?, Object?> m) async {
    // One try each: a wrong password starts again from step 1.
    final shake = _handshakes.remove(m['s']);
    final proof = webUnB64(m['M']);
    if (shake == null || clock().difference(shake.at) > _handshakeLife) {
      return _no('session');
    }
    if (closedUntil != null) return _no('session');
    final session = proof == null ? null : await shake.shake.finish(proof);
    if (_password == null || !offered) return _no('off');
    // Changed meanwhile: that one doesn't open it any more.
    if (!identical(_password, shake.password)) return _no('session');
    if (session == null) {
      _fails++;
      debugPrint('WebManage: wrong password ($_fails)');
      final left = maxFails - _fails;
      if (left <= 0) {
        _fails = 0;
        _closedUntil = clock().add(closedFor);
        _handshakes.clear();
      }
      await _write();
      notifyListeners();
      return left <= 0
          ? _no('wait', {'s': closedFor.inSeconds})
          : _no('password', {'left': left});
    }
    final about = await session.open(webUnB64(m['b']), WebWay.toHost, 0);
    if (about == null) return _no('bad');
    var browser = shake.browser;
    if (browser == null) {
      // The code did its work.
      if (code == null) return _no('code');
      _forgetCode();
    } else if (!_browsers.any((b) => b.id == browser)) {
      return _no('browser');
    }
    final now = clock();
    final name = _cleanName('${about['name'] ?? ''}');
    String? secret;
    if (browser == null) {
      browser = webB64(webRandom(9));
      secret = webB64(webRandom(32));
      _browsers = [
        ..._browsers.length < maxBrowsers
            ? _browsers
            // The one unused the longest gives its place.
            : ([..._browsers]..sort((a, b) => b.last.compareTo(a.last)))
                .take(maxBrowsers - 1),
        WebBrowser(
            id: browser,
            key: browserKey(secret),
            name: name,
            added: now,
            last: now),
      ];
    } else {
      _browsers = [
        for (final b in _browsers)
          b.id != browser
              ? b
              : WebBrowser(
                  id: b.id,
                  key: b.key,
                  name: name.isEmpty ? b.name : name,
                  added: b.added,
                  last: now)
      ];
    }
    _fails = 0;
    _closedUntil = null;
    while (_sessions.length >= 5) {
      _sessions.remove(_sessions.keys.first);
    }
    _sessions[session.sid] = _Session(session, browser, now);
    await _write();
    debugPrint('WebManage: a page logged in');
    notifyListeners();
    return jsonEncode({
      't': 'in',
      'M': webB64(session.hostProof),
      'b': webB64(await session.seal({
        'ship': await _handler?.shipName() ?? '',
        if (secret != null) ...{'id': browser, 'secret': secret},
      }, WebWay.toPage, 0)),
    });
  }

  static String _cleanName(String s) {
    final t = s.replaceAll(RegExp(r'[^\p{L}\p{N} .,\-]', unicode: true), '');
    return t.length > 40 ? t.substring(0, 40) : t.trim();
  }

  Future<void> _turn = Future.value();

  /// Everything after the login: sealed, numbered, one at a time.
  Future<String> _sealed(Map<Object?, Object?> m) async {
    final s = _sessions[m['s']];
    final n = m['n'];
    if (s == null || clock().difference(s.last) >= sessionIdle) {
      _sessions.remove(m['s']);
      return _no('session');
    }
    // A number used before is a message played back.
    if (n is! int || n <= s.number) return _no('bad');
    final ask = await s.keys.open(webUnB64(m['b']), WebWay.toHost, n);
    if (ask == null) return _no('bad');
    if (n <= s.number) return _no('bad');
    s
      ..number = n
      ..last = clock();
    Map<String, Object?> out;
    if (ask['m'] == 'logout') {
      _sessions.remove(s.keys.sid);
      notifyListeners();
      out = const {'ok': true};
    } else {
      out = await _inTurn(() async {
        final p = ask['p'];
        return await _handler!.handle('${ask['m']}',
            p is Map ? p.cast<String, Object?>() : const <String, Object?>{});
      });
    }
    s.last = clock();
    return jsonEncode(
        {'t': 'x', 'b': webB64(await s.keys.seal(out, WebWay.toPage, n))});
  }

  Future<Map<String, Object?>> _inTurn(
      Future<Map<String, Object?>> Function() run) async {
    final before = _turn;
    final done = Completer<void>();
    _turn = done.future;
    await before;
    try {
      return await run();
    } catch (e, st) {
      debugPrint('WebManage: a request failed: $e\n$st');
      return const {'error': 'failed'};
    } finally {
      done.complete();
    }
  }

  @override
  void dispose() {
    _generation++;
    _relay?.close();
    _sync?.removeListener(_syncChanged);
    super.dispose();
  }
}

class _Handshake {
  _Handshake(this.shake, this.password, this.browser, this.at);
  final WebHandshake shake;
  final WebPassword password;

  /// The browser let in before; null = it came with the code.
  final String? browser;
  final DateTime at;
}

class _Session {
  _Session(this.keys, this.browser, this.last);
  final WebSession keys;
  final String browser;
  DateTime last;
  int number = 0;
}
