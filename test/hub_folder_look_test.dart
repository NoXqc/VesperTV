import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/archive_models.dart';
import 'package:nox_iptv/models/hub_collection.dart';
import 'package:nox_iptv/screens/hub_folder_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/utils/hub_look.dart';
import 'package:nox_iptv/widgets/card_trailer.dart';
import 'package:nox_iptv/widgets/hub_folder_look.dart';
import 'package:nox_iptv/widgets/hub_full.dart';
import 'package:nox_iptv/widgets/hub_slices.dart';
import 'package:nox_iptv/widgets/poster_card.dart';
import 'package:nox_iptv/widgets/wide_card_art.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A collection tile's page in the Media Hub's own looks (owner, 2026-12-21:
/// the page behind a tile still had the old look and a half-cut row).
const _source = ArchiveSource(
    manifestUrl: 'https://example.com/manifest.json',
    name: 'Tiles',
    catalogs: []);
const _folder = HubFolder(id: 'nf', title: 'Netflix', sources: []);

ArchiveMeta _meta(String id) => ArchiveMeta(
    id: id,
    type: ArchiveType.movie,
    name: 'Title $id',
    description: 'Plot of $id.',
    posterUrl: 'https://img.test/poster-$id',
    backgroundUrl: 'https://img.test/$id',
    year: '2026',
    genres: const ['Drama']);

ArchiveRow _row(String id, int n) => ArchiveRow(
    source: _source,
    catalog:
        ArchiveCatalog(type: ArchiveType.movie, id: id, name: 'Catalog $id'),
    items: [for (var i = 0; i < n; i++) _meta('$id-$i')]);

class _Tile extends ArchiveService {
  _Tile(super.storage);
  List<ArchiveRow> now = [_row('a', 40), _row('b', 12), _row('c', 3)];
  bool loading = false;
  final more = <String>[];

  void put(List<ArchiveRow> rows) {
    now = rows;
    notifyListeners();
  }

  @override
  List<ArchiveSource> get enabledSources => [_source];
  @override
  Future<ArchiveMeta?> meta(ArchiveSource source, ArchiveMeta preview,
          {bool registerIdentities = true}) async =>
      null;
  @override
  List<ArchiveRow> folderRows(HubFolder folder) => now;
  @override
  bool folderLoading(HubFolder folder) => loading;
  @override
  List<(ArchiveSource, ArchiveCatalog)> folderCatalogs(HubFolder folder) =>
      [for (final r in now) (_source, r.catalog)];
  @override
  Future<void> loadFolder(HubFolder folder) async {}
  @override
  bool isFavorite(ArchiveSource source, ArchiveMeta meta) => false;
  @override
  Future<void> loadMore(ArchiveRow row, {bool notify = true}) async =>
      more.add(row.key);
}

/// The card the remote is on, whichever look draws it.
Finder get _card => find.byWidgetPredicate((w) =>
    (w is HubFullCard && w.focusNode.hasFocus) ||
    (w is HubSliceCard && w.focusNode.hasFocus));
String _on(WidgetTester t) => switch (t.widget(_card)) {
      final HubFullCard c => c.label,
      final HubSliceCard c => c.meta.name,
      _ => '',
    };
HubFullTitle? _shown(WidgetTester t) =>
    t.widget<HubFullPicture>(find.byType(HubFullPicture)).shown.value;

Future<void> _press(WidgetTester t, LogicalKeyboardKey key,
    [int times = 1]) async {
  for (var i = 0; i < times; i++) {
    await t.sendKeyEvent(key);
    for (var k = 0; k < 4; k++) {
      await t.pump();
    }
  }
}

/// The remote rests: the picture or the slice follows, animations end.
Future<void> _rest(WidgetTester t) async {
  await t.pump(const Duration(milliseconds: 701));
  for (var i = 0; i < 10; i++) {
    await t.pump(const Duration(milliseconds: 50));
  }
}

const _left = LogicalKeyboardKey.arrowLeft;
const _right = LogicalKeyboardKey.arrowRight;
const _up = LogicalKeyboardKey.arrowUp;
const _down = LogicalKeyboardKey.arrowDown;

Future<_Tile> _start(WidgetTester t, HubLook look,
    {Size size = const Size(960, 540),
    bool television = true,
    bool trailers = false,
    List<ArchiveRow>? rows}) async {
  t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  SharedPreferences.setMockInitialValues({'vesper_hub_look': look.name});
  final storage = StorageService();
  await storage.init();
  await storage.setCardTrailers(trailers);
  final service = _Tile(storage);
  if (rows != null) service.now = rows;
  final preferences = AppPreferences(storage);
  await preferences.init();
  preferences.isTelevision = television;
  await t.pumpWidget(MultiProvider(
      providers: [
        Provider<StorageService>.value(value: storage),
        ChangeNotifierProvider<ArchiveService>.value(value: service),
        ChangeNotifierProvider<AppPreferences>.value(value: preferences),
      ],
      child: MaterialApp(
          theme: ThemeData.dark(),
          home: const HubFolderScreen(
              folder: _folder, collection: 'Streaming'))));
  for (var i = 0; i < 6; i++) {
    await t.pump();
  }
  return service;
}

