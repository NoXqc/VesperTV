// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/epg_program.dart';
import 'package:nox_iptv/models/m3u_group.dart';
import 'package:nox_iptv/models/xtream_series.dart';
import 'package:nox_iptv/screens/tv_home_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/device_memory_service.dart';
import 'package:nox_iptv/services/epg_service.dart';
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

/// Movies / TV Shows (Categories look): the watch list is the first row, over
/// Continue Watching (owner, 2026-12-30: "have watchlist the first row on your
/// movies or shows"), and hold OK on a title adds to it.

class _Storage extends StorageService {
  @override
  Future<void> writeCacheFile(String name, String content) async {}
}

Channel _movie(String id, String name, String group) => Channel(
    id: 'p::$id',
    rawId: id,
    playlistId: 'p',
    name: name,
    group: group,
    url: 'https://example.com/$id.mp4',
    onDemand: true);

class _Movies extends PlaylistManager {
  _Movies(StorageService storage) : super(storage, CatalogDatabase());

  final groups = [
    for (final g in ['Action', 'Drama', 'Comedy'])
      M3uGroup(title: g, playlistId: 'p', channels: [
        for (var i = 0; i < 26; i++) _movie('$g$i', '$g $i', g),
      ]),
  ];

  @override
  List<M3uGroup> get vodGroups => groups;

  final shows = [
    for (var i = 0; i < 8; i++)
      XtreamSeries(
          seriesId: i, playlistId: 'p', name: 'Show $i', categoryId: 'Series')
  ];

  @override
  List<M3uGroup> get seriesGroups => [
        M3uGroup(title: 'Series', playlistId: 'p', channels: const []),
      ];

  @override
  List<XtreamSeries> visibleSeries(
          {String? playlistId, String? categoryName}) =>
      shows;

  @override
  Future<void> ensureCategoriesLoaded(
      String playlistId, Iterable<String> titles, String kind,
      {bool gentle = false}) async {}

  @override
  bool isPlaylistEnabled(String playlistId) => playlistId == 'p';

  @override
  bool canSeeMovie(Channel movie) => true;

  @override
  Future<Map<String, XtreamSeries>> seriesByIds(List<String> ids) async =>
      const {};
}

class _NoGuide extends EpgService {
  _NoGuide(super.storage);

  @override
  List<EpgProgram> getPrograms(String channelId) => [];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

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

  /// A card's own focus node (its InkWell's).
  FocusNode nodeOf(WidgetTester tester, Finder card) => tester
      .widget<Focus>(find
          .descendant(
              of: find.descendant(of: card, matching: find.byType(InkWell)),
              matching: find.byType(Focus))
          .first)
      .focusNode!;

  String? focusedTitle(WidgetTester tester) {
    final cards = find.byType(PosterCard);
    for (var i = 0; i < cards.evaluate().length; i++) {
      if (nodeOf(tester, cards.at(i)).hasPrimaryFocus) {
        return tester.widget<PosterCard>(cards.at(i)).title;
      }
    }
    return null;
  }

  Rect focusedRect(WidgetTester tester) {
    final cards = find.byType(PosterCard);
    for (var i = 0; i < cards.evaluate().length; i++) {
      if (nodeOf(tester, cards.at(i)).hasPrimaryFocus) {
        return tester.getRect(find
            .descendant(of: cards.at(i), matching: find.byType(InkWell))
            .first);
      }
    }
    return Rect.zero;
  }

  late _Storage storage;

