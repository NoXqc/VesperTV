// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nox_iptv/models/archive_models.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/epg_program.dart';
import 'package:nox_iptv/models/m3u_group.dart';
import 'package:nox_iptv/models/xtream_series.dart';
import 'package:nox_iptv/screens/home_screen.dart';
import 'package:nox_iptv/screens/movie_detail_screen.dart';
import 'package:nox_iptv/screens/tv_home_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/device_memory_service.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/for_you.dart';
import 'package:nox_iptv/services/home_rows.dart';
import 'package:nox_iptv/services/on_demand_lists.dart';
import 'package:nox_iptv/services/on_demand_match.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/vesper_ai/watch_list.dart';
import 'package:nox_iptv/services/viewer_profile_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:nox_iptv/utils/route_observer.dart';
import 'package:nox_iptv/widgets/poster_card.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The rows of `ForYou` on Movies, TV Shows and Home.
class _Storage extends StorageService {
  @override
  Future<void> writeCacheFile(String name, String content) async {}
}

Channel _movie(String id, String name, [String group = 'Action']) => Channel(
    id: 'p::$id',
    rawId: id,
    playlistId: 'p',
    name: name,
    group: group,
    url: 'https://example.com/$id.mp4',
    onDemand: true);
XtreamSeries _show(int i, String name) =>
    XtreamSeries(seriesId: i, playlistId: 'p', name: name, categoryId: 'Series');

class _Lists extends ForYou {
  _Lists()
      : super(CatalogDatabase(),
            client: MockClient((_) async => http.Response('', 500)));

  /// Made, or still to come.
  bool made = true;
  int refreshed = 0;

  void make() {
    made = true;
    notifyListeners();
  }

  @override
  Future<void> load(String viewer, ArchiveType type) async {}
  @override
  Future<void> refresh(String viewer, ArchiveType type,
      List<String> playlistIds, List<ForYouAct> acts,
      {Set<String> watched = const {}, bool hub = false, bool force = false, DateTime? at}) async {
    refreshed++;
  }

  @override
  Future<void> forget(String viewer) async => notifyListeners();

  @override
  ForYouTitles rowsOf(String viewer, ArchiveType type,
      {required bool Function(OnDemandCopy copy) sees,
      required bool Function(OnDemandCopy copy) seen,
      required bool Function(String ref) known,
      Set<String> refused = const {}}) {
    if (!made) return const ForYouTitles();
    final movie = type == ArchiveType.movie;
    OnDemandTitle title(String kind, int i) => OnDemandTitle(
            ArchiveMeta(
                id: 'tt$kind$i', type: type, name: '$kind $i', year: '2020'),
            [
              OnDemandCopy(
                  movie
                      ? 'p::$kind$i'
                      : _show((kind == 'Like' ? 200 : 100) + i, '').id,
                  'p',
                  movie ? 'Action' : 'Series')
            ]);
    List<OnDemandTitle> some(String kind, int n) => [
          for (var i = 0; i < n; i++)
            if (!refused.contains('tt$kind$i')) title(kind, i)
        ];
    return ForYouTitles(
        picks: some('Pick', 6),
        becauseOf: movie ? 'Heat' : 'The Wire',
        becauseAt: movie ? DateTime(2026, 12, 30) : DateTime(2026, 12, 31),
        because: some('Like', 5));
  }
}

class _Playlist extends PlaylistManager {
  _Playlist(StorageService storage) : super(storage, CatalogDatabase());

  @override
  // ignore: overridden_fields
  late final _Lists forYou = _Lists();

  final groups = [
    for (final g in ['Action', 'Drama'])
      M3uGroup(title: g, playlistId: 'p', channels: [
        for (var i = 0; i < 12; i++) _movie('$g$i', '$g $i', g),
      ]),
  ];
  @override
  List<M3uGroup> get vodGroups => groups;
  @override
  List<M3uGroup> get seriesGroups =>
      [M3uGroup(title: 'Series', playlistId: 'p', channels: const [])];
  @override
  List<XtreamSeries> visibleSeries(
          {String? playlistId, String? categoryName}) =>
      [for (var i = 0; i < 8; i++) _show(i, 'Show $i')];
  @override
  Future<void> ensureCategoriesLoaded(
      String playlistId, Iterable<String> titles, String kind,
      {bool gentle = false}) async {}
  @override
  bool isPlaylistEnabled(String playlistId) => playlistId == 'p';
  @override
  bool canSeeMovie(Channel movie) => true;
  @override
  bool canSeeShow(XtreamSeries show) => true;
  @override
  Future<List<Channel>> visibleVodByIds(Iterable<String> ids) async => [
        for (final id in ids)
          _movie(id.substring(3), 'EN - ${id.substring(3)}')
      ];
  @override
  Future<Map<String, XtreamSeries>> seriesByIds(List<String> ids) async => {
        for (var i = 100; i < 300; i++)
          if (ids.contains(_show(i, '').id))
            _show(i, '').id:
                _show(i, 'EN - ${i >= 200 ? 'Like' : 'Pick'}${i % 100}')
      };
}

