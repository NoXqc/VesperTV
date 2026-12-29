import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/l10n/l10n.dart';
import 'package:nox_iptv/models/archive_library.dart';
import 'package:nox_iptv/models/archive_models.dart';
import 'package:nox_iptv/models/hub_collection.dart';
import 'package:nox_iptv/screens/archive_live_tv_screen.dart';
import 'package:nox_iptv/screens/archive_screen.dart';
import 'package:nox_iptv/screens/settings/archive_sources_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/utils/hub_look.dart';
import 'package:nox_iptv/utils/route_observer.dart';
import 'package:nox_iptv/widgets/card_trailer.dart';
import 'package:nox_iptv/widgets/hub_full.dart';
import 'package:nox_iptv/widgets/hub_slices.dart';
import 'package:nox_iptv/widgets/tv_dialog_option.dart';
import 'package:nox_iptv/widgets/wide_card_art.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Media Hub look "Full picture" (owner, 2026-12-21).
const _source = ArchiveSource(
  manifestUrl: 'https://example.com/manifest.json',
  name: 'Full',
  catalogs: [
    ArchiveCatalog(type: ArchiveType.movie, id: 'popular', name: 'Popular')
  ],
);

ArchiveMeta _meta(String id, {bool picture = true}) => ArchiveMeta(
    id: id,
    type: ArchiveType.movie,
    name: 'Title $id',
    description: 'Plot of $id.',
    posterUrl: 'https://img.test/poster-$id',
    backgroundUrl: picture ? 'https://img.test/$id' : null,
    rating: '7.6',
    runtime: '120 min',
    year: '2026',
    genres: const ['Drama']);

/// A TV add-on: its catalogs are live channels.
const _tv = ArchiveSource(
  manifestUrl: 'https://tv.example.com/manifest.json',
  name: 'Demo TV',
  catalogs: [
    ArchiveCatalog(
        type: ArchiveType.movie, id: 'news', name: 'News', wireType: 'tv')
  ],
);

class _Rows extends ArchiveService {
  _Rows(super.storage);
  bool tiles = true;
  bool tv = false;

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
    catalog('b', 12),
  ];
  @override
  List<ArchiveSource> get enabledSources => [_source, if (tv) _tv];
  @override
  List<ArchiveSource> get sources => enabledSources;
  @override
  Future<List<ArchiveMeta>> liveCatalog(
          ArchiveSource source, ArchiveCatalog catalog) async =>
      const [];
  void turnTvOn() {
    tv = true;
    notifyListeners();
  }
  @override
  Future<void> open() async {}
  @override
  Future<ArchiveMeta?> meta(ArchiveSource source, ArchiveMeta preview,
          {bool registerIdentities = true}) async =>
      null;
  @override
  List<ArchiveRow> rows(ArchiveType type, {bool includeHidden = false}) =>
      type == ArchiveType.movie ? entries : [catalog('s', 8)];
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
                  HubFolder(
                      id: 'f$i',
                      title: 'Tile $i',
                      sources: const [],
                      coverUrl: 'https://img.test/cover-$i',
                      backdropUrl: 'https://img.test/tile-$i')
              ])
      ];
  @override
  bool canSearch(ArchiveType type) => true;
  @override
  bool isFavorite(ArchiveSource source, ArchiveMeta meta) => false;
  @override
  Future<void> loadMore(ArchiveRow row, {bool notify = true}) async {}
}

Finder get _card =>
    find.byWidgetPredicate((w) => w is HubFullCard && w.focusNode.hasFocus);
String _on(WidgetTester t) => t.widget<HubFullCard>(_card).label;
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

