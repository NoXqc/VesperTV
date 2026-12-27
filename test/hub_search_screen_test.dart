import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/l10n/l10n.dart';
import 'package:nox_iptv/models/archive_models.dart';
import 'package:nox_iptv/screens/archive_catalog_screen.dart';
import 'package:nox_iptv/screens/hub_search_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/archive_stream_session.dart';
import 'package:nox_iptv/services/device_memory_service.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:nox_iptv/widgets/glass_filter_chip.dart';
import 'package:nox_iptv/widgets/poster_card.dart';
import 'package:nox_iptv/widgets/vesper_keyboard.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'family_photos_fakes.dart' show loadShotFonts, shot;

const _left = LogicalKeyboardKey.arrowLeft;
const _right = LogicalKeyboardKey.arrowRight;
const _up = LogicalKeyboardKey.arrowUp;
const _down = LogicalKeyboardKey.arrowDown;
const _ok = LogicalKeyboardKey.select;

const _a = ArchiveSource(
    manifestUrl: 'https://a.example/manifest.json',
    name: 'Cinema',
    catalogs: [
      ArchiveCatalog(type: ArchiveType.movie, id: 'm', name: 'Popular')
    ]);
const _b = ArchiveSource(
    manifestUrl: 'https://b.example/manifest.json',
    name: 'Second',
    catalogs: [
      ArchiveCatalog(type: ArchiveType.movie, id: 'm', name: 'Popular')
    ]);

/// Titles by the query's letters; [hold] keeps the second source waiting.
class _Hub extends ArchiveService {
  _Hub(super.storage);
  final asked = <String>[];
  Completer<void>? hold;

  /// Every source's movies come this late.
  Duration? filmsLate;
  int films = 30, shows = 12;
  bool failing = false;

  @override
  List<ArchiveSource> get enabledSources => const [_a, _b];
  @override
  bool isFavorite(ArchiveSource source, ArchiveMeta meta) => false;
  static List<ArchiveMeta> _titles(ArchiveType type, String q, int n,
          [String id = '']) =>
      [
        for (var i = 0; i < n; i++)
          ArchiveMeta(
              id: '$id${type.wire}-$q-$i',
              type: type,
              name: '$q ${type == ArchiveType.movie ? 'film' : 'show'} $i',
              year: '${1990 + i}${type == ArchiveType.series ? '–' : ''}')
      ];

  @override
  Future<List<ArchiveRow>> searchRows(ArchiveType type, String q,
      {bool? underOther,
      void Function(List<ArchiveRow>)? onRows,
      void Function(String, String, ArchiveSourceStatus)? onStatus,
      bool Function()? isCurrent}) async {
    if (type == ArchiveType.movie) {
      asked.add(q);
      if (filmsLate case final late?) await Future<void>.delayed(late);
    }
    final none = q.startsWith('zz');
    final rows = [
      if (!none)
        ArchiveRow(
            source: _a,
            catalog: _a.catalogs.first,
            items: _titles(type, q, type == ArchiveType.movie ? films : shows)),
    ];
    onStatus?.call(_a.key, _a.name, ArchiveSourceStatus.loading);
    onStatus?.call(_b.key, _b.name, ArchiveSourceStatus.loading);
    if (rows.isNotEmpty) onRows?.call(rows);
    onStatus?.call(_a.key, _a.name,
        none ? ArchiveSourceStatus.empty : ArchiveSourceStatus.ready);
    await hold?.future;
    if (!none && type == ArchiveType.movie && hold != null) {
      rows.add(ArchiveRow(
          source: _b,
          catalog: _b.catalogs.first,
          items: [ArchiveMeta(id: 'late', type: ArchiveType.movie, name: q)]));
      onRows?.call(rows);
    }
    onStatus?.call(_b.key, _b.name,
        failing ? ArchiveSourceStatus.failed : ArchiveSourceStatus.empty);
    return rows;
  }
}

final _navigator = GlobalKey<NavigatorState>();

