// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/screens/settings/settings_catalog.dart';
import 'package:nox_iptv/screens/settings/settings_menu_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/archive_playback_preferences.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/widgets/setting_row.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Auto-play preferred stream in Settings (Etherune, Discord, 2026-12-29:
/// "Once you make your streams Auto-play there isn't a way to change the
/// settings anymore because that screen just goes up and down real quick").
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late StorageService storage;
  late ArchiveService hub;

  Future<void> pump(WidgetTester tester, Size size, {required bool tv}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    storage = StorageService();
    await storage.init();
    final prefs = AppPreferences(storage);
    await prefs.init();
    prefs.isTelevision = tv;
    hub = ArchiveService(storage);
    await const ArchivePlaybackPreferences(
            autoPlay: true, language: 'fr', maxHeight: 1080, avoidHdr: true)
        .save(storage);
    await tester.pumpWidget(MultiProvider(
      providers: [
        Provider.value(value: storage),
        ChangeNotifierProvider.value(value: prefs),
        ChangeNotifierProvider.value(value: hub),
      ],
      child: MaterialApp(theme: ThemeData.dark(), home: const _Row()),
    ));
    await tester.pumpAndSettle();
  }

  Map<String, dynamic> saved() =>
      jsonDecode(storage.getArchiveOptionsJson('playback')!)
          as Map<String, dynamic>;

  final row = find.widgetWithText(SettingRow, 'Auto-play preferred stream');

  for (final (name, size, tv) in const [
    ('TV box', Size(960, 540), true),
    ('phone', Size(360, 780), false),
  ]) {
    testWidgets('$name: Reset brings the source list back, once saved',
        (tester) async {
      await pump(tester, size, tv: tv);
      expect(find.descendant(of: row, matching: find.text('On')),
          findsOneWidget);

      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(find.text('Media Hub playback'), findsOneWidget);
      expect(find.text('French'), findsOneWidget);
      await tester.tap(find.text('Reset'));
      await tester.pumpAndSettle();
      expect(find.text('French'), findsNothing);
      expect(find.text('Any language'), findsOneWidget);
      expect(find.text('Any quality'), findsOneWidget);
      expect(
          tester
              .widgetList<SwitchListTile>(find.byType(SwitchListTile))
              .map((s) => s.value),
          [false, false]);
      // Cancel leaves everything as it was.
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(saved()['auto'], isTrue);
      expect(saved()['language'], 'fr');

      await tester.tap(row);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Reset'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(saved(), {
        'auto': false,
        'language': '',
        'maxHeight': 0,
        'source': '',
        'avoidHdr': false,
      });
      expect(find.descendant(of: row, matching: find.text('Off')),
          findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      hub.dispose();
    });
  }

  testWidgets('the remote reaches Reset and Save', (tester) async {
    await pump(tester, const Size(960, 540), tv: true);
    await tester.tap(row);
    await tester.pumpAndSettle();
    bool on(String label) => find
        .ancestor(
            of: find.text(label),
            matching: find.byWidgetPredicate(
                (w) => w is ButtonStyleButton))
        .evaluate()
        .any((e) => Focus.of(e.findDescendant()).hasPrimaryFocus);
    Future<void> press(LogicalKeyboardKey k) async {
      await tester.sendKeyEvent(k);
      await tester.pumpAndSettle();
    }

    for (var i = 0; i < 8 && !on('Reset') && !on('Save') && !on('Cancel'); i++) {
      await press(LogicalKeyboardKey.arrowDown);
    }
    for (var i = 0; i < 3 && !on('Reset'); i++) {
      await press(LogicalKeyboardKey.arrowLeft);
    }
    expect(on('Reset'), isTrue);
    await press(LogicalKeyboardKey.enter);
    expect(on('Reset'), isTrue, reason: 'the remote stays on the button');
    for (var i = 0; i < 3 && !on('Save'); i++) {
      await press(LogicalKeyboardKey.arrowRight);
    }
    expect(on('Save'), isTrue);
    await press(LogicalKeyboardKey.enter);
    expect(saved()['auto'], isFalse);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    hub.dispose();
  });

  testWidgets('Search settings finds it, also written autoplay',
      (tester) async {
    await pump(tester, const Size(960, 540), tv: true);
    for (final words in ['auto-play', 'autoplay']) {
      final results = tester.state<_RowState>(find.byType(_Row));
      results.search(words);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('search-hub_auto_play')),
          findsOneWidget,
          reason: words);
    }
    await tester.pumpWidget(const SizedBox());
    hub.dispose();
  });
}

extension on Element {
  /// A context under the button's own focus node.
  BuildContext findDescendant() {
    BuildContext found = this;
    void visit(Element e) {
      if (e.widget is InkWell) {
        e.visitChildElements((c) => found = c);
        return;
      }
      e.visitChildElements(visit);
    }

    visitChildElements(visit);
    BuildContext deepest = found;
    void down(Element e) {
      deepest = e;
      e.visitChildElements(down);
    }

    (found as Element).visitChildElements(down);
    return deepest;
  }
}

/// The Media Hub's own Settings page draws these rows the same way.
class _Row extends StatefulWidget {
  const _Row();

  @override
  State<_Row> createState() => _RowState();
}

class _RowState extends State<_Row> {
  String? _query;

  void search(String words) => setState(() => _query = words);

  @override
  Widget build(BuildContext context) {
    void refresh() => setState(() {});
    final categories = SettingsCatalog(context, refresh: refresh).build();
    if (_query case final query?) {
      return Scaffold(
          body: SingleChildScrollView(
              child: Column(
                  children: settingsSearchResults(categories, query,
                      refresh: refresh))));
    }
    final item = SettingsCatalog.mediaHub(categories)
        .firstWhere((i) => i.id == 'hub_auto_play');
    return Scaffold(
        body: SettingsItemTile(item: item, refresh: refresh, help: null));
  }
}