  Future<void> pumpTab(WidgetTester tester, String tab,
      {Future<void> Function(PlaybackService playback)? before}) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({AppConstants.keyShowClock: false});
    storage = _Storage();
    await storage.init();
    final prefs = AppPreferences(storage);
    await prefs.init();
    prefs.isTelevision = true;
    prefs.keepGroupsOpen = true;
    prefs.setHideWhatsNew(true);
    final playlist = _Movies(storage);
    final playback = PlaybackService(storage, playlist);
    await before?.call(playback);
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
            navigatorObservers: [appRouteObserver],
            home: TvHomeScreen(initialTab: tab))));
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

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await settle(tester);
  }

  /// Whether the remote was ever on the tabs from here on: the side columns
  /// would open and close again.
  bool Function() watchTabs() {
    var seen = false;
    void watch() {
      final label = FocusManager.instance.primaryFocus?.debugLabel ?? '';
      if (label.startsWith('tv-tab-')) seen = true;
    }

    FocusManager.instance.addListener(watch);
    addTearDown(() => FocusManager.instance.removeListener(watch));
    return () => seen;
  }

  /// Hold OK on the title with the remote, then [entry].
  Future<void> pick(WidgetTester tester, String title, String entry) async {
    tester.widget<PosterCard>(card(title).first).onToggleFavorite!();
    await settle(tester);
    await tester.tap(find.text(entry));
    await settle(tester);
  }

  testWidgets('Movies: added from a title, over Continue Watching',
      (tester) async {
    final heat = _movie('xt_vod_5', 'Heat', 'Action');
    await pumpTab(tester, 'Movies', before: (playback) async {
      await playback.recordWatched(heat);
      await storage.setLastPosition(heat.id, 60000);
      await storage.setLastDuration(heat.id, 100000);
    });
    expect(find.text('Watch list'), findsNothing);
    final row = tester
        .widgetList<PosterCard>(find.byType(PosterCard))
        .map((c) => c.title)
        .firstWhere((t) => t != 'Heat')
        .split(' ')
        .first;
    nodeOf(tester, card('$row 0')).requestFocus();
    await settle(tester);
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(focusedTitle(tester), '$row 1');
    final place = focusedRect(tester).top;

    // The new row comes in above: the remote and its row stay where they are.
    await pick(tester, '$row 1', 'Add to watch list');
    expect(WatchList.instance.load(storage).single.title, '$row 1');
    expect(focusedTitle(tester), '$row 1');
    expect(focusedRect(tester).top, closeTo(place, 1));

    // Up: Continue Watching, then the watch list, first of all.
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(focusedTitle(tester), 'Heat');
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(focusedTitle(tester), '$row 1');
    expect(tester.getTopLeft(find.text('Watch list')).dy,
        lessThan(tester.getTopLeft(find.text('Continue Watching')).dy));
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(focusedTitle(tester), '$row 1', reason: 'the top');
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(focusedTitle(tester), 'Heat');
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(focusedTitle(tester), '$row 1');

    // Off again from the row under: it stays put, and Up is right.
    await pick(tester, '$row 1', 'Remove from watch list');
    expect(find.text('Watch list'), findsNothing);
    expect(focusedTitle(tester), '$row 1');
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(focusedTitle(tester), 'Heat');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'the last title taken off from the row itself: the remote is on '
      'the next row', (tester) async {
    await pumpTab(tester, 'Movies', before: (_) async {
      for (final (id, name) in [('8', 'Even later'), ('9', 'Later')]) {
        await WatchList.instance.add(storage,
            WatchListItem(channel: _movie('xt_vod_$id', name, 'Action')));
      }
    });
    nodeOf(tester, card('Later')).requestFocus();
    await settle(tester);
    // The card at the end of the row: on the one beside it.
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(focusedTitle(tester), 'Even later');
    final onTabs = watchTabs();
    await pick(tester, 'Even later', 'Remove from watch list');
    await tester.pump(const Duration(seconds: 2));
    await settle(tester);
    expect(focusedTitle(tester), 'Later');
    await pick(tester, 'Later', 'Remove from watch list');
    await tester.pump(const Duration(seconds: 2));
    await settle(tester);
    expect(find.text('Watch list'), findsNothing);
    final on = focusedTitle(tester);
    expect(on, isNotNull, reason: '${FocusManager.instance.primaryFocus}');
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(focusedTitle(tester), isNot(on));
    expect(onTabs(), isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the last title taken off on its own page: Back is on a row',
      (tester) async {
    await pumpTab(tester, 'Movies', before: (_) async {
      await WatchList.instance.add(storage,
          WatchListItem(channel: _movie('xt_vod_9', 'Later', 'Action')));
    });
    nodeOf(tester, card('Later')).requestFocus();
    await settle(tester);
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    navigator.push(MaterialPageRoute<void>(
        builder: (_) => const Scaffold(
            body: Focus(autofocus: true, child: SizedBox.expand()))));
    await tester.pumpAndSettle();
    await WatchList.instance.remove(storage, 'c:p::xt_vod_9');
    await settle(tester);
    navigator.pop();
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 2));
    await settle(tester);
    expect(find.text('Watch list'), findsNothing);
    expect(focusedTitle(tester), isNotNull,
        reason: '${FocusManager.instance.primaryFocus}');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Right from the groups lands on the watch list', (tester) async {
    await pumpTab(tester, 'Movies', before: (_) async {
      await WatchList.instance.add(storage,
          WatchListItem(channel: _movie('xt_vod_9', 'Later', 'Action')));
    });
    final all = find.byWidgetPredicate((w) =>
        w.runtimeType.toString() == '_SelectableRow' &&
        (w as dynamic).label == 'All');
    ((tester.widget(all.first) as dynamic).focusNode as FocusNode)
        .requestFocus();
    await settle(tester);
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(focusedTitle(tester), 'Later');
    // What's New is off here: Watch list is the groups' top row, and OK on
    // it goes to its row.
    Finder group(String label) => find.byWidgetPredicate((w) =>
        w.runtimeType.toString() == '_SelectableRow' &&
        (w as dynamic).label == label);
    expect(tester.getTopLeft(group('Watch list')).dy,
        lessThan(tester.getTopLeft(group('Favourites')).dy));
    final top =
        (tester.widget(group('Watch list')) as dynamic).focusNode as FocusNode;
    top.requestFocus();
    await settle(tester);
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(top.hasPrimaryFocus, isFalse);
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(top.hasPrimaryFocus, isTrue);
    await press(tester, LogicalKeyboardKey.enter);
    expect(focusedTitle(tester), 'Later');
  });

  testWidgets('TV Shows: its shows only, first', (tester) async {
    await pumpTab(tester, 'TV Shows', before: (_) async {
      await WatchList.instance.add(storage,
          WatchListItem(channel: _movie('xt_vod_9', 'Later', 'Action')));
    });
    expect(find.text('Watch list'), findsNothing);
    nodeOf(tester, card('Show 1')).requestFocus();
    await settle(tester);
    await pick(tester, 'Show 1', 'Add to watch list');
    expect(focusedTitle(tester), 'Show 1');
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(tester.getTopLeft(find.text('Watch list')).dy,
        lessThan(tester.getTopLeft(find.textContaining('Series (')).dy));
    expect(find.text('Later'), findsNothing);
    await pick(tester, 'Show 1', 'Mark as done');
    expect(WatchList.instance.load(storage).firstWhere((i) => i.isShow).isDone,
        isTrue);
    expect(tester.takeException(), isNull);
  });
}
