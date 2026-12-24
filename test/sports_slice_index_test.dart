import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/epg_database.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Sports Trak's guide search reads a slice off the search index; a guide
/// from before that index still goes through the table. Same rows, same
/// order, same descriptions.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  final from = DateTime.utc(2026, 12, 21, 18).millisecondsSinceEpoch;
  const hour = Duration.millisecondsPerHour;

  Future<List<Object>> scan({required bool index}) async {
    final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath,
        options: OpenDatabaseOptions(singleInstance: false));
    addTearDown(db.close);
    await EpgDatabase.createSchema(db);
    if (!index) await db.execute('DROP INDEX idx_programme_stop_start_title');
    final epg = EpgDatabase(database: db);
    // 8,000 rows: more than two pages of the index read, starts and stops
    // shared by many channels, long blocks among them.
    await epg.insertBatch([
      for (var i = 0; i < 8000; i++)
        (
          channelId: 'c${i % 1000}',
          startMs: from + (i ~/ 1000 - 1) * hour + (i % 3) * 60000,
          stopMs: from + (i ~/ 1000 + (i % 7 == 0 ? 20 : 1)) * hour,
          title: switch (i % 5) {
            0 => 'Rovers v United',
            1 => 'Live College Football',
            2 => 'Super Sunday',
            3 => 'Rovers documentary',
            _ => 'News',
          },
          image: null,
          description: i % 4 == 0 ? null : 'Rovers against United, part $i',
        ),
    ], 'guide', 1);
    final rows = await epg
        .programmesStartingWithTitle(from, from + 9 * hour, const ['rovers']);
    return [
      for (final r in rows)
        (r.channelId, r.startMs, r.stopMs, r.title, r.description)
    ];
  }

  test('the index and the table give the same sports slice', () async {
    final now = await scan(index: true);
    expect(now.length, greaterThan(3000));
    expect(now, await scan(index: false));
    // Only sports-sounding titles bring their description along.
    expect(now.any((r) => '$r'.contains('Super Sunday, Rovers')), isTrue);
    expect(
        now.where((r) =>
            '$r'.contains('Rovers documentary') && '$r'.contains('against')),
        isEmpty);
  });
}
