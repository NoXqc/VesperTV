// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/screens/player_screen.dart';
import 'package:nox_iptv/widgets/native_video_hole.dart';

/// The glide between the guide's preview and full screen
/// ([PlayerGlideRoute], 2026-12-26): the picture alone moves, from the first
/// frame, in small steps; the player page is built once it is there.
void main() {
  const preview = Rect.fromLTWH(20, 60, 160, 90);
  const frame = Duration(milliseconds: 16);
  late GlobalKey<NavigatorState> navigator;
  late List<Rect> sent;
  var pages = 0;

  setUp(() {
    navigator = GlobalKey<NavigatorState>();
    pages = 0;
    sent = [];
    NativeVideoSurface.active = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('vespertv/native_surface'), (call) async {
      if (call.method == 'setRect') {
        final a = call.arguments as Map;
        sent.add(Rect.fromLTWH(
            (a['left'] as int).toDouble(),
            (a['top'] as int).toDouble(),
            (a['width'] as int).toDouble(),
            (a['height'] as int).toDouble()));
      }
      return <String, Object?>{};
    });
  });
  tearDown(() => NativeVideoSurface.active = false);

  Widget page({FocusOnKeyEventCallback? onKey}) => Builder(builder: (_) {
        pages++;
        return Focus(
          autofocus: true,
          onKeyEvent: onKey,
          child: const ColoredBox(
              color: Colors.black, child: NativeVideoHole(playerId: 7)),
        );
      });

  Future<PlayerGlideRoute<void>> open(WidgetTester tester,
      {FocusOnKeyEventCallback? onKey}) async {
    tester.view.physicalSize = const Size(960, 540);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      navigatorKey: navigator,
      home: Stack(children: [
        Positioned.fromRect(
            rect: preview, child: const NativeVideoHole(playerId: 7)),
      ]),
    ));
    await tester.pumpAndSettle();
    sent.clear();
    final route = PlayerGlideRoute<void>(
      from: preview,
      picture: const ColoredBox(
          key: Key('picture'),
          color: Colors.black,
          child: NativeVideoHole(playerId: 7)),
      builder: (_) => page(onKey: onKey),
    );
    navigator.currentState!.push(route);
    return route;
  }

  Rect picture(WidgetTester tester) =>
      tester.getRect(find.byKey(const Key('picture')));

  testWidgets('moves from the first frame, in small steps; the page comes last',
      (tester) async {
    final route = await open(tester);
    await tester.pump();
    // On screen at once, on the preview (Flutter hides a new page's first
    // frame).
    expect(find.byKey(const Key('picture')), findsOneWidget);
    expect(picture(tester).width, moreOrLessEquals(preview.width, epsilon: 40));
    final widths = [picture(tester).width];
    var frames = 0;
    while (find.byKey(const Key('picture')).evaluate().isNotEmpty) {
      expect(pages, 0, reason: 'nothing heavy while the picture moves');
      await tester.pump(frame);
      if (++frames > 60) fail('the page never came');
      if (find.byKey(const Key('picture')).evaluate().isNotEmpty) {
        widths.add(picture(tester).width);
      }
    }
    expect(widths.last, 960);
    for (var i = 1; i < widths.length; i++) {
      expect(widths[i] - widths[i - 1], inInclusiveRange(0, 800 * 0.11));
    }
    // 400 ms, and the frames the native surface needs to catch up.
    expect(frames * 16, inInclusiveRange(400, 520));
    expect(sent.last, const Rect.fromLTWH(0, 0, 960, 540),
        reason: 'the video is full screen before the page is built');
    expect(pages, 1);
    expect(route.glided.isCompleted, isTrue);
    await tester.pump();
    expect(route.animation!.isCompleted, isTrue,
        reason: 'the guide is not painted beneath the page');
    await tester.pumpAndSettle();
    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    expect(sent.last, preview);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a key pressed while the picture moves reaches the page',
      (tester) async {
    final keys = <LogicalKeyboardKey>[];
    await open(tester, onKey: (_, e) {
      if (e is KeyDownEvent) keys.add(e.logicalKey);
      return KeyEventResult.handled;
    });
    await tester.pump();
    await tester.pump(frame * 4);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    expect(keys, isEmpty);
    await tester.pumpAndSettle();
    expect(keys, [LogicalKeyboardKey.arrowUp]);
    // Once.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(keys, [LogicalKeyboardKey.arrowUp, LogicalKeyboardKey.arrowDown]);
  });

  testWidgets('Back while the picture moves goes back without the page',
      (tester) async {
    await open(tester);
    await tester.pump();
    for (var i = 0; i < 10; i++) {
      await tester.pump(frame);
    }
    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    expect(pages, 0);
    expect(find.byKey(const Key('picture')), findsNothing);
    expect(sent.last, preview);
    expect(NativeVideoSurface.gliding, isNull);
    // The Send log's frame times come 1.5 s after Back.
    await tester.pump(const Duration(seconds: 2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('the launch opens the page itself, already full screen',
      (tester) async {
    tester.view.physicalSize = const Size(960, 540);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
        MaterialApp(navigatorKey: navigator, home: const SizedBox()));
    final route = PlayerGlideRoute<void>(
        instant: true,
        from: const Rect.fromLTWH(0, 0, 960, 540),
        builder: (_) => page());
    navigator.currentState!.push(route);
    await tester.pump();
    expect(pages, 1);
    expect(route.glided.isCompleted, isTrue);
    expect(find.byType(NativeVideoHole), findsOneWidget);
    await tester.pumpAndSettle();
  });
}
