// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/archive_models.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/m3u_group.dart';
import 'package:nox_iptv/models/xtream_series.dart';
import 'package:nox_iptv/screens/group_catalog_screen.dart';
import 'package:nox_iptv/screens/movie_detail_screen.dart';
import 'package:nox_iptv/screens/on_demand_screen.dart';
import 'package:nox_iptv/screens/tv_home_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/for_you.dart';
import 'package:nox_iptv/services/on_demand_lists.dart';
import 'package:nox_iptv/services/on_demand_match.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/vesper_ai/watch_list.dart';
import 'package:nox_iptv/services/viewer_profile_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:nox_iptv/utils/on_demand_look.dart';
import 'package:nox_iptv/utils/route_observer.dart';
import 'package:nox_iptv/widgets/hub_full.dart';
import 'package:nox_iptv/widgets/hub_slices.dart';
import 'package:nox_iptv/widgets/hub_spotlight.dart';
import 'package:nox_iptv/widgets/poster_card.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

/// Movies / TV Shows like the Media Hub (owner, 2026-12-27: "Anyway we can
/// set the On Demand vod and series to look like media hub with Newest,
/// Popular, trending etc and skip the groups?").
Channel _movie(String id, String name) => Channel(
    id: 'p::$id',
    rawId: id,
    playlistId: 'p',
    name: name,
    group: 'Action',
    onDemand: true,
    url: 'http://host:80/movie/u/pw/$id.mkv');
final _live = Channel(
    id: 'p::live.ca',
    rawId: 'live.ca',
    playlistId: 'p',
    name: 'Live channel',
    group: 'Sports',
    url: 'http://host:80/live/u/pw/21.ts');
final _show =
    XtreamSeries(seriesId: 7, playlistId: 'p', name: 'A show', categoryId: '3');

bool _pictures = false;

/// 150 films, by name or as the provider lists them.
class _Db extends CatalogDatabase {
  _Db() : super(databasePath: '${Directory.systemTemp.path}/no.db');
  final asked = <String?>[];
  int read = 0;

  @override
  Future<void> setAllCatalogGroups(Map<String, List<String>> groups,
      {List<String>? ids}) async {}
  @override
  Future<Int32List> allCatalogKeys(
      {required bool series, String? orderBy}) async {
    asked.add(orderBy);
    final keys = [for (var i = 0; i < 150; i++) i];
    return Int32List.fromList(orderBy == null ? keys : keys.reversed.toList());
  }

  @override
  Future<List<Channel?>> vodByKeys(List<int> keys) async {
    read += keys.length;
    return [for (final k in keys) _movie('all$k', 'Every $k')];
  }

  @override
  Future<List<XtreamSeries?>> seriesByKeys(List<int> keys) async =>
      [for (final _ in keys) _show];
}

OnDemandTitle _title(ArchiveType type, String list, int i) => OnDemandTitle(
    ArchiveMeta(
        id: 'tt$list$i',
        type: type,
        name: '$list ${type.wire} $i',
        description: 'Plot $i.',
        backgroundUrl: _pictures ? 'http://host/$i.jpg' : null,
        year: '2026'),
    [OnDemandCopy('p::$list$i', 'p', 'Action')]);

class _Lists extends OnDemandLists {
  _Lists(super.catalog);
  var lists = <String, int>{'trending': 12, 'popular': 8, 'horror': 5};
  bool busy = false;
  bool kept = true;

  void put(Map<String, int> now) {
    lists = now;
    notifyListeners();
  }

  @override
  bool working(ArchiveType type) => busy;
  @override
  bool ready(ArchiveType type) => kept;
  @override
  Future<void> load(ArchiveType type) async {}
  @override
  Future<void> refresh(ArchiveType type, List<String> playlistIds,
      {DateTime? now}) async {}
  @override
  ArchiveMeta? metaOf(ArchiveType type, String id) => null;
  @override
  List<OnDemandTitle> list(
          ArchiveType type, String id, bool Function(OnDemandCopy) sees,
          {int most = OnDemandLists.maxTitles}) =>
      [for (var i = 0; i < (lists[id] ?? 0); i++) _title(type, id, i)];
}

/// "Recommended for you": off unless a test turns it on.
class _ForYou extends ForYou {
  _ForYou(super.catalog);
  bool on = false;