Future<_Hub> _start(WidgetTester t,
    {Size size = const Size(960, 540),
    bool television = true,
    String language = 'en',
    String? query,
    TargetPlatform platform = TargetPlatform.android,
    Map<String, Object> prefs = const {},
    void Function(_Hub)? setUp}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  debugDefaultTargetPlatformOverride = platform;
  final before = DeviceTypeService.television;
  DeviceTypeService.television = television;
  L10n.apply(language);
  addTearDown(() {
    DeviceTypeService.television = before;
    L10n.apply('en');
  });
  SharedPreferences.setMockInitialValues(prefs);
  final storage = StorageService();
  await storage.init();
  final hub = _Hub(storage);
  setUp?.call(hub);
  final app = AppPreferences(storage)
    ..isTelevision = television
    ..layoutMode = 'auto'
    ..wideCards = prefs['wide'] == true
    ..palette = AppConstants.cyberpunkPalettes.first;
  await t.pumpWidget(RepaintBoundary(
    key: const ValueKey('shot'),
    child: MultiProvider(
      providers: [
        ChangeNotifierProvider<ArchiveService>.value(value: hub),
        ChangeNotifierProvider<AppPreferences>.value(value: app),
      ],
      child: MaterialApp(
          debugShowCheckedModeBanner: false,
          navigatorKey: _navigator,
          theme: ThemeData.dark().copyWith(platform: platform),
          home: const Scaffold(body: Text('Media Hub'))),
    ),
  ));
  unawaited(_navigator.currentState!.push(MaterialPageRoute<void>(
      builder: (_) => HubSearchScreen(initialQuery: query))));
  await t.pumpAndSettle();
  return hub;
}

Future<void> _end(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(seconds: 3));
  debugDefaultTargetPlatformOverride = null;
}

Future<void> _press(WidgetTester t, LogicalKeyboardKey key,
    [int times = 1]) async {
  for (var i = 0; i < times; i++) {
    await t.sendKeyEvent(key);
    await t.pump();
    await t.pump();
  }
}

String? get _on => FocusManager.instance.primaryFocus?.debugLabel;
String _card(WidgetTester t) => t
    .widget<PosterCard>(find.byWidgetPredicate(
        (w) => w is PosterCard && (w.focusNode?.hasFocus ?? false)))
    .title;
String _text(WidgetTester t) =>
    t.widget<TextField>(find.byType(TextField)).controller!.text;

/// The touch handle under the field's cursor.
Color? _handle(WidgetTester t) =>
    TextSelectionTheme.of(t.element(find.byType(EditableText)))
        .selectionHandleColor;

/// A key of VesperTV's keyboard with the remote.
Future<void> _key(WidgetTester t, String key) async {
  expect(VesperKeyboard.current!.debugFocus(key), isTrue, reason: key);
  await _press(t, _ok);
}

/// Types [word] on it.
Future<void> _type(WidgetTester t, String word) async {
  for (final letter in word.split('')) {
    await _key(t, letter);
  }
}

/// The remote's Back on the open keyboard.
Future<void> _closeKeyboard(WidgetTester t) async {
  await t.sendKeyEvent(LogicalKeyboardKey.goBack,
      physicalKey: PhysicalKeyboardKey.escape);
  await t.pumpAndSettle(const Duration(milliseconds: 100));
  // Its page stays a moment to catch Android 16's own Back for that press.
  await t.pump(const Duration(seconds: 1));
  expect(VesperKeyboard.isOpen, isFalse);
}

/// The Expand catalog of the row the remote is in, or its button's row.
bool _expandOf(WidgetTester t, String row) {
  final on = find
      .byWidgetPredicate((w) => w is GlassFilterChip && w.focusNode.hasFocus);
  return t.widget<GlassFilterChip>(on).label == 'Expand catalog' &&
      (t.getCenter(on).dy - t.getCenter(find.text(row).first).dy).abs() < 4;
}

