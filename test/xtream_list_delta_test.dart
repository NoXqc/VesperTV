import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/playlist_profile.dart';
import 'package:nox_iptv/models/xtream_category.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/playlist_session.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/xtream_api_service.dart';
import 'package:nox_iptv/services/xtream_bulk_list.dart';
import 'package:nox_iptv/services/xtream_list_delta.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Delta updates of the whole lists (Tuliprox 3.4.10+,
/// docs/src/player-api-delta.md): "after every delta, load the full list
/// without a tag and compare it with your stored items".
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Uint32List ids(List<int> v) => Uint32List.fromList(v);

  group('reading the answer', () {
    late Directory temp;
    setUp(() async => temp = await Directory.systemTemp.createTemp('vtv-d-'));
    tearDown(() => temp.delete(recursive: true));

    ListChangesScan? scan(String body) {
      final f = File('${temp.path}/b.json')..writeAsStringSync(body);
      return scanListChanges((f.path, 'stream_id'));
    }

    test('changed, removed and the order, in any order of keys', () {
      final s = scan('{"order": [[35, 1], [17,2],[ 4294967295 , 3]], '
          '"later": {"changed": [1]}, "removed":[21, 22], '
          '"changed": [{"num":1,"name":"a ] } \\" b","stream_id":35,'
          '"category_id":"4","category_ids":[4]}]}')!;
      expect(s.order, [35, 17, 4294967295]);
      expect(s.removed, [21, 22]);
      expect(s.changed.ids, {
        '4': [35]
      });
      expect(s.changed.entries, 1);
    });

    test('nothing changed but a removal; no order', () {
      final s = scan('{"changed":[],"removed":[21]}')!;
      expect(s.order, isNull);
      expect(s.changed.entries, 0);
      expect(s.removed, [21]);
    });

    test('anything else is not used', () {
      for (final body in [
        '[]',
        '{"changed":[]}',
        '{"removed":[]}',
        '{"changed":[],"removed":["21"]}',
        '{"changed":[],"removed":[21],"order":[]}',
        '{"changed":[],"removed":[21],"order":[[null,1]]}',
        '{"changed":[],"removed":[21],"order":[17,18]}',
        '{"changed":[{"name":"no id","category_id":"4"}],"removed":[]}',
        '{"changed":[{"stream_id":1,"category_ids":[4,5]}],"removed":[]}',
        '{"changed":[],"removed":[21',
        '',
      ]) {
        expect(scan(body), isNull, reason: body);
      }
    });
  });

  group('which categories change', () {
    ListChangesPlan plan(Map<String, List<int>> saved,
            {Map<String, List<int>> changed = const {},
            List<int> removed = const [],
            List<int>? order}) =>
        planListChanges(ListChangesPlanArgs(
            saved: {for (final e in saved.entries) e.key: ids(e.value)},
            changed: {for (final e in changed.entries) e.key: ids(e.value)},
            removed: ids(removed),
            order: order == null ? null : ids(order)));

    test('only the ones a title was changed in, added to or removed from', () {
      final p = plan({
        'a': [1, 2, 3],
        'b': [4, 5],
        'c': [6],
      }, changed: {
        'a': [9, 2]
      }, removed: [
        5,
        77
      ], order: [
        9,
        1,
        2,
        3,
        4,
        6
      ]);
      expect(p.touched, {
        'a': [9, 1, 2, 3],
        'b': [4],
      });
      expect(p.unsure, isEmpty);
    });

    test('a title that went to another category leaves the old one', () {
      final p = plan({
        'a': [1, 2],
        'b': [3],
      }, changed: {
        'b': [2]
      }, order: [
        1,
        2,
        3
      ]);
      expect(p.touched, {
        'a': [1],
        'b': [2, 3],
      });
    });

    test('moved only: the new order; the same order: nothing', () {
      expect(
          plan({
            'a': [1, 2, 3],
            'b': [4, 5],
          }, order: [
            4,
            1,
            5,
            3,
            2
          ]).touched,
          {
            'a': [1, 3, 2],
          });
    });

    test('a new title with no order: that category is asked on its own', () {
      final p = plan({
        'a': [1],
        'b': [3],
      }, changed: {
        'a': [2],
        'b': [3]
      });
      expect(p.unsure, {'a'});
      expect(p.touched, {
        'b': [3],
      });
    });

    test('ids stored and read back', () {
      final mark = CategoryListMark(
          tag: 't', categoryId: '1', ids: ids([1, 4294967295, 70000]));
      final padded = Uint8List.fromList([0, ...mark.blob]);
      expect(CategoryListMark.idsOfBlob(Uint8List.sublistView(padded, 1)),
          mark.ids);
      expect(CategoryListMark.fromInts([1, -1]), isNull);
      expect(CategoryListMark.fromInts([1 << 33]), isNull);
    });
  });

  group('Update Content', () {
    late Directory temp;
    late _FakeServer server;
    late StorageService storage;
    late CatalogDatabase catalog;

    setUp(() async {
      HttpOverrides.global = null; // the test binding fakes HTTP otherwise
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      temp = await Directory.systemTemp.createTemp('vtv-delta-');
      XtreamBulkList.debugDirectory = temp;
      SharedPreferences.setMockInitialValues({});
      storage = StorageService();
      await storage.init();
      catalog = CatalogDatabase(databasePath: '${temp.path}/catalog.db');
      server = _FakeServer();
      await server.start();
    });

    tearDown(() async {
      XtreamBulkList.debugDirectory = null;
      await server.stop();
      await catalog.close();
      await temp.delete(recursive: true);
    });

    var shownMovies = <String>{};

    PlaylistSession session(
        {CatalogDatabase? into, bool changes = true, String password = 'p'}) {
      final s = PlaylistSession(
          profile: PlaylistProfile(
              id: 'p',
              name: 'p',
              mode: 'xtream',
              enabled: true,
              sortOrder: 0,
              createdAt: DateTime(2026)),
          storage: storage,
          catalogDb: into ?? catalog,
          favoriteIds: () => {},
          favoriteSeriesIds: () => {},
          isRestrictedViewer: () => false,
          onNotify: () {});
      s.xtreamApi = XtreamApiService(
          server: 'http://127.0.0.1:${server.port}',
          username: 'u',
          password: password,
          playlistId: 'p')
        ..listChanges = changes;
      s.vodCategories = [
        for (final c in server.movieCats.entries)
          if (shownMovies.contains(c.key))
            XtreamCategory(id: c.key, name: c.value)
      ];
      s.seriesCategories = [
        for (final c in server.showCats.entries)
          XtreamCategory(id: c.key, name: c.value)
      ];
      return s;
    }

    /// Every row, in list order, without what only this device adds.
    Future<List<String>> rows(String file, String table) async {
      final c = await openDatabase('${temp.path}/$file',
          singleInstance: false);
      final cats = table == 'vod_channels'
          ? [for (final id in shownMovies) server.movieCats[id]!]
          : server.showCats.values.toList();
      final out = <String>[];
      for (final cat in cats) {
        for (final r in await c.query(table,
            where: 'category_name = ?', whereArgs: [cat], orderBy: 'rowid')) {
          out.add('${{
            for (final e in r.entries)
              if (e.key != 'tmdb_checked') e.key: e.value
          }}');
        }
      }
      await c.close();
      return out;
    }

    /// The catalog equals one made from the whole lists now.
    Future<void> expectSameAsWhole(String why) async {
      final path = '${temp.path}/whole.db';
      final whole = CatalogDatabase(databasePath: path);
      await session(into: whole, changes: false).refreshAllCategories();
      for (final table in ['vod_channels', 'series_items']) {
        expect(await rows('catalog.db', table), await rows('whole.db', table),
            reason: '$table: $why');
      }
      await whole.close();
      await deleteDatabase(path);
      server.asked.clear();
    }

    setUp(() => shownMovies = server.movieCats.keys.toSet());

    test('the first update brings the tag, the next one "nothing changed"',
        () async {
      await session().refreshAllCategories();
      expect(server.asked, ['get_vod_streams 200', 'get_series 200']);
      final written = catalog.writeGeneration;
      server.asked.clear();

      expect(await session().refreshAllCategories(), isTrue);
      expect(server.asked, ['get_vod_streams 304', 'get_series 304']);
      expect(catalog.writeGeneration, written);
      await expectSameAsWhole('unchanged');
    });

    test('a server that does not offer changes is asked as before', () async {
      await session(changes: false).refreshAllCategories();
      await session(changes: false).refreshAllCategories();
      expect(server.sent, everyElement(isEmpty),
          reason: 'no new header reaches other providers');
      expect(server.asked, [
        'get_vod_streams 200',
        'get_series 200',
        'get_vod_streams 200',
        'get_series 200'
      ]);
    });

    test('one new movie: only its category is written, in its place',
        () async {
      await session().refreshAllCategories();
      final written = catalog.writeGeneration;
      server.asked.clear();
      server.movies.insert(0, server.entry('stream_id', '103', 'Brand new'));

      final s = session();
      await s.refreshAllCategories();
      expect(server.asked, ['get_vod_streams 226', 'get_series 304']);
      expect(catalog.writeGeneration, written + 1);
      expect(
          (await catalog.getVodCategory('p', server.movieCats['103']!))
              .first
              .name,
          'Brand new');
      await expectSameAsWhole('one added');
      // The untouched categories moved on with it.
      await session().refreshAllCategories();
      expect(server.asked, ['get_vod_streams 304', 'get_series 304']);
    });

    test('rows already loaded show the change', () async {
      await session().refreshAllCategories();
      final s = session();
      await s.ensureCategoryLoaded(server.movieCats['103']!, 'vod');
      server.movies.insert(0, server.entry('stream_id', '103', 'Brand new'));
      await s.refreshAllCategories();
      expect(s.vodByCategoryName[server.movieCats['103']!]!.first.name,
          'Brand new');
      expect(s.vodCategoryTotalCount[server.movieCats['103']!],
          server.movies.where((m) => m['category_id'] == '103').length);
    });

    test('a poster TMDB found stays when its category changes', () async {
      await session().refreshAllCategories();
      final cat = server.movieCats['103']!;
      final kept = (await catalog.getVodCategory('p', cat))[1];
      final renamed = (await catalog.getVodCategory('p', cat))[2];
      for (final c in [kept, renamed]) {
        await catalog.setVodTmdb(c.id,
            posterUrl: 'http://tmdb/${c.id}.jpg', checkedMs: 5);
      }
      server.movies.firstWhere(
              (m) => renamed.id.endsWith('_${m['stream_id']}'))['name'] =
          'Another name';
      await session().refreshAllCategories();
      final now = {
        for (final c in await catalog.getVodCategory('p', cat)) c.id: c
      };
      expect(now[kept.id]!.posterUrl, 'http://tmdb/${kept.id}.jpg');
      expect(now[renamed.id]!.name, 'Another name');
      expect(now[renamed.id]!.posterUrl, 'http://tmdb/${renamed.id}.jpg');
      expect(now[renamed.id]!.tmdbCheckedMs, 5);
    });

    test('any changes, one update after another: as if read whole', () async {
      final r = Random(7);
      var changes = 0;
      await session().refreshAllCategories();
      for (var round = 0; round < 25; round++) {
        final what = <String>[];
        for (var i = 0; i < 1 + r.nextInt(4); i++) {
          what.add(server.randomEdit(r));
        }
        // A category hidden, and shown again a few updates later.
        if (r.nextInt(3) == 0) {
          final c = server.movieCats.keys
              .elementAt(r.nextInt(server.movieCats.length));
          if (!shownMovies.remove(c)) shownMovies.add(c);
          what.add('hide/show $c');
        }
        server.asked.clear();
        expect(await session().refreshAllCategories(), isTrue);
        changes += server.asked.where((a) => a.endsWith(' 226')).length;
        await expectSameAsWhole('round $round: ${what.join(', ')}');
      }
      expect(changes, greaterThan(20), reason: 'the changes were used');
    });

    test('a category renamed on the server is read again', () async {
      await session().refreshAllCategories();
      server.movieCats['104'] = 'A new name';
      server.asked.clear();
      await session().refreshAllCategories();
      expect(server.asked, contains('get_vod_streams 104'));
      await expectSameAsWhole('renamed');
      // Two that swap names: neither may keep the other's rows.
      final a = server.movieCats['105']!;
      server.movieCats['105'] = server.movieCats['106']!;
      server.movieCats['106'] = a;
      await session().refreshAllCategories();
      await expectSameAsWhole('names swapped');
    });

    test('rows deleted behind its back are read again', () async {
      await session().refreshAllCategories();
      final db = await openDatabase('${temp.path}/catalog.db',
          singleInstance: false);
      await db.delete('vod_channels',
          where: 'category_name = ?', whereArgs: [server.movieCats['102']]);
      await db.close();
      server.asked.clear();
      await session().refreshAllCategories();
      expect(server.asked, contains('get_vod_streams 102'));
      await expectSameAsWhole('deleted');
    });

    test('cut short in the middle, the next update makes it right', () async {
      final r = Random(3);
      await session().refreshAllCategories();
      for (var round = 0; round < 6; round++) {
        for (var i = 0; i < 6; i++) {
          server.randomEdit(r);
        }
        var checks = 0;
        final stopAt = 3 + r.nextInt(12);
        await session().refreshAllCategories(stop: () => ++checks > stopAt);
        server.randomEdit(r);
        await session().refreshAllCategories();
        await expectSameAsWhole('stopped after $stopAt, round $round');
      }
    });

    test('once a week the lists are read whole', () async {
      await session().refreshAllCategories();
      // A change the server never tells about.
      server.movies[3]['name'] = 'Only in the whole list';
      server.mute = true;
      await session().refreshAllCategories();
      server.asked.clear();
      final s = session()
        ..clock = () => DateTime.now().add(const Duration(days: 7));
      await s.refreshAllCategories();
      expect(server.asked, ['get_vod_streams 200', 'get_series 200']);
      await expectSameAsWhole('a week later');
    });

    test('another account never uses the first one\'s tag', () async {
      await session().refreshAllCategories();
      server.asked.clear();
      await session(password: 'other').refreshAllCategories();
      expect(server.asked, ['get_vod_streams 200', 'get_series 200']);
    });

    test('changes from another version are not applied: read whole', () async {
      await session().refreshAllCategories();
      server.movies.insert(0, server.entry('stream_id', '103', 'Brand new'));
      server.wrongBase = true;
      server.asked.clear();
      await session().refreshAllCategories();
      expect(server.asked,
          ['get_vod_streams 226', 'get_vod_streams 200', 'get_series 304']);
      server.wrongBase = false;
      await expectSameAsWhole('wrong base');
      expect(storage.getXtreamListFailedAt('p'), isNull,
          reason: 'whole lists stay on');
    });

    test('changes that can\'t be read: the whole list, not one request per '
        'category', () async {
      await session().refreshAllCategories();
      server.movies.insert(0, server.entry('stream_id', '103', 'Brand new'));
      server.garbled = true;
      server.asked.clear();
      await session().refreshAllCategories();
      expect(server.asked,
          ['get_vod_streams 226', 'get_vod_streams 200', 'get_series 304']);
      await expectSameAsWhole('garbled');
    });

    test('a server that forgot the version sends the whole list', () async {
      await session().refreshAllCategories();
      server.movies.removeAt(4);
      server.forget();
      server.asked.clear();
      await session().refreshAllCategories();
      expect(server.asked.first, 'get_vod_streams 200');
      await expectSameAsWhole('forgotten');
      await session().refreshAllCategories();
      expect(server.asked.first, 'get_vod_streams 304');
    });

    test('the server stops offering changes: whole lists again', () async {
      await session().refreshAllCategories();
      server.tags = false;
      server.movies.removeAt(4);
      await session().refreshAllCategories();
      await expectSameAsWhole('no tags');
      server.sent.clear();
      server.movies.removeAt(7);
      await session().refreshAllCategories();
      await expectSameAsWhole('no tags, second time');
    });
  });

  test('only a server that names the header offers changes', () {
    expect(
        offersListChanges({
          'access-control-expose-headers':
              'etag,im,delta-base,x-tuliprox-fallback'
        }),
        isTrue);
    expect(offersListChanges({'access-control-expose-headers': 'etag'}),
        isFalse);
    expect(offersListChanges(const {}), isFalse);
  });
}