  @override
  Future<void> load(String viewer, ArchiveType type) async {}
  @override
  Future<void> refresh(String viewer, ArchiveType type,
      List<String> playlistIds, List<ForYouAct> acts,
      {Set<String> watched = const {},
      bool hub = false,
      bool force = false,
      DateTime? at}) async {}
  @override
  ForYouTitles rowsOf(String viewer, ArchiveType type,
          {required bool Function(OnDemandCopy copy) sees,
          required bool Function(OnDemandCopy copy) seen,
          required bool Function(String ref) known,
          Set<String> refused = const {}}) =>
      !on
          ? const ForYouTitles()
          : ForYouTitles(picks: [
              for (var i = 0; i < 6; i++)
                if (!refused.contains('ttpick$i')) _title(type, 'pick', i)
            ], becauseOf: 'Heat', because: [
              for (var i = 0; i < 5; i++)
                if (!refused.contains('ttlike$i')) _title(type, 'like', i)
            ]);
}

class _Playlist extends PlaylistManager {
  _Playlist(super.storage, _Db super.db) : _lists = _Lists(CatalogDatabase());
  final _Lists _lists;
  List<Channel> starred = const [];
  bool gone = false;

  @override
  // ignore: overridden_fields
  late final OnDemandLists onDemandLists = _lists;
  @override
  // ignore: overridden_fields
  late final _ForYou forYou = _ForYou(CatalogDatabase());
  @override
  bool get hasCatalogDb => true;
  @override
  List<Channel> get channels => [_live];
  @override
  List<M3uGroup> get tvGroups => [
        M3uGroup(title: 'Sports', playlistId: 'p', channels: [_live])
      ];
  @override
  List<M3uGroup> get vodGroups => [
        M3uGroup(
            title: 'Action', playlistId: 'p', channels: [_movie('m', 'A film')])
      ];
  @override
  List<M3uGroup> get seriesGroups =>
      [M3uGroup(title: 'Drama', playlistId: 'p', channels: const [])];
  @override
  List<Channel> get favoriteMovies => starred;
  @override
  List<XtreamSeries> get favoriteSeries => const [];
  @override
  Future<void> ensureVodGroupRows(String kind) async {}
  @override
  Future<List<Channel>> visibleVodByIds(List<String> ids) async =>
      gone ? const [] : [for (final id in ids) _movie(id.substring(3), id)];
  @override
  Future<Map<String, XtreamSeries>> seriesByIds(List<String> ids) async =>
      const {};
  @override
  List<XtreamSeries> visibleSeries(
          {String? playlistId, String? categoryName}) =>
      [_show];
  @override
  Future<void> ensureCategoriesLoaded(
      String playlistId, Iterable<String> categoryNames, String tabCategory,
      {bool gentle = false}) async {}
  @override
  Future<List<Channel>> whatsNewVod({int limit = 5}) async => const [];
  @override
  Future<List<XtreamSeries>> whatsNewSeries({int limit = 5}) async => const [];
  @override
  List<Channel> visibleChannels(
          {String? playlistId, String? groupTitle, required String category}) =>
      category == 'vod' ? [_movie('m', 'A film')] : [_live];
  @override
  bool isPlaylistEnabled(String playlistId) => true;
  @override
  List<Channel> catchupLiveChannels() => const [];
}

class _Platform extends VideoPlayerPlatform {
  @override
  Future<void> init() async {}
  @override
  Widget buildView(int id) => const SizedBox();
  @override
  Future<void> dispose(int id) async {}
}

const _left = LogicalKeyboardKey.arrowLeft;
const _right = LogicalKeyboardKey.arrowRight;
const _up = LogicalKeyboardKey.arrowUp;
const _down = LogicalKeyboardKey.arrowDown;
const _ok = LogicalKeyboardKey.select;

Finder get _card => find.byWidgetPredicate((w) =>
    (w is HubFullCard && w.focusNode.hasFocus) ||
    (w is HubSliceCard && w.focusNode.hasFocus));

/// The card the remote is on; '' = none.
String _on(WidgetTester t) {
  final found = t.widgetList(_card);
  if (found.isEmpty) return '';
  return switch (found.single) {
    final HubFullCard c => c.label,
    final HubSliceCard c => c.meta.name,
    _ => '',
  };
}

/// The bar's item the remote is on; '' = none.
String _bar(WidgetTester t) =>
    t
        .widgetList<HubBarItem>(find.byType(HubBarItem))
        .where((w) => w.focusNode.hasFocus)
        .map((w) => w.label)
        .firstOrNull ??
    '';

Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 16; i++) {
    await t.pump(const Duration(milliseconds: 60));
  }
}

Future<void> _press(WidgetTester t, LogicalKeyboardKey key,
    [int times = 1]) async {
  for (var i = 0; i < times; i++) {
    await t.sendKeyEvent(key);
    await _settle(t);
  }
}

Future<void> _back(WidgetTester t) async {
  await t.binding.handlePopRoute();
  await _settle(t);
}

