// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

// Manage on the web, the door on the mother ship (services/web_manage/
// web_manage_host.dart): who gets in, how often a password may be wrong,
// what is kept, and when the device listens at all.
import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/cloud_sync_service.dart';
import 'package:nox_iptv/services/parental_pin.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/web_manage/web_manage_crypto.dart';
import 'package:nox_iptv/services/web_manage/web_manage_host.dart';
import 'package:nox_iptv/services/web_manage/web_manage_relay.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'web_manage_page.dart';

class _Sync extends CloudSyncService {
  _Sync(super.storage);
  bool on = true, ship = true;
  @override
  SyncStatus get status => on ? SyncStatus.on : SyncStatus.off;
  @override
  bool get isMothership => ship;
  void tell() => notifyListeners();
}

class _Relay implements WebRelay {
  _Relay(this.secret);
  @override
  final String secret;
  bool down = false, closed = false;
  int codes = 0, dropped = 0, polls = 0;
  final questions = StreamController<({String id, String message})>();
  late final _next = StreamIterator(questions.stream);
  final answers = <String, String>{};

  @override
  Future<({String code, Duration life})> code() async {
    if (down) throw WebRelayProblem(502);
    codes++;
    return (code: '4829137$codes', life: const Duration(minutes: 10));
  }

  @override
  Future<void> dropCode() async => dropped++;
  @override
  Future<({String id, String message})?> poll() async {
    polls++;
    if (down) throw WebRelayProblem(502);
    return await _next.moveNext() ? _next.current : null;
  }

  @override
  Future<void> reply(String id, String message) async => answers[id] = message;
  @override
  void close() {
    closed = true;
    unawaited(questions.close());
  }
}

class _Handler implements WebManageHandler {
  final asked = <String>[];
  Completer<void>? hold;
  @override
  Future<String> shipName() async => 'Living room';
  @override
  Future<Map<String, Object?>> handle(
      String method, Map<String, Object?> params) async {
    asked.add('$method $params');
    await hold?.future;
    if (method == 'boom') throw StateError('no');
    return {'did': method};
  }
}

