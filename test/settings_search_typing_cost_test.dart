// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/screens/settings/settings_menu_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/widgets/setting_row.dart';
import 'package:nox_iptv/widgets/vesper_keyboard.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Owner (Homatics 1260, 2026-12-10): VesperTV's keyboard "feels skippy" in
/// Settings > Search settings. Each letter rebuilt every category's rows
/// and all the results in the key press's own frame (1.36 s on the box),
/// and the keyboard, drawn by Flutter, froze with it. Measures the frame of
/// one press: a letter, the cursor key, then the results after the pause.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService();
    await storage.init();
    final prefs = AppPreferences(storage);
    await prefs.init();
    prefs.isTelevision = true;
    prefs.setTvKeyboard(true);
    await tester.pumpWidget(MultiProvider(
      providers: [
        Provider.value(value: storage),
        ChangeNotifierProvider.value(value: prefs),
      ],
      child: const MaterialApp(home: SettingsMenuScreen()),
    ));
    await tester.pumpAndSettle();
    for (final k in [
      LogicalKeyboardKey.arrowUp,
      LogicalKeyboardKey.arrowRight,
      LogicalKeyboardKey.select,
    ]) {
      await tester.sendKeyEvent(k);
      await tester.pumpAndSettle();
    }
    expect(VesperKeyboard.isOpen, isTrue);
  }

  /// Milliseconds of the frame right after the press (build + layout +
  /// paint in the test binding).
  Future<int> press(WidgetTester tester, String key) async {
    expect(VesperKeyboard.current!.debugFocus(key), isTrue, reason: key);
    await tester.pump();
    final watch = Stopwatch()..start();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    return watch.elapsedMilliseconds;
  }

  testWidgets('one letter in Settings search costs a small frame',
      (tester) async {
    await open(tester);
    // Warm-up, so the first measured frame isn't the first ever build.
    await press(tester, 'x');
    await tester.pump(const Duration(seconds: 1));
    await press(tester, 'backspace');
    await tester.pump(const Duration(seconds: 1));

    final letters = <int>[await press(tester, 's')];
    var watch = Stopwatch()..start();
    await tester.pump(const Duration(seconds: 1));
    final firstResults = watch.elapsedMilliseconds;
    for (final c in 'port'.split('')) {
      letters.add(await press(tester, c));
    }
    final cursor = await press(tester, 'left');
    watch = Stopwatch()..start();
    await tester.pump(const Duration(seconds: 1));
    final results = watch.elapsedMilliseconds;
    // ignore: avoid_print
    print('SettingsSearchCost: letters=$letters ms, cursor=$cursor ms, '
        'results for "s"=$firstResults ms, for "sport"=$results ms');
    // Generous for a slow machine: the old code took ~300 ms here.
    expect(letters.first, lessThan(120),
        reason: 'a letter waits for no results');
    expect(cursor, lessThan(120));
    expect(find.byType(SettingRow), findsWidgets, reason: 'results shown');
  });
}
