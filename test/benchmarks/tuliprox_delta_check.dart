import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/playlist_profile.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/playlist_session.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/xtream_api_service.dart';
import 'package:nox_iptv/services/xtream_bulk_list.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Delta updates against a real Tuliprox (3.4.10+), by hand
/// (dev-notes/tuliprox-delta-updates.md):
///
///   VESPER_TPX=http://127.0.0.1:8933 VESPER_TPX_USER=.. VESPER_TPX_PASS=..
///   VESPER_TPX_EDIT="bash upd.sh" (gets one edit as its argument, changes
///   the server's source and updates the target)
///   VESPER_TPX_EDITS="edit1;edit2" flutter test this_file
///
/// After every edit: an update with changes into one database, a whole one
/// into another, and both must hold the same rows in the same order.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final env = Platform.environment;

  test('as if read whole', timeout: const Timeout(Duration(minutes: 5)),
      () async {
    HttpOverrides.global = null;
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final temp = await Directory.systemTemp.createTemp('vtv-tpx-');
    XtreamBulkList.debugDirectory = temp;
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService();
    await storage.init();

    Future<Duration> update(CatalogDatabase db, {required bool changes}) async {
      final api = XtreamApiService(
          server: env['VESPER_TPX']!,
          username: env['VESPER_TPX_USER']!,
          password: env['VESPER_TPX_PASS']!,
          playlistId: 'p');
      await api.authenticate();
      expect(api.listChanges, isTrue, reason: 'the server says it can');
      final s = PlaylistSession(
          profile: PlaylistProfile(
              id: 'p',
              name: 'p',
              mode: 'xtream',
              enabled: true,
              sortOrder: 0,
              createdAt: DateTime(2026)),
          storage: storage,
          catalogDb: db,
          favoriteIds: () => {},
          favoriteSeriesIds: () => {},
          isRestrictedViewer: () => false,
          onNotify: () {})
        ..xtreamApi = api
        ..vodCategories = await api.getVodCategories()
        ..seriesCategories = await api.getSeriesCategories();
      if (!changes) api.listChanges = false;
      final watch = Stopwatch()..start();
      expect(await s.refreshAllCategories(), isTrue);
      return watch.elapsed;
    }

    Future<String> rows(String file, String table) async {
      final db =
          await openDatabase('${temp.path}/$file', singleInstance: false);
      final all = await db.query(table, orderBy: 'category_name, rowid');
      await db.close();
      return const LineSplitter().convert([
        for (final r in all)
          '${r['category_name']} ${r['id']} ${r['name']} ${r['url']} '
              '${r['added_at']} ${r['tmdb_id']} ${r['logo_url'] ?? r['cover_url']}'
      ].join('\n')).join('\n');
    }

    final kept = CatalogDatabase(databasePath: '${temp.path}/kept.db');
    final times = <String>[];
    times.add('first ${(await update(kept, changes: true)).inMilliseconds}');
    for (final edit in ['', ...env['VESPER_TPX_EDITS']!.split(';')]) {
      if (edit.isNotEmpty) {
        final command = env['VESPER_TPX_EDIT']!.split(' ');
        final r = await Process.run(command.first, [...command.skip(1), edit]);
        expect(r.exitCode, 0, reason: '${r.stderr}');
      }
      final took = await update(kept, changes: true);
      final whole = CatalogDatabase(databasePath: '${temp.path}/whole.db');
      final wholeTook = await update(whole, changes: false);
      for (final table in ['vod_channels', 'series_items']) {
        final a = await rows('kept.db', table);
        final b = await rows('whole.db', table);
        expect(a == b, isTrue, reason: '$table differs after "$edit"');
        expect(a, isNotEmpty);
      }
      await whole.close();
      await deleteDatabase('${temp.path}/whole.db');
      times.add('"$edit" ${took.inMilliseconds} (whole '
          '${wholeTook.inMilliseconds})');
    }
    // ignore: avoid_print
    print('TIMES ms: ${times.join(' | ')}');
    await kept.close();
    await temp.delete(recursive: true);
  });
}
