// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/l10n/l10n.dart';
import 'package:nox_iptv/models/sports.dart';
import 'package:nox_iptv/screens/sports_league_manager_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/goals_alerts.dart';
import 'package:nox_iptv/services/sports_league_search.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/widgets/tv_menu_tile.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Char/Spardasa (Discord): "Add a search box in Edit leagues, so you can
/// type a league's name instead of scrolling the whole list."
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('what a query finds', () {
    final all = [...kSportsLeagues, ...kSportsLeagueBank];
    List<String> ids(String q) => [
          for (final l
              in searchSportsLeagues(q, all, sportNames: (l) => [l.sport]))
            l.id
        ];

    test('names, whatever the accents, the case or the word order', () {
      expect(ids('mineiro').first, 'bra.camp.mineiro');
      expect(ids('BRASILEIRAO').take(2), ['bra.1', 'bra.2']);
      expect(ids('brasileirao serie b').first, 'bra.2');
      expect(ids('serie b brasileirao'), contains('bra.2'));
      expect(ids('premier league'), isNotEmpty);
      expect(ids('   '), isEmpty);
      expect(ids('zzzz'), isEmpty);
    });

    test('the short label, then the sport, after the names', () {
      final epl = kSportsLeagues.firstWhere((l) => l.shortName == 'EPL');
      expect(ids('epl').first, epl.id);
      final hockey = ids('hockey');
      expect(
          hockey,
          containsAll([
            for (final l in all)
              if (l.sport == 'hockey') l.id
          ]));
      expect(ids('ball'), isNot(contains('nhl')));
    });

    test('every league is found by its own name', () {
      for (final l in all) {
        expect(ids(l.name), contains(l.id), reason: l.name);
      }
    });
  });

  group('Edit leagues', () {
    late StorageService storage;
    late AppPreferences prefs;

    setUp(() async {
      L10n.code = 'en';
      SharedPreferences.setMockInitialValues({});
      storage = StorageService();
      await storage.init();
      prefs = AppPreferences(storage);
      await prefs.init();
      prefs.isTelevision = true;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
              const MethodChannel('plugins.flutter.io/path_provider'),
              (_) async => Directory.systemTemp.path);
    });
    tearDown(() => prefs.dispose());

    Future<void> open(WidgetTester tester,
        {Size size = const Size(960, 540)}) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MultiProvider(
        providers: [
          Provider<StorageService>.value(value: storage),
          ChangeNotifierProvider<AppPreferences>.value(value: prefs),
          ChangeNotifierProvider<GoalsAlerts>(
              create: (_) => GoalsAlerts(storage)),
        ],
        child: MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => const SportsLeagueManagerScreen())),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    final field = find.byKey(const ValueKey('league-search'));
    TextField box(WidgetTester tester) => tester.widget<TextField>(field);
    Finder bank(String id) => find.byKey(ValueKey('bank:$id'));
    Finder yours(String id) => find.byKey(ValueKey('yours:$id'));

    Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
    }

    String? focused(WidgetTester tester) => tester
        .widgetList<TvMenuTile>(find.byType(TvMenuTile))
        .where((t) => t.focusNode?.hasFocus ?? false)
        .map((t) => t.title)
        .firstOrNull;

    /// Up to the box, OK, a word; the wait for a rest is over.
    Future<void> type(WidgetTester tester, String text) async {
      await press(tester, LogicalKeyboardKey.arrowUp);
      expect(box(tester).focusNode!.hasFocus, isTrue);
      expect(box(tester).readOnly, isTrue, reason: 'no keyboard before OK');
      await press(tester, LogicalKeyboardKey.select);
      expect(box(tester).readOnly, isFalse);
      await tester.enterText(field, text);
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
    }

    testWidgets('remote: type a name, the search key, OK adds the league',
        (tester) async {
      await open(tester);
      final first = focused(tester);
      expect(first, isNotNull);
      await type(tester, 'mineiro');
      // The rows changed under the keyboard: it keeps the remote.
      expect(box(tester).focusNode!.hasFocus, isTrue);
      expect(box(tester).readOnly, isFalse);
      expect(bank('bra.camp.mineiro'), findsOneWidget);
      expect(find.text('Football ⚽'), findsOneWidget, reason: 'its sport');
      expect(find.text('No matches.'), findsOneWidget, reason: 'your leagues');

      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(focused(tester), 'Campeonato Mineiro');
      await press(tester, LogicalKeyboardKey.select);
      expect(storage.getSportsAddedLeagues(), ['bra.camp.mineiro']);
      expect(storage.getSportsLeagues(), contains('bra.camp.mineiro'));
      expect(bank('bra.camp.mineiro'), findsNothing);
      expect(yours('bra.camp.mineiro'), findsOneWidget);
      expect(focused(tester), 'Campeonato Mineiro');

      // Back clears the search with the remote on the box, Back leaves.
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(box(tester).controller!.text, isEmpty);
      expect(box(tester).focusNode!.hasFocus, isTrue);
      expect(find.text('Hockey 🏒'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(field, findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('remote: Up to the box and Down again, from both columns',
        (tester) async {
      await open(tester);
      final first = focused(tester);
      await press(tester, LogicalKeyboardKey.arrowUp);
      expect(focused(tester), isNull);
      for (final key in [
        LogicalKeyboardKey.arrowUp,
        LogicalKeyboardKey.arrowLeft,
        LogicalKeyboardKey.arrowRight
      ]) {
        await press(tester, key);
        expect(box(tester).focusNode!.hasFocus, isTrue, reason: key.keyLabel);
      }
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(focused(tester), first);

      await press(tester, LogicalKeyboardKey.arrowRight);
      final sport = focused(tester);
      expect(sport, 'Football 🏈');
      await press(tester, LogicalKeyboardKey.arrowUp);
      expect(box(tester).focusNode!.hasFocus, isTrue);
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(focused(tester), sport);
      expect(tester.takeException(), isNull);
    });

    testWidgets('remote: one of your leagues, and nothing found',
        (tester) async {
      await open(tester);
      await type(tester, 'zzzz');
      expect(find.text('No matches.'), findsNWidgets(2));
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(box(tester).focusNode!.hasFocus, isTrue, reason: 'nowhere to go');
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(box(tester).focusNode!.hasFocus, isTrue);

      await press(tester, LogicalKeyboardKey.select);
      await tester.enterText(field, kSportsLeagues.first.name);
      await tester.pump(const Duration(seconds: 2));
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      // Left: your leagues, still filtered; OK hides it.
      if (focused(tester) != kSportsLeagues.first.name) {
        await press(tester, LogicalKeyboardKey.arrowLeft);
      }
      expect(focused(tester), kSportsLeagues.first.name);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a league sent back during a search stays under the remote',
        (tester) async {
      await storage.setSportsAddedLeagues(['bra.camp.mineiro']);
      await open(tester);
      await type(tester, 'mineiro');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(focused(tester), 'Campeonato Mineiro');
      await tester.longPress(yours('bra.camp.mineiro'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Send back to the league bank'));
      await tester.pumpAndSettle();
      expect(storage.getSportsAddedLeagues(), isEmpty);
      expect(bank('bra.camp.mineiro'), findsOneWidget);
      expect(focused(tester), 'Campeonato Mineiro');
      await tester.pump(const Duration(seconds: 3));
      expect(tester.takeException(), isNull);
    });

    testWidgets('phone: tap, type, tap the result; the X shows them all again',
        (tester) async {
      prefs.isTelevision = false;
      await open(tester, size: const Size(390, 800));
      await tester.tap(field);
      await tester.enterText(field, 'mineiro');
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pumpAndSettle();
      expect(box(tester).focusNode!.hasFocus, isTrue);
      expect(bank('bra.camp.mineiro'), findsOneWidget);
      await tester.tap(bank('bra.camp.mineiro'));
      await tester.pumpAndSettle();
      expect(storage.getSportsAddedLeagues(), ['bra.camp.mineiro']);
      await tester.tap(find.byTooltip('Clear'));
      await tester.pumpAndSettle();
      expect(box(tester).controller!.text, isEmpty);
      expect(yours(kSportsLeagues.first.id), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
