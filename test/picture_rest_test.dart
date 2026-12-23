// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/picture_rest.dart';
import 'package:nox_iptv/widgets/native_video_hole.dart';

/// The page over the guide, as Sports Trak covers and uncovers.
class _Page extends StatefulWidget {
  const _Page(this.rest, this.target, {this.child});
  final PictureRest rest;
  final PictureRestTarget? Function() target;
  final Widget? child;

  @override
  State<_Page> createState() => _PageState();
}

class _PageState extends State<_Page> {
  @override
  void initState() {
    super.initState();
    widget.rest.cover(this, widget.target);
  }

  @override
  void dispose() {
    widget.rest.uncover(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      Scaffold(body: widget.child ?? const Text('Sports Trak'));
}

void main() {
  late List<String> asked;
  late GlobalKey<NavigatorState> navigator;
  late PictureRest rest;
  late PictureRestTarget? target;
  late bool native; // what the native player answers
  late bool resting;
  late int frames;
  late bool comesBack;
  late bool playing;
  late List<String> log;
  DebugPrintCallback? realPrint;

  void printAgain() {
    if (realPrint case final p?) debugPrint = p;
    realPrint = null;
  }

  setUp(() {
    asked = [];
    log = [];
    navigator = GlobalKey<NavigatorState>();
    rest = PictureRest();
    target = (playerId: 7, key: 'espn4k', steady: true);
    native = true;
    resting = false;
    frames = 100;
    comesBack = true;
    playing = true;
    NativeVideoSurface.active = true;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
        const MethodChannel('vespertv/native_surface'),
        (call) async => <String, Object?>{});
    messenger.setMockMethodCallHandler(const MethodChannel('vespertv/stats'),
        (call) async {
      final id = (call.arguments as Map)['playerId'];
      if (call.method == 'setPictureRest') {
        final on = (call.arguments as Map)['on'] == true;
        asked.add('$id ${on ? 'rest' : 'wake'}');
        resting = on && native;
        return resting;
      }
      if (!resting && comesBack) frames += 5;
      return {
        'rendered': frames,
        'resting': resting,
        'isPlaying': playing,
        'restReleaseMs': 80,
        'decoderStartMs': 60,
        'underruns': 0,
      };
    });
  });
  tearDown(() {
    NativeVideoSurface.active = false;
    printAgain();
  });

  Widget hole(int id) => Center(
      child: SizedBox(
          width: 240, height: 135, child: NativeVideoHole(playerId: id)));

  Future<void> guide(WidgetTester tester) async {
    realPrint = debugPrint;
    debugPrint = (m, {wrapWidth}) => log.add(m ?? '');
    await tester.pumpWidget(
        MaterialApp(navigatorKey: navigator, home: Scaffold(body: hole(7))));
    await tester.pump();
  }

  Future<void> open(WidgetTester tester, {Widget? child}) async {
    navigator.currentState!.push(MaterialPageRoute<void>(
        builder: (_) => _Page(rest, () => target, child: child)));
    await tester.pumpAndSettle();
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 7));
    printAgain();
    expect(tester.takeException(), isNull);
  }

  testWidgets(
      'rests a second after the page covered the picture, wakes at '
      'the first frame of the way back', (tester) async {
    await guide(tester);
    await open(tester);
    expect(asked, isEmpty);
    await tester.pump(const Duration(milliseconds: 1100));
    expect(asked, ['7 rest']);
    // Stays so: nothing is asked again.
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(asked, ['7 rest']);
    navigator.currentState!.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    expect(asked, ['7 rest', '7 wake'], reason: 'before the page has left');
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 200));
    expect(log.where((l) => l.startsWith('PictureRest: on, decoder')),
        hasLength(1));
    expect(
        log.where((l) => l.startsWith('PictureRest: off (on screen), '
            'picture back after')),
        hasLength(1));
    await close(tester);
    expect(asked, hasLength(2));
  });

  testWidgets('a quick look at the page keeps the picture', (tester) async {
    await guide(tester);
    await open(tester);
    await tester.pump(const Duration(milliseconds: 600));
    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 3));
    expect(asked, isEmpty);
    await close(tester);
  });

  testWidgets('a preview inside the page wakes it, closing it rests again',
      (tester) async {
    final preview = ValueNotifier(false);
    addTearDown(preview.dispose);
    await guide(tester);
    await open(tester,
        child: ValueListenableBuilder<bool>(
            valueListenable: preview,
            builder: (_, on, __) => on ? hole(7) : const Text('games')));
    await tester.pump(const Duration(milliseconds: 1100));
    expect(asked, ['7 rest']);
    preview.value = true;
    await tester.pump();
    expect(asked, ['7 rest', '7 wake']);
    await tester.pump(const Duration(seconds: 5));
    expect(asked, hasLength(2));
    preview.value = false;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1100));
    expect(asked, ['7 rest', '7 wake', '7 rest']);
    await close(tester);
  });

  testWidgets(
      'a channel that just started, waits for data or is no live '
      'channel does not rest', (tester) async {
    target = (playerId: 7, key: 'espn4k', steady: false);
    await guide(tester);
    await open(tester);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(asked, isEmpty);
    target = null;
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(asked, isEmpty);
    target = (playerId: 7, key: 'espn4k', steady: true);
    await tester.pump(const Duration(seconds: 1));
    expect(asked, isEmpty, reason: 'seen for the first time');
    await tester.pump(const Duration(seconds: 1));
    expect(asked, ['7 rest']);
    // A wait for data doesn't end the rest.
    target = (playerId: 7, key: 'espn4k', steady: false);
    await tester.pump(const Duration(seconds: 1));
    expect(asked, ['7 rest']);
    await close(tester);
  });

  testWidgets('another channel while it rests starts over', (tester) async {
    await guide(tester);
    await open(tester);
    await tester.pump(const Duration(milliseconds: 1100));
    target = (playerId: 7, key: 'tsn', steady: false);
    await tester.pump(const Duration(seconds: 1));
    expect(asked, ['7 rest', '7 wake']);
    target = (playerId: 7, key: 'tsn', steady: true);
    await tester.pump(const Duration(seconds: 1));
    expect(asked, ['7 rest', '7 wake', '7 rest']);
    await close(tester);
  });

  testWidgets('the picture in the PiP window plays on', (tester) async {
    await guide(tester);
    NativeVideoSurface.floatAway(7);
    addTearDown(() => NativeVideoSurface.floatBack(7));
    await open(tester);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(asked, isEmpty);
    await close(tester);
  });

  testWidgets('handed to Multiview: awake first', (tester) async {
    await guide(tester);
    await open(tester);
    await tester.pump(const Duration(milliseconds: 1100));
    rest.wake('handed over');
    expect(rest.resting, isFalse);
    await tester.pump();
    expect(asked, ['7 rest', '7 wake']);
    target = null;
    await close(tester);
    expect(asked, hasLength(2));
  });

  testWidgets('a player that cannot rest is asked once', (tester) async {
    native = false;
    await guide(tester);
    await open(tester);
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(asked, ['7 rest']);
    expect(rest.resting, isFalse);
    await close(tester);
    expect(asked, ['7 rest']);
  });

  testWidgets('no picture after the rest: no more rests this run',
      (tester) async {
    await guide(tester);
    await open(tester);
    await tester.pump(const Duration(milliseconds: 1100));
    comesBack = false;
    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    for (var i = 0; i < 70; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(
        log.where((l) => l.contains('no more rests this run')), hasLength(1));
    await open(tester);
    await tester.pump(const Duration(seconds: 3));
    expect(asked, ['7 rest', '7 wake']);
    await close(tester);
  });

  testWidgets('paused on the way back: not taken for a failure',
      (tester) async {
    await guide(tester);
    await open(tester);
    await tester.pump(const Duration(milliseconds: 1100));
    comesBack = false;
    playing = false;
    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 7));
    expect(log.where((l) => l.contains('no more rests')), isEmpty);
    await close(tester);
  });

  testWidgets('off without the native video surface', (tester) async {
    NativeVideoSurface.active = false;
    await tester.pumpWidget(MaterialApp(home: _Page(rest, () => target)));
    await tester.pump(const Duration(seconds: 3));
    expect(asked, isEmpty);
    await close(tester);
  });
}
