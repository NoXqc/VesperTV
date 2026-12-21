// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nox_iptv/models/playlist_profile.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/epg_database.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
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

/// The guide felt "as if something is getting rebuilt" while scrolling after
/// 25 groups were removed (owner, Homatics, 2026-12-21, box build 1375).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  /// Lets the background pass run; true once [done] is.
  Future<bool> until(bool Function() done) async {
    for (var i = 0; i < 400 && !done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    return done();
  }

  Future<PlaylistManager> manager() async {
    SharedPreferences.setMockInitialValues({});
    final temp = await Directory.systemTemp.createTemp('vesper_rebuild_');
    final storage = _DirStorage(temp);
    await storage.init();
    final catalog = CatalogDatabase(databasePath: '${temp.path}/catalog.db');
    final m = PlaylistManager(storage, catalog);
    addTearDown(() async {
      m.dispose();
      await catalog.close();
      await temp.delete(recursive: true);
    });
    final file = File('${temp.path}/p.m3u');
    final text = StringBuffer('#EXTM3U\n');
    for (final group in ['NBA', 'NHL']) {
      for (var i = 0; i < 20; i++) {
        text.write('#EXTINF:-1 tvg-id="$group$i" group-title="$group",'
            '$group $i: Nuggets vs. Pacers @ 7 Nov 04:58 PM ET\n'
            'http://x/$group$i.ts\n');
      }
    }
    await file.writeAsString('$text');
    await m.addPlaylist(PlaylistProfile(
        id: 'p',
        name: 'p',
        mode: 'm3u',
        m3uUrl: Uri.file(file.path).toString(),
        sortOrder: 0,
        createdAt: DateTime(2026)));
    await m.loadPlaylist('p');
    return m;
  }

  test('removing a group never reads every channel name while drawing',
      () async {
    final m = await manager();
    var ready = 0;
    m.onNameEventsRead = () => ready++;
    m.channelNameEventsByEpgId();
    expect(
        await until(() => m.channelNameEventsByEpgId().length == 40), isTrue);
    expect(ready, 1);

    await m.setGroupHidden('p', 'NHL', true);
    final before = m.channelNameEventsByEpgId();
    expect(before, hasLength(40), reason: 'the names known, at once');
    expect(
        await until(() => m.channelNameEventsByEpgId().length == 20), isTrue);
    expect(ready, 2);

    // Hidden, then shown again while the names are still being read.
    await m.setGroupHidden('p', 'NBA', true);
    m.channelNameEventsByEpgId();
    await m.setGroupHidden('p', 'NBA', false);
    await m.setGroupHidden('p', 'NHL', false);
    expect(await until(() => m.channelNameEventsByEpgId().length == 40), isTrue,
        reason: 'the last state counts');
  });

  test('scrolling past 400 channels keeps the rows on screen', () async {
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService();
    await storage.init();
    final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    await EpgDatabase.createSchema(db);
    String t(DateTime d) =>
        '${d.toIso8601String().replaceAll(RegExp(r'[-:T]'), '').substring(0, 14)}'
        ' +0000';
    final now = DateTime.now().toUtc();
    final feed = StringBuffer('<?xml version="1.0"?><tv>');
    for (var i = 0; i < 450; i++) {
      feed.write('<programme start="${t(now)}" '
          'stop="${t(now.add(const Duration(hours: 1)))}" channel="c$i">'
          '<title>P$i</title></programme>');
    }
    feed.write('</tv>');
    final epg = EpgService(storage, database: EpgDatabase(database: db));
    addTearDown(() async {
      epg.dispose();
      await db.close();
    });
    await http.runWithClient(
        () => epg.refresh('http://epg/x.xml', knownChannelIds: const {}),
        () => MockClient((_) async => http.Response('$feed', 200)));

    // Ten rows on screen, one more channel per step.
    var again = 0;
    final shown = <int, Object>{};
    for (var top = 0; top < 440; top++) {
      final seen = epg.guideRowsLoaded.value;
      for (var i = top; i < top + 10; i++) {
        epg.getPrograms('c$i');
      }
      if (top == 0 || shown.length < top + 10) {
        await until(() => epg.guideRowsLoaded.value != seen);
      }
      for (var i = top; i < top + 10; i++) {
        final row = epg.getPrograms('c$i');
        expect(row.single.title, 'P$i');
        if (shown[i] != null && !identical(shown[i], row)) again++;
        shown[i] = row;
      }
    }
    expect(again, 0, reason: 'rows on screen built again');
  });
}
