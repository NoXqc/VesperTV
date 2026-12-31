// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/screens/settings/appearance_pictures.dart';
import 'package:nox_iptv/screens/settings/settings_catalog.dart';
import 'package:nox_iptv/screens/settings/settings_menu_screen.dart';
import 'package:nox_iptv/screens/walkthrough/steps/look_pictures.dart';
import 'package:nox_iptv/screens/walkthrough/steps/look_steps.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/utils/looks.dart';
import 'package:nox_iptv/widgets/setting_row.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Settings > Appearance in six pictures (owner, 2026-12-28: "there is
/// aaaaaalot in there which can be tedious to read through for a new user").
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppPreferences prefs;
  late StorageService storage;

  setUp(() {
    debugFoldSettingsSections = true;
    resetSettingsFolds();
  });
  tearDown(() => debugFoldSettingsSections = false);

  Future<void> pump(WidgetTester tester, Widget home,
      {Size size = const Size(960, 540), bool tv = true}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    storage = StorageService();
    await storage.init();
    prefs = AppPreferences(storage);
    await prefs.init();
    prefs.isTelevision = tv;
    await tester.pumpWidget(MultiProvider(
      providers: [
        Provider.value(value: storage),
        ChangeNotifierProvider.value(value: prefs),
      ],
      child: MaterialApp(home: home),
    ));
    await tester.pumpAndSettle();
  }

  const down = LogicalKeyboardKey.arrowDown,
      up = LogicalKeyboardKey.arrowUp,
      left = LogicalKeyboardKey.arrowLeft,
      right = LogicalKeyboardKey.arrowRight,
      ok = LogicalKeyboardKey.select;

  Future<void> press(WidgetTester tester, List<LogicalKeyboardKey> keys) async {
    for (final k in keys) {
      await tester.sendKeyEvent(k);
      await tester.pumpAndSettle();
    }
  }

  /// The first words in what the remote is on.
  String? focused() {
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

  Finder tile(String place) => find.byKey(ValueKey('place-$place'));

  bool inView(WidgetTester tester, Finder f) {
    final r = tester.getRect(f);
    return r.top >= 0 && r.bottom <= 540 && r.width > 0;
  }

  Future<void> openAppearance(WidgetTester tester) async {
    await pump(tester, const SettingsMenuScreen());
    await press(tester, [down, right]);
  }

  testWidgets('TV: six pictures, all in view, each saying what is set',
      (tester) async {
    await openAppearance(tester);
    expect(find.text('What would you like to change?'), findsOneWidget);
    const places = ['theme', 'home', 'live', 'titles', 'tabs', 'size'];
    for (final p in places) {
      expect(inView(tester, tile(p)), isTrue, reason: p);
    }
    expect(tile('whats_new'), findsNothing);
    expect(tile('shown_tabs'), findsNothing);
    expect(find.text('Standard dark · Ivory'), findsOneWidget);
    expect(focused(), 'Theme');

    // The remote goes by the pictures' places; the end of a row stays.
    await press(tester, [right]);
    expect(focused(), 'Home');
    await press(tester, [right, right]);
    expect(focused(), 'Live TV');
    await press(tester, [down]);
    expect(focused(), 'Size, language & clock');
    await press(tester, [left, left]);
    expect(focused(), 'Movies & TV Shows');
    await press(tester, [up]);
    expect(focused(), 'Theme');
    // Left of the first column: the categories.
    await press(tester, [left]);
    expect(focused(), 'Appearance');
    expect(tester.takeException(), isNull);
  });

  testWidgets('TV: OK opens a place, Left and Back return to its picture',
      (tester) async {
    await openAppearance(tester);
    await press(tester, [right, right, ok]);
    expect(
        find.text('Appearance › Live TV', findRichText: true), findsOneWidget);
    expect(focused(), 'Guide');
    await press(tester, [left]);
    expect(focused(), 'Live TV');
    expect(tile('live'), findsOneWidget);

    await press(tester, [ok]);
    expect(focused(), 'Guide');
    // The system Back: one step, then the categories, then out.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(focused(), 'Live TV');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(focused(), 'Appearance');
    expect(find.byType(SettingsMenuScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('TV: an OK held a little long only opens the page',
      (tester) async {
    await openAppearance(tester);
    await press(tester, [right, ok, down, down, down, down]);
    expect(focused(), "What's New");
    await tester.sendKeyDownEvent(ok);
    await tester.pumpAndSettle();
    expect(focused(), 'On Home');
    await tester.sendKeyRepeatEvent(ok);
    await tester.pumpAndSettle();
    await tester.sendKeyUpEvent(ok);
    await tester.pumpAndSettle();
    expect(prefs.homeWhatsNew, isFalse);
    await press(tester, [ok]);
    expect(prefs.homeWhatsNew, isTrue);
  });

  testWidgets(
      "TV: What's New is one page with every place, and back to its "
      'row', (tester) async {
    await openAppearance(tester);
    await press(tester, [right, ok, down, down, down, down]);
    expect(focused(), "What's New");
    await press(tester, [ok]);
    expect(find.text("Appearance › What's New", findRichText: true),
        findsOneWidget);
    expect(focused(), 'On Home');
    expect(prefs.homeWhatsNew, isFalse);
    await press(tester, [ok]);
    expect(prefs.homeWhatsNew, isTrue);
    await press(tester, [left]);
    expect(focused(), "What's New");
    expect(find.text('Appearance › Home', findRichText: true), findsOneWidget);
    await press(tester, [left]);
    expect(focused(), 'Home');
    expect(tester.takeException(), isNull);
  });

  testWidgets('TV: another category and back starts at the pictures',
      (tester) async {
    await openAppearance(tester);
    await press(tester, [ok]);
    await tester.tap(find.widgetWithText(SettingRow, 'Playback'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(SettingRow, 'Appearance'));
    await tester.pumpAndSettle();
    expect(tile('theme'), findsOneWidget);
    // A click on the open category closes the page too.
    await tester.tap(tile('home'));
    await tester.pumpAndSettle();
    expect(tile('theme'), findsNothing);
    await tester.tap(find.widgetWithText(SettingRow, 'Appearance'));
    await tester.pumpAndSettle();
    expect(tile('theme'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  group('Theme', () {
    testWidgets('the looks are pictures: OK puts one on, the others go off',
        (tester) async {
      await openAppearance(tester);
      await press(tester, [ok]);
      // Two lines of four: the last is the supporters' Cosmos.
      expect(find.byType(PictureChoice), findsNWidgets(8));
      for (final gone in [
        'oled_black',
        'vesper_theme',
        'frost_theme',
        'filament',
        'dunes'
      ]) {
        expect(find.byKey(ValueKey('setting-$gone')), findsNothing,
            reason: gone);
      }
      // On the one in use.
      expect(focused(), 'Standard dark');
      await press(tester, [right, ok]);
      expect(focused(), 'OLED black');
      expect(prefs.oledBlack, isTrue);
      await press(tester, [right, ok]);
      expect(prefs.look, AppLook.vesper);
      expect(prefs.oledBlack, isFalse);
      expect(prefs.lookVersion, isNotEmpty);
      await press(tester, [right, ok]);
      expect(prefs.look, AppLook.frost);
      await press(tester, [down]);
      expect(focused(), 'Cosmos');
      await press(tester, [left, ok]);
      expect(prefs.look, AppLook.hero);
      expect(prefs.palette.id, 'ink');
      await press(tester, [left, ok]);
      expect(prefs.look, AppLook.dunes);
      await press(tester, [left, ok]);
      expect(prefs.look, AppLook.filament);
      await press(tester, [up, ok]);
      expect(prefs.look, AppLook.standard);
      // OLED black was on before the looks: Standard dark means dark.
      expect(prefs.oledBlack, isFalse);
      expect(prefs.themeId, 'dark');
      expect(tester.takeException(), isNull);
    });

    testWidgets('a look comes back in the shade it had', (tester) async {
      await openAppearance(tester);
      await press(tester, [ok]);
      prefs.setTheme('vesper');
      prefs.setLook(AppLook.vesper, 'forest');
      await tester.pumpAndSettle();
      prefs.setTheme('oled');
      await tester.pumpAndSettle();
      prefs.setTheme('vesper');
      await tester.pumpAndSettle();
      expect(prefs.lookVersion, 'forest');
      final picture = tester
          .widgetList<LookPicture>(find.byType(LookPicture))
          .firstWhere((p) => p.look == AppLook.vesper);
      expect(picture.version, 'forest');
    });

    testWidgets('colours: one stop, Left / Right along them, OK picks',
        (tester) async {
      await openAppearance(tester);
      await press(tester, [ok]);
      expect(find.text('Shade'), findsNothing);
      prefs.setLook(AppLook.vesper, 'blue');
      await tester.pumpAndSettle();
      await press(tester, [right, right, down]);
      expect(focused(), 'Hero');
      await press(tester, [down]);
      expect(focused(), 'Shade');
      await press(tester, [up]);
      expect(focused(), isIn(['Filament', 'Dunes', 'Hero', 'Cosmos']));
      await press(tester, [down]);
      expect(find.text('Deep blue'), findsOneWidget);
      // The last of four: Right stays, Left goes along without picking.
      await press(tester, [right, left]);
      expect(prefs.lookVersion, 'blue');
      await press(tester, [ok]);
      expect(prefs.lookVersion, 'forest');
      await press(tester, [down]);
      expect(focused(), 'Theme color');
      final before = prefs.palette.id;
      await press(tester, [right, ok]);
      expect(prefs.palette.id, isNot(before));
      // Left on the first colour goes back to the pictures.
      await press(tester, [left, left]);
      expect(focused(), 'Theme');
      expect(tile('theme'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('More options folds the rest, with Filament\'s own two',
        (tester) async {
      await pump(
          tester,
          const SettingsCategoryScreen(
              categoryId: 'appearance', placeId: 'theme'),
          size: const Size(1200, 2000));
      List<String> rows() => [
            for (final t in tester
                .widgetList<SettingsItemTile>(find.byType(SettingsItemTile)))
              t.item.id
          ];
      expect(rows(), isEmpty);
      await tester.tap(find.text('More options'));
      await tester.pumpAndSettle();
      expect(rows(), ['focus_style', 'refined_finish', 'column_lines']);
      prefs.setFilament('oxblood');
      await tester.pumpAndSettle();
      expect(rows(), [
        'theme_light',
        'focus_style',
        'refined_finish',
        'column_lines',
        'filament_borderless',
        'filament_numbers',
      ]);
    });
  });

  testWidgets('the picture follows the switches', (tester) async {
    await openAppearance(tester);
    await press(tester, [right, right, ok]);
    GuidePicture picture() => tester.widget(find.byType(GuidePicture));
    expect(picture().timeline, isTrue);
    expect(picture().compact, isTrue);
    prefs.setGuideLarger(true);
    prefs.setGuideFullVideo(true);
    prefs.setGuideLogosOnly(true);
    await tester.pumpAndSettle();
    expect(picture().compact, isFalse);
    expect(picture().fullVideo, isTrue);
    expect(picture().names, isFalse);
    // Its own rows, set in under it.
    final row = tester.widget<SettingRow>(find.descendant(
        of: find.byKey(const ValueKey('setting-guide_transparency')),
        matching: find.byType(SettingRow)));
    expect(row.indent, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Larger guide: there at every Interface size', (tester) async {
    await openAppearance(tester);
    await press(tester, [right, right, ok]);
    Finder row(String id) =>
        find.byKey(ValueKey('setting-$id'), skipOffstage: false);
    expect(row('larger_guide'), findsOneWidget);
    expect(row('compact_guide'), findsNothing, reason: 'a phone has that one');
    expect(find.text('Larger guide', skipOffstage: false), findsOneWidget);
    for (final size in ['compact', 'large']) {
      prefs.setUiSize(size);
      await tester.pumpAndSettle();
      expect(row('larger_guide'), findsOneWidget, reason: size);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('TV: a part opened at the bottom shows its rows', (tester) async {
    await openAppearance(tester);
    await press(tester, [right, right, ok]);
    while (focused() != 'Groups and lists') {
      await press(tester, [down]);
    }
    await press(tester, [ok]);
    expect(focused(), 'Groups and lists');
    final header = find.byKey(const ValueKey('fold-live-Groups and lists'));
    final pane = tester.getRect(find.ancestor(
        of: header, matching: find.byType(SingleChildScrollView)));
    expect(tester.getRect(header).top, greaterThanOrEqualTo(pane.top));
    // The first ones are there to be read, not under the edge.
    for (final id in ['preview_on_highlight', 'groups_follow_focus']) {
      expect(tester.getRect(find.byKey(ValueKey('setting-$id'))).bottom,
          lessThanOrEqualTo(pane.bottom),
          reason: id);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('phone: two across, each place a page of its own',
      (tester) async {
    await pump(tester, const SettingsCategoryScreen(categoryId: 'appearance'),
        size: const Size(390, 844), tv: false);
    expect(tester.getTopLeft(tile('theme')).dy,
        tester.getTopLeft(tile('home')).dy);
    expect(tester.getTopLeft(tile('live')).dy,
        greaterThan(tester.getBottomLeft(tile('theme')).dy));
    await tester.tap(tile('tabs'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Which tabs show'));
    await tester.pumpAndSettle();
    final hub = find.byKey(const ValueKey('setting-tab_hub'));
    await tester.ensureVisible(hub);
    await tester.tap(hub);
    await tester.pumpAndSettle();
    expect(prefs.hideArchive, isTrue);
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pumpAndSettle();
    // The count followed.
    final shown = tester
        .widget<SettingValue>(find.descendant(
            of: find.byKey(const ValueKey('setting-shown_tabs')),
            matching: find.byType(SettingValue)))
        .text!;
    expect(shown, matches(RegExp(r'^\d+ of \d+$')));
    expect(int.parse(shown.split(' ').first),
        lessThan(int.parse(shown.split(' ').last)));
    expect(tester.takeException(), isNull);
  });

  testWidgets('phone, upright: Filament stays there to go back to',
      (tester) async {
    await pump(
        tester,
        const SettingsCategoryScreen(
            categoryId: 'appearance', placeId: 'theme'),
        size: const Size(390, 844),
        tv: false);
    // It was there only while it was on: another look took it away (owner,
    // 2026-12-28: "I also swapped the filament on phone and now it's gone").
    for (final (id, look) in [
      ('filament', AppLook.filament),
      ('frost', AppLook.frost),
      ('filament', AppLook.filament),
    ]) {
      final tile = find.byKey(ValueKey('look-$id'));
      await tester.ensureVisible(tile);
      await tester.tap(tile);
      await tester.pumpAndSettle();
      expect(prefs.look, look);
      expect(find.byType(PictureChoice), findsNWidgets(8));
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('Theme and Live TV each have a picture of their own',
      (tester) async {
    await openAppearance(tester);
    Finder inTile(String place, Type picture) =>
        find.descendant(of: tile(place), matching: find.byType(picture));
    expect(inTile('theme', ThemePicture), findsOneWidget);
    expect(inTile('live', GuidePicture), findsOneWidget);
    expect(find.byType(LookPicture), findsNothing);
    // The cards: the look in use and two others.
    Iterable<AppLook> cards() => tester
        .widgetList<LookGround>(find.byType(LookGround))
        .map((g) => g.look);
    expect(cards(), [AppLook.hero, AppLook.dunes, AppLook.standard]);
    prefs.setLook(AppLook.dunes);
    await tester.pumpAndSettle();
    expect(cards(), [AppLook.hero, AppLook.vesper, AppLook.dunes]);
    expect(tester.takeException(), isNull);
  });

  // Every language, at a phone's and a TV's size: nothing overflows.
  for (final (code, _) in SettingsCatalog.languages) {
    if (code == 'auto') continue;
    testWidgets('fits in $code', (tester) async {
      addTearDown(() => prefs.setLanguage('en'));
      for (final (size, tv) in [
        (const Size(360, 740), false),
        (const Size(960, 540), true),
      ]) {
        for (final place in [
          null,
          'theme',
          'home',
          'live',
          'titles',
          'tabs',
          'size',
          'whats_new',
          'shown_tabs'
        ]) {
          await pump(
              tester,
              SettingsCategoryScreen(
                  key: UniqueKey(), categoryId: 'appearance', placeId: place),
              size: size,
              tv: tv);
          prefs.setLanguage(code);
          prefs.setLook(AppLook.dunes);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: '$place $size');
        }
      }
    });
  }

  group('the rows', () {
    Future<List<SettingsCategory>> build(WidgetTester tester,
        {bool tv = true, Size size = const Size(960, 540)}) async {
      late List<SettingsCategory> all;
      await pump(tester, Builder(builder: (context) {
        all = SettingsCatalog(context, refresh: () {}).build();
        return const SizedBox();
      }), size: size, tv: tv);
      return all;
    }

    testWidgets('each once, a goto to a place that is there', (tester) async {
      final all = await build(tester);
      final appearance = all.firstWhere((c) => c.id == 'appearance');
      final ids = [for (final i in appearance.items) i.id];
      expect(ids.toSet().length, ids.length, reason: '$ids');
      expect(appearance.items.whereType<SettingsGoto>(), isEmpty,
          reason: 'search has the switches themselves');
      final places = {for (final p in appearance.places) p.id};
      for (final p in appearance.places) {
        for (final i in p.main) {
          if (i is SettingsGoto) expect(places, contains(i.place));
        }
      }
      // Seven rows at most before the folded ones.
      for (final p in appearance.places.where((p) => !p.nested)) {
        expect(p.main.length, lessThanOrEqualTo(7), reason: p.id);
      }
    });

    testWidgets("the TV launcher's rows and V-Musik's settings moved",
        (tester) async {
      final all = await build(tester);
      List<String> ids(String category) =>
          [for (final i in all.firstWhere((c) => c.id == category).items) i.id];
      // The TV home screen's rows need a real box (`Platform.isAndroid`), so
      // a PC only sees that Appearance has none of them left.
      expect(ids('appearance').where((i) => i.startsWith('launcher')), isEmpty);
      expect(ids('playback'), contains('music_settings'));
      expect(ids('appearance'), isNot(contains('music_settings')));
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('search still finds a look by its old name', (tester) async {
      final all = await build(tester);
      for (final word in ['oled black', 'dunes', 'oxblood', 'filament']) {
        final found = settingsSearchResults(all, word, refresh: () {})
            .whereType<SettingsItemTile>()
            .toList();
        expect(found.map((t) => t.item.id), contains('look'), reason: word);
        expect(found.firstWhere((t) => t.item.id == 'look').where,
            'Appearance › Theme');
      }
      final lines = settingsSearchResults(all, 'column lines', refresh: () {})
          .whereType<SettingsItemTile>()
          .single;
      expect(lines.where, 'Appearance › Theme › More options');
    });
  });
}