void main() {
  late _Playlist playlist;
  late AppPreferences prefs;
  late StorageService storage;
  late _Db db;

  setUp(() {
    final previousPlatform = VideoPlayerPlatform.instance;
    VideoPlayerPlatform.instance = _Platform();
    addTearDown(() => VideoPlayerPlatform.instance = previousPlatform);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMessageHandler(
        'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
        (_) async => const StandardMessageCodec().encodeMessage([null]));
    messenger.setMockMethodCallHandler(
        const MethodChannel('vespertv/stats'), (_) async => null);
  });

  Future<void> pump(WidgetTester t, OnDemandLook look, Widget home,
      {Size size = const Size(960, 540),
      String tabs = 'pill',
      bool tv = true,
      bool forYou = false,
      bool listsIn = true}) async {
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    SharedPreferences.setMockInitialValues({
      AppConstants.keyShowClock: false,
      AppConstants.keyOnDemandLook: look.name,
    });
    storage = StorageService();
    await storage.init();
    prefs = AppPreferences(storage);
    await prefs.init();
    prefs.isTelevision = tv;
    prefs.guideViewMode = 'list';
    prefs.guideFullVideo = false;
    prefs.setMainTabs(tabs);
    prefs.setHideWhatsNew(tv);
    db = _Db();
    playlist = _Playlist(storage, db);
    playlist.forYou.on = forYou;
    playlist._lists
      ..kept = listsIn
      ..busy = !listsIn;
    final playback = PlaybackService(storage, playlist);
    final epg = EpgService(storage);
    final viewers = ViewerProfileService(storage, playlist, playback);
    await t.pumpWidget(MultiProvider(
        providers: [
          Provider.value(value: storage),
          Provider<CatalogDatabase>.value(value: db),
          ChangeNotifierProvider.value(value: prefs),
          ChangeNotifierProvider<PlaylistManager>.value(value: playlist),
          ChangeNotifierProvider.value(value: playback),
          ChangeNotifierProvider<EpgService>.value(value: epg),
          ChangeNotifierProvider.value(value: viewers),
          ChangeNotifierProvider(create: (_) => ArchiveService(storage)),
        ],
        child: MaterialApp(
            theme: ThemeData.dark(),
            navigatorObservers: [appRouteObserver],
            home: home)));
    await _settle(t);
    addTearDown(() async {
      await playback.stop();
      await t.pumpWidget(const SizedBox.shrink());
      await t.pump(const Duration(seconds: 20));
      playback.dispose();
      viewers.dispose();
      playlist.dispose();
      prefs.dispose();
      epg.dispose();
      await t.pump();
    });
  }

  for (final look in [OnDemandLook.slices, OnDemandLook.full]) {
    group(look.name, () {
      testWidgets('the lists are rows; the remote is on the first title',
          (t) async {
        await pump(t, look, const OnDemandScreen(type: ArchiveType.movie));
        expect(_on(t), 'trending movie 0');
        await _press(t, _right, 2);
        expect(_on(t), 'trending movie 2');
        await _press(t, _down);
        expect(_on(t), 'popular movie 0');
        await _press(t, _down);
        expect(_on(t), 'horror movie 0');
        await _press(t, _up, 2);
        expect(_on(t), 'trending movie 2');
        expect(t.takeException(), isNull);
      });

      testWidgets('Up and Back reach the bar, Back again leaves', (t) async {
        await pump(
            t,
            look,
            Builder(
                builder: (context) => TextButton(
                    onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                            builder: (_) =>
                                const OnDemandScreen(type: ArchiveType.movie))),
                    child: const Text('open'))));
        await t.tap(find.text('open'));
        await _settle(t);
        await _press(t, _up);
        expect(_bar(t), 'Movies');
        await _press(t, _down, 2);
        expect(_on(t), 'popular movie 0');
        await _back(t);
        expect(_bar(t), 'Movies');
        await _back(t);
        expect(find.byType(OnDemandScreen), findsNothing);
      });

      testWidgets('TV Shows keeps the remote on the bar', (t) async {
        await pump(t, look, const OnDemandScreen(type: ArchiveType.movie));
        await _press(t, _up);
        await _press(t, _right);
        await _press(t, _ok);
        expect(_bar(t), 'TV Shows');
        playlist._lists.put({'trending': 4, 'popular': 9});
        await _settle(t);
        expect(_bar(t), 'TV Shows');
        await _press(t, _down);
        expect(_on(t), 'trending series 0');
        await _press(t, _up);
        expect(_bar(t), 'TV Shows');
        await _press(t, _left);
        await _press(t, _ok);
        await _press(t, _down);
        expect(_on(t), 'trending movie 0');
      });

      testWidgets('Genres goes to the picked row', (t) async {
        await pump(t, look, const OnDemandScreen(type: ArchiveType.movie));
        playlist._lists
            .put({'trending': 6, 'popular': 6, 'comedy': 6, 'horror': 6});
        await _settle(t);
        await _press(t, _up);
        await _press(t, _right, 3);
        expect(_bar(t), 'Genres');
        await _press(t, _ok);
        // All, Comedy, Horror.
        await _press(t, _down, 2);
        await _press(t, _ok);
        await t.pump(const Duration(seconds: 1));
        expect(_on(t), 'horror movie 0');
      });

      testWidgets('All is the last row: every title, read as the remote goes',
          (t) async {
        await pump(t, look, const OnDemandScreen(type: ArchiveType.movie));
        await _press(t, _down, 3);
        expect(_on(t), 'Every 0');
        expect(find.textContaining('150 titles   ·   Hold OK: Expand catalog'),
            findsOneWidget);
        expect(db.asked, [null]);
        expect(db.read, 60);
        await _press(t, _right, 50);
        expect(_on(t), 'Every 50');
        expect(db.read, 120);
        await _press(t, _right, 30);
        expect(_on(t), 'Every 80');
        await _press(t, _up);
        await _press(t, _down);
        expect(_on(t), 'Every 80');
      });

      testWidgets('Genres > All goes there too', (t) async {
        await pump(t, look, const OnDemandScreen(type: ArchiveType.movie));
        playlist._lists.put({
          for (final id in [
            'trending', 'popular', 'action', 'comedy', 'drama', 'horror', //
            'crime', 'family'
          ])
            id: 6
        });
        await _settle(t);
        await _press(t, _up);
        await _press(t, _right, 3);
        await _press(t, _ok);
        await _press(t, _ok);
        await t.pump(const Duration(seconds: 1));
        await _settle(t);
        expect(_on(t), 'Every 0');
      });

      testWidgets('All waits for the other rows', (t) async {
        await pump(t, look, const OnDemandScreen(type: ArchiveType.movie),
            listsIn: false);
        await _press(t, _down);
        expect(db.asked, isEmpty);
        playlist._lists
          ..kept = true
          ..busy = false
          ..put({'trending': 12, 'popular': 6});
        await _settle(t);
        expect(db.asked, [null]);
      });

      testWidgets('rows that come in later never move the remote', (t) async {
        await pump(t, look, const OnDemandScreen(type: ArchiveType.movie));
        await _press(t, _down);
        await _press(t, _right);
        expect(_on(t), 'popular movie 1');
        playlist._lists
            .put({'trending': 12, 'popular': 8, 'new': 6, 'action': 9});
        await _settle(t);
        expect(_on(t), 'popular movie 1');
      });

      testWidgets('OK opens the title\'s own page, and Back returns to it',
          (t) async {
        await pump(t, look, const OnDemandScreen(type: ArchiveType.movie));
        await _press(t, _right, 3);
        await _press(t, _ok);
        await t.pump(const Duration(seconds: 1));
        expect(
            t
                .widget<MovieDetailScreen>(find.byType(MovieDetailScreen))
                .channel
                .rawId,
            'trending3');
        await _back(t);
        await t.pump(const Duration(seconds: 1));
        expect(_on(t), 'trending movie 3');
      });
    });
  }

  testWidgets('hold OK on All: Expand catalog, and its Sort orders the row',
      (t) async {
    await pump(
        t, OnDemandLook.full, const OnDemandScreen(type: ArchiveType.movie));
    await _press(t, _down, 3);
    await _press(t, _right, 2);
    await t.sendKeyDownEvent(_ok);
    for (var i = 0; i < 12; i++) {
      await t.pump(const Duration(milliseconds: 100));
      await t.sendKeyRepeatEvent(_ok);
    }
    await t.sendKeyUpEvent(_ok);
    await _settle(t);
    expect(find.text('Expand catalog'), findsOneWidget);
    await _press(t, _ok);
    await t.pump(const Duration(seconds: 1));
    final grid = t.widget<GroupCatalogScreen>(find.byType(GroupCatalogScreen));
    expect(grid.isAll, isTrue);
    expect(grid.category, 'vod');
    await storage.setCatalogSort('vod', 'zToA');
    await _back(t);
    await t.pump(const Duration(seconds: 1));
    await _settle(t);
    expect(find.byType(GroupCatalogScreen), findsNothing);
    expect(db.asked.last, contains('DESC'));
    expect(_on(t), 'Every 149');
  });

  testWidgets('hold OK on a list\'s row: its titles as a grid', (t) async {
    await pump(
        t, OnDemandLook.full, const OnDemandScreen(type: ArchiveType.movie));
    await t.sendKeyDownEvent(_ok);
    for (var i = 0; i < 12; i++) {
      await t.pump(const Duration(milliseconds: 100));
      await t.sendKeyRepeatEvent(_ok);
    }
    await t.sendKeyUpEvent(_ok);
    await _settle(t);
    await _press(t, _ok);
    await t.pump(const Duration(seconds: 1));
    final grid = t.widget<GroupCatalogScreen>(find.byType(GroupCatalogScreen));
    expect(grid.title, 'Trending now');
    expect(grid.isAll, isFalse);
    expect([for (final c in grid.favouriteMovies!) c.rawId],
        [for (var i = 0; i < 12; i++) 'trending$i']);
    await _back(t);
    await t.pump(const Duration(seconds: 1));
    expect(_on(t), 'trending movie 0');
  });

  testWidgets('a favourite is a row of its own', (t) async {
    await pump(
        t, OnDemandLook.slices, const OnDemandScreen(type: ArchiveType.movie));
    expect(find.text('Favourites'), findsNothing);
    playlist.starred = [_movie('fav', 'EN - My film (2019)')];
    playlist._lists.put({'trending': 5});
    await _settle(t);
    await _press(t, _down);
    expect(_on(t), 'My film');
  });

  Future<void> hold(WidgetTester t) async {
    await t.sendKeyDownEvent(_ok);
    for (var i = 0; i < 12; i++) {
      await t.pump(const Duration(milliseconds: 100));
      await t.sendKeyRepeatEvent(_ok);
    }
    await t.sendKeyUpEvent(_ok);
    await _settle(t);
  }

  // ---- Recommended for you (Kal-el23 and the owner, 2027-01-01) -------------

  for (final look in [OnDemandLook.slices, OnDemandLook.full]) {
    testWidgets('${look.name}: recommended first, Not interested takes one away',
        (t) async {
      await pump(t, look, const OnDemandScreen(type: ArchiveType.movie),
          forYou: true);
      expect(_on(t), 'pick movie 0');
      expect(find.text('Recommended for you'), findsWidgets);
      await _press(t, _right);
      await hold(t);
      await t.ensureVisible(find.text('Not interested'));
      await t.tap(find.text('Not interested'));
      await _settle(t);
      expect(storage.getForYouNot(), ['ttpick1']);
      expect(_on(t), 'pick movie 2', reason: 'the next one, in its place');
      await _press(t, _down);
      expect(_on(t), 'like movie 0');
      expect(find.text('Because you watched Heat'), findsWidgets);
      await _press(t, _down);
      expect(_on(t), 'trending movie 0');
      // Everybody's rows have no such entry.
      await hold(t);
      expect(find.text('Not interested'), findsNothing);
    });
  }

  // ---- The watch list (owner, 2026-12-30: "have watchlist the first row on
  // your movies or shows") ---------------------------------------------------

  for (final look in [OnDemandLook.slices, OnDemandLook.full]) {
    testWidgets('${look.name}: the watch list is the first row', (t) async {
      await pump(t, look, const OnDemandScreen(type: ArchiveType.movie));
      expect(find.text('Watch list'), findsNothing);
      final list = WatchList.instance;
      await list.add(storage, WatchListItem(channel: _movie('w1', 'Seen')));
      await list.add(storage, WatchListItem(channel: _movie('w2', 'Later')));
      await list.add(
          storage,
          WatchListItem(
              series: XtreamSeries(
                  seriesId: 7,
                  playlistId: 'p',
                  name: 'A show',
                  categoryId: '')));
      await list.setDone(storage, 'c:p::w1', true);
      await _settle(t);
      // The remote had not moved yet: it is on the page's first title.
      expect(find.text('Watch list'), findsWidgets);
      expect(_on(t), 'Later', reason: 'still to watch first');
      await _press(t, _right);
      expect(_on(t), 'Seen');
      await _press(t, _right);
      expect(_on(t), 'Seen', reason: 'a show is on TV Shows');
      // Its menu: done first, no Expand catalog.
      await _press(t, _left);
      await hold(t);
      expect(find.text('Expand catalog'), findsNothing);
      expect(find.text('Mark as done'), findsOneWidget);
      await t.tap(find.text('Remove from watch list'));
      await _settle(t);
      expect(list.contains(storage, 'c:p::w2'), isFalse);
      expect(_on(t), 'Seen');
      // The one at the row's end taken off, then the only one left.
      await list.add(storage, WatchListItem(channel: _movie('w3', 'New')));
      await _settle(t);
      await _press(t, _right);
      expect(_on(t), 'Seen');
      await hold(t);
      await t.tap(find.text('Remove from watch list'));
      await _settle(t);
      expect(_on(t), 'New');
      await _press(t, _down);
      expect(_on(t), 'trending movie 0');
      await _press(t, _up);
      expect(_on(t), 'New');
      await hold(t);
      await t.tap(find.text('Remove from watch list'));
      await _settle(t);
      expect(find.text('Watch list'), findsNothing);
      expect(_on(t), 'trending movie 0');
      await _press(t, _down);
      expect(_on(t), 'popular movie 0');
      expect(t.takeException(), isNull);
    });

    testWidgets('${look.name}: the last one taken off on its own page',
        (t) async {
      await pump(t, look, const OnDemandScreen(type: ArchiveType.movie));
      final list = WatchList.instance;
      await list.add(storage, WatchListItem(channel: _movie('w1', 'Later')));
      await _settle(t);
      expect(_on(t), 'Later');
      await _press(t, _ok);
      expect(find.byType(MovieDetailScreen), findsOneWidget);
      await list.remove(storage, 'c:p::w1');
      await _settle(t);
      await _back(t);
      expect(find.byType(MovieDetailScreen), findsNothing);
      expect(_on(t), 'trending movie 0', reason: 'bar: ${_bar(t)}');
      expect(t.takeException(), isNull);
    });

    testWidgets('${look.name}: added from a row\'s menu, the remote stays',
        (t) async {
      await pump(t, look, const OnDemandScreen(type: ArchiveType.movie));
      await _press(t, _down);
      await _press(t, _right);
      expect(_on(t), 'popular movie 1');
      await hold(t);
      await t.tap(find.text('Add to watch list'));
      await _settle(t);
      expect(_on(t), 'popular movie 1');
      await _press(t, _up);
      expect(_on(t), 'trending movie 0');
      await _press(t, _up);
      expect(find.text('Watch list'), findsWidgets);
      // Its card in the watch list (named by this test's playlist).
      expect(_on(t), 'p::popular1');
      expect(_bar(t), isEmpty);
      await _press(t, _up);
      expect(_bar(t), isNotEmpty, reason: 'it is the first row');
      expect(t.takeException(), isNull);
    });
  }

  // ---- Customize rows (owner, 2026-12-30: "it puts the favorites row in 4
  // spot and we can't edit then as we do in media hub") -----------------------

  /// The button of row [name] with this tooltip.
  Finder tool(String name, String tooltip) => find.descendant(
      of: find.ancestor(
          of: find.descendant(
              of: find.byType(BottomSheet), matching: find.text(name)),
          matching: find.byType(ListTile)),
      matching: find.byTooltip(tooltip));

  /// The tooltip of the button the remote is on, and its row.
  String onTool(WidgetTester t) {
    final at = FocusManager.instance.primaryFocus!.context!;
    final button = at.findAncestorWidgetOfExactType<IconButton>();
    final tile = at.findAncestorWidgetOfExactType<ListTile>();
    return '${(tile?.title as Text?)?.data}: ${button?.tooltip}';
  }

  for (final look in [OnDemandLook.slices, OnDemandLook.full]) {
    testWidgets('${look.name}: Favourites goes to the top from the bar',
        (t) async {
      await pump(t, look, const OnDemandScreen(type: ArchiveType.movie));
      playlist.starred = [_movie('fav', 'My film')];
      playlist._lists.put({'trending': 5, 'popular': 5, 'horror': 5});
      await _settle(t);
      await _press(t, _down, 2);
      expect(_on(t), 'My film');
      await _back(t);
      await _press(t, _right, 4);
      expect(_bar(t), 'Customize');
      await _press(t, _ok);
      expect(find.text('Customize rows'), findsOneWidget);
      expect(onTool(t), 'Watch list: Hide row');
      await _press(t, _down, 8);
      expect(onTool(t), 'Favourites: Hide row');
      await _press(t, _right);
      expect(onTool(t), 'Favourites: Move to Top');
      await _press(t, _ok);
      // The remote goes along with the row.
      expect(onTool(t), 'Favourites: Move to Top');
      expect(prefs.onDemandRows('vod').first, 'favourites');
      expect(prefs.onDemandRows('series'), isEmpty);
      await _back(t);
      expect(_bar(t), 'Customize');
      await _press(t, _down);
      expect(_on(t), 'My film');
      await _press(t, _down);
      expect(_on(t), 'trending movie 0');
      // TV Shows keeps its own order.
      expect(t.takeException(), isNull);
    });

    testWidgets('${look.name}: a row hidden from one of its titles', (t) async {
      await pump(t, look, const OnDemandScreen(type: ArchiveType.movie));
      await _press(t, _down);
      expect(_on(t), 'popular movie 0');
      await hold(t);
      await t.ensureVisible(find.text('Customize rows'));
      await t.tap(find.text('Customize rows'));
      await _settle(t);
      expect(onTool(t), 'Popular: Hide row');
      await _press(t, _ok);
      expect(onTool(t), 'Popular: Show row');
      await _back(t);
      await _settle(t);
      // The row is gone: the remote is on another one.
      expect(_on(t), isNotEmpty);
      expect(_on(t), isNot(contains('popular')));
      expect(find.text('Popular'), findsNothing);

      // Moved: the remote stays with its row.
      await _press(t, _up, 3);
      await _press(t, _down);
      while (!_on(t).startsWith('horror')) {
        await _press(t, _down);
      }
      await hold(t);
      await t.ensureVisible(find.text('Customize rows'));
      await t.tap(find.text('Customize rows'));
      await _settle(t);
      expect(onTool(t), 'Horror: Hide row');
      await t.tap(tool('Horror', 'Move to Top'));
      await _settle(t);
      await _back(t);
      await _settle(t);
      expect(_on(t), 'horror movie 0');
      await _press(t, _down);
      expect(_on(t), 'trending movie 0');

      // Reset: every row back, in the usual order.
      await _back(t);
      await _press(t, _right, 4);
      await _press(t, _ok);
      await t.tap(find.text('Reset'));
      await _settle(t);
      expect(prefs.onDemandRows('vod'), isEmpty);
      await _back(t);
      await _press(t, _down);
      expect(_on(t), 'trending movie 0');
      await _press(t, _down);
      expect(_on(t), 'popular movie 0');
    });
  }

  testWidgets('nothing found on the lists: All is there', (t) async {
    await pump(
        t, OnDemandLook.slices, const OnDemandScreen(type: ArchiveType.movie));
    playlist._lists.put(const {});
    await _settle(t);
    // Nothing on the lists: everything there is, in one row.
    expect(find.textContaining('150 titles'), findsOneWidget);
    expect(_on(t), 'Every 0');
  });

  // ---- From the TV home ----------------------------------------------------

  String scope() {
    final primary = FocusManager.instance.primaryFocus!;
    if (primary is FocusScopeNode) return 'scope:${primary.debugLabel}';
    return FocusScope.of(primary.context!).debugLabel ?? '';
  }

  Future<void> openTab(WidgetTester t, String label) async {
    Focus.of(t.element(find.text(label).first)).requestFocus();
    await _settle(t);
    await _press(t, _ok);
  }

  testWidgets('On Demand opens the page; Back is on the tabs again', (t) async {
    await pump(t, OnDemandLook.slices, const TvHomeScreen());
    await openTab(t, 'On Demand');
    expect(find.byType(OnDemandScreen), findsOneWidget);
    expect(_on(t), 'trending movie 0');
    await _back(t);
    expect(_bar(t), 'Movies');
    await _back(t);
    await t.pump(const Duration(seconds: 1));
    expect(find.byType(OnDemandScreen), findsNothing);
    expect(scope(), 'tv-tabs');
  });

  testWidgets('All categories = the tab as it was, the remote in its groups',
      (t) async {
    await pump(t, OnDemandLook.slices, const TvHomeScreen());
    await openTab(t, 'On Demand');
    await _press(t, _up);
    await _press(t, _right, 4);
    expect(_bar(t), 'All categories');
    await _press(t, _ok);
    await t.pump(const Duration(seconds: 1));
    expect(find.byType(OnDemandScreen), findsNothing);
    expect(find.text('Action'), findsWidgets);
    expect(scope(), 'tv-col1');
  });

  testWidgets('Categories: Movies stay as they were', (t) async {
    await pump(t, OnDemandLook.categories, const TvHomeScreen());
    await openTab(t, 'On Demand');
    expect(find.byType(OnDemandScreen), findsNothing);
    expect(find.text('Action'), findsWidgets);
  });

  // ---- Phones --------------------------------------------------------------

  group('a phone', () {
    setUp(() {
      _pictures = true;
      addTearDown(() => _pictures = false);
    });

    Future<void> tapTab(WidgetTester t, String label) async {
      await t.tap(find.text(label).last);
      await _settle(t);
    }

    Finder card(String title) =>
        find.byWidgetPredicate((w) => w is PosterCard && w.title == title);

    testWidgets('the tab is big pictures over rows of posters', (t) async {
      await pump(t, OnDemandLook.full, const TvHomeScreen(),
          size: const Size(390, 844), tv: false);
      await tapTab(t, 'On Demand');
      expect(find.byType(OnDemandPhonePage), findsOneWidget);
      expect(find.byType(OnDemandScreen), findsNothing);
      final slides = t.widget<HubSpotlight>(find.byType(HubSpotlight));
      expect(slides.badge, 'Trending now');
      expect(slides.items.first.name, 'trending movie 0');
      // Up from under the pill.
      await t.drag(find.byType(OnDemandPhonePage), const Offset(0, -300));
      await _settle(t);
      // Twice: the tests run on a PC, where a click only selects.
      await t.tap(card('trending movie 1'));
      await t.pump(const Duration(milliseconds: 100));
      await t.tap(card('trending movie 1'));
      await _settle(t);
      await t.pump(const Duration(seconds: 1));
      expect(
          t
              .widget<MovieDetailScreen>(find.byType(MovieDetailScreen))
              .channel
              .rawId,
          'trending1');
      await _back(t);
      await t.pump(const Duration(seconds: 1));
      expect(find.byType(OnDemandPhonePage), findsOneWidget);
    });

    testWidgets('All categories, and Back is on the rows again', (t) async {
      await pump(t, OnDemandLook.full, const TvHomeScreen(),
          size: const Size(390, 844), tv: false);
      await tapTab(t, 'On Demand');
      expect(find.text('Action'), findsNothing);
      await t.tap(find.text('All categories'));
      await _settle(t);
      expect(find.byType(OnDemandPhonePage), findsNothing);
      expect(find.text('Action'), findsWidgets);
      await _back(t);
      expect(find.byType(OnDemandPhonePage), findsOneWidget);
    });

    testWidgets('Customize rows: Favourites first, others hidden', (t) async {
      await pump(t, OnDemandLook.full, const TvHomeScreen(),
          size: const Size(390, 844), tv: false);
      playlist.starred = [_movie('fav', 'My film')];
      await tapTab(t, 'On Demand');
      await t.tap(find.byTooltip('Customize rows'));
      await _settle(t);
      expect(t.takeException(), isNull);
      // Room for a name on one line, every button on the screen.
      expect(
          t.getRect(tool('Continue Watching', 'Move to Top')).left -
              t.getRect(tool('Continue Watching', 'Hide row')).right,
          greaterThan(170));
      expect(t.getRect(tool('Favourites', 'Move down')).right,
          lessThanOrEqualTo(390));
      await t.tap(tool('Favourites', 'Move to Top'));
      await _settle(t);
      await t.tap(tool('Trending now', 'Hide row'));
      await _settle(t);
      expect(prefs.onDemandRows('vod').take(3),
          ['favourites', 'watchlist', 'continue']);
      await _back(t);
      expect(find.byType(OnDemandPhonePage), findsOneWidget);
      // The big pictures are the next list's.
      expect(
          t.widget<HubSpotlight>(find.byType(HubSpotlight)).badge, 'Popular');
      await t.drag(find.byType(OnDemandPhonePage), const Offset(0, -300));
      await _settle(t);
      expect(t.getTopLeft(card('My film')).dy,
          lessThan(t.getTopLeft(card('popular movie 0')).dy));
      expect(find.text('Trending now'), findsNothing);
    });

    testWidgets('All has an Expand button', (t) async {
      await pump(t, OnDemandLook.full, const TvHomeScreen(),
          size: const Size(390, 844), tv: false);
      await tapTab(t, 'On Demand');
      await t.drag(find.byType(OnDemandPhonePage), const Offset(0, -1500));
      await _settle(t);
      await t.drag(find.byType(OnDemandPhonePage), const Offset(0, -600));
      await _settle(t);
      expect(card('Every 0'), findsOneWidget);
      await t.tap(find.text('Expand').last);
      await _settle(t);
      await t.pump(const Duration(seconds: 1));
      expect(
          t.widget<GroupCatalogScreen>(find.byType(GroupCatalogScreen)).isAll,
          isTrue);
    });

    testWidgets('either What\'s New switch takes the big pictures away',
        (t) async {
      await pump(t, OnDemandLook.full, const TvHomeScreen(),
          size: const Size(390, 844), tv: false);
      await tapTab(t, 'On Demand');
      expect(find.byType(HubSpotlight), findsOneWidget);
      prefs.setHideWhatsNew(true);
      await _settle(t);
      expect(find.byType(HubSpotlight), findsNothing);
      expect(card('trending movie 0'), findsOneWidget);
      prefs.setHideWhatsNew(false);
      prefs.setHubWhatsNew(false);
      await _settle(t);
      expect(find.byType(HubSpotlight), findsNothing);
      prefs.setHubWhatsNew(true);
      await _settle(t);
      expect(find.byType(HubSpotlight), findsOneWidget);
    });

    testWidgets('Categories: the tab stays as it was', (t) async {
      await pump(t, OnDemandLook.categories, const TvHomeScreen(),
          size: const Size(390, 844), tv: false);
      await tapTab(t, 'On Demand');
      expect(find.byType(OnDemandPhonePage), findsNothing);
      expect(find.text('Action'), findsWidgets);
    });

    testWidgets('on its side: a page with the same rows', (t) async {
      await pump(
          t, OnDemandLook.full, const OnDemandScreen(type: ArchiveType.movie),
          size: const Size(844, 390), tv: false);
      expect(find.byType(HubSpotlight), findsOneWidget);
      expect(find.byType(HubFullCard), findsNothing);
      await t.tap(find.text('TV Shows'));
      await _settle(t);
      expect(t.widget<HubSpotlight>(find.byType(HubSpotlight)).items.first.name,
          'trending series 0');
      expect(t.takeException(), isNull);
    });
  });
}
