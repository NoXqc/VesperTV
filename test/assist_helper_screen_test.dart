import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/screens/remote_assist/assist_helper_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/remote_assist/assist_crypto.dart';
import 'package:nox_iptv/services/remote_assist/assist_helper.dart';
import 'package:nox_iptv/services/remote_assist/assist_relay.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Settings > Help > Remote assistance > Help someone (dev-notes/remote-assist.md): the helper's
/// screen on a fake relay that plays Mom's box.
const _sid = '0123456789abcdef0123456789abcdef';
const _code = '123456';

// 1x1 PNG.
final _png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==');

class FakeRelay extends AssistRelay {
  AssistSeal? seal;
  final sent = <Map<String, Object?>>[];
  bool ended = false;
  final _messages = <Uint8List>[];
  Completer<void>? _messageWait;
  final _frames = <Uint8List>[];
  Completer<void>? _frameWait;
  int _frameSeq = 0;

  @override
  Future<AssistJoined> join(String code, List<int> publicKey) async {
    if (code != _code) throw AssistRelayException(AssistRelayProblem.noCode);
    final host = await AssistKeys.generate();
    seal = await host.shared(_sid, publicKey);
    return AssistJoined(_sid, 'token', host.publicKey);
  }

  /// Mom's box says something.
  Future<void> push(Map<String, Object?> msg) async {
    _messages.add(await seal!.sealJson(msg, AssistDirection.hostToHelper));
    _messageWait?.complete();
    _messageWait = null;
  }

  Future<void> pushFrame({String? playing}) async {
    _frames.add(await seal!.sealJson(
        {'w': 960, 'h': 540, 'jpg': base64Encode(_png), 'playing': playing},
        AssistDirection.hostToHelper));
    _frameWait?.complete();
    _frameWait = null;
  }

  @override
  Future<AssistPollResult> poll(String sid, String token, int after) async {
    while (_messages.length <= after) {
      await (_messageWait ??= Completer<void>()).future;
    }
    return AssistPollResult(
        next: _messages.length,
        messages: _messages.sublist(after),
        peer: true,
        ended: false);
  }

  @override
  Future<AssistFrame?> frame(String sid, String token, int after) async {
    while (_frames.length <= after) {
      await (_frameWait ??= Completer<void>()).future;
    }
    _frameSeq = _frames.length;
    return AssistFrame(_frameSeq, _frames.last);
  }

  @override
  Future<void> send(String sid, String token, Uint8List sealed) async {
    final msg = await seal!.openJson(sealed, AssistDirection.helperToHost);
    if (msg != null) sent.add(msg);
  }

  @override
  Future<void> end(String sid, String token) async => ended = true;

  List<Map<String, Object?>> get keys => [
        for (final m in sent)
          if (m['t'] == 'key') m
      ];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeRelay relay;

