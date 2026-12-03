import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/epg_program.dart';
import 'package:nox_iptv/screens/search_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/widgets/poster_card.dart';
import 'package:nox_iptv/widgets/search_list_tiles.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// [live] TSN channels; one movie and one show (M3U, no catalog database).
class _Playlists extends PlaylistManager {
  _Playlists(super.storage, super.catalogDb, {this.live = 3});
  final int live;
  @override
  List<Channel> visibleChannels(
          {String? playlistId, String? groupTitle, required String category}) =>
      [
        for (var i = 1; i <= (category == 'tv' ? live : 1); i++)
          Channel(
              id: '$category$i',
              rawId: '$category$i',
              playlistId: 'p',
              name: category == 'tv' ? 'TSN $i' : 'TSN Story $category',
              group: category,
              url: 'https://example.test/$category$i')
      ];
}

/// Now / next for every channel.
class _Epg extends EpgService {
  _Epg(super.storage);
  final _at = DateTime.now();
  @override
  EpgProgram? getCurrentProgram(String channelId) => EpgProgram(
      channelId: channelId,
      title: 'Hockey on $channelId',
      start: _at.subtract(const Duration(minutes: 30)),
      stop: _at.add(const Duration(minutes: 30)));
  @override
  EpgProgram? getNextProgram(String channelId) => EpgProgram(
      channelId: channelId,
      title: 'SportsCentre',
      start: _at.add(const Duration(minutes: 30)),
      stop: _at.add(const Duration(minutes: 90)));
}

