// ignore_for_file: avoid_print
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/epg_database.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// The trim after a guide update, one transaction (until 1.0.77) against
/// steps, on a guide like LOG-TYR68L's (NVIDIA SHIELD: 8,000 channels, 693
/// with catch-up). What counts is the write-ahead log's peak and the longest
/// time one commit holds the database, not the total.
///
///   flutter test test/benchmarks/guide_trim_benchmark.dart
void main() {
  sqfliteFfiInit();
  const hour = 3600000;
  const now = 1000 * hour;
  const cut = now - 2 * hour;
  final keep = {for (var i = 0; i < 693; i++) 'channel$i.ca': now - 160 * hour};

  Future<List<Object?>> run(String name,
      Future<void> Function(Database db, EpgDatabase epg) trim) async {
    final dir = await Directory.systemTemp.createTemp('vtv_trim_');
    final path = '${dir.path}/guide.db';
    final db = await databaseFactoryFfi.openDatabase(path,
        options: OpenDatabaseOptions(
            version: 1,
            singleInstance: false,
            onConfigure: EpgDatabase.configure,
            onCreate: (db, _) => EpgDatabase.createSchema(db)));
    final epg = EpgDatabase(database: db);
    final random = Random(1);
    var rows = <EpgRow>[];
    for (var c = 0; c < 8000; c++) {
      for (var h = c < 693 ? -168 : -8; h < 24; h++) {
        rows.add((
          channelId: 'channel$c.ca',
          startMs: now + h * hour,
          stopMs: now + (h + 1) * hour,
          title: 'Programme ${random.nextInt(30000)}',
          description: 'd' * 180,
          image: null,
        ));
      }
      if (rows.length > 20000 || c == 7999) {
        await epg.insertBatch(rows, 'http://x/xmltv.php', 1);
        rows = [];
      }
    }
    await epg.afterUpdate();
    final log = File('$path-wal');
    var peak = 0, polling = true;
    final poll = () async {
      while (polling) {
        final n = await log.exists() ? await log.length() : 0;
        if (n > peak) peak = n;
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    }();
    final w = Stopwatch()..start();
    await trim(db, epg);
    final ms = w.elapsedMilliseconds;
    polling = false;
    await poll;
    if (await log.length() > peak) peak = await log.length();
    final left = (await db
            .rawQuery('SELECT COUNT(*) AS n, SUM(start) AS s, SUM(stop) AS e '
                'FROM programme'))
        .first
        .values
        .toList();
    print('$name: $ms ms, log peak ${(peak / 1e6).toStringAsFixed(1)} MB, '
        'left $left');
    await db.close();
    await dir.delete(recursive: true);
    return left;
  }

  test('one sweep / in steps', () async {
    final results = await Future.wait([
      run('one sweep', (db, _) async {
        await db.transaction((txn) async {
          await txn.execute('CREATE TEMP TABLE catchup_keep (channel_id TEXT '
              'PRIMARY KEY, min_stop INTEGER) WITHOUT ROWID');
          final batch = txn.batch();
          keep.forEach((id, stop) => batch
              .insert('catchup_keep', {'channel_id': id, 'min_stop': stop}));
          await batch.commit(noResult: true);
          await txn.rawDelete(
              'DELETE FROM programme WHERE stop < ? AND stop < '
              'COALESCE((SELECT min_stop FROM catchup_keep k WHERE '
              'k.channel_id = programme.channel_id), ?)',
              [cut, cut]);
        });
      }),
      run('in steps', (_, epg) => epg.deleteEndedBefore(cut, keep: keep)),
    ]);
    expect(results[1], results[0]);
  }, timeout: const Timeout(Duration(minutes: 3)));
}