  Future<void> open(WidgetTester tester,
      {required bool remote, Size? size}) async {
    relay = FakeRelay();
    tester.view.physicalSize =
        size ?? (remote ? const Size(960, 540) : const Size(420, 900));
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService();
    await storage.init();
    final prefs = AppPreferences(storage);
    await prefs.init();
    await tester.pumpWidget(MultiProvider(
      providers: [
        Provider.value(value: storage),
        ChangeNotifierProvider.value(value: prefs),
      ],
      child: MaterialApp(
        home: AssistHelperScreen(
          newSession: () => AssistHelperSession(relay: relay),
          myName: "Dom's phone",
          remote: remote,
        ),
      ),
    ));
    await tester.pumpAndSettle();
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  /// Phone: type the code, Connect.
  Future<void> joinOnPhone(WidgetTester tester, [String code = _code]) async {
    await tester.enterText(find.byKey(const ValueKey('assistCodeField')), code);
    await tester.pump();
    await tester.tap(find.text('Connect'));
    await settle(tester);
  }

  /// TV: the code on the keypad, then OK.
  Future<void> joinOnTv(WidgetTester tester) async {
    for (final d in _code.split('')) {
      await tester.tap(find.text(d));
      await tester.pump();
    }
    await tester.tap(find.byIcon(Icons.check));
    await settle(tester);
  }

  Future<void> accept(WidgetTester tester) async {
    await relay.push({'t': 'hello', 'name': 'Living room box'});
    await settle(tester);
    await relay.pushFrame(playing: 'CBC Montréal');
    await settle(tester);
  }

  testWidgets('phone: the code joins and shows the check number',
      (tester) async {
    await open(tester, remote: false);
    await joinOnPhone(tester);
    expect(find.byKey(const ValueKey('assistCheckNumber')), findsOneWidget);
    expect(find.text(relay.seal!.checkNumber), findsOneWidget);
    expect(find.text('Waiting for them to press OK…'), findsOneWidget);
    expect(relay.sent.first, {'t': 'hi', 'name': "Dom's phone"});
  });

  testWidgets('phone: once she says yes, her screen and the pad work',
      (tester) async {
    await open(tester, remote: false);
    await joinOnPhone(tester);
    await accept(tester);
    expect(find.byKey(const ValueKey('assistFrame')), findsOneWidget);
    expect(find.textContaining('Playing: CBC Montréal'), findsOneWidget);
    expect(find.textContaining('Helping Living room box'), findsOneWidget);
    await tester.tap(find.byTooltip('Up'));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('assistOk')));
    await settle(tester);
    expect(relay.keys.map((k) => k['code']), [19, 23]);
  });

  testWidgets('phone: Send their log shows the log code', (tester) async {
    await open(tester, remote: false);
    await joinOnPhone(tester);
    await accept(tester);
    await tester.ensureVisible(find.text('Send their log'));
    await tester.tap(find.text('Send their log'));
    await settle(tester);
    final action = relay.sent.firstWhere((m) => m['t'] == 'action');
    expect(action['a'], AssistActions.sendLog);
    await relay.push(
        {'t': 'result', 'id': action['id'], 'ok': true, 'text': 'LOG-ABC123'});
    await settle(tester);
    expect(find.text('Their log was sent: LOG-ABC123'), findsOneWidget);
  });

  testWidgets('TV: the remote presses her buttons, a long OK is a hold',
      (tester) async {
    var now = DateTime(2026, 12, 9, 20);
    AssistHelperScreen.debugNow = () => now;
    addTearDown(() => AssistHelperScreen.debugNow = DateTime.now);
    await open(tester, remote: true);
    await joinOnTv(tester);
    expect(find.text(relay.seal!.checkNumber), findsOneWidget);
    await accept(tester);
    expect(find.byKey(const ValueKey('assistFrame')), findsOneWidget);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
    await settle(tester);
    expect(relay.keys.last, {'t': 'key', 'code': 20, 'hold': 0});

    await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
    now = now.add(const Duration(milliseconds: 900));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    expect(relay.keys.last, {'t': 'key', 'code': 23, 'hold': 900});

    // A short Back (Esc here) goes to her box.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.escape);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(relay.keys.last['code'], AssistKeyCodes.back);
  });

  testWidgets('TV: holding Back opens the panel and is not sent',
      (tester) async {
    await open(tester, remote: true);
    await joinOnTv(tester);
    await accept(tester);
    final before = relay.keys.length;
    await tester.sendKeyDownEvent(LogicalKeyboardKey.escape);
    await tester.pump(const Duration(milliseconds: 1600));
    await tester.pumpAndSettle();
    expect(find.text('Back to helping'), findsOneWidget);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    // The release didn't close the panel, and nothing went to her box.
    expect(find.text('Back to helping'), findsOneWidget);
    expect(relay.keys.length, before);

    await tester.tap(find.text('Reload their channel'));
    await settle(tester);
    expect(relay.sent.last['a'], AssistActions.reloadChannel);
  });

  testWidgets('she says no: plain words', (tester) async {
    await open(tester, remote: false);
    await joinOnPhone(tester);
    await relay.push({'t': 'denied'});
    await settle(tester);
    expect(find.text('They said no.'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
  });

  testWidgets('she ends it: plain words', (tester) async {
    await open(tester, remote: false);
    await joinOnPhone(tester);
    await accept(tester);
    await relay.push({'t': 'bye'});
    await settle(tester);
    expect(find.text('They ended remote assistance.'), findsOneWidget);
  });

  testWidgets('a wrong code says so, Try again starts over', (tester) async {
    await open(tester, remote: false);
    await joinOnPhone(tester, '999999');
    expect(
        find.text(
            "That code isn't open. Check it with them, or ask them for a new one."),
        findsOneWidget);
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('assistCodeField')), findsOneWidget);
    await joinOnPhone(tester);
    expect(find.text(relay.seal!.checkNumber), findsOneWidget);
  });

  // Owner's phone (Xiaomi 17 Pro Max, 1248): "O / K" wrapped on the pad,
  // dead black above and below the picture; landscape not tried yet.
  group('phone sizes', () {
    final pad = [
      'Up',
      'Down',
      'Left',
      'Right',
      'Back',
      'Home',
      'Settings',
      'Play / Pause',
      'Rewind',
      'Channel up',
      'Channel down',
      'Fast forward',
    ];

    void expectAllOnScreen(WidgetTester tester, Size size) {
      final screen = Offset.zero & size;
      for (final t in pad) {
        final r = tester.getRect(find.byTooltip(t));
        expect(screen.contains(r.topLeft) && screen.contains(r.bottomRight),
            isTrue,
            reason: '$t at $r is off a $size screen');
      }
      final ok = tester.getRect(find.byKey(const ValueKey('assistOk')));
      expect(screen.contains(ok.bottomRight), isTrue);
      // "OK" on one line: wider than tall.
      final label = tester.getSize(find.text('OK'));
      expect(label.width, greaterThan(label.height));
      // Nothing to scroll: the pad fits.
      expect(find.byType(Scrollable), findsNothing);
      expect(tester.takeException(), isNull);
    }

    testWidgets('portrait: the picture box is the picture, the pad fits',
        (tester) async {
      const size = Size(412, 915);
      await open(tester, remote: false, size: size);
      await joinOnPhone(tester);
      await accept(tester);
      final pic = tester.getRect(find.byKey(const ValueKey('assistFrame')));
      // 16:9 across the width: no dead black above / below it.
      expect(pic.height, closeTo(size.width * 9 / 16, 2));
      expectAllOnScreen(tester, size);
      for (final t in ['Type text', 'Send their log', 'Leave']) {
        expect(find.text(t), findsOneWidget);
      }
    });

    testWidgets('portrait with a big font: still fits', (tester) async {
      const size = Size(412, 915);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await open(tester, remote: false, size: size);
      await joinOnPhone(tester);
      await accept(tester);
      expectAllOnScreen(tester, size);
    });

    for (final size in const [Size(915, 412), Size(844, 390)]) {
      testWidgets(
          'landscape ${size.width.toInt()}x${size.height.toInt()}: '
          'picture fills the height, the pad at the side', (tester) async {
        await open(tester, remote: false, size: size);
        await joinOnPhone(tester);
        await accept(tester);
        expectAllOnScreen(tester, size);
        for (final t in ['Type text', 'Send their log', 'Leave']) {
          expect(find.byTooltip(t), findsOneWidget);
        }
        final pic = tester.getRect(find.byKey(const ValueKey('assistFrame')));
        expect(pic.width, greaterThan(size.width * 0.6));
      });
    }

    testWidgets('Full screen turns the phone on its side, and back',
        (tester) async {
      final asked = <Object?>[];
      tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'SystemChrome.setPreferredOrientations') {
          asked.add(call.arguments);
        }
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null));
      await open(tester, remote: false, size: const Size(412, 915));
      await joinOnPhone(tester);
      await accept(tester);
      await tester.tap(find.byTooltip('Full screen'));
      await tester.pump();
      expect(asked.last, [
        'DeviceOrientation.landscapeLeft',
        'DeviceOrientation.landscapeRight'
      ]);
      // The phone turns.
      tester.view.physicalSize = const Size(915, 412);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Exit full screen'));
      await tester.pump();
      expect(asked.last, isEmpty);
    });
  });
}
