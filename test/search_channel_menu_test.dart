// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/playlist_profile.dart';
import 'package:nox_iptv/screens/search_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/utils/channel_names.dart';
import 'package:nox_iptv/widgets/poster_card.dart';
import 'package:nox_iptv/widgets/search_list_tiles.dart';
import 'package:nox_iptv/widgets/tv_dialog_option.dart';
import 'package:nox_iptv/widgets/tv_text_field_gate.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Search, hold OK on a channel (owner, 2026-12-29, Search in hidden groups:
/// "Right now it only adds or remove from favorites. With a context menu ->
/// show (if hidden) or hide + add to group (if custom group exist)"). His
/// setup: one provider twice, a group shown in one copy and hidden in the
/// other.
class _DirStorage extends StorageService {
  _DirStorage(this.dir);
  final Directory dir;
  File _f(String name) => File('${dir.path}/$name.json');
  @override
  Future<String> rawCachePath(String name, String ext) async =>
      '${dir.path}/$name.$ext';
  @override
  Future<String?> cacheFilePath(String name) async =>
      _f(name).existsSync() ? _f(name).path : null;
  @override
  Future<void> writeCacheFile(String name, String content) async =>
      _f(name).writeAsStringSync(content);
  @override
  Future<void> deleteCacheFile(String name) async {
    if (_f(name).existsSync()) _f(name).deleteSync();
  }
}