/// The remote rests: the screen follows, every animation ends.
Future<void> _rest(WidgetTester t) async {
  await t.pump(const Duration(milliseconds: 351));
  for (var i = 0; i < 10; i++) {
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
    bool television = true,
    bool player = false,
    Map<String, Object> prefs = const {}}) async {
  t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  SharedPreferences.setMockInitialValues({'vesper_hub_look': 'full', ...prefs});
  final storage = StorageService();
  await storage.init();
  final service = _Rows(storage);
  final preferences = AppPreferences(storage);
  await preferences.init();
  preferences.isTelevision = television;
  PlaybackService? playback;
  if (player) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
            'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
            (_) async => const StandardMessageCodec().encodeMessage([null]));
    final playlist = PlaylistManager(storage, CatalogDatabase());
    playback = PlaybackService(storage, playlist);
    addTearDown(playlist.dispose);
    addTearDown(playback.dispose);
  }
  await t.pumpWidget(MultiProvider(
      providers: [
        if (playback != null)
          ChangeNotifierProvider<PlaybackService>.value(value: playback),
        Provider<StorageService>.value(value: storage),
        ChangeNotifierProvider<ArchiveService>.value(value: service),
        ChangeNotifierProvider<AppPreferences>.value(value: preferences),
      ],
      child: MaterialApp(
          navigatorObservers: [appRouteObserver],
          theme: ThemeData.dark(),
          home: const ArchiveScreen())));
  for (var i = 0; i < 6; i++) {
    await t.pump();
  }
  if (enter) await _press(t, _down);
  return service;
}

Future<void> _end(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(seconds: 3));
}

