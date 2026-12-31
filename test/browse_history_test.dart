// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/playlist_profile.dart';
import 'package:nox_iptv/models/viewer_profile.dart';
import 'package:nox_iptv/models/xtream_series.dart';
import 'package:nox_iptv/services/browse_history.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/vesper_ai/watch_list.dart';
import 'package:nox_iptv/widgets/title_hold_menu.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Owner, 2026-12-11: "Currently our MOVIE and tv show (IPTV) Watch history
/// only shows up when we press the ALL group. And a hold OK on a title
/// doesn't offer remove from watch history". Movies / TV Shows' History
/// group lists the watched titles the profile in use can see.
class _DirStorage extends StorageService {
  _DirStorage(this.dir);
  final Directory dir;
  @override
  Future<String> rawCachePath(String name, String ext) async =>
      '${dir.path}/$name.$ext';
  @override
  Future<String?> cacheFilePath(String name) async {
    final f = File('${dir.path}/$name.json');
    return await f.exists() ? f.path : null;
  }

  @override
  Future<void> writeCacheFile(String name, String content) =>
      File('${dir.path}/$name.json').writeAsString(content);

  @override
  Future<void> deleteCacheFile(String name) async {
    final f = File('${dir.path}/$name.json');
    if (await f.exists()) await f.delete();
  }
}

Channel _movie(String raw, String name, String group,
        {String playlistId = 'p'}) =>
    Channel(
        id: '$playlistId::$raw',
        rawId: raw,
        playlistId: playlistId,
        name: name,
        group: group,
        url: 'http://x/$raw.mp4',
        onDemand: true);

