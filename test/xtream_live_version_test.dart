import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/playlist_profile.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/playlist_session.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/update_parts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// The live list from a server that can say "still the same" (Tuliprox
/// 3.4.10+): not downloaded, decoded and saved again; anything else and it
/// is read whole, as always.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  late HttpServer server;
  late StorageService storage;
  late CatalogDatabase catalog;

  var names = <String>[];
  var groups = <String, String>{};
  var knows = true;

  /// Each live request: the status and whether it carried a tag / A-IM.
  final asked = <String>[];

  setUp(() async {
    HttpOverrides.global = null;
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    temp = await Directory.systemTemp.createTemp('vtv-live-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (_) async => temp.path);
    SharedPreferences.setMockInitialValues({});
    storage = StorageService();
    await storage.init();
    catalog = CatalogDatabase(databasePath: '${temp.path}/catalog.db');
    names = ['One', 'Two', 'Three'];
    groups = {'1': 'News', '2': 'Sports'};
    knows = true;
    asked.clear();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) {
      final action = request.uri.queryParameters['action'] ?? '';
      final res = request.response..headers.contentType = ContentType.json;
      if (knows) {
        res.headers
            .set('Access-Control-Expose-Headers', 'etag,im,delta-base');
      }
      Object body = const [];
      if (action.isEmpty) {
        body = {
          'user_info': {'auth': 1, 'status': 'Active', 'max_connections': '1'},
          'server_info': {}
        };
      } else if (action == 'get_live_categories') {
        body = [
          for (final g in groups.entries)
            {'category_id': g.key, 'category_name': g.value}
        ];
      } else if (action == 'get_live_streams') {
        final delta = request.headers.value('a-im') == 'item-delta';
        final had = request.headers.value('if-none-match');
        final tag = 'W/"${names.join('-')}"';
        final status = !knows || !delta || had == null
            ? 200
            : had == tag
                ? 304
                : 226;
        asked.add('$status${had == null ? '' : ' tag'}${delta ? '' : ' plain'}');
        res.statusCode = status;
        if (knows && delta) res.headers.set('ETag', tag);
        if (status == 304) {
          res.close();
          return;
        }
        body = status == 226
            ? {'changed': [], 'removed': []}
            : [
                for (final (i, n) in names.indexed)
                  {
                    'stream_id': i + 1,
                    'num': i + 1,
                    'name': n,
                    'category_id': i == 0 ? '1' : '2'
                  }
              ];
      }
      res
        ..write(jsonEncode(body))
        ..close();
    });
  });

  tearDown(() async {
    await server.close(force: true);
    await catalog.close();
    try {
      await temp.delete(recursive: true);
    } catch (_) {/* Windows: a file still open. */}
  });

  PlaylistSession session({String password = 'p'}) => PlaylistSession(
      profile: PlaylistProfile(
          id: 'p',
          name: 'p',
          mode: 'xtream',
          enabled: true,
          sortOrder: 0,
          createdAt: DateTime(2026),
          xtreamServer: 'http://127.0.0.1:${server.port}',
          xtreamUsername: 'u',
          xtreamPassword: password),
      storage: storage,
      catalogDb: catalog,
      favoriteIds: () => {},
      favoriteSeriesIds: () => {},
      isRestrictedViewer: () => false,
      onNotify: () {});

  const live = UpdateParts(live: true, vod: false, series: false);

  Future<List<String>> saved() async => [
        for (final c
            in jsonDecode((await storage.readCacheFile('xtream_live_channels_p'))!)
                as List)
          '${c['name']} / ${c['group']}'
      ];

  test('the same list isn\'t read again; the one loaded stays', () async {
    final s = session();
    await s.loadFromXtream(parts: live);
    expect(asked, ['200']);
    final before = s.liveChannels;
    expect(before, hasLength(3));

    await s.loadFromXtream(parts: live);
    expect(s.error, isNull);
    expect(asked, ['200', '304 tag']);
    expect(identical(s.liveChannels, before), isTrue);
    expect(s.lastLoadSummary!['tv'], 3);

    // The hourly look at event channels.
    s.liveListFetchedAt = DateTime(2020);
    expect(await s.refreshLiveList(), isFalse);
    expect(asked.last, '304 tag');
    expect(s.liveListOlderThan(const Duration(minutes: 1)), isFalse);
    // Unless the whole list is wanted.
    expect(await s.refreshLiveList(whole: true), isTrue);
    expect(asked.last, '200');
  });

  test('after a restart the version comes with the saved list', () async {
    await session().loadFromXtream(parts: live);
    final s = session();
    await s.loadFromXtream(parts: live);
    expect(asked, ['200', '304 tag']);
    expect(s.lastLoadSummary!['tv'], 3);
    await s.ensureLiveChannelsLoaded();
    expect(s.liveChannels.map((c) => c.name), ['One', 'Two', 'Three']);
  });

  test('a changed list is read whole, shown and saved', () async {
    final s = session();
    await s.loadFromXtream(parts: live);
    names = ['One', 'New', 'Three', 'Four'];
    await s.loadFromXtream(parts: live);
    expect(asked, ['200', '226 tag', '200']);
    expect(s.liveChannels.map((c) => c.name), names);
    expect(await saved(),
        ['One / News', 'New / Sports', 'Three / Sports', 'Four / Sports']);
    await s.loadFromXtream(parts: live);
    expect(asked.last, '304 tag');
  });

  test('a renamed group: read whole', () async {
    final s = session();
    await s.loadFromXtream(parts: live);
    groups['2'] = 'All sports';
    await s.loadFromXtream(parts: live);
    expect(asked, ['200', '200']);
    expect(s.liveChannels.last.group, 'All sports');
  });

  test('another account, or no saved list: read whole', () async {
    await session().loadFromXtream(parts: live);
    await session(password: 'other').loadFromXtream(parts: live);
    expect(asked, ['200', '200']);
    await storage.deleteCacheFile('xtream_live_channels_p');
    await session(password: 'other').loadFromXtream(parts: live);
    expect(asked, ['200', '200', '200']);
  });

  test('any other server is asked as before', () async {
    knows = false;
    final s = session();
    await s.loadFromXtream(parts: live);
    await s.loadFromXtream(parts: live);
    expect(asked, ['200 plain', '200 plain']);
    expect(await storage.readCacheFile('xtream_live_version_p'), isNull);
  });
}
