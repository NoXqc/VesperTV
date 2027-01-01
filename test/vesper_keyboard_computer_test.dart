// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/widgets/app_zoom.dart';
import 'package:nox_iptv/widgets/tv_text_field_gate.dart';
import 'package:nox_iptv/widgets/vesper_keyboard.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// VesperTV's keyboard on a computer (GitHub #94: a living-room Linux PC with
/// only a remote). Off by default, and a real keyboard goes on typing with
/// it on.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final onLinux = TargetPlatformVariant.only(TargetPlatform.linux);
  final computers = TargetPlatformVariant.desktop();

  late FocusNode field, below;
  late TextEditingController controller;
  late List<String> changes, submitted;
  late AppPreferences prefs;
  late int cleared, ended;

  Future<void> open(WidgetTester tester,
      {bool own = true,
      String text = '',
      int? maxLines = 1,
      bool zoomed = false}) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    field = FocusNode(debugLabel: 'field');
    below = FocusNode(debugLabel: 'below');
    controller = TextEditingController(text: text);
    changes = [];
    submitted = [];
    cleared = ended = 0;
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService();
    await storage.init();
    prefs = AppPreferences(storage)..isTelevision = false;
    if (own) prefs.setTvKeyboard(true);
    final page = ChangeNotifierProvider.value(
      value: prefs,
      child: MaterialApp(
        home: Scaffold(
            body: Column(children: [
          TvTextFieldGate(
            focusNode: field,
            onTypingEnded: () => ended++,
            builder: (context, readOnly) => TextField(
              controller: controller,
              focusNode: field,
              readOnly: readOnly,
              maxLines: maxLines,
              textInputAction: maxLines == 1
                  ? TextInputAction.search
                  : TextInputAction.newline,
              decoration: InputDecoration(
                  suffixIcon: IconButton(
                      icon: const Icon(Icons.clear),
                      onPressed: () => cleared++)),
              onChanged: changes.add,
              onSubmitted: submitted.add,
            ),
          ),
          TextButton(
              focusNode: below, onPressed: () {}, child: const Text('Below')),
        ])),
      ),
    );
    await tester.pumpWidget(zoomed ? AppZoom(child: page) : page);
    field.requestFocus();
    await tester.pumpAndSettle();
    addTearDown(() {
      VesperKeyboard.closeNow();
      field.dispose();
      below.dispose();
    });
  }

  /// A real keyboard's key: the character goes with it.
  Future<void> type(WidgetTester tester, String c) =>
      tester.sendKeyEvent(LogicalKeyboardKey(c.toLowerCase().codeUnitAt(0)),
          character: c);

  bool readOnly(WidgetTester tester) =>
      tester.widget<TextField>(find.byType(TextField)).readOnly;

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
  }

  /// The rest of the last press is let go (HeldKeySwallow's timers).
  Future<void> end(WidgetTester tester) =>
      tester.pump(const Duration(seconds: 6));

  testWidgets('off by default: the plain field, as before', (tester) async {
    await open(tester, own: false);
    expect(readOnly(tester), isFalse);
    expect(tester.testTextInput.hasAnyClients, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    expect(VesperKeyboard.isOpen, isFalse);
  }, variant: computers);

  testWidgets('the remote alone: OK opens it, types, Done searches',
      (tester) async {
    await open(tester);
    expect(readOnly(tester), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    expect(VesperKeyboard.isOpen, isTrue);
    expect(controller.text, isEmpty, reason: 'the OK that opened it');
    if (defaultTargetPlatform != TargetPlatform.macOS) {
      // (A Mac's read-only field has one, for its copy menu.)
      expect(tester.testTextInput.hasAnyClients, isFalse);
    }

    expect(VesperKeyboard.current!.debugFocus('b'), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    expect(controller.text, 'bb');
    expect(changes, ['b', 'bb']);

    VesperKeyboard.current!.debugFocus('done');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    expect(submitted, ['bb']);
    expect(VesperKeyboard.isOpen, isFalse);
    expect(field.hasFocus, isTrue, reason: 'the remote has a place');
    expect(readOnly(tester), isTrue);
    await end(tester);
  }, variant: computers);

  testWidgets('Esc closes it and stays on the page; arrows leave the field',
      (tester) async {
    await open(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(VesperKeyboard.isOpen, isFalse);
    expect(field.hasFocus, isTrue);
    expect(readOnly(tester), isTrue);
    expect(ended, 1, reason: 'a page moves on to its results then');
    await tester.pump(const Duration(seconds: 1));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await settle(tester);
    expect(below.hasFocus, isTrue);
  }, variant: onLinux);

  testWidgets('a real keyboard types without opening it', (tester) async {
    await open(tester);
    await type(tester, 'd');
    // Before the next frame: a fast second letter isn't lost.
    await type(tester, 'U');
    expect(controller.text, 'dU');
    await settle(tester);
    expect(VesperKeyboard.isOpen, isFalse);
    expect(readOnly(tester), isFalse, reason: 'the plain field now');
    expect(tester.testTextInput.hasAnyClients, isTrue);
    expect(tester.testTextInput.editingState!['text'], 'dU');
    // From here the system types; the gate adds nothing.
    await type(tester, 'n');
    expect(controller.text, 'dU');
    tester.testTextInput.updateEditingValue(const TextEditingValue(
        text: 'dune', selection: TextSelection.collapsed(offset: 4)));
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await settle(tester);
    expect(submitted, ['dune']);
  }, variant: computers);

  testWidgets('a letter while it is up closes it and types', (tester) async {
    await open(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    await type(tester, 'x');
    await settle(tester);
    expect(VesperKeyboard.isOpen, isFalse);
    expect(controller.text, 'x');
    expect(readOnly(tester), isFalse);
    expect(ended, 0, reason: 'still typing');
    // Down leaves; the field is the remote's again after that.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await settle(tester);
    expect(below.hasFocus, isTrue);
    expect(readOnly(tester), isTrue);
  }, variant: computers);

  testWidgets("a remote's number keys keep it up, and OK is Done then",
      (tester) async {
    await open(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    for (final n in '2049'.split('')) {
      await type(tester, n);
    }
    await settle(tester);
    expect(VesperKeyboard.isOpen, isTrue);
    expect(controller.text, '2049');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    expect(submitted, ['2049']);
    await end(tester);
  }, variant: onLinux);

  testWidgets('Backspace takes a letter away, then closes it', (tester) async {
    await open(tester, text: 'ab');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    await settle(tester);
    expect(controller.text, 'a',
        reason: 'not all of it: a computer selects a field it enters');
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    await settle(tester);
    expect(controller.text, isEmpty);
    expect(VesperKeyboard.isOpen, isFalse);
  }, variant: onLinux);

  testWidgets('shortcuts are not typed, paste pastes', (tester) async {
    await open(tester);
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.getData') return {'text': 'https://a.tv'};
      if (call.method == 'Clipboard.hasStrings') return {'value': true};
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await type(tester, 'a');
    await settle(tester);
    expect(controller.text, isEmpty);
    expect(readOnly(tester), isTrue);
    await type(tester, 'v');
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settle(tester);
    await settle(tester);
    expect(controller.text, 'https://a.tv');
  }, variant: onLinux);

  testWidgets('a long text keeps Up / Down for a real keyboard',
      (tester) async {
    await open(tester, maxLines: null, text: 'one\ntwo');
    await type(tester, 'z');
    await settle(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await settle(tester);
    expect(field.hasFocus, isTrue);
  }, variant: onLinux);

  testWidgets('a mouse: a click opens it, its keys click, outside closes',
      (tester) async {
    await open(tester);
    below.requestFocus();
    await settle(tester);
    final text = tester.getCenter(find.byType(EditableText));
    await tester.tapAt(text, kind: PointerDeviceKind.mouse);
    await settle(tester);
    expect(VesperKeyboard.isOpen, isTrue);
    await tester.tap(find.text('q'), kind: PointerDeviceKind.mouse);
    await settle(tester);
    expect(controller.text, 'q');
    expect(VesperKeyboard.isOpen, isTrue);
    expect(field.hasFocus, isTrue);
    await tester.tap(find.text('Search'), kind: PointerDeviceKind.mouse);
    await settle(tester);
    expect(submitted, ['q']);
    expect(VesperKeyboard.isOpen, isFalse);

    await tester.tapAt(text, kind: PointerDeviceKind.mouse);
    await settle(tester);
    expect(VesperKeyboard.isOpen, isTrue);
    await tester.tapAt(const Offset(20, 500), kind: PointerDeviceKind.mouse);
    await settle(tester);
    expect(VesperKeyboard.isOpen, isFalse);
  }, variant: computers);

  testWidgets('a click anywhere on the text opens it with a zoom on',
      (tester) async {
    AppZoom.choice.value = '200';
    addTearDown(() => AppZoom.choice.value = AppZoom.none);
    await open(tester, zoomed: true);
    final text = tester.getRect(find.byType(EditableText));
    expect(text.width, greaterThan(1500), reason: 'drawn twice as big');
    await tester.tapAt(Offset(text.right - 40, text.center.dy),
        kind: PointerDeviceKind.mouse);
    await settle(tester);
    expect(VesperKeyboard.isOpen, isTrue);
  }, variant: onLinux);

  testWidgets('a button inside the field stays a button', (tester) async {
    await open(tester, text: 'abc');
    await tester.tap(find.byIcon(Icons.clear), kind: PointerDeviceKind.mouse);
    await settle(tester);
    expect(cleared, 1);
    expect(VesperKeyboard.isOpen, isFalse);
  }, variant: onLinux);

  testWidgets('the same share of a big screen as on a TV', (tester) async {
    expect(VesperKeyboard.fitFor(const Size(1000, 560)), 1);
    await open(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    final row = tester.getRect(find.text('p')).right -
        tester.getRect(find.text('q')).left;
    expect(row, greaterThan(1920 * 0.45));
    expect(tester.getRect(find.text('1')).top, greaterThan(1080 * 0.5));
  }, variant: onLinux);
}