class _NoGuide extends EpgService {
  _NoGuide(super.storage);
  @override
  List<EpgProgram> getPrograms(String channelId) => [];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Storage storage;
  late AppPreferences prefs;
  late _Playlist playlist;

  setUp(() {
    DeviceTypeService.television = true;
    addTearDown(() => DeviceTypeService.television = false);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
            'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
            (_) async => const StandardMessageCodec().encodeMessage([null]));
  });

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
  }

  Future<void> pump(WidgetTester tester, Widget page,
      {bool made = true, Future<void> Function()? before}) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1.5;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({AppConstants.keyShowClock: false});
    storage = _Storage();
    await storage.init();
    await storage.setHomeRows([
      'for_you',
      for (final kind in HomeRowKind.values)
        if (kind != HomeRowKind.forYou) '-${kind.id}',
    ]);
    prefs = AppPreferences(storage);
    await prefs.init();
    prefs.isTelevision = true;
    prefs.keepGroupsOpen = true;
    prefs.setHideWhatsNew(true);
    await before?.call();
    playlist = _Playlist(storage);
    playlist.forYou.made = made;
    final playback = PlaybackService(storage, playlist);
    final epg = _NoGuide(storage);
    final viewers = ViewerProfileService(storage, playlist, playback);
    await tester.pumpWidget(MultiProvider(
        providers: [
          Provider<StorageService>.value(value: storage),
          ChangeNotifierProvider.value(value: prefs),
          ChangeNotifierProvider<PlaylistManager>.value(value: playlist),
          ChangeNotifierProvider.value(value: playback),
          ChangeNotifierProvider<EpgService>.value(value: epg),
          ChangeNotifierProvider.value(value: viewers),
        ],
        child: MaterialApp(
            navigatorObservers: [appRouteObserver], home: page)));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 20));
      playback.dispose();
      viewers.dispose();
      playlist.dispose();
      prefs.dispose();
      epg.dispose();
      await tester.pump();
    });
  }

  Finder card(String title) =>
      find.byWidgetPredicate((w) => w is PosterCard && w.title == title);
  FocusNode nodeOf(WidgetTester tester, Finder card) => tester
      .widget<Focus>(find
          .descendant(
              of: find.descendant(of: card, matching: find.byType(InkWell)),
              matching: find.byType(Focus))
          .first)
      .focusNode!;
  String? focused(WidgetTester tester) {
    final cards = find.byType(PosterCard);
    for (var i = 0; i < cards.evaluate().length; i++) {
      if (nodeOf(tester, cards.at(i)).hasPrimaryFocus) {
        return tester.widget<PosterCard>(cards.at(i)).title;
      }
    }
    return null;
  }

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await settle(tester);
  }

  /// Right from the tabs, past the search by the first category: the rows.
  Future<void> enter(WidgetTester tester) async {
    for (var i = 0; i < 4 && focused(tester) == null; i++) {
      await press(tester, LogicalKeyboardKey.arrowRight);
    }
  }

  double top(WidgetTester tester, String text) =>
      tester.getTopLeft(find.text(text).first).dy;

  for (final (tab, of, group) in [
    ('Movies', 'Heat', 'Action 0'),
    ('TV Shows', 'The Wire', 'Show 0')
  ]) {
    testWidgets('$tab: both rows first, the remote through them',
        (tester) async {
      await pump(tester, TvHomeScreen(initialTab: tab));
      expect(find.text('Recommended for you'), findsOneWidget);
      await enter(tester);
      expect(focused(tester), 'EN - Pick0');
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(focused(tester), 'EN - Like0');
      expect(find.text('Because you watched $of'), findsOneWidget);
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(focused(tester), group);
      await press(tester, LogicalKeyboardKey.arrowUp);
      await press(tester, LogicalKeyboardKey.arrowUp);
      expect(focused(tester), 'EN - Pick0');
    });
  }

  testWidgets('Movies: Not interested takes it away for good', (tester) async {
    await pump(tester, const TvHomeScreen(initialTab: 'Movies'));
    await enter(tester);
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(focused(tester), 'EN - Pick1');
    expect(find.text('Pick1'), findsOneWidget, reason: 'the picture on top');
    tester.widget<PosterCard>(card('EN - Pick1')).onToggleFavorite!();
    await settle(tester);
    expect(find.text('Add to watch list'), findsOneWidget);
    await tester.tap(find.text('Not interested'));
    await settle(tester);
    expect(storage.getForYouNot(), ['ttPick1']);
    expect(card('EN - Pick1'), findsNothing);
    expect(focused(tester), 'EN - Pick2', reason: 'the next one is there');
    expect(find.text('Pick1'), findsNothing);
    expect(find.text('Pick2'), findsOneWidget, reason: 'the picture on top');
    // Any other title has no such entry.
    await press(tester, LogicalKeyboardKey.arrowDown);
    await press(tester, LogicalKeyboardKey.arrowDown);
    tester.widget<PosterCard>(card('Action 0').first).onToggleFavorite!();
    await settle(tester);
    expect(find.text('Not interested'), findsNothing);
  });

  testWidgets('made while the remote is lower: the card stays in place',
      (tester) async {
    await pump(tester, const TvHomeScreen(initialTab: 'Movies'), made: false);
    expect(find.text('Recommended for you'), findsNothing);
    expect(playlist.forYou.refreshed, 0, reason: 'no playlist to read');
    await enter(tester);
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(focused(tester), 'Drama 0');
    playlist.forYou.make();
    await settle(tester);
    expect(focused(tester), 'Drama 0');
    await press(tester, LogicalKeyboardKey.arrowUp);
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(focused(tester), 'EN - Like0');
  });

  testWidgets('switched off: no rows, and nothing is asked', (tester) async {
    await pump(tester, const TvHomeScreen(initialTab: 'Movies'));
    expect(find.text('Recommended for you'), findsOneWidget);
    prefs.setForYou(false);
    await settle(tester);
    expect(find.text('Recommended for you'), findsNothing);
    await enter(tester);
    expect(focused(tester), 'Action 0');
  });

  Finder homeCard(String title) => find.descendant(
      of: find.byWidgetPredicate(
          (w) => w.runtimeType.toString() == '_HomeCard'),
      matching: find.text(title));

  testWidgets('Home: films and shows take turns, one Because row',
      (tester) async {
    await pump(tester, const HomeScreen());
    expect(find.text('Recommended for you'), findsOneWidget);
    expect(homeCard('Pick 0'), findsNWidgets(2), reason: 'a film and a show');
    // The show was watched last.
    expect(find.text('Because you watched The Wire'), findsOneWidget);
    expect(find.text('Because you watched Heat'), findsNothing);
    expect(top(tester, 'Recommended for you'),
        lessThan(top(tester, 'Because you watched The Wire')));
    // Which is which: a tag on each card of the mixed row, never on the
    // other (all shows), and the same word in the text on top.
    expect(homeCard('Movie'), findsWidgets);
    expect(homeCard('Series'), findsWidgets);
    for (final (i, kind) in [(0, 'Movie'), (1, 'Series')]) {
      expect(
          find.descendant(
              of: find
                  .ancestor(
                      of: find.text('Pick 0'),
                      matching: find.byWidgetPredicate(
                          (w) => w.runtimeType.toString() == '_HomeCard'))
                  .at(i),
              matching: find.text(kind)),
          findsOneWidget);
    }
    expect(
        find.descendant(
            of: find.ancestor(
                of: find.text('Like 0'),
                matching: find.byWidgetPredicate(
                    (w) => w.runtimeType.toString() == '_HomeCard')),
            matching: find.text('Series')),
        findsNothing);
    expect(find.text('Movie  •  2020'), findsOneWidget);
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(find.text('Series  •  2020'), findsOneWidget);
    await press(tester, LogicalKeyboardKey.arrowLeft);
    // OK opens the film's own page.
    await press(tester, LogicalKeyboardKey.select);
    expect(find.byType(MovieDetailScreen), findsOneWidget);
  });

  testWidgets('Home: hold OK = watch list or Not interested', (tester) async {
    await pump(tester, const HomeScreen());
    Future<void> hold() async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.select);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.select);
      await tester.pump(const Duration(milliseconds: 600));
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.select);
      await tester.pump(const Duration(milliseconds: 600));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
      await settle(tester);
    }

    await hold();
    await tester.tap(find.text('Add to watch list'));
    await settle(tester);
    expect(WatchList.instance.load(storage).single.channel!.id, 'p::Pick0');
    await hold();
    await tester.tap(find.text('Not interested'));
    await settle(tester);
    expect(storage.getForYouNot(), ['ttPick0']);
    expect(homeCard('Pick 0'), findsNothing,
        reason: 'the fake names the show the same');
  });

  testWidgets('Home: the Watch list says which is a film and which a show',
      (tester) async {
    await pump(tester, const HomeScreen(), before: () async {
      await storage.setHomeRows([
        'watchlist',
        for (final kind in HomeRowKind.values)
          if (kind != HomeRowKind.watchList) '-${kind.id}',
      ]);
      final soon = DateTime.now()
          .add(const Duration(days: 40))
          .toIso8601String();
      for (final i in [
        WatchListItem(channel: _movie('xt_vod_1', 'Seen')).withDone(true),
        WatchListItem(
            channel: Channel(
                id: 'p::xt_live_9',
                rawId: 'xt_live_9',
                playlistId: 'p',
                name: 'A channel',
                group: 'News',
                url: 'https://example.com/9.ts')),
        WatchListItem(
            hub: HubTitle(
                'https://addon.example/manifest.json',
                ArchiveMeta(
                    id: 'x7',
                    type: ArchiveType.series,
                    name: 'To come',
                    released: soon))),
        WatchListItem(series: _show(3, 'A show')),
        WatchListItem(
            channel: _movie('xt_vod_2', 'A film'), note: 'for Friday'),
      ]) {
        await WatchList.instance.add(storage, i);
      }
    });
    Finder on(String title, Finder what) => find.descendant(
        of: find.ancestor(
            of: find.text(title),
            matching: find.byWidgetPredicate(
                (w) => w.runtimeType.toString() == '_HomeCard')),
        matching: what);
    for (final (title, kind) in [
      ('A film', 'Movie'),
      ('A show', 'Series'),
      ('To come', 'Series'),
      ('Seen', 'Movie')
    ]) {
      expect(on(title, find.text(kind)), findsOneWidget, reason: title);
    }
    expect(on('A channel', find.text('Movie')), findsNothing);
    expect(on('A channel', find.text('Series')), findsNothing);
    // Coming soon and the done check: under the kind, never over it.
    for (final (title, kind, other) in [
      ('To come', 'Series', find.text('Coming soon')),
      ('Seen', 'Movie', find.byIcon(Icons.check_circle))
    ]) {
      expect(on(title, other), findsOneWidget, reason: title);
      // Whole on the card: a long one is drawn smaller, not cut.
      final face = tester.getRect(on(title, find.byType(AnimatedContainer)));
      expect(tester.getRect(on(title, other)).left, greaterThan(face.left),
          reason: title);
      expect(
          tester
              .getRect(on(title, other))
              .overlaps(tester.getRect(on(title, find.text(kind)))),
          isFalse,
          reason: title);
    }
    expect(find.text('Movie  •  for Friday'), findsOneWidget);
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(find.text('Movie  •  for Friday'), findsNothing);
  });

  testWidgets('Home: switched off, the row is gone', (tester) async {
    await pump(tester, const HomeScreen(),
        before: () async => prefs.setForYou(false));
    expect(find.text('Recommended for you'), findsNothing);
  });

  test('Home\'s saved order: under the watch list, or Continue Watching', () {
    for (final saved in [
      null,
      ['continue', 'watchlist', 'recent'],
      ['recent', 'continue', 'hub_continue', 'watchlist', 'collections'],
    ]) {
      final rows = HomeRows.parse(saved).order;
      expect(rows.indexOf(HomeRowKind.forYou),
          rows.indexOf(HomeRowKind.watchList) + 1,
          reason: '$saved');
    }
    final own = HomeRows.parse(['continue', 'watchlist', 'recent', '-for_you']);
    expect(own.hidden, contains(HomeRowKind.forYou));
    expect(own.order.indexOf(HomeRowKind.forYou),
        greaterThan(own.order.indexOf(HomeRowKind.watchList) + 1));
  });
}
