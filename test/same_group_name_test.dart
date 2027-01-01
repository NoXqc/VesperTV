// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/playlist_profile.dart';
import 'package:nox_iptv/screens/tv_home_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/viewer_profile_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:nox_iptv/utils/route_observer.dart';
import 'package:nox_iptv/widgets/tv_text_field_gate.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// The same provider added twice (owner, 2026-12-28: one copy without a
/// tunnel for the Canadian channels, one through a US WireGuard for the
/// rest): every group is in both, hidden in one of them. A row of the groups
/// column opens its own playlist's group, not every playlist's group of that
/// name: "the CA channels shows in the USA playlist".
class _DirStorage extends StorageService {
  _DirStorage(this.dir);
  final Directory dir;
  @override
  Future<String> rawCachePath(String name, String ext) async =>
      '${dir.path}/$name.$ext';
  @override
  Future<String?> cacheFilePath(String name) async {
    final f = File('${dir.path}/$name.json');
    return f.existsSync() ? f.path : null;
  }

  @override
  Future<void> writeCacheFile(String name, String content) async =>
      File('${dir.path}/$name.json').writeAsStringSync(content);

  @override
  Future<void> deleteCacheFile(String name) async {
    final f = File('${dir.path}/$name.json');
    if (f.existsSync()) f.deleteSync();
  }
}

