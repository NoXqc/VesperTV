import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nox_iptv/services/epg_database.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/xmltv_parser.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Owner's Homatics, 2026-12-10: the provider's guide came back with
/// programmes for 1,290 channels instead of ~4,580 (71 s instead of ~240 s,
/// a cut download or a provider hiccup) and the update deleted the other
/// 3,294 channels' programmes: TVA, LCN, Noovo, the 4K and Français groups
/// stayed empty until the next good update. A guide that comes back short
/// now keeps the missing channels' programmes and is tried again soon.
void main() {
  sqfliteFfiInit();

  final now = DateTime.now().toUtc();
  String t(DateTime d) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${d.year}${two(d.month)}${two(d.day)}'
        '${two(d.hour)}${two(d.minute)}${two(d.second)} +0000';
  }

  /// A guide listing every channel of [listed] and programmes for [filled]
  /// (default: all of them); [cut] leaves out the closing `</tv>` like a
  /// download that ended early.
  String feed(List<String> listed,
      {List<String>? filled, String title = 'Show', bool cut = false}) {
    final b = StringBuffer('<?xml version="1.0"?><tv>');
    for (final ch in listed) {
      b.write('<channel id="$ch"><display-name>$ch</display-name></channel>');
    }
    final hour = DateTime.utc(now.year, now.month, now.day, now.hour);
    for (final ch in filled ?? listed) {
      for (var h = -1; h < 3; h++) {
        final start = hour.add(Duration(hours: h));
        b.write('<programme start="${t(start)}" '
            'stop="${t(start.add(const Duration(hours: 1)))}" '
            'channel="$ch"><title>$title $h</title></programme>');
      }
    }
    if (!cut) b.write('</tv>');
    return b.toString();
  }

  List<String> channels(String prefix, int n) =>
      [for (var i = 0; i < n; i++) '$prefix$i.ca'];

  late Database db;
  late EpgDatabase epgDb;

  setUp(() async {
    db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    await EpgDatabase.createSchema(db);
    epgDb = EpgDatabase(database: db);
  });

  tearDown(() => db.close());

  /// One full update of [sources] with [bodies], on a new service (a new
  /// app run: what a guide filled comes from the database).
  Future<EpgService> refreshAll(
      List<EpgSource> sources, Map<String, String> bodies) async {
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService();
    await storage.init();
    final service = EpgService(storage, database: epgDb)
      ..startAutoRefresh(24 * 60, () => sources)
      ..stopAutoRefresh();
    await http.runWithClient(
        service.refreshAll,
        () => MockClient((request) async =>
            http.Response(bodies[request.url.toString()]!, 200)));
    return service;
  }

  Future<Set<String>> titles(String channel) async {
    final rows = await epgDb.programmesFor([channel], 0);
    return {for (final r in rows[channel] ?? const <dynamic>[]) r.title};
  }

  const main = 'http://provider/xmltv.php';
  const extra = 'http://free/ca.xml';
  final all = channels('tva', 30);

  group('the reader', () {
    Future<bool> complete(String xml) async {
      final result = await parseXmltv(
          Stream.value(xml.codeUnits),
          XmltvParseSetup(
              knownChannelIds: null,
              skipChannelIds: null,
              sourceUrl: main,
              now: DateTime.now(),
              catchupDays: const {},
              noTitle: 'No Title'),
          onRows: (_) async {});
      return result.complete;
    }

    test('a whole guide is complete', () async {
      expect(await complete(feed(all)), isTrue);
    });

    test('a guide cut before </tv> is not', () async {
      expect(await complete(feed(all, cut: true)), isFalse);
      // Cut between two programmes: the XML reader sees nothing wrong (a
      // cut inside a tag is already an error: the guide fails, rows stay).
      final whole = feed(all);
      final end = whole.lastIndexOf('</programme>', whole.length ~/ 2) +
          '</programme>'.length;
      expect(await complete(whole.substring(0, end)), isFalse);
    });

    test('an empty guide is complete', () async {
      expect(await complete('<?xml version="1.0"?><tv/>'), isTrue);
      expect(await complete('<?xml version="1.0"?><tv></tv>'), isTrue);
    });

    test('a stray end tag before the cut does not make it complete', () async {
      // The event reader doesn't check nesting: counting depth, the stray
      // </x> would close <tv> early.
      expect(
          await complete('<?xml version="1.0"?><tv><channel id="a"></x>'
              '</channel><programme channel="a"></programme>'),
          isFalse);
    });
  });

  test('a guide that comes back with most channels missing keeps them',
      () async {
    final sources = [(url: main, knownChannelIds: const <String>{})];
    await refreshAll(sources, {main: feed(all)});
    expect(await titles('tva29.ca'), isNotEmpty);

    final s = await refreshAll(
        sources, {main: feed(all, filled: all.take(8).toList(), title: 'New')});
    expect(await titles('tva29.ca'), isNotEmpty,
        reason: '22 of 30 channels missing: a hiccup, not a lineup change');
    expect((await titles('tva0.ca')).every((t) => t.startsWith('New')), isTrue,
        reason: 'the channels it sent are updated as usual');
    expect(s.debugRetryUrls, {main}, reason: 'tried again soon');
    expect(s.lastUpdated, isNotNull, reason: 'it still loaded');
    s.dispose();
  });

  test('cut short: a sent channel still loses its rescheduled programmes',
      () async {
    final sources = [(url: main, knownChannelIds: const <String>{})];
    final hour = DateTime.utc(now.year, now.month, now.day, now.hour);
    String programme(String ch, int h, String title, {int min = 0}) {
      final start = hour.add(Duration(hours: h, minutes: min));
      return '<programme start="${t(start)}" '
          'stop="${t(start.add(const Duration(minutes: 30)))}" '
          'channel="$ch"><title>$title</title></programme>';
    }

    await refreshAll(sources, {
      main: '<?xml version="1.0"?><tv>'
          '${programme('a.ca', 0, 'Old 0')}${programme('a.ca', 1, 'Old 1')}'
          '${programme('a.ca', 2, 'Old 2')}${programme('b.ca', 0, 'B')}</tv>'
    });
    // Cut after a.ca's 1 o'clock show: 0:00 moved to 0:30 (the old 0:00 is
    // gone), 2:00 lies past the cut and stays; b.ca wasn't reached.
    final s = await refreshAll(sources, {
      main: '<?xml version="1.0"?><tv>'
          '${programme('a.ca', 0, 'New 0', min: 30)}'
          '${programme('a.ca', 1, 'Old 1')}'
    });
    expect(await titles('a.ca'), {'New 0', 'Old 1', 'Old 2'});
    expect(await titles('b.ca'), {'B'});
    expect(s.debugRetryUrls, {main});
    s.dispose();
  });

  test('a guide cut short deletes nothing and is tried again', () async {
    final sources = [(url: main, knownChannelIds: const <String>{})];
    await refreshAll(sources, {main: feed(all)});

    // Cut after 25 channels: fewer missing than sent, but no </tv>.
    final s = await refreshAll(sources, {
      main: feed(all, filled: all.take(25).toList(), title: 'New', cut: true)
    });
    for (final ch in all) {
      expect(await titles(ch), isNotEmpty, reason: ch);
    }
    expect(s.debugRetryUrls, {main});
    s.dispose();
  });

  test('a few channels dropped from a whole guide are removed as before',
      () async {
    final sources = [(url: main, knownChannelIds: const <String>{})];
    await refreshAll(sources, {main: feed(all)});

    final s = await refreshAll(
        sources, {main: feed(all.take(27).toList(), title: 'New')});
    expect(await titles('tva29.ca'), isEmpty, reason: 'the lineup changed');
    expect(await titles('tva0.ca'), isNotEmpty);
    expect(s.debugRetryUrls, isEmpty);
    s.dispose();
  });

  test('channels hidden since the last update are removed, not kept', () async {
    await refreshAll(
        [(url: main, knownChannelIds: const <String>{})], {main: feed(all)});

    // The viewer hid 25 of the 30 channels: the guide sends the other 5.
    final shown = all.take(5).toSet();
    final s = await refreshAll(
        [(url: main, knownChannelIds: shown)], {main: feed(all)});
    expect(await titles('tva29.ca'), isEmpty);
    expect(await titles('tva0.ca'), isNotEmpty);
    expect(s.debugRetryUrls, isEmpty);
    s.dispose();
  });

  test('a later guide does not fill the channels kept for the first one',
      () async {
    final sources = [
      (url: main, knownChannelIds: const <String>{}),
      (url: extra, knownChannelIds: const <String>{}),
    ];
    await refreshAll(sources, {
      main: feed(all),
      extra: feed(['other.ca'])
    });

    await refreshAll(sources, {
      main: feed(all, filled: all.take(3).toList()),
      extra: feed([...all, 'other.ca'], title: 'Extra'),
    });
    expect(
        (await titles('tva29.ca')).any((t) => t.startsWith('Extra')), isFalse,
        reason: 'two schedules mixed in one row');
    expect(await titles('other.ca'), isNotEmpty);
  });

  test('keepMissingChannels', () {
    final many = channels('x', 25).toSet();
    expect(EpgService.keepMissingChannels(many, sent: 10), many);
    expect(EpgService.keepMissingChannels(many, sent: 30), isEmpty,
        reason: 'fewer missing than sent');
    expect(EpgService.keepMissingChannels(channels('x', 5).toSet(), sent: 1),
        isEmpty,
        reason: 'too few to be a hiccup');
  });
}
