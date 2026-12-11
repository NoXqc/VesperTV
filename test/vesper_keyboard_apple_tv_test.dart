import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/widgets/tv_text_field_gate.dart';
import 'package:nox_iptv/widgets/vesper_keyboard.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// VesperTV's keyboard on Apple TV (owner, 2026-12-11: "Could vesper
/// keyboard work with TvOS? I find the apple keyboard to be so bad"). There
/// no input connection may open, or tvOS brings up its full-screen keyboard
/// over everything: the field stays read-only and the keyboard types into
/// it directly. Apple's path is unchanged while it isn't chosen.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FocusNode field, below;
  late TextEditingController controller;
  late List<String> changes, submitted;
  late int pagePops;

  setUp(() {
    TvTextFieldGate.debugFullScreenKeyboard = true;
    VesperKeyboard.debugSwipeArrows = false;
  });

  tearDown(() {
    TvTextFieldGate.debugFullScreenKeyboard = null;
    VesperKeyboard.debugSwipeArrows = null;
    VesperKeyboard.debugNow = DateTime.now;
  });

  /// The field on a pushed page whose Back is allowed: Menu closing the
  /// keyboard must not take the page with it.
  Future<void> open(
    WidgetTester tester, {
    required bool own,
    bool obscure = false,
    TextInputType? type,
    List<TextInputFormatter>? formatters,
    int? maxLength,
  }) async {
    await tester.pumpWidget(const SizedBox());
    field = FocusNode(debugLabel: 'field');
    below = FocusNode(debugLabel: 'below');
    controller = TextEditingController();
    changes = [];
    submitted = [];
    pagePops = 0;
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService();
    await storage.init();
    final prefs = AppPreferences(storage)..isTelevision = true;
    if (own) prefs.setTvKeyboard(true);
    final page = PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) pagePops++;
      },
      child: Scaffold(
          body: Column(children: [
        TvTextFieldGate(
          focusNode: field,
          builder: (context, readOnly) => TextField(
            controller: controller,
            focusNode: field,
            readOnly: readOnly,
            obscureText: obscure,
            keyboardType: type,
            inputFormatters: formatters,
            maxLength: maxLength,
            textInputAction: TextInputAction.search,
            onChanged: changes.add,
            onSubmitted: submitted.add,
          ),
        ),
        TextButton(focusNode: below, onPressed: () {}, child: const Text('B')),
      ])),
    );
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: prefs,
      child: MaterialApp(
        home: Builder(
            builder: (context) => Scaffold(
                  body: TextButton(
                      onPressed: () => Navigator.of(context)
                          .push(MaterialPageRoute<void>(builder: (_) => page)),
                      child: const Text('open')),
                )),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    field.requestFocus();
    await tester.pumpAndSettle();
    tester.testTextInput.log.clear();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
  }

  bool readOnly(WidgetTester tester) =>
      tester.widget<TextField>(find.byType(TextField)).readOnly;

  /// Any text input traffic at all: on tvOS a connection means Apple's
  /// full-screen keyboard.
  bool usedTextInput(WidgetTester tester) => tester.testTextInput.log.any(
      (c) => c.method == 'TextInput.setClient' || c.method == 'TextInput.show');

  Future<void> press(WidgetTester tester, String key) async {
    expect(VesperKeyboard.current!.debugFocus(key), isTrue, reason: key);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
  }

  Future<void> type(WidgetTester tester, String text) async {
    for (final c in text.split('')) {
      await press(tester, c);
    }
  }

  testWidgets("not chosen: OK opens Apple's keyboard as before",
      (tester) async {
    await open(tester, own: false);
    expect(VesperKeyboard.isOpen, isFalse);
    expect(readOnly(tester), isFalse);
    expect(usedTextInput(tester), isTrue);
  });

  testWidgets(
      'chosen: OK opens VesperTV keyboard and no text input at all '
      '(no tvOS keyboard)', (tester) async {
    await open(tester, own: true);
    expect(VesperKeyboard.isOpen, isTrue);
    expect(find.text('?123'), findsOneWidget);
    expect(readOnly(tester), isTrue, reason: 'no input connection');
    expect(usedTextInput(tester), isFalse);
    expect(controller.text, isEmpty, reason: 'the opening OK types nothing');
    expect(field.hasPrimaryFocus, isTrue);
  });

  testWidgets('typing reaches the field, onChanged runs', (tester) async {
    await open(tester, own: true);
    await type(tester, 'ab');
    await press(tester, 'shift');
    await type(tester, 'c');
    await press(tester, 'backspace');
    await type(tester, '1');
    expect(controller.text, 'ab1');
    expect(changes.last, 'ab1');
    expect(usedTextInput(tester), isFalse);
    expect(readOnly(tester), isTrue);
  });

  testWidgets('formatters and max length apply; a number-only field',
      (tester) async {
    await open(tester,
        own: true,
        type: TextInputType.number,
        formatters: [FilteringTextInputFormatter.digitsOnly],
        maxLength: 3);
    await type(tester, '1a2b34');
    expect(controller.text, '123');
  });

  testWidgets('a password shows dots', (tester) async {
    await open(tester, own: true, obscure: true);
    await type(tester, 'pw');
    expect(controller.text, 'pw');
    expect(VesperKeyboard.current!.debugShownText, '••');
  });

  testWidgets("Search runs the field's action and closes", (tester) async {
    await open(tester, own: true);
    await type(tester, 'hi');
    await press(tester, 'done');
    await tester.pumpAndSettle();
    expect(submitted, ['hi']);
    expect(VesperKeyboard.isOpen, isFalse);
    expect(usedTextInput(tester), isFalse);
    expect(pagePops, 0);
  });

  testWidgets('Menu (popRoute) closes only the keyboard; the next is the page',
      (tester) async {
    await open(tester, own: true);
    await type(tester, 'x');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(VesperKeyboard.isOpen, isFalse);
    expect(pagePops, 0, reason: 'Menu closed the keyboard only');
    expect(controller.text, 'x');
    expect(field.hasPrimaryFocus, isTrue);
    // The remote moves on at once.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(below.hasPrimaryFocus, isTrue);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(pagePops, 1);
  });

  testWidgets('a Back key closes it too', (tester) async {
    await open(tester, own: true);
    await tester.sendKeyEvent(LogicalKeyboardKey.goBack,
        physicalKey: PhysicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    expect(VesperKeyboard.isOpen, isFalse);
    expect(pagePops, 0);
    expect(field.hasPrimaryFocus, isTrue);
    // OK opens it again, still without text input.
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(VesperKeyboard.isOpen, isTrue);
    expect(usedTextInput(tester), isFalse);
  });

  testWidgets('arrows move over the keys while the field keeps focus',
      (tester) async {
    await open(tester, own: true);
    final start = VesperKeyboard.current!.debugPlace;
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(VesperKeyboard.current!.debugPlace, isNot(start));
    expect(field.hasPrimaryFocus, isTrue);
    expect(VesperKeyboard.isOpen, isTrue);
  });

  testWidgets("a swipe's run of presses stops at the edge; a new swipe wraps",
      (tester) async {
    VesperKeyboard.debugSwipeArrows = true;
    var now = DateTime(2026, 12, 11, 12);
    VesperKeyboard.debugNow = () => now;
    await open(tester, own: true);
    final keyboard = VesperKeyboard.current!;
    expect(keyboard.debugFocus('o'), isTrue);
    Future<void> right() async {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
    }

    await right(); // p: the row's end
    now = now.add(const Duration(milliseconds: 90));
    await right(); // same swipe: stays
    expect(keyboard.debugPlace, (1, 9));
    now = now.add(const Duration(milliseconds: 90));
    await right();
    expect(keyboard.debugPlace, (1, 9));
    now = now.add(const Duration(milliseconds: 600));
    await right(); // a new swipe: round to the start
    expect(keyboard.debugPlace, (1, 0));
  });
}
