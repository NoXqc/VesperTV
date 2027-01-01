// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

// Settings > Sync > On the web (screens/settings/sync/web_manage_tab.dart):
// a password first, a code only when asked for, the browsers let in.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/l10n/l10n.dart';
import 'package:nox_iptv/screens/settings/sync/web_manage_tab.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/cloud_sync_service.dart';
import 'package:nox_iptv/services/parental_pin.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/web_manage/web_manage_host.dart';
import 'package:nox_iptv/services/web_manage/web_manage_relay.dart';
import 'package:nox_iptv/utils/time_format.dart';
import 'package:nox_iptv/widgets/setting_row.dart';
import 'package:nox_iptv/widgets/tv_menu_tile.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Sync extends CloudSyncService {
  _Sync(super.storage);
  @override
  SyncStatus get status => SyncStatus.on;
  @override
  bool get isMothership => true;
}

class _Relay implements WebRelay {
  _Relay(this.secret);
  static bool down = false;
  static int codes = 0;
  final _quiet = Completer<({String id, String message})?>();
  @override
  final String secret;
  @override
  Future<({String code, Duration life})> code() async {
    if (down) throw WebRelayProblem(502);
    codes++;
    return (code: '4829137$codes', life: const Duration(minutes: 10));
  }

  @override
  Future<void> dropCode() async {}
  @override
  Future<({String id, String message})?> poll() => _quiet.future;
  @override
  Future<void> reply(String id, String message) async {}
  @override
  void close() {}
}

class _Handler implements WebManageHandler {
  @override
  Future<String> shipName() async => 'Living room';
  @override
  Future<Map<String, Object?>> handle(String m, Map<String, Object?> p) async =>
      const {};
}

