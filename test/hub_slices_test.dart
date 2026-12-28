import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/archive_library.dart';
import 'package:nox_iptv/models/archive_models.dart';
import 'package:nox_iptv/models/hub_collection.dart';
import 'package:nox_iptv/screens/archive_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/hub_digital_releases.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/utils/hub_look.dart';
import 'package:nox_iptv/utils/route_observer.dart';
import 'package:nox_iptv/widgets/card_trailer.dart';
import 'package:nox_iptv/widgets/hub_full.dart';
import 'package:nox_iptv/widgets/hub_slices.dart';
import 'package:nox_iptv/widgets/hub_spotlight.dart';
import 'package:nox_iptv/widgets/poster_card.dart';
import 'package:nox_iptv/widgets/trimmed_logo.dart';
import 'package:nox_iptv/widgets/wide_card_art.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _source = ArchiveSource(
  manifestUrl: 'https://example.com/manifest.json',
  name: 'Slices',
  catalogs: [
    ArchiveCatalog(type: ArchiveType.movie, id: 'popular', name: 'Popular')
  ],
);

ArchiveMeta _meta(String id, {String? name, bool picture = true}) =>
    ArchiveMeta(
        id: id,
        type: ArchiveType.movie,
        name: name ?? 'Title $id',
        backgroundUrl: picture ? 'https://img.test/$id' : null,
        rating: '7.6',
        runtime: '120 min',
        year: '2026',
        genres: const ['Drama']);

class _Rows extends ArchiveService {
  _Rows(super.storage);
  bool empty = false;
  bool tiles = false;
  bool slides = false;

  @override
  ArchiveSource? get whatsNewSource =>
      slides ? HubDigitalReleases.source : null;
  @override
  Future<List<ArchiveMeta>> whatsNewSlides(ArchiveType type) async => [
        for (var i = 0; i < 3; i++)
          ArchiveMeta(
              id: '${type.wire}-$i',
              type: type,
              name: 'New ${type.wire} $i',
              description: 'What it is about.',
              year: '2026')
      ];

  static ArchiveRow catalog(String id, int n) => ArchiveRow(
      source: _source,
      catalog:
          ArchiveCatalog(type: ArchiveType.movie, id: id, name: 'Catalog $id'),
      items: [for (var i = 0; i < n; i++) _meta('$id-$i', picture: i != 3)]);

  final entries = <ArchiveRow>[
    ArchiveRow(
        source: _source,
        catalog: const ArchiveCatalog(
            type: ArchiveType.movie, id: 'resume', name: 'Continue watching'),
        items: [
          for (var i = 0; i < 5; i++) _meta('c$i')
        ],
        continuations: [
          for (var i = 0; i < 5; i++)
            ArchiveContinueItem(
                source: _source,
                meta: _meta('c$i'),
                progress: 0.25,
                resume: true)
        ]),
    catalog('a', 40),
    ArchiveRow(
        source: HubDigitalReleases.source,
        catalog: HubDigitalReleases.source.catalogs.first,
        items: [for (var i = 0; i < 8; i++) _meta('n$i')]),
    catalog('b', 12),
  ];

  @override
  List<ArchiveSource> get enabledSources => [_source];
  @override
  List<ArchiveSource> get sources => [_source];
  @override
  Future<void> open() async {}
  @override
  List<ArchiveRow> rows(ArchiveType type, {bool includeHidden = false}) =>
      empty || type != ArchiveType.movie ? const [] : entries;
  @override
  List<ArchiveRow> collectionRows() => [
        if (tiles)
          ArchiveRow(
              source: _source,
              catalog: _source.catalogs.first,
              items: [for (var i = 0; i < 9; i++) _meta('t$i')],
              customTitle: 'Streaming',
              collection:
                  const HubCollection(id: 'x', title: 'Streaming', folders: []),
              folders: [
                for (var i = 0; i < 9; i++)
                  HubFolder(id: 'f$i', title: 'Tile $i', sources: const [])
              ])
      ];
  @override
  bool canSearch(ArchiveType type) => true;
  @override
  bool isFavorite(ArchiveSource source, ArchiveMeta meta) => false;
  @override
  Future<void> loadMore(ArchiveRow row, {bool notify = true}) async {}
}

