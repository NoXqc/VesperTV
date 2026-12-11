import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/remote_assist/assist_crypto.dart';
import 'package:nox_iptv/services/remote_assist/assist_host.dart';
import 'package:nox_iptv/services/remote_assist/assist_relay.dart';

const _sid = '00112233445566778899aabbccddeeff';

/// A relay in memory: the test plays the helper through [helperSend].
class FakeRelay extends AssistRelay {
  FakeRelay() : super(base: 'http://unused');

  Uint8List? hostPk;
  final toHost = <Uint8List>[];
  final toHelper = <Uint8List>[];
  Uint8List? helperPk;
  bool ended = false;
  Completer<void> _wake = Completer<void>();

  void _notify() {
    if (!_wake.isCompleted) _wake.complete();
  }

  void helperJoins(Uint8List pk) {
    helperPk = pk;
    toHost.add(Uint8List(0));
    _notify();
  }

  void helperSend(Uint8List sealed) {
    toHost.add(sealed);
    _notify();
  }

  @override
  Future<AssistOpened> open(List<int> publicKey) async {
    hostPk = Uint8List.fromList(publicKey);
    return AssistOpened('123456', _sid, 'tok');
  }

  @override
  Future<AssistPollResult> poll(String sid, String token, int after) async {
    while (toHost.length <= after && !ended) {
      _wake = Completer<void>();
      await _wake.future;
    }
    return AssistPollResult(
      next: toHost.length,
      messages: toHost.sublist(after),
      peer: helperPk != null,
      ended: ended,
      peerPublicKey: helperPk,
    );
  }

  /// A send that never answers (a dead network), once set.
  Completer<void>? stallSends;

  @override
  Future<void> send(String sid, String token, Uint8List sealed) async {
    if (stallSends != null) await stallSends!.future;
    _sent(sealed);
  }

  void _sent(Uint8List sealed) => toHelper.add(sealed);

  @override
  Future<bool> postFrame(String sid, String token, Uint8List sealed) async =>
      true;

  @override
  Future<void> end(String sid, String token) async {
    ended = true;
    _notify();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final injected = <Map<Object?, Object?>>[];
  final pointer = <(String, Map<Object?, Object?>)>[];

  setUp(() {
    injected.clear();
    pointer.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('vespertv/assist'),
            (call) async {
      if (call.method == 'key') {
        injected.add(call.arguments as Map<Object?, Object?>);
      }
      if (call.method == 'tap' || call.method == 'scroll') {
        pointer.add((call.method, call.arguments as Map<Object?, Object?>));
      }
      return null;
    });
  });