const _password = 'a good password';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late StorageService storage;
  late _Sync sync;
  late _Handler handler;
  late WebManage web;
  late List<_Relay> relays;
  late DateTime now;

  WebManage make() => WebManage.forTest(
      newRelay: (s) {
        final r = _Relay(s);
        relays.add(r);
        return r;
      },
      clock: () => now,
      passwordIterations: 10)
    ..attach(storage: storage, sync: sync, handler: handler);

  setUp(() async {
    WebManage.backOff = (_) => const Duration(milliseconds: 1);
    SharedPreferences.setMockInitialValues({});
    storage = StorageService();
    await storage.init();
    sync = _Sync(storage);
    handler = _Handler();
    relays = [];
    now = DateTime(2026, 12, 28, 12);
    web = make();
    addTearDown(() => web.dispose());
  });

  /// A browser that logged in with a code.
  Future<WebPage> loggedIn() async {
    if (!web.hasPassword) await web.setPassword(_password);
    expect(await web.newCode(), isTrue);
    final page = WebPage.to(web);
    final about = await page.login(_password, code: web.code);
    expect(about['ship'], 'Living room');
    return page;
  }

  test('listens only on an open mother ship with a password', () async {
    expect(web.offered, isTrue);
    expect(relays, isEmpty);
    await web.setPassword(_password);
    expect(relays, hasLength(1));
    web.pause();
    expect(relays.last.closed, isTrue);
    web.resume();
    expect(relays, hasLength(2));
    // Another device became the mother ship.
    sync
      ..ship = false
      ..tell();
    expect(relays.last.closed, isTrue);
    expect(web.offered, isFalse);
    final page = WebPage.to(web);
    expect((await page.login(_password, code: '1'))['why'], 'off');
    sync
      ..ship = true
      ..tell();
    expect(relays, hasLength(3));
    await web.turnOff();
    expect(relays.last.closed, isTrue);
    expect(storage.getWebManage(), isNull);
  });

  test('first a code and the password, then the password alone', () async {
    final page = await loggedIn();
    expect(web.code, isNull, reason: 'a code works once');
    expect(web.browsers.single.name, 'Chrome on Windows');
    expect(web.inUse, isTrue);
    expect(await page.ask('overview'), {'did': 'overview'});

    // The browser comes back, also after VesperTV started again.
    web.dispose();
    web = make();
    expect(web.hasPassword, isTrue);
    now = now.add(const Duration(days: 40));
    final again = WebPage.to(web)
      ..id = page.id
      ..secret = page.secret;
    expect((await again.login(_password))['ship'], 'Living room');
    expect(web.browsers.single.last, now);
    expect(web.browsers.single.added, isNot(now));
    expect(await again.ask('overview'), {'did': 'overview'});
  });

  test('what is saved holds no password and no browser secret', () async {
    final page = await loggedIn();
    final kept = storage.getWebManage()!;
    expect(kept, isNot(contains(_password)));
    expect(kept, isNot(contains(page.secret!)));
    // Out of sync, transfers and backups: this device's only.
    for (final out in [
      storage.exportForBackup(),
      storage.exportForTransfer(),
      storage.exportForSync()
    ]) {
      expect(jsonEncode(out), isNot(contains(AppConstants.keyWebManage)));
    }
  });

  test('a stranger gets nowhere: no code, a wrong code, an unknown browser',
      () async {
    await web.setPassword(_password);
    final page = WebPage.to(web);
    expect((await page.login(_password, code: '12345678'))['why'], 'code');
    expect((await page.login(_password))['why'], 'browser');
    page
      ..id = 'someone'
      ..secret = 'else';
    expect((await page.login(_password))['why'], 'browser');
    await web.newCode();
    now = now.add(const Duration(minutes: 11));
    expect(web.code, isNull);
    expect((await page.login(_password, code: '48291371'))['why'], 'code');
  });

  test('ten wrong codes and the shown one is dropped', () async {
    await web.setPassword(_password);
    await web.newCode();
    final page = WebPage.to(web);
    for (var i = 0; i < 10; i++) {
      expect(web.code, isNotNull);
      expect((await page.login(_password, code: '0000000$i'))['why'], 'code');
    }
    expect(web.code, isNull);
  });

  test('five wrong passwords close it for ten minutes, a restart too',
      () async {
    final page = await loggedIn();
    for (var left = 4; left > 0; left--) {
      expect(await page.login('not the password'),
          {'t': 'no', 'why': 'password', 'left': left});
    }
    expect((await page.login('not the password'))['why'], 'wait');
    expect(web.closedUntil, now.add(const Duration(minutes: 10)));
    web.dispose();
    web = make();
    final other = WebPage.to(web)
      ..id = page.id
      ..secret = page.secret;
    final wait = await other.login(_password);
    expect(wait['why'], 'wait');
    expect(wait['s'], greaterThan(590));
    now = now.add(const Duration(minutes: 10, seconds: 1));
    expect((await other.login(_password))['ship'], 'Living room');
  });

  test('a right password starts the count again', () async {
    final page = await loggedIn();
    for (var round = 0; round < 3; round++) {
      for (var i = 0; i < 4; i++) {
        expect((await page.login('wrong'))['why'], 'password');
      }
      expect((await page.login(_password))['ship'], 'Living room');
    }
  });

  test('a wrong password doesn\'t use the code up', () async {
    await web.setPassword(_password);
    await web.newCode();
    final page = WebPage.to(web);
    final code = web.code;
    expect((await page.login('wrong', code: code))['why'], 'password');
    expect((await page.login(_password, code: code))['ship'], 'Living room');
    expect((await WebPage.to(web).login(_password, code: code))['why'], 'code');
  });

  test('two browsers with one code: the second one is refused', () async {
    await web.setPassword(_password);
    await web.newCode();
    final code = web.code;
    // Both are past the first step before either gives the password.
    final both = await Future.wait([
      WebPage.to(web).login(_password, code: code),
      WebPage.to(web).login(_password, code: code),
    ]);
    expect(both.where((a) => a['ship'] == 'Living room'), hasLength(1));
    expect(web.browsers, hasLength(1));
  });

  test('a message played back, out of order or changed is refused', () async {
    final page = await loggedIn();
    final seal = webB64(await page.session!
        .seal({'m': 'one', 'p': const {}}, WebWay.toHost, 1));
    final first = {'t': 'x', 's': page.session!.sid, 'n': 1, 'b': seal};
    expect((await page.raw(first))['t'], 'x');
    expect((await page.raw(first))['why'], 'bad');
    expect((await page.raw({...first, 'n': 2}))['why'], 'bad');
    expect((await page.raw({...first, 's': 'x'}))['why'], 'session');
    expect((await page.raw('nonsense'))['why'], 'bad');
    expect((await page.raw({'t': 'nope'}))['why'], 'bad');
    expect(handler.asked, ['one {}']);
    page.number = 1;
    expect(await page.ask('two'), {'did': 'two'});
  });

  test('one request at a time, in order; a failing one says so', () async {
    final page = await loggedIn();
    handler.hold = Completer();
    final a = page.ask('a'), b = page.ask('b');
    await pumpEventQueue();
    expect(handler.asked, ['a {}']);
    handler.hold!.complete();
    expect(await a, {'did': 'a'});
    expect(await b, {'did': 'b'});
    expect(await page.ask('boom'), {'error': 'failed'});
    expect(await page.ask('c'), {'did': 'c'});
  });

  test(
      'logged out: by the page, after half an hour, by Remove, by a new '
      'password', () async {
    var page = await loggedIn();
    expect(await page.ask('logout'), {'ok': true});
    expect((await page.ask('overview'))['why'], 'session');
    expect(web.inUse, isFalse);

    await page.login(_password);
    now = now.add(const Duration(minutes: 29));
    expect(await page.ask('overview'), {'did': 'overview'});
    now = now.add(const Duration(minutes: 30));
    expect((await page.ask('overview'))['why'], 'session');

    await page.login(_password);
    await web.setPassword('another password');
    expect((await page.ask('overview'))['why'], 'session');
    expect((await page.login(_password))['why'], 'password');
    // The browsers let in stay: they need the new password only.
    expect((await page.login('another password'))['ship'], 'Living room');

    await web.removeBrowser(page.id!);
    expect((await page.ask('overview'))['why'], 'session');
    expect((await page.login('another password'))['why'], 'browser');
    expect(web.browsers, isEmpty);
  });

  test('a login begun with the old password ends with it', () async {
    final page = await loggedIn();
    final again = WebPage.to(web)
      ..id = page.id
      ..secret = page.secret;
    // Changed while the first step is worked out ...
    final slow = again.login(_password);
    await web.setPassword('another password');
    expect((await slow)['why'], 'session');
    // ... and the new one lets the same browser in.
    expect((await again.login('another password'))['ship'], 'Living room');
  });

  test('a parental PIN set later: no page until it is given here', () async {
    final page = await loggedIn();
    final pin = ParentalPin(storage);
    await pin.setPin('1234');
    expect(web.pinOwed, isTrue);
    expect((await page.ask('overview'))['why'], 'pin');
    expect((await WebPage.to(web).login(_password, code: '1'))['why'], 'pin');
    expect(await web.newCode(), isFalse);
    // A restart doesn't open it.
    web.dispose();
    web = make();
    expect(web.pinOwed, isTrue);
    await web.pinGiven();
    web.dispose();
    web = make();
    expect(web.pinOwed, isFalse);
    final again = WebPage.to(web)
      ..id = page.id
      ..secret = page.secret;
    expect((await again.login(_password))['ship'], 'Living room');
    // Another PIN: asked again. None: nothing to ask.
    await pin.setPin('9876');
    expect(web.pinOwed, isTrue);
    await pin.clearPin();
    expect(web.pinOwed, isFalse);
  });

  test('ten browsers at most: the one unused the longest goes', () async {
    final pages = <WebPage>[];
    for (var i = 0; i < 11; i++) {
      now = now.add(const Duration(minutes: 1));
      pages.add(await loggedIn());
    }
    expect(web.browsers, hasLength(10));
    expect((await pages.first.login(_password))['why'], 'browser');
    expect((await pages[1].login(_password))['ship'], 'Living room');
  });

  test('questions from the relay are answered once; it comes back by itself',
      () async {
    final page = await loggedIn();
    final relay = relays.last;
    const n = 1;
    final m = jsonEncode({
      't': 'x',
      's': page.session!.sid,
      'n': n,
      'b': webB64(await page.session!
          .seal({'m': 'overview', 'p': const {}}, WebWay.toHost, n)),
    });
    relay.questions
      ..add((id: 'q1', message: m))
      ..add((id: 'q1', message: m));
    for (var i = 0; i < 50 && relay.answers.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(handler.asked, hasLength(1));
    final got = jsonDecode(relay.answers['q1']!) as Map;
    expect(await page.session!.open(webUnB64(got['b']), WebWay.toPage, n),
        {'did': 'overview'});

    // Our server away for a moment.
    relay.down = true;
    relay.questions.add((id: 'q2', message: '{}'));
    for (var i = 0; i < 200 && !web.trouble; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(web.trouble, isTrue);
    expect(await web.newCode(), isFalse);
    relay.down = false;
    relay.questions.add((id: 'q3', message: '{}'));
    for (var i = 0; i < 200 && web.trouble; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(web.trouble, isFalse);
  });

  test('a damaged save counts as none', () async {
    await storage.setWebManage('{"p":');
    web.dispose();
    web = make();
    expect(web.hasPassword, isFalse);
    expect(relays, isEmpty);
  });

  test('the address on the TV has no scheme to type', () {
    expect(WebRelay.address, 'pair.vespertv.app/manage');
  });
}