Finder get _focusedCard =>
    find.byWidgetPredicate((w) => w is HubSliceCard && w.focusNode.hasFocus);
String _on(WidgetTester t) => t.widget<HubSliceCard>(_focusedCard).meta.id;
List<String> _open(WidgetTester t) => [
      for (final c in t.widgetList<HubSliceCard>(find.byType(HubSliceCard)))
        if (c.open) c.meta.id
    ];

Future<void> _press(WidgetTester t, LogicalKeyboardKey key,
    [int times = 1]) async {
  for (var i = 0; i < times; i++) {
    await t.sendKeyEvent(key);
    await t.pump();
    await t.pump();
    await t.pump();
  }
}

/// The remote rests: the slice opens and its animation ends.
Future<void> _rest(WidgetTester t) async {
  await t.pump(const Duration(milliseconds: 701));
  await t.pump();
  for (var i = 0; i < 8; i++) {
    await t.pump(const Duration(milliseconds: 50));
  }
}

const _left = LogicalKeyboardKey.arrowLeft;
const _right = LogicalKeyboardKey.arrowRight;
const _up = LogicalKeyboardKey.arrowUp;
const _down = LogicalKeyboardKey.arrowDown;

/// The page opens with the remote on Movies in the bar; [enter] = Down from
/// there, on the first title.
Future<_Rows> _start(WidgetTester t,
    {Size size = const Size(960, 540),
    bool enter = true,
    Map<String, Object> prefs = const {},
    void Function(_Rows)? setUp}) async {
  SliceRest.now = t.binding.clock.now;
  addTearDown(() => SliceRest.now = DateTime.now);
  t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  SharedPreferences.setMockInitialValues(prefs);
  final storage = StorageService();
  await storage.init();
  final service = _Rows(storage);
  setUp?.call(service);
  final preferences = AppPreferences(storage)..isTelevision = true;
  await t.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<ArchiveService>.value(value: service),
        ChangeNotifierProvider<AppPreferences>.value(value: preferences),
      ],
      child: MaterialApp(
          navigatorObservers: [appRouteObserver],
          theme: ThemeData.dark(),
          home: const ArchiveScreen())));
  for (var i = 0; i < 4; i++) {
    await t.pump();
  }
  if (enter) await _press(t, _down);
  return service;
}

/// The bar's entry the remote is on.
String? _onBar(WidgetTester t) => t
    .widgetList<HubBarItem>(find.byType(HubBarItem))
    .where((b) => b.focusNode.hasFocus)
    .firstOrNull
    ?.label;

Future<void> _end(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(seconds: 3));
}

