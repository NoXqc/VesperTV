import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/l10n/l10n.dart';
import 'package:nox_iptv/models/archive_models.dart';
import 'package:nox_iptv/models/hub_collection.dart';
import 'package:nox_iptv/screens/archive_screen.dart';
import 'package:nox_iptv/screens/hub_search_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/archive_stream_session.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/utils/hub_look.dart';
import 'package:nox_iptv/utils/route_observer.dart';
import 'package:nox_iptv/widgets/collection_tile.dart';
import 'package:nox_iptv/widgets/hub_full.dart';
import 'package:nox_iptv/widgets/hub_slices.dart';
import 'package:nox_iptv/widgets/phone_pill_bar.dart';
import 'package:nox_iptv/widgets/tv_dialog_option.dart';
import 'package:nox_iptv/widgets/wide_card_art.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The Media Hub's Collections tab (owner, 2026-12-22: "if a user add a
/// collection (strand or the vesper one or any other) a Collection tab shows
/// at the top"): its tiles hold films and shows, so they are in neither
/// Movies nor TV Shows.
const _source = ArchiveSource(
    manifestUrl: 'https://example.com/manifest.json',
    name: 'Hub',
    catalogs: [
      ArchiveCatalog(type: ArchiveType.movie, id: 'a', name: 'Catalog a')
    ]);

ArchiveMeta _meta(String id) => ArchiveMeta(
    id: id,
    type: ArchiveType.movie,
    name: 'Title $id',
    posterUrl: 'https://img.test/p-$id',
    backgroundUrl: 'https://img.test/$id');

ArchiveRow _tiles(String id, int n) => ArchiveRow(
    source: ArchiveSource(manifestUrl: 'collection://$id', name: id),
    catalog: ArchiveCatalog(type: ArchiveType.movie, id: id, name: id),
    items: [for (var i = 0; i < n; i++) _meta('$id-t$i')],
    customTitle: 'Row $id',
    collection: HubCollection(id: id, title: 'Row $id', folders: const []),
    folders: [
      for (var i = 0; i < n; i++)
        HubFolder(
            id: '$id-f$i',
            title: 'Tile $id$i',
            sources: const [],
            coverUrl: 'https://img.test/c-$id$i',
            backdropUrl: 'https://img.test/b-$id$i')
    ]);

class _Hub extends ArchiveService {
  _Hub(super.storage);
  List<ArchiveRow> tiles = [_tiles('x', 9), _tiles('y', 3), _tiles('z', 6)];
  List<ArchiveRow> titles = [
    ArchiveRow(
        source: _source,
        catalog: _source.catalogs.first,
        items: [for (var i = 0; i < 12; i++) _meta('a$i')])
  ];
  List<ArchiveSource> all = [_source];
  String? asked;

  void change(void Function() how) {
    how();
    notifyListeners();
  }

  @override
  List<ArchiveSource> get enabledSources => all;
  @override
  List<ArchiveSource> get sources => all;
  @override
  Future<void> open() async {}
  @override
  Future<ArchiveMeta?> meta(ArchiveSource source, ArchiveMeta preview,
          {bool registerIdentities = true}) async =>
      null;
  @override
  List<ArchiveRow> rows(ArchiveType type, {bool includeHidden = false}) =>
      type == ArchiveType.movie ? titles : const [];
  @override
  List<ArchiveRow> collectionRows() => tiles;
  @override
  Set<String> collectionRowKeys() => const {};
  @override
  bool canSearch(ArchiveType type) => true;
  @override
  List<String> genres(ArchiveType type) => const ['Drama'];
  @override
  bool isFavorite(ArchiveSource source, ArchiveMeta meta) => false;
  @override
  Future<List<ArchiveRow>> searchRows(ArchiveType type, String q,
      {bool? underOther,
      void Function(List<ArchiveRow>)? onRows,
      void Function(String, String, ArchiveSourceStatus)? onStatus,
      bool Function()? isCurrent}) async {
    asked = q;
    return const [];
  }

  @override
  Future<void> setCollectionEnabled(String id, bool on) async =>
      change(() => tiles = [
            for (final r in tiles)
              if (r.collection!.id != id) r
          ]);
  @override
  Future<void> loadMore(ArchiveRow row, {bool notify = true}) async {}
}

/// The tile or title the remote is on, whichever look draws it.
String? _on(WidgetTester t) {
  for (final w in t.widgetList(find.byWidgetPredicate(
      (w) => w is HubFullCard || w is HubSliceCard || w is CollectionTile))) {
    final (node, name) = switch (w) {
      HubFullCard(:final focusNode, :final label) => (focusNode, label),
      HubSliceCard(:final focusNode, :final meta) => (focusNode, meta.name),
      CollectionTile(:final focusNode, :final folder) => (
          focusNode,
          folder.title
        ),
      _ => throw StateError('$w'),
    };
    if (node.hasFocus) return name;
  }
  return null;
}

HubBarItem _bar(WidgetTester t, String label) => t.widget<HubBarItem>(
    find.byWidgetPredicate((w) => w is HubBarItem && w.label == label));

Future<void> _press(WidgetTester t, LogicalKeyboardKey key,
    [int times = 1]) async {
  for (var i = 0; i < times; i++) {
    await t.sendKeyEvent(key);
    for (var k = 0; k < 4; k++) {
      await t.pump();
    }
  }
}

Future<void> _rest(WidgetTester t) async {
  await t.pump(const Duration(milliseconds: 701));
  for (var i = 0; i < 10; i++) {
    await t.pump(const Duration(milliseconds: 50));
  }
}

const _ok = LogicalKeyboardKey.select;
const _left = LogicalKeyboardKey.arrowLeft;
const _right = LogicalKeyboardKey.arrowRight;
const _up = LogicalKeyboardKey.arrowUp;
const _down = LogicalKeyboardKey.arrowDown;

Future<_Hub> _start(WidgetTester t, HubLook look,
    {Size size = const Size(960, 540),
    bool television = true,
    void Function(_Hub hub)? setUp}) async {
  t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  SharedPreferences.setMockInitialValues({'vesper_hub_look': look.name});
  final storage = StorageService();
  await storage.init();
  final hub = _Hub(storage);
  setUp?.call(hub);
  final preferences = AppPreferences(storage);
  await preferences.init();
  preferences.isTelevision = television;
  await t.pumpWidget(MultiProvider(
      providers: [
        Provider<StorageService>.value(value: storage),
        ChangeNotifierProvider<ArchiveService>.value(value: hub),
        ChangeNotifierProvider<AppPreferences>.value(value: preferences),
      ],
      child: MaterialApp(
          navigatorObservers: [appRouteObserver],
          theme: ThemeData.dark(),
          home: const ArchiveScreen())));
  for (var i = 0; i < 6; i++) {
    await t.pump();
  }
  return hub;
}

/// Up to the bar's Movies, then over to Collections.
Future<void> _openTab(WidgetTester t) async {
  await _press(t, _up, 3);
  expect(_bar(t, 'Movies').focusNode.hasFocus, isTrue);
  await _press(t, _right, 2);
  expect(_bar(t, 'Collections').focusNode.hasFocus, isTrue);
  await _press(t, _ok);
}

Future<void> _end(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(seconds: 3));
}