void main() {
  late PlaylistManager playlist;

  setUpAll(sqfliteFfiInit);

  /// A long list's names are folded on another isolate, in real time.
  Future<void> land(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 60)));
      await tester.pump(const Duration(milliseconds: 20));
    }
    await tester.pumpAndSettle();
  }

  Future<void> pump(WidgetTester tester,
      {bool list = false,
      bool searchHidden = true,
      bool television = true,
      String query = 'tsn',
      int channels = 3,
      Future<void> Function()? before}) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    databaseFactory = databaseFactoryFfi;
    late StorageService storage;
    late CatalogDatabase catalog;
    late Directory temp;
    await tester.runAsync(() async {
      temp = await Directory.systemTemp.createTemp('vesper_searchmenu_');
      storage = _DirStorage(temp);
      await storage.init();
      await storage.setSearchHiddenGroups(searchHidden);
      if (list) await storage.setSearchViews({'live': 'list'});
      catalog = CatalogDatabase(databasePath: '${temp.path}/catalog.db');
      playlist = PlaylistManager(storage, catalog);
      for (final (i, name) in ['CA', 'USA'].indexed) {
        final file = File('${temp.path}/$name.m3u')
          ..writeAsStringSync([
            '#EXTM3U',
            for (var n = 1; n <= channels; n++) ...[
              '#EXTINF:-1 tvg-id="tsn$n" group-title="CA 4K",TSN $n $name',
              'http://host/$name/$n.ts',
            ],
            '#EXTINF:-1 tvg-id="cnn" group-title="NEWS",CNN $name',
            'http://host/$name/cnn.ts',
            '',
          ].join('\n'));
        await playlist.addPlaylist(PlaylistProfile(
          id: name,
          name: 'My $name',
          mode: 'm3u',
          m3uUrl: Uri.file(file.path).toString(),
          sortOrder: i,
          createdAt: DateTime(2026),
        ));
        await playlist.loadPlaylist(name);
      }
      await playlist.setGroupHidden('CA', 'CA 4K', true);
      await before?.call();
    });
    final prefs = AppPreferences(storage);
    await prefs.init();
    prefs.isTelevision = television;
    final hub = ArchiveService(storage);
    final epg = EpgService(storage);
    await tester.pumpWidget(MultiProvider(
        providers: [
          Provider<StorageService>.value(value: storage),
          Provider<CatalogDatabase>.value(value: catalog),
          ChangeNotifierProvider<AppPreferences>.value(value: prefs),
          ChangeNotifierProvider<PlaylistManager>.value(value: playlist),
          ChangeNotifierProvider<ArchiveService>.value(value: hub),
          ChangeNotifierProvider<EpgService>.value(value: epg),
        ],
        child: MaterialApp(
            theme: ThemeData.dark(),
            home: const SearchScreen(initialScope: 'all'))));
    // On TV the field takes typing after OK (TvTextFieldGate).
    if (television) {
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
    }
    await tester.enterText(find.byType(TextField), query);
    await tester.pump(const Duration(milliseconds: 1600));
    await land(tester);
    if (television) {
      TvTextFieldGate.stopEditing(FocusManager.instance.primaryFocus!);
      await tester.pumpAndSettle();
    }
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
      playlist.dispose();
      hub.dispose();
      epg.dispose();
      prefs.dispose();
      await tester.runAsync(catalog.close);
    });
  }

  /// Name -> source line of every live result built.
  Map<String, String?> results(WidgetTester tester) => {
        for (final c in tester.widgetList<PosterCard>(find.byType(PosterCard)))
          c.title: c.sourceLabel,
        for (final t in tester
            .widgetList<SearchChannelTile>(find.byType(SearchChannelTile)))
          t.channel.name: t.source,
      };

  Finder result(String name) => find.byWidgetPredicate((w) =>
      w is PosterCard && w.title == name ||
      w is SearchChannelTile && w.channel.name == name);

  /// The result the remote is on.
  String? focused() {
    final ctx = FocusManager.instance.primaryFocus?.context;
    return ctx?.findAncestorWidgetOfExactType<PosterCard>()?.title ??
        ctx?.findAncestorWidgetOfExactType<SearchChannelTile>()?.channel.name;
  }

  /// Hold OK with the remote: Android's repeats, then the release.
  Future<void> hold(WidgetTester tester, String name) async {
    Focus.of(tester.element(find
            .descendant(of: result(name), matching: find.byType(InkWell))
            .first))
        .requestFocus();
    await tester.pumpAndSettle();
    if (focused() != name) {
      // The InkWell's own node, below the one Focus.of found.
      final node = FocusManager.instance.rootScope.descendants.firstWhere((n) =>
          n.canRequestFocus &&
          !n.skipTraversal &&
          (n.context?.findAncestorWidgetOfExactType<PosterCard>()?.title ==
                  name ||
              n.context
                      ?.findAncestorWidgetOfExactType<SearchChannelTile>()
                      ?.channel
                      .name ==
                  name));
      node.requestFocus();
      await tester.pumpAndSettle();
    }
    expect(focused(), name);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.select);
    await tester.pump(const Duration(milliseconds: 600));
    for (var i = 0; i < 4; i++) {
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.select);
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
  }

  List<String> menu(WidgetTester tester) => [
        for (final o
            in tester.widgetList<TvDialogOption>(find.byType(TvDialogOption)))
          [
            for (final t in tester.widgetList<Text>(find.descendant(
                of: find.byWidget(o), matching: find.byType(Text))))
              t.data
          ].join(' / ')
      ];

  Future<void> pick(WidgetTester tester, String text) async {
    await tester.tap(find.text(text));
    await tester.pump();
    // A star is written to the real database.
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
    await tester.pumpAndSettle();
  }

  Channel named(String name) =>
      playlist.searchChannels().firstWhere((c) => c.name == name);
  List<String> favourites() =>
      [for (final c in playlist.orderedFavoriteLiveChannels()) c.name];

  for (final list in [false, true]) {
    group(list ? 'list' : 'row', () {
      testWidgets('of a hidden group: a menu, Show this group', (tester) async {
        await pump(tester, list: list);
        expect(results(tester)['TSN 2 CA'], 'Hidden · My CA');
        await hold(tester, 'TSN 2 CA');
        expect(menu(tester),
            ['Add to Favourites', 'Show this group / CA 4K', 'Cancel']);
        expect(playlist.isChannelFavorited(named('TSN 2 CA').id), isFalse,
            reason: 'the hold alone changes nothing');
        await pick(tester, 'Add to Favourites');
        expect(favourites(), isEmpty, reason: 'its group is hidden');
        await tester.pump(const Duration(seconds: 4)); // the first message
        await tester.pumpAndSettle();

        await hold(tester, 'TSN 2 CA');
        expect(menu(tester).first, 'Remove from Favourites');
        await pick(tester, 'Show this group');
        expect(find.text('CA 4K is back in Live TV'), findsOneWidget);
        expect(results(tester)['TSN 2 CA'], 'My CA');
        expect(
            playlist
                .visibleChannels(
                    playlistId: 'CA', groupTitle: 'CA 4K', category: 'tv')
                .length,
            3);
        expect(playlist.isInHiddenGroup(named('TSN 2 CA')), isFalse);
        expect(favourites(), ['TSN 2 CA'], reason: 'the star shows now');
        expect(focused(), 'TSN 2 CA');
        expect(tester.takeException(), isNull);
      });

      testWidgets('of a shown group: Hide this channel, the next one is next',
          (tester) async {
        await pump(tester, list: list, searchHidden: false);
        expect(results(tester).keys, ['TSN 1 USA', 'TSN 2 USA', 'TSN 3 USA']);
        // The first one too: its card has the row's own focus node.
        await hold(tester, 'TSN 1 USA');
        expect(
            menu(tester), ['Add to Favourites', 'Hide this channel', 'Cancel']);
        await pick(tester, 'Hide this channel');
        expect(results(tester).keys, ['TSN 2 USA', 'TSN 3 USA']);
        expect(focused(), 'TSN 2 USA');
        await hold(tester, 'TSN 3 USA');
        await pick(tester, 'Hide this channel');
        expect(focused(), 'TSN 2 USA', reason: 'the last one: the one before');
        await hold(tester, 'TSN 2 USA');
        await pick(tester, 'Hide this channel');
        expect(results(tester), isEmpty);
        expect(
            FocusManager.instance.primaryFocus?.context
                ?.findAncestorWidgetOfExactType<TextField>(),
            isNotNull,
            reason: 'nothing left: the search field');
        expect([for (final c in playlist.hiddenLiveChannels()) c.name],
            containsAll(['TSN 1 USA', 'TSN 2 USA', 'TSN 3 USA']));
        expect(tester.takeException(), isNull);
      });

      testWidgets('with an own group: Add to group…', (tester) async {
        await pump(tester, list: list, before: () async {
          await playlist.createUserGroup('Mine');
        });
        await hold(tester, 'TSN 1 CA');
        expect(menu(tester), [
          'Add to Favourites',
          'Show this group / CA 4K',
          'Add to group…',
          'Cancel'
        ]);
        await pick(tester, 'Add to group…');
        await pick(tester, 'Mine');
        expect(find.text('Added to Mine'), findsOneWidget);
        expect([
          for (final c
              in playlist.visibleChannels(groupTitle: 'Mine', category: 'tv'))
            c.name
        ], [
          'TSN 1 CA'
        ]);
        expect(focused(), 'TSN 1 CA');
        expect(tester.takeException(), isNull);
      });
    });
  }

  for (final list in [false, true]) {
    testWidgets(
        'a long ${list ? 'list' : 'row'}: the remote follows the channel that '
        'moved', (tester) async {
      // CA is listed first: shown again, its channels go before USA's.
      await pump(tester, channels: 40, list: list);
      expect(results(tester).keys.first, 'TSN 1 USA');
      await tester.scrollUntilVisible(result('TSN 30 CA'), 300,
          scrollable: find
              .descendant(
                  of: find.byWidgetPredicate((w) =>
                      w is ListView &&
                      w.scrollDirection ==
                          (list ? Axis.vertical : Axis.horizontal)),
                  matching: find.byType(Scrollable))
              .first);
      await tester.pumpAndSettle();
      await hold(tester, 'TSN 30 CA');
      await pick(tester, 'Show this group');
      expect(focused(), 'TSN 30 CA');
      final card = tester.getRect(result('TSN 30 CA'));
      // A card's box holds half the space to its neighbours.
      expect(card.left, greaterThanOrEqualTo(-PosterCard.gap / 2));
      expect(card.right, lessThanOrEqualTo(1280));
      expect(card.top, greaterThanOrEqualTo(0));
      expect(card.bottom, lessThanOrEqualTo(720));
      expect(tester.takeException(), isNull);
    });
  }

  // His playlists: 27,000 channels each. A long list is matched behind the
  // page (ChannelNames), so its results come after the menu closed.
  for (final list in [false, true]) {
    testWidgets(
        'thousands of channels, a ${list ? 'list' : 'row'}: hidden goes at '
        'once, shown is followed', (tester) async {
      await pump(tester, channels: 1100, list: list, query: 'tsn 110');
      await land(tester);
      expect(
          playlist.searchChannels().length, greaterThan(ChannelNames.atOnce));
      // USA (shown) before CA (hidden).
      expect(results(tester).keys,
          ['TSN 110 USA', 'TSN 1100 USA', 'TSN 110 CA', 'TSN 1100 CA']);

      await hold(tester, 'TSN 110 USA');
      await tester.tap(find.text('Hide this channel'));
      await tester.pumpAndSettle();
      const left = ['TSN 1100 USA', 'TSN 110 CA', 'TSN 1100 CA'];
      expect(results(tester).keys, left);
      expect(focused(), 'TSN 1100 USA');
      await land(tester);
      expect(results(tester).keys, left);
      expect(focused(), 'TSN 1100 USA');

      await tester.pump(const Duration(seconds: 4)); // the first message
      await tester.pumpAndSettle();
      await hold(tester, 'TSN 1100 CA');
      await tester.tap(find.text('Show this group'));
      await tester.pumpAndSettle();
      await land(tester);
      expect(
          results(tester).keys, ['TSN 110 CA', 'TSN 1100 CA', 'TSN 1100 USA'],
          reason: 'listed again: CA comes first');
      expect(focused(), 'TSN 1100 CA');
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a phone: the keyboard stays down after hiding the only result',
      (tester) async {
    await pump(tester,
        television: false, searchHidden: false, query: 'tsn 1 usa');
    tester.testTextInput.hide();
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await tester.longPress(result('TSN 1 USA'));
    await tester.pumpAndSettle();
    await pick(tester, 'Hide this channel');
    expect(results(tester), isEmpty);
    expect(tester.testTextInput.isVisible, isFalse);
    expect(tester.takeException(), isNull);
  });
}
