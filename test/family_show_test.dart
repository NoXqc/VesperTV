// The photos as a screen saver: what ends it, what it lets go of, that no
// key of the one who ends it does anything else, and its memory.
import 'dart:io';
import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/screens/family_photos/family_awake.dart';
import 'package:nox_iptv/screens/family_photos/family_picture.dart';
import 'package:nox_iptv/screens/family_photos/family_show.dart';
import 'package:nox_iptv/services/family_photos/family_album.dart';
import 'package:nox_iptv/services/family_photos/family_photo.dart';
import 'package:nox_iptv/services/screen_saver_state.dart';

import 'family_photos_fakes.dart';

final now = DateTime.now();

void main() {
  late Directory folder;
  late List<bool> screen; // what the TV was told: stay on / let go
  final navigator = GlobalKey<NavigatorState>();
  setUpAll(loadShotFonts);
  setUp(() {
    folder = Directory.systemTemp.createTempSync('family_show');
    screen = [];
    ScreenSaver.ended();
    FamilyAwake.instance = FamilyAwake(
        set: (on) async => screen.add(on),
        isOn: () async => screen.isNotEmpty && screen.last,
        playing: () => false);
  });
  tearDown(() {
    try {
      folder.deleteSync(recursive: true);
    } catch (_) {}
  });

  Future<FamilyAlbum> album(WidgetTester tester,
          {int count = 5, int fresh = 2}) async =>
      (await tester.runAsync(
          () => makeAlbum(folder, count: count, fresh: fresh, now: now)))!;

  final keys = <LogicalKeyboardKey>[];
  Future<void> start(WidgetTester tester, FamilyAlbum a,
      {Size size = const Size(960, 540),
      double text = 1,
      bool still = false,
      Duration? limit,
      List<String>? photos}) async {
    keys.clear();
    await showPage(
        tester,
        Scaffold(
          body: Focus(
            autofocus: true,
            onKeyEvent: (_, e) {
              keys.add(e.logicalKey);
              return KeyEventResult.handled;
            },
            child: const SizedBox.expand(),
          ),
        ),
        size: size,
        text: text,
        still: still,
        navigator: navigator);
    FamilyShow.start(navigator.currentState!,
        album: a, limit: limit, photos: photos);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await settleImages(tester);
  }

  final page = find.byType(FamilyShow);

  /// [seconds] of the show, with the files read as they are asked for.
  Future<void> run(WidgetTester tester, int seconds) async {
    for (var i = 0; i < seconds * 5; i++) {
      await tester.pump(const Duration(milliseconds: 200));
      if (i % 5 == 0) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 12)));
      }
    }
  }

  Future<void> stop(WidgetTester tester) async {
    await tester.tapAt(const Offset(200, 200));
    await tester.pumpAndSettle();
    expect(page, findsNothing);
  }

  testWidgets('as drawn: clock, date, from whom; new ones first',
      (tester) async {
    final a = await album(tester);
    await start(tester, a);
    await tester.pump(FamilyShow.fade);
    expect(page, findsOneWidget);
    expect(ScreenSaver.up, isTrue);
    expect(find.textContaining('From Anna · today'), findsOneWidget);
    await shot(tester, 'show');
    // It never marks a photo as seen: nobody has to be in the room.
    expect(a.freshCount, 2);
    await stop(tester);
    expect(ScreenSaver.up, isFalse);
  });

  testWidgets('the screen is held on while it runs, and let go after',
      (tester) async {
    final a = await album(tester);
    await start(tester, a);
    expect(screen, [true]);
    await stop(tester);
    expect(screen, [true, false]);
  });

  testWidgets('a key ends it and does nothing else', (tester) async {
    final a = await album(tester);
    await start(tester, a);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
    expect(page, findsNothing);
    expect(keys, isEmpty);
    // The next press is the page's again (a remote that sends a held key as
    // many presses does so within 90 ms).
    await tester.pump(const Duration(milliseconds: 120));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    expect(keys, isNotEmpty);
  });

  testWidgets('its keys are nobody else\'s: ScreenSaver.owns', (tester) async {
    final a = await album(tester);
    final others = <bool>[];
    bool other(KeyEvent e) {
      others.add(ScreenSaver.owns(e));
      return false;
    }

    // Asked before the show and after it, whichever comes first.
    HardwareKeyboard.instance.addHandler(other);
    addTearDown(() => HardwareKeyboard.instance.removeHandler(other));
    await start(tester, a);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
    expect(others, [true, true, true]);
    others.clear();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    expect(others, [false, false]);
    await tester.pump(const Duration(milliseconds: 120));
  });

  testWidgets('Back closes the show, not the page under it', (tester) async {
    final a = await album(tester);
    await showPage(tester, const Scaffold(body: Text('home')),
        navigator: navigator);
    navigator.currentState!.push(MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('under'))));
    await tester.pumpAndSettle();
    FamilyShow.start(navigator.currentState!, album: a);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await settleImages(tester);
    expect(page, findsOneWidget);
    // Boxes send the key and Android's own Back.
    await tester.sendKeyEvent(LogicalKeyboardKey.goBack,
        physicalKey: PhysicalKeyboardKey.escape);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(page, findsNothing);
    expect(find.text('under'), findsOneWidget);
    expect(ScreenSaver.up, isFalse);
  });

  testWidgets('a touch, a moved mouse, the app put away, a page over it',
      (tester) async {
    final a = await album(tester);
    await start(tester, a);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(100, 100));
    await mouse.moveTo(const Offset(104, 100));
    await tester.pump(const Duration(milliseconds: 100));
    expect(page, findsOneWidget, reason: 'the table was bumped');
    await mouse.moveTo(const Offset(160, 100));
    await tester.pumpAndSettle();
    expect(page, findsNothing);
    await mouse.removePointer();

    await start(tester, a);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump(const Duration(milliseconds: 100));
    expect(page, findsOneWidget);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(page, findsNothing);

    await start(tester, a);
    navigator.currentState!.push(MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('a call'))));
    await tester.pump();
    await run(tester, 2);
    expect(page, findsNothing);
    expect(find.text('a call'), findsOneWidget);
    expect(screen.last, isFalse);
  });

  testWidgets('a question over it keeps its keys', (tester) async {
    final a = await album(tester);
    await start(tester, a);
    var yes = 0;
    showDialog<void>(
      context: navigator.currentContext!,
      builder: (c) => AlertDialog(actions: [
        TextButton(
            autofocus: true, onPressed: () => yes++, child: const Text('Yes')),
      ]),
    );
    await tester.pump(const Duration(milliseconds: 300));
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(yes, 1);
    await run(tester, 2);
    expect(page, findsNothing);
    expect(find.text('Yes'), findsOneWidget);
  });

  testWidgets('at its limit it goes dark and lets the TV sleep',
      (tester) async {
    final a = await album(tester);
    await start(tester, a, limit: const Duration(seconds: 20));
    await run(tester, 18);
    expect(screen, [true]);
    await run(tester, 7);
    expect(screen, [true, false]);
    expect(FamilyPicture.alive, 0);
    expect(tester.widget<AnimatedOpacity>(find.byType(AnimatedOpacity)).opacity,
        0);
    // A key only brings the page back.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(page, findsNothing);
    expect(keys, isEmpty);
    await tester.pump(const Duration(milliseconds: 120));
  });

  testWidgets(
      'a photo every 12 s, never the same one twice in a row, at most '
      'two in memory', (tester) async {
    final a = await album(tester, count: 3, fresh: 0);
    await start(tester, a);
    var most = 0;
    final seen = <String>[];
    String from() => tester
        .widget<Text>(find.textContaining('From '))
        .data!
        .replaceFirst('From ', '');
    seen.add(from());
    for (var i = 0; i < 8; i++) {
      for (var s = 0; s < 12; s++) {
        await run(tester, 1);
        most = max(most, FamilyPicture.alive);
      }
      await run(tester, 1);
      if (from() != seen.last) seen.add(from());
    }
    expect(most, 2);
    // 8 x 13 s: at least seven changes were due. Two photos are Anna's of
    // today, so a change isn't always seen in the text.
    expect(seen.length, greaterThanOrEqualTo(4));
    await stop(tester);
    await settleImages(tester);
    expect(FamilyPicture.alive, 0);
  });

  testWidgets('the text walks, but never by the same step', (tester) async {
    for (var i = 1; i < 60; i++) {
      final a = FamilyShow.nudge(i), b = FamilyShow.nudge(i + 1);
      expect(a, isNot(b));
      expect(a.dx, inInclusiveRange(0, 30));
      expect(a.dy, inInclusiveRange(-22, 0));
    }
  });

  testWidgets('one that comes in now is the next one', (tester) async {
    final a = await album(tester, count: 4, fresh: 0);
    await start(tester, a);
    await tester.runAsync(() => a.take(FamilyPhotoDelivery(
        id: 'photo-while-it-runs',
        senderKey: 'key-Zoe',
        senderName: 'Zoe',
        sentAt: now,
        jpeg: samplePhoto(1))));
    await run(tester, 14);
    expect(find.textContaining('From Zoe'), findsOneWidget);
    await stop(tester);
  });

  testWidgets('an empty album starts nothing; one start is enough',
      (tester) async {
    final empty = await album(tester, count: 0);
    await start(tester, empty);
    expect(page, findsNothing);
    expect(ScreenSaver.up, isFalse);
    folder.createSync();
    final full = (await tester.runAsync(() => makeAlbum(
        Directory('${folder.path}/other')..createSync(),
        count: 1,
        now: now)))!;
    await start(tester, full);
    FamilyShow.start(navigator.currentState!, album: full);
    await tester.pump(const Duration(seconds: 1));
    expect(page, findsOneWidget);
    await stop(tester);
  });

  testWidgets('it fits: phones, large text, no motion', (tester) async {
    final a = await album(tester);
    for (final (name, size, text, still) in [
      ('show_phone', const Size(390, 844), 1.0, false),
      ('show_sideways', const Size(844, 390), 1.6, false),
      ('show_large_text', const Size(960, 540), 2.0, true),
      ('show_tall', const Size(960, 540), 1.0, false),
    ]) {
      await start(tester, a,
          size: size,
          text: text,
          still: still,
          photos: name == 'show_tall' ? [a.photos[2].id] : null);
      await tester.pump(FamilyShow.fade);
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull, reason: name);
      await shot(tester, name);
      await stop(tester);
      await tester.pumpWidget(const SizedBox());
    }
  });
}