void main() {
  tearDown(() => CardTrailer.debugFind = null);

  group('sizes', () {
    test('the open slice is a video\'s shape, five fit on every screen', () {
      for (final size in const [
        Size(960, 540),
        Size(1280, 720),
        Size(1920, 1080),
        Size(1024, 768)
      ]) {
        final m = HubSliceMetrics.of(size);
        expect(m.open / m.height, closeTo(16 / 9, 0.001), reason: '$size');
        // The open one and a neighbour on each side always fit.
        expect(m.open + 2 * m.slot + 2 * HubSliceMetrics.side,
            lessThanOrEqualTo(size.width),
            reason: '$size');
        expect(m.closed, greaterThan(78), reason: '$size');
      }
    });

    test('a row moves only as far as it must', () {
      final m = HubSliceMetrics.of(const Size(960, 540));
      expect(m.revealOpen(0, 0, 40), 0);
      expect(m.revealOpen(0, 1, 40), 0);
      final far = m.revealOpen(0, 20, 40);
      final start = HubSliceMetrics.side + 20 * m.slot - far;
      expect(start, greaterThanOrEqualTo(m.slot + HubSliceMetrics.side - 0.1));
      expect(start + m.open + m.slot + HubSliceMetrics.side,
          lessThanOrEqualTo(960.1));
      expect(m.revealOpen(far, 20, 40), far);
    });
  });

  testWidgets('a logo too dark for a dark page is told apart', (t) async {
    Future<bool> dark(String url, Color color) async {
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawRect(
          const Rect.fromLTWH(10, 10, 60, 20), Paint()..color = color);
      final image = await recorder.endRecording().toImage(80, 40);
      expect(await TrimmedLogo.measure(url, image),
          const Rect.fromLTWH(10, 10, 60, 20));
      image.dispose();
      return TrimmedLogo.isDark(url);
    }

    await t.runAsync(() async {
      expect(await dark('navy', const Color(0xFF3C5572)), isTrue);
      expect(await dark('maroon', const Color(0xFF6E1428)), isTrue);
      expect(await dark('red', const Color(0xFFC62B00)), isFalse);
      expect(await dark('white', const Color(0xFFFFFFFF)), isFalse);
    });
  });

  // Owner, 2026-12-24: "Focus jumps into the first row in Movies. I feel like
  // it should stay on Movies so people don't have to come back to the top and
  // go to series or what's new".
  testWidgets('the remote starts on Movies and stays there', (t) async {
    await _start(t, enter: false);
    expect(_onBar(t), 'Movies');
    await _rest(t);
    await t.pump(const Duration(seconds: 2));
    expect(_onBar(t), 'Movies');
    expect(_open(t), isEmpty, reason: 'nothing opens under it');
    // The first row is the large one all the same.
    final m = HubSliceMetrics.of(const Size(960, 540));
    final first =
        find.byWidgetPredicate((w) => w is HubSliceCard && w.meta.id == 'c0');
    expect(t.getSize(first).height, closeTo(m.height, 12));
    // One press to TV Shows; Down = the titles.
    await _press(t, _right);
    expect(_onBar(t), 'TV Shows');
    await _press(t, _left);
    await _press(t, _down);
    expect(_on(t), 'c0');
    expect(t.takeException(), isNull);
    await _end(t);
  });

  testWidgets('Down = the first title; it opens once the remote rests',
      (t) async {
    await _start(t);
    expect(find.byType(PosterCard), findsNothing);
    expect(_on(t), 'c0');
    expect(_open(t), isEmpty);
    await _rest(t);
    expect(_open(t), ['c0']);
    final m = HubSliceMetrics.of(const Size(960, 540));
    expect(t.getSize(_focusedCard).width, closeTo(m.open + 5, 0.5));
    expect(
        find.textContaining('90 min left', findRichText: true), findsOneWidget);
    await _end(t);
  });

  testWidgets('a steady pace moves the frame only; nothing opens or folds',
      (t) async {
    await _start(t);
    await _rest(t);
    await t.pump(const Duration(seconds: 2));
    for (final (ms, id) in [(390, 'c1'), (450, 'c2'), (380, 'c3')]) {
      await _press(t, _right);
      expect(_on(t), id);
      await t.pump(Duration(milliseconds: ms));
      expect(_open(t), ['c0'], reason: 'still the first one at $id');
    }
    await _rest(t);
    expect(_open(t), ['c3']);
    await _end(t);
  });

  testWidgets('one press opens the slice soon', (t) async {
    await _start(t);
    await _rest(t);
    await t.pump(const Duration(seconds: 2));
    await _press(t, _right);
    await t.pump(SliceRest.quick);
    await t.pump();
    expect(_open(t), ['c1']);
    await _end(t);
  });

  test('the rest follows the viewer\'s own pace', () {
    addTearDown(() => SliceRest.now = DateTime.now);
    var at = DateTime(2026);
    SliceRest.now = () => at;
    final rest = SliceRest();
    int after(int ms) {
      at = at.add(Duration(milliseconds: ms));
      return rest.step().inMilliseconds;
    }

    expect(after(0), 400);
    expect(rest.warm.inMilliseconds, 150);
    // Moving along a row, unevenly: always later than the next press.
    var next = after(420);
    for (final gap in [480, 390, 460, 510, 430, 440]) {
      expect(next, greaterThan(gap));
      next = after(gap);
    }
    expect(after(900), 650);
    expect(rest.warm, WideCardArt.warmAfter, reason: 'passed by: not asked');
    // A held arrow soon counts as fast again.
    after(80);
    after(80);
    expect(after(80), 400);
    // Stood still, then one press; a clock set back counts as that too.
    expect(after(1000), 400);
    expect(after(-60000), 400);
  });

  testWidgets('a long row: the frame stays on screen both ways', (t) async {
    await _start(t);
    await _press(t, _down, 2);
    expect(_on(t), 'a-0');
    void onScreen() {
      final r = t.getRect(_focusedCard);
      expect(r.left, greaterThanOrEqualTo(-0.5));
      expect(r.right, lessThanOrEqualTo(960.5));
    }

    for (var i = 1; i <= 25; i++) {
      await _press(t, _right);
      expect(_on(t), 'a-$i');
      onScreen();
      if (i % 9 == 0) {
        await _rest(t);
        expect(_open(t), ['a-$i']);
        onScreen();
      }
    }
    for (var i = 24; i >= 0; i--) {
      await _press(t, _left);
      expect(_on(t), 'a-$i');
      onScreen();
    }
    // The first one is the end: no column at its left.
    await _press(t, _left);
    expect(_on(t), 'a-0');
    // The last one too, open, with the row at its end.
    await _press(t, _right, 39);
    await _rest(t);
    expect(_open(t), ['a-39']);
    onScreen();
    await _end(t);
  });

  testWidgets("What's New is the second row; no slides, no entry in the bar",
      (t) async {
    await _start(t);
    await _press(t, _down);
    expect(_on(t), 'n0');
    expect(
        t
            .widgetList<HubBarItem>(find.byType(HubBarItem))
            .map((b) => b.label)
            .contains("What's New"),
        isFalse);
    await _end(t);
  });

  testWidgets('Up from the first row = the bar, Down = back, Back = the bar',
      (t) async {
    await _start(t);
    await _rest(t);
    await _press(t, _up, 2);
    expect(
        t
            .widgetList<HubBarItem>(find.byType(HubBarItem))
            .where((b) => b.focusNode.hasFocus)
            .map((b) => b.label),
        ['Movies']);
    // The open slice waits as it was.
    expect(_open(t), ['c0']);
    await _press(t, _down);
    expect(_on(t), 'c0');
    await _press(t, _down);
    await t.binding.handlePopRoute();
    await t.pump();
    await t.pump();
    expect(_focusedCard, findsNothing);
    expect(find.byType(ArchiveScreen), findsOneWidget);
    await _end(t);
  });

  testWidgets('one open slice on the page: a new row folds the last one',
      (t) async {
    await _start(t);
    await _rest(t);
    await _press(t, _down);
    expect(_open(t), isEmpty);
    await _rest(t);
    expect(_open(t), ['n0']);
    await _end(t);
  });

  testWidgets('trailers are looked up only once the remote rests', (t) async {
    final asked = <String>[];
    CardTrailer.debugFind = (meta) async {
      asked.add(meta.id);
      return null;
    };
    await _start(t, prefs: {'vesper_card_trailers': true});
    await _press(t, _right, 4);
    expect(asked, isEmpty);
    await _rest(t);
    expect(asked.toSet().difference({'c4'}), isEmpty);
    await _end(t);
  });

  testWidgets('Classic is still there; so is a phone\'s own layout', (t) async {
    await _start(t, prefs: {'vesper_hub_look': HubLook.classic.name});
    expect(find.byType(HubSliceCard), findsNothing);
    expect(find.byType(PosterCard), findsWidgets);
    await _end(t);
    await _start(t, size: const Size(400, 850));
    expect(find.byType(HubSliceCard), findsNothing);
    await _end(t);
  });

  testWidgets("the bar's What's New is a full page slideshow", (t) async {
    for (final size in const [Size(960, 540), Size(1920, 1080)]) {
      await _start(t, size: size, setUp: (s) => s.slides = true);
      expect(find.byType(HubSpotlight), findsNothing);
      await _press(t, _up, 2);
      await _press(t, _right, 2);
      await _press(t, LogicalKeyboardKey.select);
      await t.pump(const Duration(seconds: 1));
      String tab() => t
          .widgetList<HubBarItem>(find.byType(HubBarItem))
          .where((b) => b.active)
          .map((b) => b.label)
          .join('+');
      HubSpotlight show() => t.widget<HubSpotlight>(find.byType(HubSpotlight));
      expect(tab(), "What's New");
      // The whole screen, behind the bar; no rows.
      expect(t.getRect(find.byType(HubSpotlight)), Offset.zero & size);
      expect(find.byType(HubSliceCard), findsNothing);
      // Films and shows take turns.
      expect(show().items.map((m) => m.id), [
        'movie-0',
        'series-0',
        'movie-1',
        'series-1',
        'movie-2',
        'series-2'
      ]);
      expect(show().playFocusNode!.hasFocus, isTrue);
      expect(find.text('New movie 0'), findsOneWidget);
      // Play, More info, Previous, Next: OK on Next = the next slide.
      await _press(t, _right, 3);
      await _press(t, LogicalKeyboardKey.select);
      await t.pump(const Duration(seconds: 1));
      expect(find.text('New series 0'), findsOneWidget);
      await _press(t, _left);
      await _press(t, LogicalKeyboardKey.select, 2);
      await t.pump(const Duration(seconds: 1));
      expect(find.text('New series 2'), findsOneWidget);
      // It moves on by itself too.
      await t.pump(const Duration(seconds: 8));
      await t.pump(const Duration(seconds: 1));
      expect(find.text('New movie 0'), findsOneWidget);
      // Down has nowhere to go; Up = the bar; Down = Play again.
      await _press(t, _down);
      expect(find.byType(HubSpotlight), findsOneWidget);
      await _press(t, _up);
      expect(show().playFocusNode!.hasFocus, isFalse);
      await _press(t, _down);
      expect(show().playFocusNode!.hasFocus, isTrue);
      // Back = the bar first, then Movies is the page it was.
      await t.binding.handlePopRoute();
      await t.pump();
      await t.pump();
      expect(find.byType(ArchiveScreen), findsOneWidget);
      await _press(t, _left, 2);
      await _press(t, LogicalKeyboardKey.select);
      await t.pump(const Duration(milliseconds: 50));
      expect(tab(), 'Movies');
      expect(find.byType(HubSpotlight), findsNothing);
      await _press(t, _down);
      expect(_on(t), 'c0');
      expect(t.takeException(), isNull);
      await _end(t);
    }
  });

  testWidgets(
      'nothing loaded: the remote has the bar and the Refresh button; '
      'it stays on Movies when the rows come in', (t) async {
    final service = await _start(t, enter: false, setUp: (s) => s.empty = true);
    bool barHas() => t
        .widgetList<HubBarItem>(find.byType(HubBarItem))
        .any((b) => b.focusNode.hasFocus);
    expect(barHas(), isTrue);
    service.empty = false;
    service.notifyListeners();
    for (var i = 0; i < 4; i++) {
      await t.pump();
    }
    expect(_onBar(t), 'Movies');
    await _press(t, _down);
    expect(_on(t), 'c0');
    await _end(t);

    // Used before they came: it stays where the viewer put it.
    final late = await _start(t, enter: false, setUp: (s) => s.empty = true);
    await _press(t, _down);
    expect(barHas(), isFalse, reason: 'on Refresh');
    await _press(t, _up);
    expect(barHas(), isTrue);
    await _press(t, _right);
    late.empty = false;
    late.notifyListeners();
    for (var i = 0; i < 4; i++) {
      await t.pump();
    }
    expect(barHas(), isTrue);
    await _end(t);
  });

  testWidgets('a collection has its tiles on a page of their own', (t) async {
    await _start(t, setUp: (s) => s.tiles = true);
    await _rest(t);
    await _press(t, _down, 2);
    expect(_on(t), 'a-0', reason: 'no tiles between the titles');
    await _press(t, _up, 4);
    await _press(t, _right, 2);
    await _press(t, LogicalKeyboardKey.select);
    await _press(t, _down);
    HubFullCard? tile() => t
        .widgetList<HubFullCard>(find.byType(HubFullCard))
        .where((c) => c.focusNode.hasFocus)
        .firstOrNull;
    expect(tile()?.label, 'Tile 0');
    expect(_open(t), isEmpty);
    await _press(t, _right);
    expect(tile()?.label, 'Tile 1');
    // Back to the films, where they were left.
    await _press(t, _up);
    await _press(t, _left, 2);
    await _press(t, LogicalKeyboardKey.select);
    await _press(t, _down);
    expect(_on(t), 'c0');
    expect(t.takeException(), isNull);
    await _end(t);
  });

  testWidgets('no card is ever cut: not the next row, not at the sides',
      (t) async {
    for (final size in const [
      Size(960, 540),
      Size(1280, 720),
      Size(1920, 1080)
    ]) {
      await _start(t, size: size);
      var small = 0;
      void whole(String when) {
        const side = HubSliceMetrics.side;
        final list = t.getRect(find.byType(CustomScrollView).first);
        for (final e in find.byType(HubSliceCard).evaluate()) {
          final card = e.widget as HubSliceCard;
          final box = e.renderObject! as RenderBox;
          final r = box.localToGlobal(Offset.zero) & box.size;
          // Without the gap at its right, and only what shows.
          final right = r.right - card.metrics.gap;
          if (right <= side + 0.6 || r.left >= size.width - side - 0.6) {
            continue;
          }
          if (r.bottom <= list.top + 0.6 || r.top >= size.height) continue;
          final what = '${card.meta.id} $when on $size: $r';
          expect(r.top, greaterThanOrEqualTo(list.top - 0.6), reason: what);
          expect(r.bottom, lessThanOrEqualTo(size.height * 0.96 + 1.5),
              reason: what);
          expect(r.left, greaterThanOrEqualTo(side - 0.6), reason: what);
          expect(right, lessThanOrEqualTo(size.width - side + 0.6),
              reason: what);
          if (card.metrics.compact) small++;
        }
      }

      whole('at the start');
      await _rest(t);
      whole('first open');
      expect(small, greaterThan(0), reason: 'the next row shows, whole');
      for (var row = 0; row < 5; row++) {
        for (var i = 0; i < 6; i++) {
          await _press(t, _right);
          whole('row $row, moving $i');
          if (i.isOdd) {
            await _rest(t);
            whole('row $row, open $i');
          }
        }
        await _press(t, _down);
        whole('down from $row');
      }
      for (var row = 5; row > 0; row--) {
        await _press(t, _up);
        whole('up $row');
        await _rest(t);
        whole('up $row, open');
      }
      expect(t.takeException(), isNull);
      await _end(t);
    }
  });

  testWidgets('a row folded with its eye: the rows after it still show whole',
      (t) async {
    await _start(t);
    await _press(t, _up);
    await _press(t, LogicalKeyboardKey.select);
    expect(
        t
            .widgetList<HubSliceCard>(find.byType(HubSliceCard))
            .where((c) => c.meta.id.startsWith('c')),
        isEmpty);
    await _press(t, _down);
    expect(_on(t), 'n0');
    await _press(t, _up);
    expect(_focusedCard, findsNothing);
    await _press(t, LogicalKeyboardKey.select);
    await _press(t, _down);
    expect(_on(t), 'c0');
    expect(t.takeException(), isNull);
    await _end(t);
  });

  testWidgets('no overflow on the usual screens', (t) async {
    for (final size in const [
      Size(960, 540),
      Size(1280, 720),
      Size(1920, 1080)
    ]) {
      await _start(t, size: size);
      await _rest(t);
      await _press(t, _down, 3);
      await _rest(t);
      expect(t.takeException(), isNull, reason: '$size');
      await _end(t);
    }
  });
}