void main() {
  tearDown(HubBackdrops.clear);

  for (final look in [HubLook.slices, HubLook.full]) {
    group(look.name, () {
      testWidgets('its own tab after TV Shows, its tiles nowhere else',
          (t) async {
        await _start(t, look);
        expect([
          for (final w in t.widgetList<HubBarItem>(find.byType(HubBarItem)))
            w.label
        ], [
          'Movies', 'TV Shows', 'Collections', 'Watch List', //
          'Search', 'Genres', 'More'
        ]);
        expect(_bar(t, 'Movies').focusNode.hasFocus, isTrue);
        await _press(t, _down);
        expect(_on(t), 'Title a0');
        expect(find.textContaining('Row x', findRichText: true), findsNothing);
        await _press(t, _down);
        expect(_on(t), 'Title a0', reason: 'no tiles under the titles');

        await _openTab(t);
        expect(_bar(t, 'Collections').active, isTrue);
        expect(_bar(t, 'Movies').active, isFalse);
        expect(
            find.textContaining('Row x', findRichText: true), findsOneWidget);
        expect(
            find.byWidgetPredicate(
                (w) => w is HubBarItem && w.label == 'Genres'),
            findsNothing,
            reason: 'a genre belongs to films or shows');
        await _press(t, _down);
        expect(_on(t), 'Tile x0');
        await _press(t, _right, 2);
        expect(_on(t), 'Tile x2');
        await _press(t, _down);
        expect(_on(t), 'Tile y0');
        await _press(t, _down);
        expect(_on(t), 'Tile z0');
        await _press(t, _up, 2);
        expect(_on(t), 'Tile x2');
        // Up from the first row = its own tab, Left twice = Movies again.
        await _press(t, _up);
        expect(_bar(t, 'Collections').focusNode.hasFocus, isTrue);
        await _press(t, _left, 2);
        await _press(t, _ok);
        await _press(t, _down);
        expect(_on(t), 'Title a0');
        expect(t.takeException(), isNull);
        await _end(t);
      });

      testWidgets('no collection, no tab', (t) async {
        final hub = await _start(t, look, setUp: (h) => h.tiles = []);
        expect(find.text('Collections'), findsNothing);
        hub.change(() => hub.tiles = [_tiles('x', 2)]);
        await t.pump();
        expect(find.text('Collections'), findsOneWidget,
            reason: 'added: it is there at once');
        await _end(t);
      });

      testWidgets('the last collection turned off: back on Movies', (t) async {
        final hub =
            await _start(t, look, setUp: (h) => h.tiles = [_tiles('x', 4)]);
        await _openTab(t);
        await _press(t, _down);
        expect(_on(t), 'Tile x0');
        await hub.setCollectionEnabled('x', false);
        await _rest(t);
        expect(find.text('Collections'), findsNothing);
        expect(_bar(t, 'Movies').active, isTrue);
        expect(_bar(t, 'Movies').focusNode.hasFocus, isTrue);
        await _press(t, _down);
        expect(_on(t), 'Title a0');
        expect(t.takeException(), isNull);
        await _end(t);
      });

      testWidgets('every catalog is in a collection: Movies says so',
          (t) async {
        await _start(t, look, setUp: (h) => h.titles = []);
        expect(find.text('All your catalogs are in your collections.'),
            findsOneWidget);
        await _press(t, _down);
        await _press(t, _ok);
        expect(_bar(t, 'Collections').active, isTrue);
        expect(_bar(t, 'Collections').focusNode.hasFocus, isTrue);
        await _press(t, _down);
        expect(_on(t), 'Tile x0');
        await _end(t);
      });

      testWidgets('nothing but collections (no source): opens on them',
          (t) async {
        await _start(t, look, setUp: (h) {
          h.titles = [];
          h.all = [];
        });
        await _rest(t);
        expect(_bar(t, 'Collections').active, isTrue);
        expect(find.text('Add a source'), findsNothing);
        // The remote on its own name in the bar, not on Movies.
        expect(_bar(t, 'Collections').focusNode.hasFocus, isTrue);
        await _press(t, _down);
        expect(_on(t), 'Tile x0');
        await _end(t);
      });

      testWidgets('More > Go to row goes to a collection', (t) async {
        await _start(t, look);
        await _openTab(t);
        await _press(t, _right, 6);
        expect(_bar(t, 'More').focusNode.hasFocus, isTrue);
        await _press(t, _ok);
        await t.pumpAndSettle();
        expect(find.widgetWithText(TvDialogOption, 'Newest'), findsNothing);
        await t.tap(find.widgetWithText(TvDialogOption, 'Go to row'));
        await t.pumpAndSettle();
        await t.tap(find.text('Row z').last);
        await t.pumpAndSettle();
        expect(_bar(t, 'Collections').active, isTrue);
        expect(_on(t), 'Tile z0');
        await _end(t);
      });
    });
  }

  testWidgets('the bar fits in every language, on both kinds of page',
      (t) async {
    addTearDown(() => L10n.apply('en'));
    for (final code in ['en', 'fr', 'es', 'it', 'el', 'de', 'pl', 'uk', 'pt']) {
      await L10n.apply(code);
      for (final size in const [Size(960, 540), Size(800, 1180)]) {
        await _start(t, HubLook.slices, size: size);
        expect(t.takeException(), isNull, reason: '$code $size');
        final last = t.getRect(find.byType(HubBarItem).last);
        expect(last.right, lessThanOrEqualTo(size.width - 35.5),
            reason: '$code $size');
        await _end(t);
      }
    }
  });

  testWidgets('Slices: three whole rows of tiles, moved only when left',
      (t) async {
    for (final size in const [
      Size(960, 540),
      Size(1280, 720),
      Size(1920, 1080)
    ]) {
      await _start(t, HubLook.slices,
          size: size,
          setUp: (h) => h.tiles = [
                for (final id in ['a', 'b', 'c', 'd', 'e']) _tiles(id, 14)
              ]);
      await _openTab(t);
      await _press(t, _down);
      Set<String> rows() {
        final seen = <String>{};
        for (final e in find.byType(HubFullCard).evaluate()) {
          final card = e.widget as HubFullCard;
          final box = e.renderObject! as RenderBox;
          final r = box.localToGlobal(Offset.zero) & box.size;
          final right = r.right - card.metrics.gap;
          if (right <= 48.6 || r.left >= size.width - 48.6) continue;
          if (r.bottom <= 0 || r.top >= size.height) continue;
          final what = '${card.label} on $size: $r';
          expect(r.left, greaterThanOrEqualTo(47.4), reason: what);
          expect(right, lessThanOrEqualTo(size.width - 47.4), reason: what);
          expect(r.top, greaterThan(60), reason: what);
          expect(r.bottom, lessThanOrEqualTo(size.height * 0.96 + 1.5),
              reason: what);
          seen.add(card.label.substring(5, 6));
        }
        return seen;
      }

      expect(_on(t), 'Tile a0');
      expect(rows(), {'a', 'b', 'c'});
      await _press(t, _down, 2);
      expect(_on(t), 'Tile c0');
      expect(rows(), {'a', 'b', 'c'}, reason: 'still on the screen');
      await _press(t, _down);
      expect(_on(t), 'Tile d0');
      expect(rows(), {'b', 'c', 'd'});
      await _press(t, _right, 11);
      expect(_on(t), 'Tile d11');
      rows();
      await _press(t, _down);
      expect(rows(), {'c', 'd', 'e'});
      await _press(t, _up);
      expect(_on(t), 'Tile d11');
      expect(rows(), {'c', 'd', 'e'});
      await _press(t, _up, 3);
      expect(_on(t), 'Tile a0');
      expect(rows(), {'a', 'b', 'c'});
      expect(t.takeException(), isNull);
      await _end(t);
    }
  });

  testWidgets('Classic: in the side menu', (t) async {
    await _start(t, HubLook.classic, size: const Size(1280, 720));
    expect(find.byType(CollectionTile), findsNothing);
    await _press(t, _down, 2);
    await _press(t, _ok);
    await _press(t, _right);
    expect(_on(t), 'Tile x0');
    expect(t.takeException(), isNull);
    await _end(t);
  });

  testWidgets('a phone: in the pill; its search is a page of its own',
      (t) async {
    final hub = await _start(t, HubLook.slices,
        size: const Size(390, 844), television: false);
    PhonePillSlot slot(String label) => t.widget<PhonePillSlot>(
        find.byWidgetPredicate((w) => w is PhonePillSlot && w.label == label));
    expect(slot('Movies').selected, isTrue);
    await t.tap(find.text('Collections'));
    await _rest(t);
    expect(slot('Collections').selected, isTrue);
    expect(slot('Movies').selected, isFalse);
    expect(find.byType(CollectionTile), findsWidgets);
    expect(find.text('Row x'), findsOneWidget);
    expect(t.takeException(), isNull);
    expect(
        t.getTopLeft(find.text('Row y')).dy -
            t.getTopLeft(find.text('Row x')).dy,
        lessThan(240),
        reason: 'no poster-high gap under a row');

    await t.tap(find.text('Search'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), 'heat');
    await t.testTextInput.receiveAction(TextInputAction.search);
    await t.pumpAndSettle();
    expect(hub.asked, 'heat');
    // Back = where it was.
    Navigator.of(t.element(find.byType(HubSearchScreen))).pop();
    await _rest(t);
    expect(slot('Collections').selected, isTrue);
    await _end(t);
  });
}