void main() {
  tearDown(() {
    CardTrailer.debugFind = null;
    HubBackdrops.clear();
  });

  test('one large card and whole small ones fill the row on every screen', () {
    for (final size in const [
      Size(960, 540),
      Size(1280, 720),
      Size(1920, 1080),
      Size(2560, 1440),
      Size(1024, 768),
      Size(800, 1180)
    ]) {
      final m = HubSliceMetrics.full(size);
      final room = size.width - 2 * HubSliceMetrics.side;
      final small = (room - m.open) / m.slot;
      expect(small, closeTo(small.roundToDouble(), 0.001), reason: '$size');
      expect(m.open * 9 / 16, closeTo(m.height, 0.001));
      expect(m.height, lessThanOrEqualTo(size.height * 0.2201));
      // Wherever the large one is, the row stands on a card's edge.
      var offset = 0.0;
      for (final i in [0, 3, 9, 20, 39, 38, 30, 12, 2, 0]) {
        offset = m.revealOpen(offset, i, 40);
        final big = HubSliceMetrics.side + i * m.slot - offset;
        final before = (big - HubSliceMetrics.side) / m.slot;
        expect(before, closeTo(before.roundToDouble(), 0.001),
            reason: '$size at $i');
      }
    }
  });

  testWidgets('the first title fills the screen as soon as the page opens',
      (t) async {
    await _start(t, enter: false);
    // The remote is on Movies in the bar, not on the title.
    expect(
        t.widget<HubBarItem>(find.byType(HubBarItem).first).focusNode.hasFocus,
        isTrue);
    await _rest(t);
    final shown = _shown(t)!;
    expect(shown.id, 'c0');
    expect(shown.art, 'https://img.test/c0');
    expect(find.text('Plot of c0.'), findsOneWidget);
    expect(find.textContaining('90 min left'), findsOneWidget);
    expect(find.byType(HubSliceCard), findsNothing);
    // One row, and the next one by name.
    expect(find.textContaining('Continue watching', findRichText: true),
        findsOneWidget);
    expect(find.text('Catalog a'), findsOneWidget);
    expect(t.takeException(), isNull);
    await _end(t);
  });

  testWidgets(
      'at a pace only the cards move; picture and words follow together',
      (t) async {
    await _start(t);
    await _rest(t);
    final m = HubSliceMetrics.full(const Size(960, 540));
    for (var i = 1; i <= 3; i++) {
      await _press(t, _right);
      expect(_on(t), 'Title c$i');
      await t.pump(const Duration(milliseconds: 250));
      expect(_shown(t)!.id, 'c0', reason: 'still at c$i');
      expect(t.getSize(_card).width, closeTo(m.open + m.gap, 0.5),
          reason: 'the card in use is large at once');
    }
    await _rest(t);
    expect(_shown(t)!.id, 'c3');
    expect(find.text('Plot of c3.'), findsOneWidget);
    expect(find.text('Plot of c0.'), findsNothing);
    await _end(t);
  });

  testWidgets('no card is ever cut, along a long row and back', (t) async {
    await _start(t);
    await _press(t, _down);
    expect(_on(t), 'Title a-0');
    Future<void> whole(String at) async {
      await _rest(t);
      for (final e in find.byType(HubFullCard).evaluate()) {
        final box = e.renderObject! as RenderBox;
        final left = box.localToGlobal(Offset.zero).dx;
        final right = left + box.size.width - 10;
        // Wholly in the row, or wholly outside it (built ahead).
        expect(
            (left >= 47.5 && right <= 912.5) || right <= 48.5 || left >= 911.5,
            isTrue,
            reason: '$at: ${(e.widget as HubFullCard).label} $left-$right');
      }
      final r = t.getRect(_card);
      expect(r.left, greaterThanOrEqualTo(47.5));
      expect(r.bottom, lessThan(540 * 0.96));
    }

    for (var i = 1; i <= 21; i++) {
      await _press(t, _right);
      expect(_on(t), 'Title a-$i');
      if (i % 4 == 0) await whole('a-$i');
    }
    for (var i = 20; i >= 0; i--) {
      await _press(t, _left);

      expect(_on(t), 'Title a-$i');
      if (i % 5 == 0) await whole('back a-$i');
    }
    await _press(t, _left);
    expect(_on(t), 'Title a-0', reason: 'the first one is the end');
    await _press(t, _right, 39);
    await whole('a-39');
    expect(_on(t), 'Title a-39');
    await _end(t);
  });

  testWidgets('a row is where it was left when the remote comes back',
      (t) async {
    await _start(t);
    await _press(t, _down);
    await _press(t, _right, 17);
    await _rest(t);
    final place = t.getRect(_card);
    await _press(t, _down);
    expect(_on(t), 'Title b-0');
    expect(
        find.byWidgetPredicate(
            (w) => w is HubFullCard && w.label == 'Title a-17'),
        findsNothing,
        reason: 'one row at a time');
    await _press(t, _up);
    expect(_on(t), 'Title a-17');
    await _rest(t);
    expect(t.getRect(_card), place);
    await _end(t);
  });

  testWidgets('Up from the first row = the bar; the picture stays', (t) async {
    await _start(t);
    await _press(t, _right);
    // Straight to the bar, before the screen followed.
    await _press(t, _up, 2);
    expect(_card, findsNothing);
    expect(
        t.widget<HubBarItem>(find.byType(HubBarItem).first).focusNode.hasFocus,
        isTrue);
    await _rest(t);
    expect(_shown(t)!.id, 'c1', reason: 'the card in use is what is shown');
    await _press(t, _down);
    expect(_on(t), 'Title c1');
    await _end(t);
  });

  testWidgets('TV Shows: its first title is shown while the bar has the remote',
      (t) async {
    await _start(t);
    await _rest(t);
    await _press(t, _up, 2);
    await _press(t, _right);
    await _press(t, LogicalKeyboardKey.select);
    await _rest(t);
    expect(_card, findsNothing);
    expect(_shown(t)!.id, 's-0');
    await _press(t, _down);
    expect(_on(t), 'Title s-0');
    await _end(t);
  });

  testWidgets('a collection\'s tile fills the screen with its own picture',
      (t) async {
    CardTrailer.debugFind = (_) async => throw StateError('no trailer here');
    await _start(t, prefs: {'vesper_card_trailers': true});
    // Movies, TV Shows, Collections: its first tile shows at once.
    await _press(t, _up, 2);
    await _press(t, _right, 2);
    await _press(t, LogicalKeyboardKey.select);
    await _rest(t);
    expect(_shown(t)!.name, 'Tile 0');
    await _press(t, _down);
    expect(_on(t), 'Tile 0');
    await _press(t, _right, 6);
    await _rest(t);
    final shown = _shown(t)!;
    expect(shown.name, 'Tile 6');
    expect(shown.art, 'https://img.test/tile-6');
    expect(shown.facts, isEmpty, reason: 'one catalog is not worth a line');
    await t.pump(const Duration(seconds: 2));
    expect(t.takeException(), isNull);
    await _end(t);
  });

  testWidgets('no wide picture: the whole poster stands in', (t) async {
    await _start(t);
    await _press(t, _down);
    await _press(t, _right, 3);
    await _rest(t);
    final shown = _shown(t)!;
    expect(shown.id, 'a-3');
    expect(shown.art, isNull);
    expect(shown.waiting, isFalse);
    expect(shown.poster, 'https://img.test/poster-a-3');
    await _end(t);
  });

  testWidgets('a slow picture: the words change after a while, it follows',
      (t) async {
    final before = WideCardArt.debugLoad;
    addTearDown(() => WideCardArt.debugLoad = before);
    WideCardArt.debugLoad = (url) => url.endsWith('/c1')
        ? Future.delayed(const Duration(seconds: 3), () => true)
        : Future.value(true);
    await _start(t);
    await _rest(t);
    await _press(t, _right);
    await _rest(t);
    expect(_shown(t)!.id, 'c0');
    await t.pump(const Duration(milliseconds: 600));
    expect(_shown(t)!.id, 'c1');
    expect(_shown(t)!.waiting, isTrue);
    await t.pump(const Duration(seconds: 3));
    await t.pump();
    expect(_shown(t)!.art, 'https://img.test/c1');
    expect(_shown(t)!.waiting, isFalse);
    await _end(t);
  });

  testWidgets('trailers: only once the remote rests, in the big picture',
      (t) async {
    final asked = <String>[];
    CardTrailer.debugFind = (meta) async {
      asked.add(meta.id);
      return null;
    };
    await _start(t, prefs: {'vesper_card_trailers': true});
    await _press(t, _right);
    await t.pump(const Duration(milliseconds: 100));
    await _press(t, _right);
    await t.pump(const Duration(milliseconds: 400));
    expect(asked, ['c2']);
    await _end(t);
  });

  testWidgets('a mouse: the wheel steps rows, the first click shows a title',
      (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    // A tablet with a mouse: under 600 wide it is a phone.
    await _start(t, size: const Size(1280, 800), television: false);
    await _rest(t);
    final pointer = TestPointer(1, PointerDeviceKind.mouse);
    pointer.hover(const Offset(480, 200));
    await t.sendEventToBinding(pointer.scroll(const Offset(0, 40)));
    for (var i = 0; i < 4; i++) {
      await t.pump();
    }
    expect(find.text('Continue watching'), findsOneWidget,
        reason: 'the row before, by name');
    expect(_on(t), 'Title a-0');
    await t.tapAt(t.getCenter(find.byType(HubFullCard).at(2)));
    await t.pump();
    await _rest(t);
    expect(_on(t), 'Title a-2');
    expect(_shown(t)!.name, 'Title a-2');
    expect(find.byType(ArchiveScreen), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
    await _end(t);
  });

  testWidgets('no overflow on the usual screens, large text too', (t) async {
    for (final size in const [
      Size(960, 540),
      Size(1280, 720),
      Size(1920, 1080),
      Size(1024, 768),
      Size(800, 1180),
      Size(1100, 530)
    ]) {
      t.platformDispatcher.textScaleFactorTestValue =
          size.width == 1280 ? 1.3 : 1;
      await _start(t, size: size);
      await _press(t, _down, 2);
      await _rest(t);
      expect(t.takeException(), isNull, reason: '$size');
      await _end(t);
    }
    t.platformDispatcher.clearTextScaleFactorTestValue();
  });

  // Owner, 2026-12-29: "the TV doesn't show up at the top even if I toggle
  // the addon as live tv". It was only in More.
  for (final look in ['full', 'slices']) {
    testWidgets('a TV add-on: Live TV in the bar, not in More ($look)',
        (t) async {
      final service =
          await _start(t,
              enter: false, player: true, prefs: {'vesper_hub_look': look});
      await _rest(t);
      Finder item(String label) => find.widgetWithText(HubBarItem, label);
      bool on(String label) =>
          t.widget<HubBarItem>(item(label)).focusNode.hasFocus;
      expect(item('Movies'), findsOneWidget);
      expect(item('Live TV'), findsNothing);
      // Turned on while the page is there.
      service.turnTvOn();
      await _rest(t);
      expect(item('Live TV'), findsOneWidget);
      // After Collections, before Watch list, as in Classic.
      await _press(t, _right, 2);
      expect(on('Collections'), isTrue);
      await _press(t, _right);
      expect(on('Live TV'), isTrue);
      await _press(t, _right);
      expect(on('Watch list'), isTrue);
      await _press(t, _left);
      await _press(t, LogicalKeyboardKey.select);
      await t.pumpAndSettle();
      expect(find.byType(ArchiveLiveTvScreen), findsOneWidget);
      // Back: on Live TV again.
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.byType(ArchiveLiveTvScreen), findsNothing);
      expect(on('Live TV'), isTrue);
      await _press(t, _right, 9);
      expect(on('More'), isTrue);
      await _press(t, LogicalKeyboardKey.select);
      await t.pumpAndSettle();
      expect(find.widgetWithText(TvDialogOption, 'Settings & Sources'),
          findsOneWidget);
      expect(find.widgetWithText(TvDialogOption, 'Live TV'), findsNothing);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      await _end(t);
    });
  }

  testWidgets('the bar with everything in it fits, in French too', (t) async {
    addTearDown(() => L10n.apply('en'));
    await L10n.apply('fr');
    final service = await _start(t, enter: false);
    service.turnTvOn();
    await _rest(t);
    final live = find.widgetWithText(HubBarItem, tr('Live TV'));
    expect(live, findsOneWidget);
    for (final e in find.byType(HubBarItem).evaluate()) {
      final box = t.getRect(find.byWidget(e.widget));
      expect(box.left, greaterThanOrEqualTo(0));
      expect(box.right, lessThanOrEqualTo(960));
    }
    expect(t.getSize(live).height, greaterThan(18), reason: 'still readable');
    expect(t.takeException(), isNull);
    await _end(t);
  });

  testWidgets(
      'More > Settings & Sources opens on the settings; another look there '
      'leaves the remote somewhere', (t) async {
    await _start(t);
    await _rest(t);
    await _press(t, _up, 2);
    await _press(t, _right, 8);
    await _press(t, LogicalKeyboardKey.select);
    await t.pumpAndSettle();
    expect(find.widgetWithText(TvDialogOption, 'Settings & Sources'),
        findsOneWidget);
    expect(find.widgetWithText(TvDialogOption, 'Sources'), findsNothing);
    await t.tap(find.widgetWithText(TvDialogOption, 'Settings & Sources'));
    await t.pumpAndSettle();
    expect(find.byType(ArchiveSourcesScreen), findsOneWidget);
    expect(find.text('Settings & Sources'), findsOneWidget);
    expect(find.byKey(const ValueKey('setting-hub_look')), findsOneWidget);
    expect(find.byKey(const ValueKey('setting-tmdb')), findsOneWidget);
    expect(find.byKey(const ValueKey('sources-rail-add')), findsOneWidget);
    // Classic picked there, then Back.
    final context = t.element(find.byType(ArchiveSourcesScreen));
    context.read<AppPreferences>().setHubLook(HubLook.classic);
    Navigator.of(context).pop();
    await t.pumpAndSettle();
    expect(find.byType(HubFullPicture), findsNothing);
    expect(FocusManager.instance.primaryFocus, isNot(isA<FocusScopeNode>()));
    expect(t.takeException(), isNull);
    await _end(t);
  });
}
