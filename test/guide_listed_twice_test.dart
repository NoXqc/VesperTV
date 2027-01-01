import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/epg_program.dart';
import 'package:nox_iptv/services/epg_database.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// A guide that lists every show twice, seconds apart (owner's Homatics,
/// 2026-12-29): "Facteur A 15:00-16:00", then "Facteur A 16:00-16:00", then
/// the next show, on every channel. The second listing is left out.
void main() {
  sqfliteFfiInit();

  late Database db;
  late EpgDatabase guide;
  late EpgService epg;
  final hour = DateTime.now().copyWith(
      minute: 0, second: 0, millisecond: 0, microsecond: 0);

  EpgRow row(String title, int fromMin, int toMin,
          {String channel = 'ami', int late = 0}) =>
      (
        channelId: channel,
        startMs: hour
            .add(Duration(minutes: fromMin, seconds: late))
            .millisecondsSinceEpoch,
        stopMs: hour
            .add(Duration(minutes: toMin, seconds: late))
            .millisecondsSinceEpoch,
        title: title,
        image: null,
        description: null,
      );

  Future<void> store(List<EpgRow> rows) async {
    await guide.insertBatch(rows, 'src', 1);
    await epg.init();
  }

  Future<List<String>> shown([String channel = 'ami']) async {
    epg.getPrograms(channel);
    for (var i = 0; i < 100 && epg.guideRowsLoaded.value == 0; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    String at(DateTime d) {
      final m = d.difference(hour);
      return '${m.inMinutes}'
          '${m.inSeconds % 60 == 0 ? '' : ':${m.inSeconds % 60}'}';
    }

    return [
      for (final EpgProgram p in epg.getPrograms(channel))
        '${p.title} ${at(p.start)}-${at(p.stop)}'
    ];
  }

  setUp(() async {
    db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    await EpgDatabase.createSchema(db);
    guide = EpgDatabase(database: db);
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService();
    await storage.init();
    epg = EpgService(storage, database: guide);
  });

  tearDown(() async {
    epg.dispose();
    await db.close();
  });

  test('every show listed again a few seconds later: once each, back to back',
      () async {
    await store([
      for (final late in [0, 6]) ...[
        row('Facteur A', 0, 60, late: late),
        row('Mon guide yoga', 60, 90, late: late),
        row('Pas de panique', 90, 120, late: late),
      ]
    ]);
    expect(await shown(), [
      'Facteur A 0-60',
      'Mon guide yoga 60-90',
      'Pas de panique 90-120',
    ]);
    final next = epg.getNextProgram('ami');
    expect(next?.title, 'Mon guide yoga', reason: 'not the show on now again');
    final coming = await epg.upcomingPrograms('ami');
    expect(coming.map((p) => p.title), ['Mon guide yoga', 'Pas de panique'],
        reason: 'a series recording takes each for one airing');
    final found = await epg.searchProgrammes('guide yoga');
    expect(found, hasLength(1));
  });

  test('a few minutes off: the same show once, another show keeps its rest',
      () async {
    await store([
      row('Facteur A', 0, 60),
      row('Facteur A', 3, 63),
      row('Mon guide yoga', 60, 90),
      row('News', 0, 60, channel: 'other'),
      row('Weather', 55, 64, channel: 'other'),
    ]);
    expect(await shown(), ['Facteur A 0-60', 'Mon guide yoga 60-90']);
    epg.guideRowsLoaded.value = 0;
    expect(await shown('other'), ['News 0-60', 'Weather 60-64']);
  });

  test('two episodes that overlap by seconds both stay', () async {
    await store([
      row('Cirque Life', 0, 60, late: 10),
      row('Cirque Life', 60, 120),
      row('Short news', 120, 123),
      row('Cirque Life', 123, 180),
    ]);
    expect(await shown(), [
      'Cirque Life 0:10-60:10',
      'Cirque Life 60:10-120',
      'Short news 120-123',
      'Cirque Life 123-180',
    ]);
  });
}
