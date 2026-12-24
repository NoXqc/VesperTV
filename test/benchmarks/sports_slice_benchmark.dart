// Run manually: flutter test test/benchmarks/sports_slice_benchmark.dart
// Sports Trak's guide slice: off the search index, against one table lookup
// per programme. Desktop timings, never a substitute for a box's log.
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/epg_database.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  test('260k programmes, 8006 channels (LOG-TYR68L size)', () async {
    final dir = await Directory.systemTemp.createTemp('sports_slice');
    addTearDown(() => dir.delete(recursive: true));
    final path = '${dir.path}/epg.db';
    var db = await databaseFactoryFfi.openDatabase(path);
    await EpgDatabase.createSchema(db);
    await db.execute('CREATE INDEX idx_programme_start ON programme(start)');
    final random = Random(7);
    final from = DateTime.utc(2026, 12, 21).millisecondsSinceEpoch;
    const shows = ['Evening News', 'Cooking Tonight', 'Old Movie', 'Quiz Hour'];
    const sports = ['Live: Rovers v United', 'College Football', 'FA Cup'];
    final text = 'What happens in this programme. ' * 14;
    var epg = EpgDatabase(database: db);
    for (var c = 0; c < 8006; c += 100) {
      final batch = <EpgRow>[];
      for (var n = c; n < min(c + 100, 8006); n++) {
        for (var i = 0; i < 32; i++) {
          final start = from + (i * 7 - 24) * 3600000 + random.nextInt(3600000);
          final sport = random.nextInt(100) < 6;
          batch.add((
            channelId: 'channel$n.tv',
            startMs: start,
            stopMs: start + (1 + random.nextInt(6)) * 3600000,
            title: sport
                ? sports[random.nextInt(3)]
                : '${shows[random.nextInt(4)]} $i',
            image: null,
            description: '$n/$i $text',
          ));
        }
      }
      await epg.insertBatch(batch, 'synthetic', 1);
    }
    const terms = ['rovers', 'college football', 'fa cup'];
    final to = from + 12 * 3600000;

    Future<(List<EpgRow>, int)> run({required bool index}) async {
      await db.close();
      db = await databaseFactoryFfi.openDatabase(path);
      if (!index) {
        await db.execute('DROP INDEX idx_programme_stop_start_title');
      }
      epg = EpgDatabase(database: db);
      final watch = Stopwatch()..start();
      final rows = await epg.programmesStartingWithTitle(from, to, terms);
      return (rows, watch.elapsedMilliseconds);
    }

    final (now, nowMs) = await run(index: true);
    final (before, beforeMs) = await run(index: false);
    Object key(EpgRow r) =>
        (r.channelId, r.startMs, r.stopMs, r.title, r.description);
    expect(now.map(key).toList(), before.map(key).toList());
    final n = (await db.rawQuery(
            'SELECT COUNT(*) AS n FROM programme WHERE start >= ? AND start < ?',
            [from, to]))
        .first['n'];
    debugPrint('Sports slice: $n programmes in 12 h, ${now.length} hits: '
        'one lookup each $beforeMs ms, off the index $nowMs ms');
    await db.close();
  }, timeout: const Timeout(Duration(minutes: 5)));
}