void main() {
  late StorageService storage;
  late AppPreferences prefs;
  late _Playlists playlists;
  late ArchiveService hub;

  Future<void> pump(WidgetTester tester,
      {int live = 3,
      Map<String, String> views = const {},
      bool tv = false}) async {
    SharedPreferences.setMockInitialValues({});
    storage = StorageService();
    await storage.init();
    prefs = AppPreferences(storage);
    await prefs.init();
    prefs.isTelevision = tv;
    await storage.setSearchViews(views);
    playlists = _Playlists(storage, CatalogDatabase(), live: live);
    hub = ArchiveService(storage);
    tester.view.physicalSize = const Size(1280, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MultiProvider(
        providers: [
          Provider<StorageService>.value(value: storage),
          ChangeNotifierProvider<AppPreferences>.value(value: prefs),
          ChangeNotifierProvider<PlaylistManager>.value(value: playlists),
          ChangeNotifierProvider<ArchiveService>.value(value: hub),
          ChangeNotifierProvider<EpgService>.value(value: _Epg(storage)),
        ],
        child: MaterialApp(
            theme: ThemeData.dark(),
            home: const SearchScreen(initialScope: 'all'))));
    await tester.enterText(find.byType(TextField), 'tsn');
    await tester.pumpAndSettle();
  }

  Future<void> done(WidgetTester tester) async {
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    playlists.dispose();
    hub.dispose();
    prefs.dispose();
  }

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pumpAndSettle();
  }

  String focused() {
    final ctx = FocusManager.instance.primaryFocus!.context!;
    if (ctx.findAncestorWidgetOfExactType<SearchViewSwitch>() != null ||
        ctx.widget is SearchViewSwitch) {
      return 'switch';
    }
    return ctx
            .findAncestorWidgetOfExactType<SearchChannelTile>()
            ?.channel
            .name ??
        ctx.findAncestorWidgetOfExactType<SearchTitleTile>()?.title ??
        ctx.findAncestorWidgetOfExactType<PosterCard>()?.title ??
        '?';
  }

  testWidgets('every category opens as a row (owner on 1140)', (tester) async {
    await pump(tester);
    expect(find.byType(SearchChannelTile), findsNothing);
    expect(find.byType(SearchTitleTile), findsNothing);
    expect(
        tester
            .widgetList<PosterCard>(find.byType(PosterCard))
            .map((p) => p.title),
        ['TSN 1', 'TSN 2', 'TSN 3', 'TSN Story vod', 'TSN Story series']);
    await done(tester);
  });

  testWidgets('channels as a guide list: now with its progress, next',
      (tester) async {
    await pump(tester, views: {'live': 'list'});
    expect(find.byType(SearchChannelTile), findsNWidgets(3));
    expect(find.text('TSN 1'), findsOneWidget);
    expect(find.textContaining('Hockey on tv1'), findsOneWidget);
    expect(find.textContaining('SportsCentre'), findsNWidgets(3));
    expect(find.byType(LinearProgressIndicator), findsNWidgets(3));
    // Movies and shows stay poster rows.
    expect(
        tester
            .widgetList<PosterCard>(find.byType(PosterCard))
            .map((p) => p.title),
        ['TSN Story vod', 'TSN Story series']);
    await done(tester);
  });

  testWidgets('each category switches between Row and List, remembered',
      (tester) async {
    await pump(tester, views: {'live': 'list'});
    // Live TV's switch (the first one): to Row.
    await tester.tap(find.byType(SearchViewSwitch).first);
    await tester.pumpAndSettle();
    expect(find.byType(SearchChannelTile), findsNothing);
    expect(storage.getSearchViews()['live'], 'row');
    // Movies' switch (the second): to List.
    await tester.tap(find.byType(SearchViewSwitch).at(1));
    await tester.pumpAndSettle();
    expect(
        find.widgetWithText(SearchTitleTile, 'TSN Story vod'), findsOneWidget);
    expect(storage.getSearchViews(), {'live': 'row', 'movies': 'list'});
    await done(tester);
  });

  testWidgets(
      'the remote: Down walks the list, Up past it = its switch, '
      'Left = the switch, OK flips it', (tester) async {
    await pump(tester, views: {'live': 'list'});
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(focused(), 'TSN 1');
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(focused(), 'TSN 2');
    await press(tester, LogicalKeyboardKey.arrowDown);
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(focused(), 'TSN Story vod', reason: 'past the list: next category');
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(focused(), 'switch', reason: "Movies' switch first");
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(focused(), 'TSN 3', reason: 'back up: the list\'s last line');
    await press(tester, LogicalKeyboardKey.arrowLeft);
    expect(focused(), 'switch');
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(focused(), 'TSN 1');
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(focused(), 'switch');
    await press(tester, LogicalKeyboardKey.select);
    expect(find.byType(SearchChannelTile), findsNothing,
        reason: 'OK on the switch: Row');
    expect(focused(), 'switch');
    await done(tester);
  });

  testWidgets('a long list stops at 150 and says how to narrow it',
      (tester) async {
    await pump(tester, live: 400, views: {'live': 'list'});
    // The line comes after the 150th channel: scroll the page down to it.
    await tester.scrollUntilVisible(
        find.textContaining('Showing 150 of 400'), 600,
        scrollable: find
            .byWidgetPredicate(
                (w) => w is Scrollable && w.axisDirection == AxisDirection.down)
            .first);
    expect(find.textContaining('Showing 150 of 400'), findsOneWidget);
    expect(find.text('TSN 151'), findsNothing);
    await done(tester);
  });

  testWidgets(
      'card rows: Up = their switch, then the row above; OK flips Movies '
      '(owner on 1140: its switch was out of reach)', (tester) async {
    await pump(tester);
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(focused(), 'TSN 1');
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(focused(), 'TSN Story vod');
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(focused(), 'switch', reason: "Movies' own switch");
    await press(tester, LogicalKeyboardKey.select);
    expect(
        find.widgetWithText(SearchTitleTile, 'TSN Story vod'), findsOneWidget);
    expect(storage.getSearchViews()['movies'], 'list');
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(focused(), 'TSN 1', reason: 'the row above');
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(focused(), 'switch', reason: "Live TV's switch");
    await done(tester);
  });

  testWidgets('TV: the search field shows a ring while the remote is on it',
      (tester) async {
    await pump(tester, tv: true);
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.decoration!.focusedBorder, isA<OutlineInputBorder>());
    await done(tester);
  });
}
