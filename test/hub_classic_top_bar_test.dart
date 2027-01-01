import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/archive_models.dart';
import 'package:nox_iptv/screens/archive_catalog_screen.dart';
import 'package:nox_iptv/screens/archive_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/utils/hub_look.dart';
import 'package:nox_iptv/utils/route_observer.dart';
import 'package:nox_iptv/widgets/hub_slices.dart';
import 'package:nox_iptv/widgets/poster_card.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Classic has the same bar along the top as Slices and Full picture
/// (Etherune, Discord suggestion, 2026-12-30), and keeps its posters.
const _source = ArchiveSource(
  manifestUrl: 'https://example.com/manifest.json',
  name: 'Bar',
  catalogs: [
    ArchiveCatalog(type: ArchiveType.movie, id: 'popular', name: 'Popular')
  ],
);

class _Service extends ArchiveService {
  _Service(super.storage);
  @override
  List<ArchiveSource> get enabledSources => [_source];
  @override
  List<ArchiveSource> get sources => [_source];
  @override
  Future<void> open() async {}
  @override
  bool canSearch(ArchiveType type) => true;
  @override
  Future<void> loadMore(ArchiveRow row, {bool notify = true}) async {}
  @override
  bool isFavorite(ArchiveSource source, ArchiveMeta meta) => false;
  @override
  List<ArchiveRow> rows(ArchiveType type, {bool includeHidden = false}) => [
        for (final (id, name) in const [
          ('popular', 'Popular'),
          ('top', 'Top Rated'),
        ])
          ArchiveRow(
              source: _source,
              catalog: ArchiveCatalog(type: type, id: id, name: name),
              items: [
                for (var i = 0; i < 12; i++)
                  ArchiveMeta(id: '$id$i', type: type, name: '$name $i')
              ])
      ];
}

Future<_Service> _pump(WidgetTester tester, HubLook look,
    {Size size = const Size(960, 540), double text = 1}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({'vesper_hub_look': look.name});
  final storage = StorageService();
  await storage.init();
  final service = _Service(storage);
  final prefs = AppPreferences(storage);
  await prefs.init();
  prefs.isTelevision = true;
  await tester.pumpWidget(MultiProvider(
      // Another look = another page, not the last one kept.
      key: UniqueKey(),
      providers: [
        ChangeNotifierProvider<ArchiveService>.value(value: service),
        Provider<StorageService>.value(value: storage),
        ChangeNotifierProvider<AppPreferences>.value(value: prefs),
      ],
      child: MaterialApp(
          navigatorObservers: [appRouteObserver],
          theme: ThemeData.dark(),
          builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(text)),
              child: child!),
          home: const ArchiveScreen())));
  await tester.pump();
  await tester.pump();
  return service;
}

Future<void> _press(WidgetTester tester, LogicalKeyboardKey key,
    [int times = 1]) async {
  for (var i = 0; i < times; i++) {
    await tester.sendKeyEvent(key);
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
  }
}

Future<void> _end(WidgetTester tester, _Service service) async {
  expect(tester.takeException(), isNull);
  await tester.pumpWidget(const SizedBox());
  service.dispose();
}

String? get _on => FocusManager.instance.primaryFocus?.debugLabel;
List<String> _bar(WidgetTester tester) => [
      for (final item in tester.widgetList<HubBarItem>(find.byType(HubBarItem)))
        item.label
    ];
String? _poster(WidgetTester tester) => tester
    .widgetList<PosterCard>(find.byType(PosterCard))
    .where((c) => c.focusNode?.hasFocus ?? false)
    .firstOrNull
    ?.title;