Future<void> _end(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(seconds: 3));
}

/// Every card is wholly on the screen, or wholly off it.
void _whole(WidgetTester t, Size size, String at) {
  const side = HubSliceMetrics.side;
  for (final e in find
      .byWidgetPredicate((w) => w is HubFullCard || w is HubSliceCard)
      .evaluate()) {
    final gap = switch (e.widget) {
      final HubFullCard c => c.metrics.gap,
      final HubSliceCard c => c.metrics.gap,
      _ => 0.0,
    };
    final box = e.renderObject! as RenderBox;
    final r = box.localToGlobal(Offset.zero) & box.size;
    final right = r.right - gap;
    expect(
        (r.left >= side - .5 && right <= size.width - side + .5) ||
            right <= side + .5 ||
            r.left >= size.width - side - .5,
        isTrue,
        reason: '$size $at: cut at the side, $r');
    expect((r.top >= -.5 && r.bottom <= size.height * .97) || r.bottom <= .5,
        isTrue,
        reason: '$size $at: cut at the foot, $r');
  }
}

void main() {
  tearDown(() {
    CardTrailer.debugFind = null;
    HubBackdrops.clear();
  });

  for (final look in [HubLook.slices, HubLook.full]) {
    group(look.name, () {
      testWidgets('nothing is ever cut in half, on every TV size', (t) async {
        for (final size in const [
          Size(960, 540),
          Size(1280, 720),
          Size(1920, 1080)
        ]) {
          await _start(t, look, size: size);
          expect(_on(t), 'Title a-0');
          await _rest(t);
          _whole(t, size, 'opened');
          await _press(t, _right, 7);
          await _rest(t);
          expect(_on(t), 'Title a-7');
          _whole(t, size, 'a-7');
          for (final row in ['b', 'c']) {
            await _press(t, _down);
            expect(_on(t), 'Title $row-0');
            await _rest(t);
            _whole(t, size, row);
          }
          expect(find.byType(PosterCard), findsNothing);
          expect(t.takeException(), isNull);
          await _end(t);
        }
      });

      testWidgets('a held arrow keeps the remote, both ways', (t) async {
        final service = await _start(t, look);
        await t.sendKeyDownEvent(_right);
        for (var i = 0; i < 38; i++) {
          await t.pump(const Duration(milliseconds: 33));
          await t.sendKeyRepeatEvent(_right);
        }
        await t.sendKeyUpEvent(_right);
        await _rest(t);
        expect(_on(t), 'Title a-39');
        _whole(t, const Size(960, 540), 'a-39');
        expect(service.more, isNotEmpty, reason: 'its next page was asked for');
        await t.sendKeyDownEvent(_left);
        for (var i = 0; i < 40; i++) {
          await t.pump(const Duration(milliseconds: 33));
          await t.sendKeyRepeatEvent(_left);
        }
        await t.sendKeyUpEvent(_left);
        await _rest(t);
        expect(_on(t), 'Title a-0');
        await _end(t);
      });

      testWidgets('up and down: each row where it was left', (t) async {
        await _start(t, look);
        await _press(t, _right, 11);
        await _press(t, _down);
        await _press(t, _right);
        expect(_on(t), 'Title b-1');
        await _press(t, _down, 3);
        expect(_on(t), 'Title c-0', reason: 'the last row is the end');
        await _press(t, _up);
        expect(_on(t), 'Title b-1');
        await _press(t, _up, 2);
        expect(_on(t), 'Title a-11');
        await _end(t);
      });

      testWidgets('the tile and its catalogs are named', (t) async {
        await _start(t, look);
        expect(find.text('Netflix'), findsOneWidget);
        expect(find.text('Streaming'), findsOneWidget);
        expect(find.text('Catalog a'), findsOneWidget);
        expect(find.text('Catalog b'), findsOneWidget);
        await _end(t);
      });

      testWidgets(
          'a catalog that comes in above: the page stands on it until '
          'the remote is used, then stays put', (t) async {
        final service = await _start(t, look, rows: [_row('b', 12)]);
        expect(_on(t), 'Title b-0');
        service.put([_row('a', 40), _row('b', 12)]);
        for (var i = 0; i < 6; i++) {
          await t.pump();
        }
        expect(_on(t), 'Title a-0');
        await _press(t, _down);
        await _press(t, _right);
        await _rest(t);
        expect(_on(t), 'Title b-1');
        final place = t.getRect(_card);
        service.put([_row('0', 5), _row('a', 40), _row('b', 12)]);
        await _rest(t);
        expect(_on(t), 'Title b-1');
        expect(t.getRect(_card), place);
        // Its own row went (its source turned off): the first one has it.
        service.put([_row('a', 40)]);
        await _rest(t);
        expect(_on(t), 'Title a-0');
        await _end(t);
      });

      testWidgets('no titles yet: a spinner, then the first one', (t) async {
        final service = await _start(t, look, rows: []);
        expect(find.text('Nothing here yet.'), findsNothing);
        service.loading = true;
        service.put([]);
        await t.pump();
        expect(find.byType(CircularProgressIndicator), findsOneWidget);
        expect(find.text('Netflix'), findsOneWidget);
        service.put([_row('a', 2)]);
        for (var i = 0; i < 6; i++) {
          await t.pump();
        }
        expect(_on(t), 'Title a-0');
        await _end(t);
      });

      testWidgets('a page over it stops the trailer; back on the same title',
          (t) async {
        final asked = <String>[];
        CardTrailer.debugFind = (meta) async {
          asked.add(meta.id);
          return Uri.parse('https://v.test/${meta.id}.mp4');
        };
        await _start(t, look, trailers: true);
        await _press(t, _right, 2);
        await _rest(t);
        await t.pump(const Duration(milliseconds: 400));
        await t.pump();
        expect(asked, ['a-2'], reason: 'cards passed by are never looked up');
        expect(find.byType(CardTrailer), findsOneWidget);
        final navigator = Navigator.of(t.element(find.byType(HubFolderLook)));
        navigator.push(MaterialPageRoute<void>(
            builder: (_) => const Scaffold(
                body: Focus(autofocus: true, child: SizedBox()))));
        for (var i = 0; i < 6; i++) {
          await t.pump(const Duration(milliseconds: 100));
        }
        expect(find.byType(CardTrailer, skipOffstage: false), findsNothing);
        navigator.pop();
        for (var i = 0; i < 6; i++) {
          await t.pump(const Duration(milliseconds: 100));
        }
        expect(_on(t), 'Title a-2');
        await _end(t);
      });

      testWidgets('a tablet: Back arrow, a tap shows a title first', (t) async {
        await _start(t, look, size: const Size(1024, 768), television: false);
        expect(find.byIcon(Icons.arrow_back), findsOneWidget);
        await t.tap(find.byWidgetPredicate((w) =>
            (w is HubFullCard && w.label == 'Title a-2') ||
            (w is HubSliceCard && w.meta.name == 'Title a-2')));
        await _rest(t);
        expect(_on(t), 'Title a-2');
        expect(find.byType(HubFolderLook), findsOneWidget);
        expect(t.takeException(), isNull);
        await _end(t);
      });
    });
  }

  testWidgets('Slices: the one the remote rests on opens', (t) async {
    await _start(t, HubLook.slices);
    HubSliceCard card() => t.widget<HubSliceCard>(_card);
    await _rest(t);
    expect(card().open, isTrue);
    await _press(t, _right);
    expect(card().open, isFalse);
    await _rest(t);
    expect(card().open, isTrue);
    expect(card().openArt, 'https://img.test/a-1');
    await _press(t, _down);
    await _rest(t);
    expect(_on(t), 'Title b-0');
    expect(
        t
            .widgetList<HubSliceCard>(find.byType(HubSliceCard))
            .where((c) => c.open),
        hasLength(1));
    await _end(t);
  });

  testWidgets(
      'Full picture: the title at rest fills the screen; a wheel '
      'notch is a row', (t) async {
    await _start(t, HubLook.full, television: false);
    await _rest(t);
    expect(_shown(t)!.art, 'https://img.test/a-0');
    expect(find.text('Plot of a-0.'), findsOneWidget);
    await _press(t, _right, 2);
    expect(_shown(t)!.id, 'a-0', reason: 'not while the remote moves');
    await _rest(t);
    expect(_shown(t)!.id, 'a-2');
    await t.sendEventToBinding(const PointerScrollEvent(
        position: Offset(480, 150), scrollDelta: Offset(0, 100)));
    await _rest(t);
    expect(_on(t), 'Title b-0');
    expect(_shown(t)!.id, 'b-0');
    await _end(t);
  });

  testWidgets('Classic and phones keep the poster page', (t) async {
    await _start(t, HubLook.classic);
    expect(find.byType(HubFolderLook), findsNothing);
    expect(find.byType(PosterCard), findsWidgets);
    await _end(t);
    await _start(t, HubLook.full,
        size: const Size(390, 844), television: false);
    expect(find.byType(HubFolderLook), findsNothing);
    expect(find.byType(PosterCard), findsWidgets);
    await _end(t);
  });
}