  Future<(AssistHost, FakeRelay, AssistSeal, List<String>)> connected(
      WidgetTester tester) async {
    final relay = FakeRelay();
    final calls = <String>[];
    final host = AssistHost.forTest(relay: relay)
      ..hooks = AssistHostHooks(
        runRemoteAction: (a) async => calls.add(a),
        playing: () => 'CBC Montréal',
        reloadChannel: () async => calls.add('reload'),
        collectLog: () async => 'log',
      );
    await tester.runAsync(host.start);
    expect(host.state, AssistHostState.waiting);
    expect(host.code, '123456');

    final helperKeys = await tester.runAsync(AssistKeys.generate);
    final seal =
        (await tester.runAsync(() => helperKeys!.shared(_sid, relay.hostPk!)))!;
    relay.helperJoins(helperKeys!.publicKey);
    relay.helperSend((await tester.runAsync(() => seal.sealJson(
        {'t': 'hi', 'name': "Dom's phone"}, AssistDirection.helperToHost)))!);
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)));
    expect(host.state, AssistHostState.asking);
    expect(host.helperName, "Dom's phone");
    expect(host.checkNumber, seal.checkNumber);
    return (host, relay, seal, calls);
  }

  testWidgets('join -> ask -> yes sends hello; presses and actions go through',
      (tester) async {
    final (host, relay, seal, calls) = await connected(tester);
    await tester.runAsync(host.accept);
    expect(host.state, AssistHostState.active);
    final hello = await tester.runAsync(() =>
        seal.openJson(relay.toHelper.first, AssistDirection.hostToHelper));
    expect(hello!['t'], 'hello');
    expect(hello['check'], seal.checkNumber);

    Future<void> helper(Map<String, Object?> m) async {
      relay.helperSend((await tester
          .runAsync(() => seal.sealJson(m, AssistDirection.helperToHost)))!);
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 150)));
    }

    await helper({'t': 'key', 'code': AssistKeyCodes.down, 'hold': 0});
    await helper({'t': 'key', 'code': AssistKeyCodes.center, 'hold': 900});
    await helper({'t': 'key', 'code': 26, 'hold': 0}); // power: refused
    expect(injected, [
      {'code': 20, 'hold': 0},
      {'code': 23, 'hold': 900},
    ]);
    await helper({'t': 'key', 'code': AssistKeyCodes.home, 'hold': 0});
    await helper({'t': 'action', 'id': 5, 'a': AssistActions.reloadChannel});
    expect(calls, ['home', 'reload']);
    await helper({'t': 'key', 'code': AssistKeyCodes.guide, 'hold': 0});
    await helper({'t': 'key', 'code': AssistKeyCodes.playPause, 'hold': 0});
    await helper({'t': 'key', 'code': AssistKeyCodes.menu, 'hold': 0});
    // Guide / media keys are VesperTV's own actions, never injected.
    expect(calls, ['home', 'reload', 'guide', 'play_pause', 'settings']);
    expect(injected.length, 2);
    final result = await tester.runAsync(
        () => seal.openJson(relay.toHelper.last, AssistDirection.hostToHelper));
    expect(result, {'t': 'result', 'id': 5, 'ok': true, 'text': null});

    await helper({'t': 'bye'});
    expect(host.state, AssistHostState.ended);
    expect(host.endReason, AssistHostEnd.helperLeft);
    // ended: presses no longer go through
    injected.clear();
    await helper({'t': 'key', 'code': AssistKeyCodes.down, 'hold': 0});
    expect(injected, isEmpty);
  });

  testWidgets('clicks and the wheel go through once she said yes',
      (tester) async {
    final (host, relay, seal, _) = await connected(tester);
    Future<void> helper(Map<String, Object?> m) async {
      relay.helperSend((await tester
          .runAsync(() => seal.sealJson(m, AssistDirection.helperToHost)))!);
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 150)));
    }

    await helper({'t': 'tap', 'x': 0.5, 'y': 0.5, 'hold': 0});
    expect(pointer, isEmpty, reason: 'not before she says yes');
    await tester.runAsync(host.accept);

    await helper({'t': 'tap', 'x': 0.25, 'y': 1, 'hold': 0});
    await helper({'t': 'tap', 'x': 0, 'y': 0.5, 'hold': 99999});
    await helper({'t': 'scroll', 'x': 0.5, 'y': 0.5, 'dy': -2});
    await helper({'t': 'scroll', 'x': 0.5, 'y': 0.5, 'dy': 500});
    // Off the picture, nothing to turn, or not a number: ignored.
    await helper({'t': 'tap', 'x': 1.5, 'y': 0.5, 'hold': 0});
    await helper({'t': 'tap', 'x': '0.5', 'y': 0.5});
    await helper({'t': 'scroll', 'x': 0.5, 'y': 0.5, 'dy': 0});
    await helper({'t': 'scroll', 'x': 0.5, 'y': -0.1, 'dy': 1});
    // A message from a newer helper: ignored, the session goes on.
    await helper({'t': 'drag', 'x': 0.5, 'y': 0.5});
    expect(host.state, AssistHostState.active);
    expect([for (final p in pointer) p.$1], ['tap', 'tap', 'scroll', 'scroll']);
    expect([for (final p in pointer) p.$2], [
      {'x': 0.25, 'y': 1.0, 'hold': 0},
      {'x': 0.0, 'y': 0.5, 'hold': 5000},
      {'x': 0.5, 'y': 0.5, 'dy': -2},
      {'x': 0.5, 'y': 0.5, 'dy': 10},
    ]);

    await tester.runAsync(host.stop);
    pointer.clear();
    await helper({'t': 'tap', 'x': 0.5, 'y': 0.5, 'hold': 0});
    expect(pointer, isEmpty, reason: 'ended');
  });

  testWidgets('a message sealed for the other direction is ignored',
      (tester) async {
    final (host, relay, seal, _) = await connected(tester);
    await tester.runAsync(host.accept);
    relay.helperSend((await tester.runAsync(() => seal.sealJson(
        {'t': 'key', 'code': 20, 'hold': 0}, AssistDirection.hostToHelper)))!);
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 150)));
    expect(injected, isEmpty);
    await tester.runAsync(host.stop);
  });

  testWidgets('no presses before Mom says yes; No ends it', (tester) async {
    final (host, relay, seal, _) = await connected(tester);
    relay.helperSend((await tester.runAsync(() => seal.sealJson(
        {'t': 'key', 'code': 20, 'hold': 0}, AssistDirection.helperToHost)))!);
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 150)));
    expect(injected, isEmpty);
    await tester.runAsync(host.deny);
    expect(host.state, AssistHostState.ended);
    expect(host.endReason, AssistHostEnd.denied);
    final denied = await tester.runAsync(
        () => seal.openJson(relay.toHelper.last, AssistDirection.hostToHelper));
    expect(denied, {'t': 'denied'});
  });

  testWidgets('text goes into the focused field', (tester) async {
    final (host, relay, seal, _) = await connected(tester);
    final controller = TextEditingController(text: 'ab');
    final changes = <String>[];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
          body: TextField(
              controller: controller, autofocus: true, onChanged: changes.add)),
    ));
    await tester.pump();
    await tester.runAsync(host.accept);
    relay.helperSend((await tester.runAsync(() => seal
        .sealJson({'t': 'text', 'v': 'cd'}, AssistDirection.helperToHost)))!);
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 150)));
    await tester.pump();
    expect(controller.text, 'abcd');
    expect(changes, ['abcd']);
    await tester.runAsync(host.stop);
  });

  testWidgets('Yes pressed twice starts helping once', (tester) async {
    final (host, relay, seal, _) = await connected(tester);
    await tester.runAsync(() => Future.wait([host.accept(), host.accept()]));
    expect(host.state, AssistHostState.active);
    var hellos = 0;
    for (final m in relay.toHelper) {
      final msg = await tester
          .runAsync(() => seal.openJson(m, AssistDirection.hostToHelper));
      if (msg!['t'] == 'hello') hellos++;
    }
    expect(hellos, 1);
    await tester.runAsync(host.stop);
  });

  testWidgets('Stop ends at once even when the bye cannot be sent',
      (tester) async {
    final (host, relay, seal, _) = await connected(tester);
    await tester.runAsync(host.accept);
    relay.stallSends = Completer<void>();
    unawaited(host.stop());
    expect(host.state, AssistHostState.ended);
    // a press arriving now goes nowhere
    relay.helperSend((await tester.runAsync(() => seal.sealJson(
        {'t': 'key', 'code': AssistKeyCodes.down, 'hold': 0},
        AssistDirection.helperToHost)))!);
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 150)));
    expect(injected, isEmpty);
    relay.stallSends!.complete();
  });
}