void main() {
  testWidgets('the three looks have the same bar', (tester) async {
    final bars = <HubLook, List<String>>{};
    for (final look in HubLook.values) {
      final service = await _pump(tester, look);
      bars[look] = _bar(tester);
      expect(_on, 'archive-rail-first', reason: 'on Movies: ${look.name}');
      await _end(tester, service);
    }
    expect(bars[HubLook.classic],
        ['Movies', 'TV Shows', 'Watch List', 'Search', 'More']);
    expect(bars[HubLook.slices], bars[HubLook.classic]);
    expect(bars[HubLook.full], bars[HubLook.classic]);
  });

  testWidgets('the remote: along the bar, down to the posters, back up',
      (tester) async {
    final service = await _pump(tester, HubLook.classic);
    expect(find.byType(PosterCard), findsWidgets, reason: 'still posters');
    await _press(tester, LogicalKeyboardKey.arrowRight);
    expect(_on, 'archive-rail-shows');
    await _press(tester, LogicalKeyboardKey.arrowLeft, 2);
    expect(_on, 'archive-rail-first', reason: 'the first one is the end');
    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(_poster(tester), 'Popular 0');
    await _press(tester, LogicalKeyboardKey.arrowLeft);
    expect(_poster(tester), 'Popular 0', reason: 'no column at the left');
    await _press(tester, LogicalKeyboardKey.arrowDown);
    await _press(tester, LogicalKeyboardKey.arrowRight, 2);
    expect(_poster(tester), 'Top Rated 2');
    await _press(tester, LogicalKeyboardKey.arrowUp, 2);
    expect(_on, 'archive-rail-first');
    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(_poster(tester), 'Popular 0');
    // Back: the bar first, then out.
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(_on, 'archive-rail-first');
    await _end(tester, service);
  });

  testWidgets('nothing moves aside when the remote leaves the bar',
      (tester) async {
    final service = await _pump(tester, HubLook.classic);
    final title = find.text('Popular');
    final before = tester.getTopLeft(title);
    // In line with the bar's words, and clear of the TV's edge.
    expect(before.dx, HubSliceMetrics.side);
    await _press(tester, LogicalKeyboardKey.arrowDown);
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 30));
      expect(tester.getTopLeft(title).dx, before.dx);
    }
    expect(_bar(tester), contains('TV Shows'));
    await _end(tester, service);
  });

  testWidgets('More > Expand catalog: the row picked opens as a grid',
      (tester) async {
    final service = await _pump(tester, HubLook.classic);
    await _press(tester, LogicalKeyboardKey.arrowRight, 4);
    expect(_on, 'archive-bar-more');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    for (final entry in [
      'Go to row',
      'Customize rows',
      'Refresh',
      'Settings & Sources',
      'Servers'
    ]) {
      expect(find.text(entry), findsOneWidget, reason: entry);
    }
    await tester.tap(find.text('Expand catalog'));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(
        of: find.byType(GridView), matching: find.textContaining('Top Rated')));
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<ArchiveCatalogScreen>(find.byType(ArchiveCatalogScreen))
            .title,
        'Top Rated');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(_on, 'archive-bar-more');
    await _end(tester, service);
  });

  // These tests run on a computer, where the bar has a back arrow: it made the
  // whole bar smaller, which then ended far from the right edge.
  testWidgets('the bar keeps its size and reaches the right edge',
      (tester) async {
    for (final look in HubLook.values) {
      final service = await _pump(tester, look);
      final more = tester.getRect(find.ancestor(
          of: find.text('More'), matching: find.byType(HubBarItem)));
      expect(more.height, 34, reason: look.name);
      expect(more.right, 960 - (HubSliceMetrics.side - 12), reason: look.name);
      await _end(tester, service);
    }
  });

  for (final (size, text) in const [
    (Size(960, 540), 1.0),
    (Size(960, 540), 1.4),
    (Size(1280, 720), 1.0),
    (Size(1920, 1080), 1.0),
    (Size(800, 1280), 1.0),
  ]) {
    testWidgets(
        'Classic fits ${size.width.round()} x ${size.height.round()}, '
        'text $text', (tester) async {
      final service =
          await _pump(tester, HubLook.classic, size: size, text: text);
      for (final item in tester.widgetList(find.byType(HubBarItem))) {
        final rect = tester.getRect(find.byWidget(item));
        expect(rect.left, greaterThanOrEqualTo(0));
        expect(rect.right, lessThanOrEqualTo(size.width));
      }
      await _press(tester, LogicalKeyboardKey.arrowDown);
      final card = tester.getRect(find.byWidgetPredicate(
          (w) => w is PosterCard && (w.focusNode?.hasFocus ?? false)));
      expect(card.bottom, lessThanOrEqualTo(size.height),
          reason: 'the first row shows whole');
      await _end(tester, service);
    });
  }
}
