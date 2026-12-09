import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/m3u_group.dart';
import 'package:nox_iptv/models/playlist_profile.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_editor_server.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/sync_merge.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Mix playlists in groups (Discord, Ruben2020): the TV tab's live groups
/// as one list across playlists, ordered freely, A-Z across all.
class _RealHttp extends HttpOverrides {}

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

M3uGroup _g(String pl, String title) =>
    M3uGroup(title: title, playlistId: pl, channels: const []);

String _k(M3uGroup g) => '${g.playlistId}::${g.title}';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('mixGroupsInOrder', () {
    final groups = [
      _g('a', 'NEWS'),
      _g('a', 'MOVIES'),
      _g('b', 'SPORTS'),
      _g('b', 'KIDS'),
    ];

    test('nothing saved = the playlists one after the other', () {
      expect(mixGroupsInOrder(groups, const []).map(_k),
          ['a::NEWS', 'a::MOVIES', 'b::SPORTS', 'b::KIDS']);
    });

    test('saved groups first, across playlists', () {
      expect(
          mixGroupsInOrder(groups, const [
            'b::SPORTS',
            'a::NEWS',
            'b::KIDS',
            'a::MOVIES',
          ]).map(_k),
          ['b::SPORTS', 'a::NEWS', 'b::KIDS', 'a::MOVIES']);
    });

    test('a new group lands after its playlist neighbour', () {
      final withNew = [...groups.take(2), _g('a', 'NEW'), ...groups.skip(2)];
      expect(
          mixGroupsInOrder(withNew, const [
            'b::SPORTS',
            'a::MOVIES',
            'a::NEWS',
            'b::KIDS',
          ]).map(_k),
          ['b::SPORTS', 'a::MOVIES', 'a::NEW', 'a::NEWS', 'b::KIDS']);
    });

    test(
        'a playlist with nothing saved comes at the end; a group listed '
        'before the first saved one of its playlist goes before it', () {
      expect(
          mixGroupsInOrder([
            ...groups,
            _g('c', 'UK')
          ], const [
            'b::KIDS',
            'a::NEWS',
          ]).map(_k),
          ['b::SPORTS', 'b::KIDS', 'a::NEWS', 'a::MOVIES', 'c::UK']);
    });

    test('saved keys of groups not listed are skipped', () {
      expect(mixGroupsInOrder(groups, const ['x::GONE', 'b::KIDS']).map(_k),
          ['b::SPORTS', 'b::KIDS', 'a::NEWS', 'a::MOVIES']);
    });
  });

  test('sync: the mixed order follows a playlist id matched elsewhere', () {
    Map<String, Object?> tagged(Object v) =>
        {'t': v is List ? 'l' : 's', 'v': v};
    Map<String, Object?> pl(String id) => {
          'id': id,
          'name': 'Home',
          'mode': 'xtream',
          'xtreamServer': 'https://example.invalid',
          'xtreamUsername': 'Viewer',
          'xtreamPassword': 'fixture-only',
        };
    final local = {
      AppConstants.keyPlaylists: tagged(jsonEncode([pl('local')])),
      AppConstants.keyMixedGroupOrder: tagged(['local::NEWS', 'other::UK']),
    };
    final remote = {
      AppConstants.keyPlaylists: tagged(jsonEncode([pl('remote')])),
    };
    final out = matchSyncPlaylists(local, remote);
    expect((out[AppConstants.keyMixedGroupOrder] as Map)['v'],
        ['remote::NEWS', 'other::UK']);
  });

  group('with two playlists', () {
    late StorageService storage;
    late PlaylistManager manager;

    setUp(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMessageHandler(
        'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
        (_) async => const StandardMessageCodec().encodeMessage([null]),
      );
      SharedPreferences.setMockInitialValues({});
      final temp = await Directory.systemTemp.createTemp('vesper_mixgrp_');
      addTearDown(() => temp.delete(recursive: true));
      storage = _DirStorage(temp);
      await storage.init();
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      final catalog = CatalogDatabase(databasePath: '${temp.path}/catalog.db');
      addTearDown(catalog.close);
      manager = PlaylistManager(storage, catalog);
      addTearDown(manager.dispose);
      for (final (id, name, rows) in [
        (
          'p',
          'Home',
          [
            '#EXTINF:-1 tvg-id="cnn" group-title="NEWS",CNN',
            'http://x/1.ts',
            '#EXTINF:-1 tvg-id="rds" group-title="SPORTS",RDS',
            'http://x/2.ts',
          ],
        ),
        (
          'q',
          'Other',
          [
            '#EXTINF:-1 tvg-id="bbc" group-title="UK",BBC One',
            'http://y/1.ts',
            '#EXTINF:-1 tvg-id="espn" group-title="ARENA",ESPN',
            'http://y/3.ts',
          ],
        ),
      ]) {
        final file = File('${temp.path}/$id.m3u');
        await file.writeAsString(['#EXTM3U', ...rows, ''].join('\n'));
        await manager.addPlaylist(
          PlaylistProfile(
            id: id,
            name: name,
            mode: 'm3u',
            m3uUrl: Uri.file(file.path).toString(),
            sortOrder: id == 'p' ? 0 : 1,
            createdAt: DateTime(2026),
          ),
        );
        await manager.loadPlaylist(id);
      }
    });

    List<String> mixed() => manager.mixedTvGroups.map(_k).toList();

    test('off: the mixed order changes nothing', () async {
      expect(manager.mixGroupPlaylists, isFalse);
      expect(manager.tvGroups.map(_k),
          ['p::NEWS', 'p::SPORTS', 'q::UK', 'q::ARENA']);
      expect(mixed(), ['p::NEWS', 'p::SPORTS', 'q::UK', 'q::ARENA']);
      // Vesper AI's move stays inside each playlist.
      await manager.moveGroupsWhere('tv', (t) => t == 'UK', to: 'top');
      expect(manager.tvGroups.map(_k),
          ['p::NEWS', 'p::SPORTS', 'q::UK', 'q::ARENA']);
      expect(storage.getMixedGroupOrder(), isEmpty);
    });

    test('Move Up / Down crosses playlists', () async {
      await manager.setMixGroupPlaylists(true);
      // ARENA (Other) up three places: above Home's NEWS.
      final shown = manager.mixedTvGroups;
      expect(await manager.moveMixedGroup('q', 'ARENA', -1, shown: shown), 2);
      expect(mixed(), ['p::NEWS', 'p::SPORTS', 'q::ARENA', 'q::UK']);
      expect(
          await manager.moveMixedGroup('q', 'ARENA', -2,
              shown: manager.mixedTvGroups),
          0);
      expect(mixed(), ['q::ARENA', 'p::NEWS', 'p::SPORTS', 'q::UK']);
      // Move to Top of a group already first: stays.
      expect(
          await manager.moveMixedGroup('q', 'ARENA', -9,
              shown: manager.mixedTvGroups),
          0);
      // The playlists' own orders are untouched.
      expect(manager.tvGroups.map(_k),
          ['p::NEWS', 'p::SPORTS', 'q::UK', 'q::ARENA']);
    });

    test('a move from an A-Z column starts from that order', () async {
      await manager.setMixGroupPlaylists(true);
      // The column shows A-Z across playlists.
      final az = [...manager.mixedTvGroups]
        ..sort((a, b) => a.title.compareTo(b.title));
      expect(az.map(_k), ['q::ARENA', 'p::NEWS', 'p::SPORTS', 'q::UK']);
      await manager.moveMixedGroup('q', 'UK', -1, shown: az);
      expect(mixed(), ['q::ARENA', 'p::NEWS', 'q::UK', 'p::SPORTS']);
    });

    test('a rename keeps its place in the mixed order', () async {
      await manager.setMixGroupPlaylists(true);
      await manager.setMixedGroupOrder(['q::UK', 'p::SPORTS']);
      expect(mixed(), ['q::UK', 'p::SPORTS', 'p::NEWS', 'q::ARENA']);
      expect(await manager.renameLiveGroup('q', 'UK', 'BRITAIN'), 'BRITAIN');
      expect(mixed(), ['q::BRITAIN', 'p::SPORTS', 'p::NEWS', 'q::ARENA']);
      expect(storage.getMixedGroupOrder().first, 'q::BRITAIN');
    });

    test('the AI move goes across playlists when mixed', () async {
      await manager.setMixGroupPlaylists(true);
      final moved = await manager.moveGroupsWhere('tv', (t) => t == 'ARENA',
          to: 'before', anchor: 'news');
      expect(moved, {
        'q': ['ARENA']
      });
      expect(mixed(), ['q::ARENA', 'p::NEWS', 'p::SPORTS', 'q::UK']);
      await manager.moveGroupsWhere('tv', (t) => t == 'NEWS', to: 'bottom');
      expect(mixed().last, 'p::NEWS');
    });

    test('the TV redraws on the switch and on a move', () async {
      var before = manager.liveViewSignature();
      await manager.setMixGroupPlaylists(true);
      expect(manager.liveViewSignature(), isNot(before));
      before = manager.liveViewSignature();
      await manager.moveMixedGroup('q', 'UK', -1, shown: manager.mixedTvGroups);
      expect(manager.liveViewSignature(), isNot(before));
    });

    test('each profile has its own switch and order', () async {
      await manager.setMixGroupPlaylists(true);
      await manager.setMixedGroupOrder(['q::UK']);
      expect(storage.getMixedGroupOrder(viewerId: 'wife'), isEmpty);
      expect(storage.getMixedGroupOrder(viewerId: AppConstants.mainViewerId),
          ['q::UK', 'p::NEWS', 'p::SPORTS', 'q::ARENA']);
    });

    group('editor All playlists', () {
      late PlaybackService playback;
      late PlaylistEditorServer server;
      late HttpClient client;
      late Uri base;

      setUp(() async {
        playback = PlaybackService(storage, manager);
        server = PlaylistEditorServer(manager, playback, storage);
        await server.start();
        base = Uri.parse(server.address!);
        client = HttpOverrides.runWithHttpOverrides(
          () => HttpClient(),
          _RealHttp(),
        );
      });

      tearDown(() async {
        client.close(force: true);
        await server.stop();
        server.dispose();
        playback.dispose();
      });

      Future<({int status, Map data})> request(String path,
          {Object? body, String? viewer}) async {
        final req = await client.openUrl(
          body == null ? 'GET' : 'POST',
          base.resolve(path),
        );
        req.headers.set('x-editor-code', server.code);
        if (viewer != null) req.headers.set('x-editor-viewer', viewer);
        if (body != null) {
          req.headers.contentType = ContentType.json;
          req.write(jsonEncode(body));
        }
        final res = await req.close();
        final data = await utf8.decoder.bind(res).join();
        return (
          status: res.statusCode,
          data: data.isEmpty ? {} : jsonDecode(data) as Map,
        );
      }

      test('lists every playlist\'s groups in the mixed order', () async {
        final r = await request('/api/groups/all');
        expect(r.status, 200);
        expect(r.data['mix'], isFalse);
        final groups = (r.data['groups'] as List).cast<Map>();
        expect([for (final g in groups) g['k']],
            ['p::NEWS', 'p::SPORTS', 'q::UK', 'q::ARENA']);
        expect(groups.first['p'], 'Home');
        expect(groups.last['d'], 'ARENA');
      });

      test('Save order writes the mixed order and turns the switch on',
          () async {
        final r = await request('/api/groups/all', body: {
          'order': ['q::ARENA', 'p::NEWS', 'q::UK', 'p::SPORTS', 'x::GONE'],
        });
        expect(r.data['ok'], isTrue);
        expect(r.data['turnedOn'], isTrue);
        expect(manager.mixGroupPlaylists, isTrue);
        expect(mixed(), ['q::ARENA', 'p::NEWS', 'q::UK', 'p::SPORTS']);
        final again = await request('/api/groups/all', body: {
          'order': ['p::SPORTS'],
        });
        expect(again.data['turnedOn'], isFalse);
        expect(mixed().first, 'p::SPORTS');
      });

      test('another viewer on the page = 409', () async {
        final r = await request('/api/groups/all',
            body: {'order': <String>[]}, viewer: 'someone-else');
        expect(r.status, 409);
        expect(storage.getMixedGroupOrder(), isEmpty);
      });
    });
  });
}