Channel _episode(String raw, int seriesId, String show) => Channel(
    id: 'p::$raw',
    rawId: raw,
    playlistId: 'p',
    name: 'S1E1 — Pilot',
    group: show,
    url: 'http://x/$raw.mkv',
    onDemand: true,
    seriesId: seriesId,
    seriesName: show);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late PlaylistManager manager;
  late _DirStorage storage;
  late CatalogDatabase catalog;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final temp = await Directory.systemTemp.createTemp('vesper_bhist_');
    addTearDown(() => temp.delete(recursive: true));
    storage = _DirStorage(temp);
    await storage.init();
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    catalog = CatalogDatabase(databasePath: '${temp.path}/catalog.db');
    addTearDown(catalog.close);
    manager = PlaylistManager(storage, catalog);
    addTearDown(manager.dispose);
    final file = File('${temp.path}/p.m3u');
    await file.writeAsString([
      '#EXTM3U',
      '#EXTINF:-1 tvg-id="tsn1" group-title="SPORTS",TSN 1',
      'http://x/1.ts',
      '',
    ].join('\n'));
    await manager.addPlaylist(PlaylistProfile(
        id: 'p',
        name: 'Home',
        mode: 'm3u',
        m3uUrl: Uri.file(file.path).toString(),
        sortOrder: 0,
        createdAt: DateTime(2026)));
    await manager.loadPlaylist('p');
    await catalog.upsertSeriesCategory('p', 'DRAMA', [
      XtreamSeries(
          seriesId: 7, playlistId: 'p', name: 'Show One', categoryId: 'DRAMA'),
    ]);
    await catalog.upsertSeriesCategory('p', 'LATE NIGHT', [
      XtreamSeries(
          seriesId: 8,
          playlistId: 'p',
          name: 'Show Two',
          categoryId: 'LATE NIGHT'),
    ]);
  });

  // Newest first, as PlaybackService keeps it.
  final recent = [
    _movie('xt_vod_1', 'Dune', 'SCI-FI'),
    _episode('xt_ep_5', 7, 'Show One'),
    Channel(
        id: 'p::tsn1',
        rawId: 'tsn1',
        playlistId: 'p',
        name: 'TSN 1',
        group: 'SPORTS',
        url: 'http://x/1.ts'),
    _movie('xt_vod_2', 'Secret', 'HIDDEN'),
    _episode('xt_ep_9', 8, 'Show Two'),
    _episode('xt_ep_4', 7, 'Show One'),
    _movie('hub_1', 'Hub Film', 'Movies', playlistId: 'archive'),
    _movie('xt_vod_3', 'Heat', 'CRIME'),
  ];

  List<String> names(List<BrowseHistoryEntry> entries) =>
      [for (final e in entries) e.show?.name ?? e.channel.name];

  test('Movies: the watched films, newest first, nothing else', () async {
    final movies =
        await loadBrowseHistory(manager, recent, BrowseHistoryKind.movies);
    expect(names(movies), ['Dune', 'Secret', 'Heat'],
        reason: 'no live channel, no episode, no Media Hub film');
  });

  test('TV Shows: one card per show, its newest episode', () async {
    final shows =
        await loadBrowseHistory(manager, recent, BrowseHistoryKind.shows);
    expect(names(shows), ['Show One', 'Show Two']);
    expect(shows.first.channel.rawId, 'xt_ep_5');
    expect(shows.first.show!.categoryId, 'DRAMA',
        reason: 'read from the catalog database');
  });

  test('a hidden group stays out (movies and shows)', () async {
    await manager.setGroupsHidden('p', ['HIDDEN'], true,
        type: 'vod', loadImmediately: false);
    await manager.setGroupsHidden('p', ['LATE NIGHT'], true,
        type: 'series', loadImmediately: false);
    expect(
        names(
            await loadBrowseHistory(manager, recent, BrowseHistoryKind.movies)),
        ['Dune', 'Heat']);
    expect(
        names(
            await loadBrowseHistory(manager, recent, BrowseHistoryKind.shows)),
        ['Show One']);
  });

  test('a kids profile sees only its allowed groups', () async {
    await storage.setViewerProfiles([
      ViewerProfile.main(),
      ViewerProfile(
          id: 'kid',
          name: 'Kid',
          colorIndex: 1,
          isRestricted: true,
          createdAt: DateTime(2026)),
    ]);
    await storage.setActiveViewerId('kid');
    await storage.setShownGroups('p', {'SCI-FI', 'DRAMA'});
    manager.applyActiveViewer();
    expect(
        names(
            await loadBrowseHistory(manager, recent, BrowseHistoryKind.movies)),
        ['Dune']);
    // A show the catalog doesn't know: its category can't be checked.
    final unknown = [_episode('xt_ep_77', 99, 'Unknown Show'), ...recent];
    expect(
        names(
            await loadBrowseHistory(manager, unknown, BrowseHistoryKind.shows)),
        ['Show One']);
  });

  test('a playlist turned off for the profile stays out', () async {
    final other = [_movie('xt_vod_9', 'Elsewhere', 'SCI-FI', playlistId: 'x')];
    expect(await loadBrowseHistory(manager, other, BrowseHistoryKind.movies),
        isEmpty);
  });

  test('the history keeps 30 channels and 100 titles', () {
    final mixed = [
      for (var i = 0; i < 150; i++)
        i.isEven
            ? Channel(
                id: 'p::c$i',
                rawId: 'c$i',
                playlistId: 'p',
                name: 'C$i',
                group: 'G',
                url: 'http://x/$i.ts')
            : _movie('xt_vod_$i', 'M$i', 'G'),
    ];
    final kept = PlaybackService.keepRecentlyPlayed(mixed);
    expect(kept.where((c) => c.isLive), hasLength(30));
    expect(kept.where((c) => !c.isLive), hasLength(75));
    final more = [
      for (var i = 0; i < 130; i++) _movie('xt_vod_$i', 'M$i', 'G'),
    ];
    final titles = PlaybackService.keepRecentlyPlayed(more);
    expect(titles, hasLength(100));
    expect(titles.first.rawId, 'xt_vod_0', reason: 'newest first stays');
  });

  testWidgets('the hold menu offers Remove from watch history first',
      (tester) async {
    TitleHoldAction? picked;
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService();
    await storage.init();
    await tester.pumpWidget(Provider<StorageService>.value(
        value: storage,
        child: MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                picked = await showTitleHoldMenu(context,
                    title: 'Dune',
                    isFavorite: false,
                    watchItem:
                        WatchListItem(channel: _movie('xt_vod_1', 'Dune', 'G')),
                    watched: false,
                    details: true,
                    removeFromHistory: true);
              },
              child: const Text('open'),
            ),
          ),
        )));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    final first = find.text('Remove from watch history');
    expect(first, findsOneWidget);
    expect(tester.getTopLeft(first).dy,
        lessThan(tester.getTopLeft(find.text('Details')).dy));
    await tester.tap(first);
    await tester.pumpAndSettle();
    expect(picked, TitleHoldAction.removeFromHistory);
  });
}