void main() {
  setUpAll(loadShotFonts);

  testWidgets('a TV: the keyboard at once, a row of movies and one of shows',
      (t) async {
    final hub = await _start(t);
    expect(_on, 'hub-search-field');
    expect(VesperKeyboard.isOpen, isTrue);
    expect(_handle(t), Colors.transparent, reason: 'no finger on a TV');

    await _type(t, 'h');
    await t.pump(const Duration(seconds: 2));
    expect(hub.asked, isEmpty, reason: 'one letter matches everything');
    await _type(t, 'e');
    expect(_text(t), 'he');
    await t.pump(const Duration(milliseconds: 500));
    // On the way to the next letter: not yet.
    await _press(t, _left);
    await t.pump(const Duration(milliseconds: 500));
    expect(hub.asked, isEmpty);
    await t.pump(const Duration(milliseconds: 201));
    await t.pumpAndSettle();
    expect(hub.asked, ['he']);
    expect(VesperKeyboard.isOpen, isTrue, reason: 'typing goes on');

    // Movies above TV Shows, each with its count and Expand catalog.
    expect(t.getTopLeft(find.text('Movies')).dy,
        lessThan(t.getTopLeft(find.text('TV Shows')).dy));
    expect(find.text('30'), findsOneWidget);
    expect(find.text('12'), findsOneWidget);
    expect(find.text('Expand catalog'), findsNWidgets(2));
    expect(find.text('he film 0'), findsOneWidget);
    expect(find.text('he show 0'), findsOneWidget);
    expect(find.text('1990'), findsNWidgets(2));
    // The movies are above the keyboard.
    await shot(t, 'hub_search_typing');
    final keys = t.getRect(find.ancestor(
        of: find.text('OK types · hold OK: capital · Back closes'),
        matching: find.byType(Container)));
    final film = t.getRect(find.byType(PosterCard).first);
    expect(film.top + PosterCard.posterHeight, lessThan(keys.top));
    expect(t.takeException(), isNull);

    // Its search key: closed, on the first film.
    await _key(t, 'done');
    await t.pumpAndSettle();
    expect(VesperKeyboard.isOpen, isFalse);
    expect(_card(t), 'he film 0');
    expect(hub.asked, ['he']);
    await _end(t);
  });

  testWidgets('Back on the keyboard: the first title, then Back leaves',
      (t) async {
    await _start(t);
    await _type(t, 'he');
    await _closeKeyboard(t);
    expect(find.byType(HubSearchScreen), findsOneWidget);
    expect(_card(t), 'he film 0');
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(find.byType(HubSearchScreen), findsNothing);
    await _end(t);
  });

  testWidgets('the remote: rows, Expand catalog, the field, Sources',
      (t) async {
    await _start(t, query: 'he');
    expect(_card(t), 'he film 0');
    await _press(t, _right, 3);
    expect(_card(t), 'he film 3');
    // Down = the row under it, Up again = its Expand catalog, the row above.
    await _press(t, _down);
    expect(_card(t), 'he show 0');
    await _press(t, _down);
    expect(_card(t), 'he show 0', reason: 'the last row');
    await _press(t, _right, 40);
    expect(_card(t), 'he show 11', reason: 'the last title');
    await _press(t, _up);
    expect(_expandOf(t, 'TV Shows'), isTrue);
    await _press(t, _down);
    expect(_card(t), 'he show 11');
    await _press(t, _up, 2);
    expect(_card(t), 'he film 3', reason: 'where it was');
    // Left from the first title = Expand catalog too.
    await _press(t, _left, 3);
    expect(_card(t), 'he film 0');
    await _press(t, _left);
    expect(_expandOf(t, 'Movies'), isTrue);
    await _press(t, _up);
    expect(_on, 'hub-search-field');
    expect(VesperKeyboard.isOpen, isFalse, reason: 'OK opens it');
    await _press(t, _right);
    expect(_on, 'hub-search-sources');
    await _press(t, _left);
    expect(_on, 'hub-search-field');
    await _press(t, _down);
    expect(_card(t), 'he film 0');
    await _press(t, _up, 2);
    await _press(t, _ok);
    await t.pumpAndSettle();
    expect(VesperKeyboard.isOpen, isTrue);
    expect(t.takeException(), isNull);
    await _closeKeyboard(t);
    await _end(t);
  });

  testWidgets('a held arrow runs along its row and stays in it', (t) async {
    await _start(t, query: 'he');
    await t.sendKeyDownEvent(_right);
    for (var i = 0; i < 40; i++) {
      await t.sendKeyRepeatEvent(_right);
      await t.pump(const Duration(milliseconds: 16));
    }
    await t.sendKeyUpEvent(_right);
    await t.pump();
    expect(_card(t), 'he film 29');
    final card = t.getRect(find.byWidgetPredicate(
        (w) => w is PosterCard && (w.focusNode?.hasFocus ?? false)));
    expect(card.right, lessThanOrEqualTo(960));
    await t.sendKeyDownEvent(_left);
    for (var i = 0; i < 60; i++) {
      await t.sendKeyRepeatEvent(_left);
      await t.pump(const Duration(milliseconds: 16));
    }
    await t.sendKeyUpEvent(_left);
    await t.pump();
    expect(_card(t), 'he film 0', reason: 'a new press leaves the row');
    await _end(t);
  });

  testWidgets('Expand catalog: the whole row as a grid, Back to its button',
      (t) async {
    final hold = Completer<void>();
    final hub = await _start(t, setUp: (hub) => hub.hold = hold);
    await _type(t, 'he');
    await t.pump(const Duration(milliseconds: 701));
    await t.pump();
    await _key(t, 'done');
    await t.pump(const Duration(seconds: 1));
    expect(_card(t), 'he film 0');
    await _press(t, _up);
    await _press(t, _ok);
    await t.pump(const Duration(seconds: 1));
    expect(find.byType(ArchiveCatalogScreen), findsOneWidget);
    expect(
        find.textContaining('Movies   ·   he   ·   30 titles'), findsOneWidget);
    expect(find.text('Sort'), findsOneWidget);
    expect(find.text('Filter'), findsOneWidget);
    expect(_card(t), 'he film 0');
    expect(find.text('he show 0'), findsNothing);
    // A source that answers now adds its title at the end.
    hold.complete();
    await t.pump(const Duration(milliseconds: 400));
    await t.pumpAndSettle();
    expect(_card(t), 'he film 0');
    expect(find.textContaining('31 titles'), findsOneWidget);
    expect(hub.recentSearches, ['he']);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(find.byType(ArchiveCatalogScreen), findsNothing);
    expect(_expandOf(t, 'Movies'), isTrue);
    expect(t.takeException(), isNull);
    // The shows' own.
    await _press(t, _down, 2);
    await _press(t, _up);
    await _press(t, _ok);
    await t.pumpAndSettle();
    expect(find.textContaining('TV Shows   ·   he   ·   12 titles'),
        findsOneWidget);
    await _end(t);
  });

  testWidgets('a late source never moves the title under the remote',
      (t) async {
    final hold = Completer<void>();
    await _start(t, setUp: (hub) => hub.hold = hold);
    await _type(t, 'he');
    await t.pump(const Duration(milliseconds: 701));
    await t.pump();
    await _key(t, 'done');
    await t.pump(const Duration(seconds: 1));
    await _press(t, _right, 2);
    await t.pump(const Duration(seconds: 1));
    final here = _card(t);
    expect(here, 'he film 2');
    final place = t.getRect(find.text(here));
    // Its exact title would be first.
    hold.complete();
    await t.pump(const Duration(milliseconds: 400));
    await t.pumpAndSettle();
    expect(_card(t), here);
    expect(t.getRect(find.text(here)), place);
    expect(find.text('31'), findsOneWidget);
    await _end(t);
  });

  testWidgets('the shows answer first: the remote waits for the movies row',
      (t) async {
    await _start(t,
        setUp: (hub) => hub.filmsLate = const Duration(milliseconds: 600));
    await _type(t, 'he');
    await _key(t, 'done');
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('he show 0'), findsOneWidget);
    expect(_on, 'hub-search-field');
    await t.pump(const Duration(milliseconds: 400));
    await t.pumpAndSettle();
    expect(_card(t), 'he film 0');
    await _end(t);

    // Not for long, and a row that comes above it later leaves it there.
    await _start(t, setUp: (hub) => hub.filmsLate = const Duration(seconds: 3));
    await _type(t, 'he');
    await _key(t, 'done');
    await t.pump(const Duration(milliseconds: 500));
    expect(_on, 'hub-search-field');
    await t.pump(const Duration(milliseconds: 600));
    await t.pump();
    expect(_card(t), 'he show 0');
    await t.pump(const Duration(seconds: 3));
    await t.pumpAndSettle();
    expect(find.text('he film 0'), findsOneWidget);
    expect(_card(t), 'he show 0');
    await _end(t);
  });

  testWidgets('one kind found: its row alone; nothing found says so',
      (t) async {
    final hub = await _start(t,
        setUp: (hub) => hub
          ..films = 0
          ..failing = true);
    await _type(t, 'he');
    await t.pump(const Duration(milliseconds: 701));
    await t.pumpAndSettle();
    expect(find.text('Movies'), findsNothing);
    expect(find.text('TV Shows'), findsOneWidget);
    await _key(t, 'done');
    await t.pumpAndSettle();
    expect(_card(t), 'he show 0');
    await _press(t, _up, 2);
    await _press(t, _ok);
    await t.pumpAndSettle();
    for (var i = 0; i < 2; i++) {
      await _key(t, 'backspace');
    }
    expect(_text(t), '');
    expect(find.byType(PosterCard), findsNothing);
    await _type(t, 'zz');
    await _key(t, 'done');
    await t.pumpAndSettle();
    expect(hub.asked, ['he', 'zz']);
    expect(find.text('No results for "zz"'), findsOneWidget);
    expect(find.text('Unavailable: Second'), findsOneWidget);
    expect(_on, 'hub-search-field', reason: 'nothing to go to');
    expect(VesperKeyboard.isOpen, isFalse);
    expect(t.takeException(), isNull);
    await _end(t);
  });

  testWidgets('recent searches: one press, and they are kept', (t) async {
    final hub = await _start(t, prefs: {
      AppConstants.keyArchiveRecentSearches:
          '{"movie":["heat"],"series":["office"]}'
    });
    expect(hub.recentSearches, ['heat', 'office']);
    expect(find.text('heat'), findsOneWidget);
    await _closeKeyboard(t);
    expect(_on, 'hub-search-recent', reason: 'nothing typed');
    await _press(t, _up);
    expect(_on, 'hub-search-field');
    await _press(t, _down);
    await _press(t, _right);
    await _press(t, _ok);
    await t.pumpAndSettle();
    expect(hub.asked, ['office']);
    expect(_text(t), 'office');
    expect(_card(t), 'office film 0', reason: 'on to what it found');
    expect(hub.recentSearches, ['office', 'heat']);
    await _end(t);
  });

  testWidgets('recent searches: forgotten in one press', (t) async {
    final hub = await _start(t, prefs: {
      AppConstants.keyArchiveRecentSearches: '{"all":["heat","dune"]}'
    });
    await _closeKeyboard(t);
    await _press(t, _right, 5);
    await _press(t, _ok);
    await t.pumpAndSettle();
    expect(hub.recentSearches, isEmpty);
    expect(find.text('heat'), findsNothing);
    expect(_on, 'hub-search-field');
    await _end(t);
  });

  testWidgets('opened with a search: the first title, no keyboard', (t) async {
    final hub = await _start(t, query: ' alien ');
    expect(hub.asked, ['alien']);
    expect(VesperKeyboard.isOpen, isFalse);
    expect(_card(t), 'alien film 0');
    await _end(t);
  });

  testWidgets('the Sources menu shows one source', (t) async {
    await _start(t, query: 'alien');
    await _press(t, _up, 2);
    await _press(t, _right);
    expect(_on, 'hub-search-sources');
    await _press(t, _ok);
    await t.pumpAndSettle();
    expect(find.text('Search sources'), findsOneWidget);
    await t.tap(find.textContaining('Second'));
    await t.pumpAndSettle();
    expect(find.text('alien film 0'), findsNothing);
    expect(_on, 'hub-search-sources');
    await _press(t, _ok);
    await t.pumpAndSettle();
    await t.tap(find.text('All sources'));
    await t.pumpAndSettle();
    expect(find.text('alien film 0'), findsOneWidget);
    await _end(t);
  });

  testWidgets('a phone: the same page, results while typing', (t) async {
    final hub = await _start(t,
        size: const Size(390, 844),
        television: false,
        prefs: {AppConstants.keyArchiveRecentSearches: '{"all":["heat"]}'});
    expect(VesperKeyboard.isOpen, isFalse);
    expect(_handle(t), isNot(Colors.transparent));
    expect(find.text('heat'), findsOneWidget);
    await t.enterText(find.byType(TextField), 'alien');
    await t.pump(const Duration(milliseconds: 451));
    await t.pumpAndSettle();
    expect(hub.asked, ['alien']);
    expect(find.text('alien film 0'), findsOneWidget);
    expect(find.text('alien show 0'), findsOneWidget);
    await t.drag(find.text('alien film 1'), const Offset(-300, 0));
    await t.pumpAndSettle();
    expect(find.text('alien film 0'), findsNothing);
    expect(find.text('alien show 0'), findsOneWidget);
    await t.tap(find.text('Expand catalog').last);
    await t.pumpAndSettle();
    expect(find.byType(ArchiveCatalogScreen), findsOneWidget);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    await t.tap(find.byIcon(Icons.close));
    await t.pumpAndSettle();
    expect(find.byType(PosterCard), findsNothing);
    expect(find.text('alien'), findsOneWidget, reason: 'a recent search');
    expect(t.takeException(), isNull);
    await _end(t);
  });

  testWidgets('a computer: Enter, the arrows, back to the field', (t) async {
    final hub = await _start(t,
        size: const Size(1280, 720),
        television: false,
        platform: TargetPlatform.windows,
        prefs: {AppConstants.keyArchiveRecentSearches: '{"all":["heat"]}'});
    expect(_on, 'hub-search-field');
    await _press(t, _down);
    expect(_on, 'hub-search-recent');
    await _press(t, _up);
    await t.enterText(find.byType(TextField), 'alien');
    await t.testTextInput.receiveAction(TextInputAction.search);
    await t.pumpAndSettle();
    expect(hub.asked, ['alien']);
    expect(_card(t), 'alien film 0');
    await _press(t, _up, 2);
    expect(_on, 'hub-search-field');
    await _press(t, _down);
    expect(_card(t), 'alien film 0');
    expect(t.takeException(), isNull);
    await _end(t);
  });

  for (final wide in [false, true]) {
    for (final language in [
      'en',
      'fr',
      'es',
      'it',
      'el',
      'de',
      'pl',
      'uk',
      'pt'
    ]) {
      testWidgets(
          'fits a TV and a small phone in $language${wide ? ', wide' : ''}',
          (t) async {
        for (final (size, tv) in [
          (const Size(960, 540), true),
          (const Size(360, 640), false),
        ]) {
          await _start(t,
              size: size,
              television: tv,
              language: language,
              query: 'heat',
              prefs: {'wide': wide});
          expect(t.takeException(), isNull, reason: '$language $size');
          if (tv) {
            await _press(t, _right, 12);
            await _press(t, _down);
            await t.pumpAndSettle();
            expect(_card(t), 'heat show 0');
            // The whole row is on screen.
            final card = t.getRect(find.byWidgetPredicate(
                (w) => w is PosterCard && (w.focusNode?.hasFocus ?? false)));
            expect(card.bottom, lessThanOrEqualTo(540));
            expect(t.takeException(), isNull, reason: '$language $size');
          }
          await shot(t,
              'hub_search_${language}_${size.width.round()}${wide ? 'w' : ''}');
          await _end(t);
        }
      });
    }
  }
}