void main() {
  late StorageService storage;
  late WebManage web;
  late ParentalPin pin;
  late AppPreferences prefs;
  final help = ValueNotifier<String?>(null);
  late DateTime now;

  Future<void> pump(WidgetTester tester,
      {double width = 602, double textScale = 1}) async {
    tester.view.physicalSize = const Size(960, 540);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(MultiProvider(
      providers: [
        Provider.value(value: pin),
        ChangeNotifierProvider.value(value: prefs),
      ],
      child: MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
              body: Center(
                  child: SizedBox(
                      width: width,
                      child: SingleChildScrollView(
                          child: CompactMenus(
                              child: Builder(
                                  builder: (context) => CompactMenus.listTheme(
                                      context,
                                      child: WebManageTab(
                                          wide: width >= 600,
                                          help: help,
                                          web: web))))))))),
    ));
    await tester.pumpAndSettle();
  }

  // The real letters (the test font's are far wider), where Flutter has them.
  final roboto = File('${Platform.environment['FLUTTER_ROOT']}'
      '/bin/cache/artifacts/material_fonts/Roboto-Regular.ttf');
  final realLetters = roboto.existsSync();
  setUpAll(() async {
    if (!realLetters) return;
    final bytes = roboto.readAsBytesSync();
    await (FontLoader('Roboto')
          ..addFont(Future.value(ByteData.sublistView(bytes))))
        .load();
  });

  setUp(() async {
    L10n.code = 'en';
    TimeFormat.use24h = true;
    _Relay.down = false;
    _Relay.codes = 0;
    SharedPreferences.setMockInitialValues({});
    storage = StorageService();
    await storage.init();
    pin = ParentalPin(storage);
    prefs = AppPreferences(storage)..isTelevision = true;
    await prefs.init();
    now = DateTime(2026, 12, 28, 12);
  });

  /// After [save], or with nothing made yet.
  void start() {
    web = WebManage.forTest(
        newRelay: _Relay.new, clock: () => now, passwordIterations: 10);
    addTearDown(web.dispose);
    web.attach(storage: storage, sync: _Sync(storage), handler: _Handler());
  }

  Future<void> save({List<Map<String, Object>> browsers = const []}) =>
      storage.setWebManage(jsonEncode({
        'p': {
          'salt': base64Url.encode(List.filled(16, 1)).replaceAll('=', ''),
          'it': 10,
          'v': base64Url.encode(List.filled(256, 7)).replaceAll('=', ''),
        },
        'room': 'A' * 43,
        'b': browsers,
      }));

  Map<String, Object> browser(String id, String name, DateTime last) => {
        'i': id,
        'k': 'k$id',
        'n': name,
        'a': last.millisecondsSinceEpoch,
        'l': last.millisecondsSinceEpoch,
      };

  Finder row(String title) => find.widgetWithText(SettingRow, title);

  testWidgets('the first time: a password typed twice, then the code',
      (tester) async {
    start();
    await pump(tester);
    expect(row('Create a password'), findsOneWidget);
    expect(row('New code'), findsNothing);
    await tester.tap(row('Create a password'));
    await tester.pumpAndSettle();
    final fields = find.byType(EditableText);
    expect(fields, findsNWidgets(2));
    expect(tester.widget<EditableText>(fields.first).obscureText, isTrue);

    Future<void> press() async {
      final saveRow = find.byKey(const ValueKey('web-password-save'));
      await tester.ensureVisible(saveRow);
      await tester.tap(saveRow);
      // The password's math runs beside the app.
      for (var i = 0;
          i < 40 && find.text('4829 1371').evaluate().isEmpty;
          i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)));
        await tester.pump(const Duration(milliseconds: 100));
        if (find.byType(LinearProgressIndicator).evaluate().isEmpty &&
            find.byType(WebPasswordScreen).evaluate().isNotEmpty) {
          break;
        }
      }
    }

    void type(int i, String text) =>
        tester.widget<EditableText>(fields.at(i)).controller.text = text;

    type(0, '7 chars');
    type(1, '7 chars');
    await press();
    expect(find.text('At least 8 characters.'), findsOneWidget);
    expect(web.hasPassword, isFalse);
    type(0, 'eight ok');
    type(1, 'eight oh');
    await press();
    expect(find.text('The two passwords aren\'t the same.'), findsOneWidget);
    type(1, 'eight ok');
    await press();
    await tester.pumpAndSettle();
    expect(find.byType(WebPasswordScreen), findsNothing);
    expect(web.hasPassword, isTrue);
    expect(find.text('4829 1371'), findsOneWidget);
    expect(find.text('Works once, until 12:10.'), findsOneWidget);
    expect(find.text('None yet.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a code only when asked for; it goes when its time is over',
      (tester) async {
    await save();
    start();
    await pump(tester);
    expect(find.text('Press New code to let a browser in.'), findsOneWidget);
    expect(_Relay.codes, 0);
    await tester.tap(row('New code'));
    await tester.pumpAndSettle();
    expect(find.text('4829 1371'), findsOneWidget);
    now = now.add(const Duration(minutes: 10));
    await tester.pump(const Duration(minutes: 10, seconds: 2));
    expect(find.text('4829 1371'), findsNothing);
    expect(find.text('Press New code to let a browser in.'), findsOneWidget);
    _Relay.down = true;
    await tester.tap(row('New code'));
    await tester.pumpAndSettle();
    expect(find.textContaining('server doesn\'t answer'), findsOneWidget);
  });

  testWidgets('with a parental PIN, a code and a password ask for it',
      (tester) async {
    await save();
    start();
    await pin.setPin('1234');
    await web.pinGiven();
    await pump(tester);
    for (final title in ['New code', 'Change password']) {
      await tester.tap(row(title));
      await tester.pumpAndSettle();
      expect(find.text('Enter PIN'), findsOneWidget, reason: title);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
    }
    expect(_Relay.codes, 0);
    expect(find.byType(WebPasswordScreen), findsNothing);
  });

  testWidgets('a parental PIN set later: first that PIN, then the code',
      (tester) async {
    await save();
    start();
    await pin.setPin('1234');
    await pump(tester);
    expect(row('New code'), findsNothing);
    expect(find.textContaining('A parental PIN was set'), findsOneWidget);
    await tester.tap(row('Enter PIN'));
    await tester.pumpAndSettle();
    for (final d in '1234'.split('')) {
      await tester.tap(find.text(d).last);
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pumpAndSettle();
    expect(web.pinOwed, isFalse);
    expect(row('New code'), findsOneWidget);
  });

  testWidgets('a browser is removed; Turn off forgets everything',
      (tester) async {
    await save(browsers: [
      browser('a', 'Chrome, Windows', DateTime(2026, 12, 21)),
      browser('b', 'Safari, iPhone', DateTime(2026, 12, 27)),
    ]);
    start();
    await pump(tester);
    expect(tester.getTopLeft(find.text('Safari, iPhone')).dy,
        lessThan(tester.getTopLeft(find.text('Chrome, Windows')).dy),
        reason: 'the one used last first');
    await tester.tap(find.byTooltip('Remove Chrome, Windows'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(web.browsers, hasLength(2), reason: 'asked first');
    await tester.tap(find.byTooltip('Remove Chrome, Windows'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TvMenuTile, 'Remove Chrome, Windows'));
    await tester.pumpAndSettle();
    expect(find.text('Chrome, Windows'), findsNothing);
    expect(web.browsers.single.name, 'Safari, iPhone');
    await tester.tap(row('Turn off'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(web.hasPassword, isTrue);
    await tester.tap(row('Turn off'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TvMenuTile, 'Turn off'));
    await tester.pumpAndSettle();
    expect(web.hasPassword, isFalse);
    expect(storage.getWebManage(), isNull);
    expect(row('Create a password'), findsOneWidget);
    expect(
        tester.widget<SettingRow>(row('Create a password')).focusNode!.hasFocus,
        isTrue);
  });

  for (final code in ['en', 'fr', 'es', 'it', 'de', 'el', 'pl', 'uk', 'pt']) {
    testWidgets('fits: $code', (tester) async {
      await save(browsers: [
        for (var i = 0; i < 3; i++)
          browser('$i', 'Samsung Internet, Android', now),
      ]);
      start();
      L10n.code = code;
      addTearDown(() => L10n.code = 'en');
      await web.newCode();
      await pump(tester);
      expect(tester.takeException(), isNull);
      // Settings' pane at 960x540 leaves it 310.
      if (realLetters) {
        expect(tester.getSize(find.byType(WebManageTab)).height,
            lessThanOrEqualTo(310));
      }
      await pump(tester, width: 360, textScale: 1.3);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('the remote reaches the password page\'s every control',
      (tester) async {
    start();
    await pump(tester);
    await tester.tap(row('Create a password'));
    await tester.pumpAndSettle();
    expect(
        tester.widget<TextField>(find.byType(TextField).first).focusNode!.hasFocus,
        isTrue,
        reason: 'it starts in the first field');
    final seen = <Object?>{FocusManager.instance.primaryFocus};
    for (var i = 0; i < 6; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      seen.add(FocusManager.instance.primaryFocus);
    }
    expect(seen.length, greaterThanOrEqualTo(4));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(find.byType(WebPasswordScreen), findsOneWidget);
  });
}
