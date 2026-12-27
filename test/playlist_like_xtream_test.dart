// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/playlist_profile.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/playlist_edits.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/playlist_session.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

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

/// Organize like another playlist between two Xtream logins of one provider
/// (a fake one): the second account's list is written differently, its
/// stream numbers are the same.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late HttpServer server;
  late PlaylistManager manager;
  late PlaylistSession a, b;

  Object answer(String user, String? action) {
    final tidy = user == 'tidy';
    Map<String, Object> cat(int id, String name) =>
        {'category_id': '$id', 'category_name': name};
    return switch (action) {
      null => {
          'user_info': {'auth': 1, 'status': 'Active', 'max_connections': '1'},
          'server_info': <String, Object>{},
        },
      'get_live_categories' => tidy
          ? [cat(1, 'Sports'), cat(2, 'News')]
          : [cat(2, '##NEWS##'), cat(1, 'CA SPORT'), cat(3, 'CA MISC')],
      'get_live_streams' => [
          for (final (id, name, other, c, c2) in [
            (101, 'TSN 1', 'CA| TSN1 HD', 1, 1),
            (102, 'RDS', 'CA| RDS HD', 1, 1),
            (103, 'The Moose Channel', 'CA| ORIGNAL', 1, 3),
            (104, 'CNN', 'US| CNN', 2, 2),
            (105, 'BBC News', 'UK| BBC NEWS', 2, 2),
            // Enough alike to know the numbers are one provider's.
            for (var i = 1; i < 9; i++)
              (110 + i, 'City $i', 'US| CITY $i HD', 2, 2),
          ])
            {
              'stream_id': id,
              'name': tidy ? name : other,
              'epg_channel_id': '',
              'category_id': '${tidy ? c : c2}',
              'stream_type': 'live',
            },
          if (!tidy)
            {
              'stream_id': 199,
              'name': 'CA| SHOP',
              'epg_channel_id': '',
              'category_id': '3',
              'stream_type': 'live',
            },
        ],
      'get_vod_categories' => tidy
          ? [cat(10, 'Action'), cat(11, 'For kids')]
          : [cat(11, 'VOD 2'), cat(12, 'AR'), cat(10, 'VOD 1')],
      'get_vod_streams' => [
          for (final (c, first) in const [(10, 1000), (11, 1100)])
            for (var i = 0; i < 6; i++)
              {
                'stream_id': first + i,
                'name': '${tidy ? '' : 'EN - '}Film number $first $i',
                'category_id': '$c',
                'container_extension': 'mkv',
              },
          if (!tidy)
            {
              'stream_id': 1200,
              'name': 'Another',
              'category_id': '12',
              'container_extension': 'mkv',
            },
        ],
      'get_series_categories' =>
        tidy ? [cat(20, 'Drama')] : [cat(20, 'EN DRAMA')],
      'get_series' => [
          for (var i = 0; i < 4; i++)
            {'series_id': 2000 + i, 'name': 'Show $i', 'category_id': '20'},
        ],
      _ => <Object>[],
    };
  }

  setUp(() async {
    HttpOverrides.global = null;
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
    final temp = await Directory.systemTemp.createTemp('vesper_like_xt_');
    PlaylistManagerLike.debugUndoDir = temp;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) {
      final q = request.uri.queryParameters;
      var body = answer(q['username'] ?? '', q['action']);
      if (q['category_id'] case final c? when body is List) {
        body = [
          for (final x in body)
            if ((x as Map)['category_id'] == c) x
        ];
      }
      request.response
        ..headers.contentType = ContentType.json
        ..write(jsonEncode(body))
        ..close();
    });
    final storage = _DirStorage(temp);
    await storage.init();
    final catalog = CatalogDatabase(databasePath: '${temp.path}/catalog.db');
    manager = PlaylistManager(storage, catalog);
    for (final (i, id) in ['tidy', 'messy'].indexed) {
      await manager.addPlaylist(PlaylistProfile(
        id: id,
        name: id,
        mode: 'xtream',
        xtreamServer: 'http://127.0.0.1:${server.port}',
        xtreamUsername: id,
        xtreamPassword: 'p',
        sortOrder: i,
        createdAt: DateTime(2026),
      ));
      await manager.loadPlaylist(id);
      await manager.editorSession(id)!.runFullCatalogSync();
    }
    a = manager.editorSession('tidy')!;
    b = manager.editorSession('messy')!;
    addTearDown(() async {
      manager.dispose();
      await server.close(force: true);
      await catalog.close();
      await temp.delete(recursive: true);
    });
  });

  List<String> shown(String type) => [
        for (final g in switch (type) {
          'tv' => b.tvGroups,
          'vod' => b.vodGroups,
          _ => b.seriesGroups,
        })
          if (!g.isHidden) g.shownTitle
      ];

  test('live by stream number, movies by the titles inside; undo', () async {
    await a.ensureLiveChannelsLoaded();
    await b.ensureLiveChannelsLoaded();
    await a.saveEdits(PlaylistEdits(names: {'xt_live_102': 'RDS Hockey'}));
    await a.setCategoryNames('vod', {'For kids': 'Kids'});
    final live0 = shown('tv'), vod0 = shown('vod'), series0 = shown('series');
    expect(live0, ['##NEWS##', 'CA SPORT', 'CA MISC']);
    expect(vod0, ['VOD 2', 'AR', 'VOD 1']);

    final preview = await manager.previewLike('tidy', 'messy');
    final live = preview.livePlan(true)!;
    expect((live.found, live.wanted), (13, 13), reason: '${live.missing}');
    // Same number, another name altogether: said so.
    expect(live.loose, [(a: 'The Moose Channel', b: 'CA| ORIGNAL')]);
    expect(preview.moviePlan(true)!.names['VOD 1'], 'Action');
    expect(preview.moviePlan(true)!.names['VOD 2'], 'Kids');

    await manager.applyLike(preview, hideRest: true);
    expect(shown('tv'), ['Sports', 'News']);
    expect([
      for (final c in manager.visibleChannels(
          playlistId: 'messy', groupTitle: 'Sports', category: 'tv'))
        c.name
    ], [
      'TSN 1',
      'RDS Hockey',
      'The Moose Channel'
    ]);
    expect(shown('vod'), ['Action', 'Kids']);
    expect(shown('series'), ['Drama']);

    expect(await manager.undoLike('messy'), isTrue);
    expect(shown('tv'), live0);
    expect(shown('vod'), vod0);
    expect(shown('series'), series0);
  });

  test('without hiding: what only the other account has comes last', () async {
    await manager.applyLike(await manager.previewLike('tidy', 'messy'),
        hideRest: false);
    expect(shown('tv'), ['Sports', 'News', 'CA MISC']);
    expect(shown('vod'), ['Action', 'For kids', 'AR']);
    // The provider's next full update changes nothing of it.
    await b.runFullCatalogSync();
    expect(shown('tv'), ['Sports', 'News', 'CA MISC']);
    expect(shown('vod'), ['Action', 'For kids', 'AR']);
  });
}
