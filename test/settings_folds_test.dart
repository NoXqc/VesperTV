import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/screens/settings/settings_menu_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Owner, 2026-11-29: "a sub group has a drop down. Make it easier for
/// users to navigate and see more. In appearance if I want to tweak my live
/// tv I need to scroll through all the tabs toggles."
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    debugFoldSettingsSections = true;
    resetSettingsFolds();
  });
  tearDown(() => debugFoldSettingsSections = false);

  Future<void> pump(WidgetTester tester, Widget home,
      {Size size = const Size(1920, 1080)}) async {
    tester.view.physicalSize = size;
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
      child: MaterialApp(home: home),
    ));
    await tester.pumpAndSettle();
  }

  Future<void> key(WidgetTester tester, LogicalKeyboardKey k) async {
    await tester.sendKeyEvent(k);
    await tester.pumpAndSettle();
  }

  String? focusedTitle() {
    final ctx = FocusManager.instance.primaryFocus?.context;
    if (ctx == null) return null;
    String? found;
    void visit(Element e) {
      if (found != null) return;
      if (e.widget is Text) {
        found = (e.widget as Text).data;
        return;
      }
      e.visitChildElements(visit);
    }

    ctx.visitChildElements(visit);
    return found;
  }

  Finder header(String title) => find.widgetWithText(SettingsFoldHeader, title);

  testWidgets('TV: Playback shows its sections folded, one opens at a time',
      (tester) async {
    await pump(tester, const SettingsMenuScreen());
    await key(tester, LogicalKeyboardKey.arrowDown); // Appearance
    await key(tester, LogicalKeyboardKey.arrowDown); // Playback
    for (final title in ['Player', 'Live TV', 'Audio & subtitles']) {
      expect(header(title), findsOneWidget, reason: title);
    }
    // Folded: the rows aren't there, their names are, under the title.
    expect(
        find.widgetWithText(
            SettingRowFinder.type, 'Surround passthrough (Dolby Atmos)'),
        findsNothing);

    // Right lands on the first header; OK opens it, Down goes into it.
    await key(tester, LogicalKeyboardKey.arrowRight);
    expect(focusedTitle(), 'Player');
    expect(find.text('Player bar transparency'), findsNothing);
    await key(tester, LogicalKeyboardKey.select);
    expect(find.text('Player bar transparency'), findsOneWidget);
    expect(focusedTitle(), 'Player');
    await key(tester, LogicalKeyboardKey.arrowDown);
    expect(focusedTitle(), 'Player bar transparency');

    // Another section folds the first.
    await tester.ensureVisible(header('Audio & subtitles'));
    await tester.pumpAndSettle();
    await tester.tap(header('Audio & subtitles'));
    await tester.pumpAndSettle();
    expect(find.text('Player bar transparency'), findsNothing);
    expect(find.text('Subtitle background'), findsOneWidget);
    // OK again folds it.
    await tester.tap(header('Audio & subtitles'));
    await tester.pumpAndSettle();
    expect(find.text('Subtitle background'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'phone: a category page folds its sections too, and keeps the '
      'open one', (tester) async {
    await pump(tester, const SettingsCategoryScreen(categoryId: 'playback'),
        size: const Size(400, 860));
    await tester.tap(header('Player'));
    await tester.pumpAndSettle();
    expect(find.byType(SettingsItemTile), findsWidgets);
    await pump(tester, const SettingsCategoryScreen(categoryId: 'playback'),
        size: const Size(400, 860));
    expect(find.text('Player bar transparency'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

/// The type of a Settings row, for finders.
abstract final class SettingRowFinder {
  static const type = SettingsItemTile;
}