/// A server that follows the documented rules, with every version it ever
/// sent kept to work out the changes from.
class _FakeServer {
  final movieCats = {for (var i = 100; i < 114; i++) '$i': 'Movies $i'};
  final showCats = {for (var i = 200; i < 212; i++) '$i': 'Shows $i'};
  late List<Map<String, Object?>> movies = [
    for (final c in movieCats.keys)
      for (var i = 0; i < 6; i++) entry('stream_id', c, 'Movie $c-$i')
  ];
  late List<Map<String, Object?>> shows = [
    for (final c in showCats.keys)
      for (var i = 0; i < 5; i++) entry('series_id', c, 'Show $c-$i')
  ];
  var _next = 0;
  final _versions = <String, List<Map<String, Object?>>>{};

  /// `action status`, or `action category` for one category.
  final asked = <String>[];

  /// The headers of each whole-list request that aren't the usual ones.
  final sent = <List<String>>[];
  bool wrongBase = false;
  bool garbled = false;

  /// Always "nothing changed".
  bool mute = false;
  bool tags = true;
  late HttpServer _http;
  int get port => _http.port;

  Map<String, Object?> entry(String key, String category, String name) => {
        key: ++_next,
        'name': name,
        'category_id': category,
        'category_ids': [int.parse(category)],
        'container_extension': 'mkv',
        'added': '${1700000000 + _next}',
        'last_modified': '${1700000000 + _next}',
        'tmdb': '${5000 + _next}',
        'rating': '6.5',
      };