void main() {
  late PlaylistManager playlist;
  late PlaybackService playback;

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
            'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
            (_) async => const StandardMessageCodec().encodeMessage([null]));
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  Future<void> pumpHome(WidgetTester tester,
      {bool hide = true,
      bool mix = false,
      bool follow = false,
      bool searchHidden = false,
      Future<void> Function()? before}) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({
      AppConstants.keyShowClock: false,
      if (mix) AppConstants.keyMixGroupPlaylists: true,
    });
    late StorageService storage;
    late CatalogDatabase catalog;
    late Directory temp;
    await tester.runAsync(() async {
      temp = await Directory.systemTemp.createTemp('vesper_samegrp_');
      storage = _DirStorage(temp);
      await storage.init();
      await storage.setSearchHiddenGroups(searchHidden);
      catalog = CatalogDatabase(databasePath: '${temp.path}/catalog.db');
      playlist = PlaylistManager(storage, catalog);
      for (final (i, name) in ['CA', 'USA'].indexed) {
        final file = File('${temp.path}/$name.m3u')
          ..writeAsStringSync([
            '#EXTM3U',
            '#EXTINF:-1 tvg-id="tsn" group-title="CANADA",TSN on $name',
            'http://host/$name/1.ts',
            '#EXTINF:-1 tvg-id="tnt" group-title="4K UHD",TNT on $name',
            'http://host/$name/2.ts',
            '#EXTINF:-1 tvg-id="btn" group-title="4K UHD",BTN on $name',
            'http://host/$name/3.ts',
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
      if (hide) {
        await playlist.setGroupHidden('CA', '4K UHD', true);
        await playlist.setGroupHidden('USA', 'CANADA', true);
      }
      await before?.call();
    });
    final prefs = AppPreferences(storage);
    await prefs.init();
    prefs.isTelevision = true;
    prefs.guideViewMode = 'live';
    prefs.keepGroupsOpen = true;
    prefs.groupsFollowFocus = follow;
    playback = PlaybackService(storage, playlist);
    final epg = EpgService(storage);
    final viewers = ViewerProfileService(storage, playlist, playback);
    await tester.pumpWidget(MultiProvider(
        providers: [
          Provider.value(value: storage),
          ChangeNotifierProvider.value(value: prefs),
          ChangeNotifierProvider<PlaylistManager>.value(value: playlist),
          ChangeNotifierProvider.value(value: playback),
          ChangeNotifierProvider<EpgService>.value(value: epg),
          ChangeNotifierProvider.value(value: viewers),
          ChangeNotifierProvider(create: (_) => ArchiveService(storage)),
        ],
        child: MaterialApp(
            navigatorObservers: [appRouteObserver],
            home: const TvHomeScreen())));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 16));
    await tester.pumpAndSettle();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 40));
      playback.dispose();
      viewers.dispose();
      playlist.dispose();
      prefs.dispose();
      epg.dispose();
      await tester.runAsync(catalog.close);
      await tester.pump();
    });
  }

  Finder row(String playlistId, String title) =>
      find.byKey(ValueKey('$playlistId::$title'));

  bool selected(WidgetTester tester, String playlistId, String title) =>
      (tester.widget(row(playlistId, title)) as dynamic).selected as bool;

  /// The channels the list shows, by their names.
  List<String> listed(WidgetTester tester) => [
        for (final t in tester.widgetList<Text>(find.descendant(
            of: find.byWidgetPredicate((w) => w is ListView &&
                w.key is ValueKey<(String, ({String? title, String? playlistId}))>),
            matching: find.textContaining(' on '))))
          if (t.data case final s?) s
      ];

  Future<void> open(
      WidgetTester tester, String playlistId, String title) async {
    await tester.tap(row(playlistId, title));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
  }

  testWidgets('hidden in one playlist: its channels stay out of the other\'s',
      (tester) async {
    await pumpHome(tester);
    expect(row('CA', '4K UHD'), findsNothing);
    expect(row('USA', 'CANADA'), findsNothing);
    await open(tester, 'USA', '4K UHD');
    expect(listed(tester), ['TNT on USA', 'BTN on USA']);
    await open(tester, 'CA', 'CANADA');
    expect(listed(tester), ['TSN on CA']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Mix playlists in groups: the same', (tester) async {
    await pumpHome(tester, mix: true);
    await open(tester, 'USA', '4K UHD');
    expect(listed(tester), ['TNT on USA', 'BTN on USA']);
  });

  testWidgets('shown in both: each row opens its own, one row is marked',
      (tester) async {
    await pumpHome(tester, hide: false);
    await open(tester, 'USA', '4K UHD');
    expect(listed(tester), ['TNT on USA', 'BTN on USA']);
    expect(selected(tester, 'USA', '4K UHD'), isTrue);
    expect(selected(tester, 'CA', '4K UHD'), isFalse);
    await open(tester, 'CA', '4K UHD');
    expect(listed(tester), ['TNT on CA', 'BTN on CA']);
    expect(selected(tester, 'USA', '4K UHD'), isFalse);
    expect(selected(tester, 'CA', '4K UHD'), isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Groups follow the remote: from one to the other of that name',
      (tester) async {
    await pumpHome(tester, hide: false, follow: true);
    for (final id in ['CA', 'USA', 'CA']) {
      Focus.of(tester.element(find.descendant(
              of: row(id, '4K UHD'), matching: find.text('4K UHD'))))
          .requestFocus();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(listed(tester), ['TNT on $id', 'BTN on $id']);
      expect(selected(tester, id, '4K UHD'), isTrue);
    }
  });

  testWidgets('nothing picked: the playing channel\'s own playlist',
      (tester) async {
    await pumpHome(tester, hide: false);
    playback.pendingResumeChannel = playlist
        .visibleChannels(playlistId: 'USA', category: 'tv')
        .firstWhere((c) => c.name == 'BTN on USA');
    (tester.state(find.byType(TvHomeScreen)) as dynamic).showPlayingGroup();
    await tester.pumpAndSettle();
    expect(listed(tester), ['TNT on USA', 'BTN on USA']);
    expect(selected(tester, 'USA', '4K UHD'), isTrue);
    expect(selected(tester, 'CA', '4K UHD'), isFalse);
  });

  testWidgets('a playlist turned off while its group is open', (tester) async {
    await pumpHome(tester, hide: false);
    await open(tester, 'USA', '4K UHD');
    await tester.runAsync(() => playlist.setPlaylistEnabled('USA', false));
    await tester.pumpAndSettle();
    expect(listed(tester), ['TNT on CA', 'BTN on CA']);
    expect(selected(tester, 'CA', '4K UHD'), isTrue);
  });

  testWidgets('an own group still holds channels of both', (tester) async {
    await pumpHome(tester, before: () async {
      await playlist.createUserGroup('Mine');
      for (final id in ['CA', 'USA']) {
        final c = playlist.visibleChannels(playlistId: id, category: 'tv');
        await playlist.moveChannelToGroup(c.first, 'Mine');
      }
    });
    await tester.tap(find.text('Mine').first);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    expect(listed(tester), ['TSN on CA', 'TNT on USA']);
  });

  // Owner, 2026-12-29: "When searching through hidden groups ... context menu
  // -> show (if hidden) or hide". The Search page: search_channel_menu_test.
  testWidgets('Search in Live TV: a hidden group\'s channel shows its group',
      (tester) async {
    await pumpHome(tester, searchHidden: true);
    await tester.tap(find.byKey(const ValueKey('live-search-group')));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const ValueKey('live-search-field')), 'tnt');
    await tester.pump(const Duration(milliseconds: 1600));
    await tester.pumpAndSettle();
    // The keyboard off the results.
    TvTextFieldGate.stopEditing(FocusManager.instance.primaryFocus!);
    await tester.pumpAndSettle();
    await tester.longPress(find.text('TNT on USA'));
    await tester.pumpAndSettle();
    expect(find.text('Hide this channel'), findsOneWidget);
    expect(find.text('Show this group'), findsNothing);
    // No Cancel row: a tap beside the menu closes it.
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    await tester.longPress(find.text('TNT on CA'));
    await tester.pumpAndSettle();
    expect(find.text('Hide this channel'), findsNothing);
    await tester.tap(find.text('Show this group'));
    await tester.pumpAndSettle();
    expect(find.text('4K UHD is back in Live TV'), findsOneWidget);
    expect(row('CA', '4K UHD'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
