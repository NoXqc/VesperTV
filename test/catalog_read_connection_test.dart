// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// The reads that walk the whole catalog don't hold up the others any more
/// (owner's Homatics, 2027-01-01: 27 s, then 37 s, after each launch).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  late Directory temp;
  late CatalogDatabase catalog;
  late String path;

  Channel film(int n) => Channel(
      id: 'p::xt_vod_$n',
      rawId: 'xt_vod_$n',
      playlistId: 'p',
      name: 'Film $n (20${10 + n % 10})',
      group: 'Films',
      url: 'https://example.test/$n.mkv',
      onDemand: true,
      tmdbId: n.isEven ? '${500 + n}' : null);

  Future<Database> open() => databaseFactory.openDatabase(path,
      options: OpenDatabaseOptions(readOnly: true, singleInstance: false));

  setUp(() async {
    databaseFactory = databaseFactoryFfi;
    temp = await Directory.systemTemp.createTemp('vesper-reader-');
    path = '${temp.path}/catalog.db';
    catalog = CatalogDatabase(databasePath: path);
    await catalog
        .upsertVodCategory('p', 'Films', [for (var i = 0; i < 25; i++) film(i)]);
    await catalog.setAllCatalogGroups({
      'p': ['Films']
    });
  });
  tearDown(() async {
    await catalog.close();
    await temp.delete(recursive: true);
  });

  /// Every one of them, as one line each.
  Future<List<String>> reads() async => [
        '${(await catalog.vodTmdbIds(['p'], limit: 4))..sort((a, b) => a.$1.compareTo(b.$1))}',
        '${await catalog.allCatalogKeys(series: false, orderBy: 'name DESC')}',
        '${(await catalog.allCatalogYears(series: false, yearOfName: _year)).years}',
        await catalog.titlesMark(['p']),
        '${await catalog.titleLines(['p'], limit: 7)}',
      ];

  test('the same answers on their own connection', () async {
    final before = await reads();
    expect(before.first, contains('(p::xt_vod_0, 500)'));
    expect((await catalog.vodTmdbIds(['p'], limit: 4)), hasLength(13));
    catalog.debugReader = await open();
    expect(await reads(), before);
    expect(catalog.debugReaderOff, isFalse, reason: 'none fell back');
  });

  test('read while the main connection is busy', () async {
    catalog.debugReader = await open();
    final main = await databaseFactory.openDatabase(path);
    final held = Completer<void>(), holding = Completer<void>();
    final busy = main.transaction((txn) async {
      await txn.rawUpdate("UPDATE vod_channels SET name = 'x'");
      holding.complete();
      await held.future;
    });
    await holding.future;
    final keys = await catalog
        .allCatalogKeys(series: false)
        .timeout(const Duration(seconds: 5));
    expect(keys, hasLength(25));
    held.complete();
    await busy;
  });

  test('a read connection that fails: the main one answers', () async {
    final reader = await open();
    await reader.close();
    catalog.debugReader = reader;
    expect(await catalog.titlesMark(['p']), startsWith('25:'));
    expect(catalog.debugReaderOff, isTrue);
    expect(await catalog.allCatalogKeys(series: false), hasLength(25));
  });

  test('it fails after the groups were given: All is still right', () async {
    final reader = await open();
    catalog.debugReader = reader;
    await catalog.setAllCatalogGroups({
      'p': ['Films']
    }, ids: [
      'p::xt_vod_3',
      'p::xt_vod_4'
    ]);
    expect(await catalog.allCatalogKeys(series: false), hasLength(2));
    await reader.close();
    expect(await catalog.allCatalogKeys(series: false), hasLength(2));
    expect(catalog.debugReaderOff, isTrue);
    await catalog.setAllCatalogGroups(const {});
    expect(await catalog.allCatalogKeys(series: false), isEmpty);
  });
}

int? _year(String name) => int.tryParse(name.substring(name.length - 5, name.length - 1));