  void forget() => _versions.clear();

  String randomEdit(Random r) {
    final isMovie = r.nextInt(3) > 0;
    final list = isMovie ? movies : shows;
    final cats = (isMovie ? movieCats : showCats).keys.toList();
    final key = isMovie ? 'stream_id' : 'series_id';
    final at = r.nextInt(list.length);
    final cat = cats[r.nextInt(cats.length)];
    switch (r.nextInt(6)) {
      case 0:
        list.insert(at, entry(key, cat, 'Added $_next'));
        return 'added to $cat at $at';
      case 1:
        list.add(entry(key, cat, 'Added last $_next'));
        return 'added to $cat at the end';
      case 2:
        final gone = list.removeAt(at);
        return 'removed ${gone[key]} of ${gone['category_id']}';
      case 3:
        list[at]['name'] = 'Renamed ${r.nextInt(1000)}';
        return 'renamed ${list[at][key]}';
      case 4:
        list[at]['category_id'] = cat;
        list[at]['category_ids'] = [int.parse(cat)];
        return '${list[at][key]} to $cat';
      default:
        final moved = list.removeAt(at);
        final to = r.nextInt(list.length);
        list.insert(to, moved);
        return '${moved[key]} from place $at to $to';
    }
  }

  Future<void> start() async {
    _http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _http.listen((request) async {
      final q = request.uri.queryParameters;
      final action = q['action']!;
      final category = q['category_id'];
      final key = action == 'get_series' ? 'series_id' : 'stream_id';
      final list = [
        for (final (i, e)
            in (action == 'get_series' ? shows : movies).indexed)
          {'num': i + 1, ...e}
      ];
      final res = request.response;
      void send(int status, Object? body, [Map<String, String>? headers]) {
        asked.add('$action ${category ?? status}');
        res.statusCode = status;
        headers?.forEach(res.headers.set);
        if (body != null) {
          res.headers.contentType = ContentType.json;
          res.write(jsonEncode(body));
        }
        res.close();
      }

      if (category != null) {
        return send(200, [
          for (final e in list)
            if (e['category_id'] == category) e
        ]);
      }
      final delta = request.headers.value('a-im') == 'item-delta';
      final had = request.headers.value('if-none-match');
      sent.add([
        if (request.headers.value('a-im') case final h?) h,
        if (had != null) had
      ]);
      if (!delta || !tags) return send(200, list);
      final text = jsonEncode(list);
      final tag = 'W/"$action-${text.hashCode}-${text.length}"';
      if (had == tag || (mute && had != null)) {
        return send(304, null, {'ETag': tag});
      }
      final before = had == null ? null : _versions[had];
      _versions[tag] = list;
      if (before == null) return send(200, list, {'ETag': tag});
      String plain(Map<String, Object?> e) =>
          jsonEncode({...e}..remove('num'));
      final old = {for (final e in before) e[key]: e};
      final now = {for (final e in list) e[key]};
      final order = [
        for (final e in list) [e[key], e['num']]
      ];
      final places = {for (final e in before) e[key]: e['num']};
      send(226, {
        'changed': [
          for (final e in list)
            if (!old.containsKey(e[key]) || plain(old[e[key]]!) != plain(e)) e
        ],
        'removed': [
          for (final e in before)
            if (!now.contains(e[key])) e[key]
        ],
        if (garbled)
          'order': [
            ['x', 1]
          ]
        else if (order.any((o) => places[o[0]] != o[1]))
          'order': order,
      }, {
        'ETag': tag,
        'IM': 'item-delta',
        'Delta-Base': wrongBase ? 'W/"other"' : had!,
      });
    });
  }

  Future<void> stop() => _http.close(force: true);
}
