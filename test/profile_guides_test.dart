import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nox_iptv/models/playlist_profile.dart';
import 'package:nox_iptv/models/viewer_profile.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/content_updates.dart';
import 'package:nox_iptv/services/epg_database.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/guide_times.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Owner's Homatics, 2026-12-23: "5 EPG update? Only one active playlist".
/// An update read the guide of every playlist any profile on the box uses,
/// one after the other, and started again from the first when the app was
/// closed half way. Now: the profile's own guides; the others keep their
/// programmes and are read while the device rests, when their profile comes
/// on, or after a day.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  const mine = 'http://mine/guide.xml';
  const mine2 = 'http://extra/guide.xml';
  const theirs = 'http://theirs/guide.xml';

  final now = DateTime.now().toUtc();
  String t(DateTime d) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${d.year}${two(d.month)}${two(d.day)}'
        '${two(d.hour)}${two(d.minute)}${two(d.second)} +0000';
  }

  String feed(String title, List<String> channels, {int hours = 20}) {
    final b = StringBuffer('<?xml version="1.0"?><tv>');
    final hour = DateTime.utc(now.year, now.month, now.day, now.hour);
    for (final ch in channels) {
      b.write('<channel id="$ch"><display-name>$ch</display-name></channel>');
      for (var h = -1; h < hours; h++) {
        final start = hour.add(Duration(hours: h));
        b.write('<programme start="${t(start)}" '
            'stop="${t(start.add(const Duration(hours: 1)))}" '
            'channel="$ch"><title>$title $h</title></programme>');
      }
    }
    b.write('</tv>');
    return b.toString();
  }

  late Database db;
  late EpgDatabase epgDb;
  late StorageService storage;

  /// What each guide sends; null = it fails.
  late Map<String, String?> sends;
  late List<String> asked;

  /// The guides of the profile in use.
  late Set<String> own;
  final all = {mine, mine2, theirs};
  EpgService? service;

  setUp(() async {
    EpgService.followDelay = Duration.zero;
    db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    await EpgDatabase.createSchema(db);
    epgDb = EpgDatabase(database: db);
    SharedPreferences.setMockInitialValues({});
    storage = StorageService();
    await storage.init();
    sends = {
      mine: feed('mine', ['a.us', 'b.us']),
      mine2: feed('mine2', ['c.us']),
      theirs: feed('theirs', ['b.us', 'x.us']),
    };
    asked = [];
    own = {mine, mine2};
  });

  tearDown(() async {
    service?.dispose();
    service = null;
    EpgService.followDelay = const Duration(seconds: 2);
    await db.close();
  });

  List<EpgSource> sources() => [
        for (final url in [
          ...all.where((u) => own.contains(u)),
          ...all.where((u) => !own.contains(u)),
        ])
          (url: url, knownChannelIds: const {'a.us', 'b.us', 'c.us', 'x.us'})
      ];

  /// The app started: its guide service with the timers on.
  EpgService start({bool hook = true}) {
    service?.dispose();
    final s = service = EpgService(storage, database: epgDb)
      ..lastUpdated = storage.getEpgLastUpdated();
    if (hook) s.profileGuides = () => (own: own, all: all);
    return s..startAutoRefresh(12 * 60, sources);
  }

  Future<T> online<T>(Future<T> Function() body) => http.runWithClient(
      body,
      () => MockClient((request) async {
            final url = request.url.toString();
            asked.add(url);
            final body = sends[url];
            return body == null
                ? http.Response('gone', 404)
                : http.Response.bytes(utf8.encode(body), 200);
          }));

  Future<Map<String, Set<String>>> stored() async {
    final rows = await db
        .rawQuery('SELECT DISTINCT source_url, channel_id FROM programme');
    final out = <String, Set<String>>{};
    for (final r in rows) {
      (out[r['source_url'] as String] ??= {}).add(r['channel_id'] as String);
    }
    return out;
  }

  /// Every guide was last read [ago] (a full update of all of them).
  Future<void> everyoneRead(Duration ago) async {
    final s = start();
    await online(() => s.refreshOnce(sources()));
    final at = DateTime.now().subtract(ago);
    await GuideTimes(storage).mark(loaded: all, at: at, all: all);
    await storage.setEpgLastUpdated(at);
    asked.clear();
  }

  Future<void> readAt(String url, Duration ago) => GuideTimes(storage)
      .mark(loaded: [url], at: DateTime.now().subtract(ago), all: all);

  group('an update while someone watches', () {
    test("reads the profile's guides; the others keep their programmes",
        () async {
      await everyoneRead(const Duration(hours: 13));
      final before = GuideTimes(storage).loaded(theirs);
      final s = start();
      final cues = <GuideUpdateProgress?>[];
      s.updating.addListener(() => cues.add(s.updating.value));
      await online(s.refreshAll);
      expect(asked, [mine, mine2]);
      expect((await stored())[theirs], {'x.us'});
      expect(cues.whereType<GuideUpdateProgress>().map((c) => c.guides).toSet(),
          {0, 2},
          reason: '"1 of 2", never the other profiles\' guides');
      expect(cues.last, isNull);
      expect(DateTime.now().difference(s.lastUpdated!),
          lessThan(const Duration(minutes: 1)));
      expect(storage.getEpgLastUpdated(), s.lastUpdated);
      expect(GuideTimes(storage).loaded(theirs), before);
    });

    test('the timer too', () async {
      await everyoneRead(const Duration(hours: 13));
      final s = start();
      await s.init();
      expect(await online(s.autoRefreshTick), isTrue);
      expect(asked, [mine, mine2]);
    });

    test('cut off half way, it carries on instead of starting again', () async {
      await everyoneRead(const Duration(hours: 13));
      // The first guide was in when the app closed.
      await readAt(mine, const Duration(minutes: 2));
      final s = start();
      await s.init();
      expect(DateTime.now().difference(s.lastUpdated!).inHours, 13,
          reason: 'still due');
      expect(await online(s.autoRefreshTick), isTrue);
      expect(asked, [mine2]);
      expect(DateTime.now().difference(s.lastUpdated!),
          lessThan(const Duration(minutes: 5)));
      // By hand: all of the profile's.
      asked.clear();
      await online(s.refreshAll);
      expect(asked, [mine, mine2]);
    });

    test("another profile's guide nothing read for a day joins, after them",
        () async {
      await everyoneRead(const Duration(hours: 25));
      final s = start();
      await s.init();
      final during = <String, GuideUpdateProgress?>{};
      sends = {...sends};
      s.addListener(() {
        if (asked.isNotEmpty) during[asked.last] = s.updating.value;
      });
      expect(await online(s.autoRefreshTick), isTrue);
      expect(asked, [mine, mine2, theirs]);
      expect(during[theirs], isNull, reason: 'no cue for it');
      // By hand it does not.
      await GuideTimes(storage).mark(
          loaded: [theirs],
          at: DateTime.now().subtract(const Duration(days: 3)),
          all: all);
      asked.clear();
      await online(s.refreshAll);
      expect(asked, [mine, mine2]);
    });

    test('a channel both fill has one guide in its row, not two', () async {
      // Their guide filled b.us before (their profile updated last).
      own = {theirs};
      await online(start().refreshAll);
      expect((await stored())[theirs], {'b.us', 'x.us'});
      own = {mine, mine2};
      asked.clear();
      await online(start().refreshAll);
      expect(asked, containsAllInOrder([mine, mine2]));
      final rows = await stored();
      expect(rows[mine], {'a.us', 'b.us'});
      expect(rows[theirs], {'x.us'}, reason: 'its other channels stay');
    });

    test('guides asked for (their links changed) are read too', () async {
      await everyoneRead(const Duration(hours: 1));
      final s = start()..readNext([theirs]);
      await online(s.refreshAll);
      expect(asked, [mine, mine2, theirs]);
      asked.clear();
      await online(s.refreshAll);
      expect(asked, [mine, mine2], reason: 'once');
    });

    test('Clear Cache: everyone\'s are read again', () async {
      await everyoneRead(const Duration(hours: 1));
      final s = start();
      await s.clearAll();
      await online(s.refreshAll);
      expect(asked, [mine, mine2, theirs]);
    });

    test('a database that is empty again: everyone\'s', () async {
      await everyoneRead(const Duration(hours: 13));
      await epgDb.clearAll();
      final s = start();
      await s.init();
      expect(await online(s.autoRefreshTick), isTrue);
      expect(asked, [mine, mine2, theirs]);
    });

    test('a guide of the profile that fails is retried alone', () async {
      await everyoneRead(const Duration(hours: 13));
      sends[mine2] = null;
      final s = start();
      await online(s.refreshAll);
      expect(s.debugRetryUrls, {mine2});
      expect(DateTime.now().difference(s.lastUpdated!),
          lessThan(const Duration(minutes: 1)),
          reason: 'as before: its retry is its own');
      expect(GuideTimes(storage).failed(mine2), isNotNull);
      sends[mine2] = feed('mine2', ['c.us']);
      asked.clear();
      await online(s.debugRunRetry);
      expect(asked, [mine2]);
      expect(GuideTimes(storage).failed(mine2), isNull);
      expect(s.debugRetryUrls, isEmpty);
    });

    test("another profile's guide running out is not this one's update",
        () async {
      sends[theirs] = feed('theirs', ['x.us'], hours: 4);
      await everyoneRead(const Duration(minutes: 1));
      expect(service!.runsOut?.host, isNot('theirs'));
      expect(service!.runsOutDue(), isNull);
      own = {theirs};
      final s = start();
      await online(s.refreshAll);
      expect(s.runsOut?.host, 'theirs');
      expect(s.runsOutDue(), isNotNull);
    });

    test('no connection: nothing counts as read, still due', () async {
      await everyoneRead(const Duration(hours: 13));
      final before = storage.getEpgLastUpdated();
      sends = {};
      final s = start();
      await online(s.refreshAll);
      expect(s.lastUpdated?.millisecondsSinceEpoch,
          before?.millisecondsSinceEpoch);
      expect(all.where((u) => GuideTimes(storage).failed(u) != null), isEmpty);
    });
  });

  group('another profile comes on', () {
    test('its guides are due by their own time', () async {
      await everyoneRead(const Duration(hours: 1));
      await readAt(theirs, const Duration(hours: 20));
      final s = start();
      final read = s.lastUpdated;
      s.profileGuidesChanged();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(s.lastUpdated, read, reason: 'nothing changed');

      own = {theirs};
      s.profileGuidesChanged();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(DateTime.now().difference(s.lastUpdated!).inHours, 20);
      expect(asked, isEmpty, reason: 'a little later, not at the switch');
      await s.init();
      expect(await online(s.autoRefreshTick), isTrue);
      expect(asked, [theirs]);

      // Back: read an hour ago, nothing to do.
      own = {mine, mine2};
      s.profileGuidesChanged();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(DateTime.now().difference(s.lastUpdated!).inHours, 1);
    });

    test('during an update: looked at once it ends', () async {
      await everyoneRead(const Duration(hours: 13));
      await readAt(theirs, const Duration(hours: 20));
      final s = start();
      await online(() async {
        final run = s.refreshAll();
        own = {theirs};
        s.profileGuidesChanged();
        await run;
        await Future<void>.delayed(const Duration(milliseconds: 20));
      });
      expect(asked, [mine, mine2]);
      expect(DateTime.now().difference(s.lastUpdated!).inHours, 20);
    });

    test('a guide of it never read here is read alone, soon', () async {
      await everyoneRead(const Duration(hours: 1));
      await GuideTimes(storage).mark(at: DateTime.now(), all: {mine, mine2});
      final s = start();
      own = {mine, theirs};
      s.profileGuidesChanged();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(s.debugRetryUrls, {theirs});
      await online(s.debugRunRetry);
      expect(asked, [theirs]);
      expect(s.debugRetryUrls, isEmpty);
    });
  });

  group('while the device rests', () {
    Future<void> household() async {
      await storage.setViewerProfiles([
        ViewerProfile.main(),
        ViewerProfile(
            id: 'wife',
            name: 'Wife',
            colorIndex: 1,
            isRestricted: false,
            createdAt: DateTime(2026)),
      ]);
      PlaylistProfile playlist(String id, List<String> guides, int order) =>
          PlaylistProfile(
              id: id,
              name: id,
              mode: 'm3u',
              m3uUrl: 'http://$id/list.m3u',
              epgUrl: guides.first,
              extraEpgUrls: guides.skip(1).toList(),
              sortOrder: order,
              createdAt: DateTime(2026));
      // Theirs first in the list: order must not matter.
      await storage.setPlaylists([
        playlist('theirs', [theirs], 0),
        playlist('mine', [mine, mine2], 1),
      ]);
      await storage.setPlaylistsOff({'theirs'});
    }

    test('only what is due, the others without the cue', () async {
      await household();
      await everyoneRead(const Duration(hours: 10));
      await readAt(mine, const Duration(hours: 1));
      await readAt(mine2, const Duration(hours: 1));
      final s = start();
      expect(ContentDue.guideDue(storage, DateTime.now()), isTrue);
      expect(ContentDue.guidesDue(storage), {theirs});
      final cues = <GuideUpdateProgress?>[];
      s.updating.addListener(() => cues.add(s.updating.value));
      final read = s.lastUpdated;
      expect(
          await online(() => s.refreshOnce(sources(),
              due: () => ContentDue.guidesDue(storage))),
          isTrue);
      expect(asked, [theirs]);
      expect(cues, isEmpty);
      expect(s.lastUpdated, read, reason: 'the profile\'s own time');
      expect((await stored())[mine], {'a.us', 'b.us'},
          reason: 'the channels they share stay the profile\'s');
      expect(ContentDue.guideDue(storage, DateTime.now()), isFalse);
    });

    test('everything is due: one update of all, the profile\'s first',
        () async {
      await household();
      await everyoneRead(const Duration(hours: 10));
      final s = start();
      expect(ContentDue.guidesDue(storage), all);
      await online(() =>
          s.refreshOnce(sources(), due: () => ContentDue.guidesDue(storage)));
      expect(asked, [mine, mine2, theirs]);
      expect(ContentDue.guideDue(storage, DateTime.now()), isFalse);
    });

    test('nothing due: a set time still reads every guide', () async {
      await household();
      await everyoneRead(const Duration(hours: 1));
      expect(ContentDue.guideDue(storage, DateTime.now()), isFalse);
      final s = start();
      await online(() => s.refreshOnce(sources()));
      expect(asked, [mine, mine2, theirs]);
    });

    test('a dead guide of another profile waits 3 h between tries', () async {
      await household();
      await everyoneRead(const Duration(hours: 10));
      await readAt(mine, const Duration(hours: 1));
      await readAt(mine2, const Duration(hours: 1));
      sends[theirs] = null;
      final s = start();
      expect(
          await online(() => s.refreshOnce(sources(),
              due: () => ContentDue.guidesDue(storage))),
          isFalse);
      expect(s.debugRetryUrls, isEmpty);
      expect(ContentDue.guideDue(storage, DateTime.now()), isFalse);
      expect(
          ContentDue.guideDue(
              storage, DateTime.now().add(const Duration(hours: 4))),
          isTrue);
    });

    test('the first update after the app updated: the others stay due',
        () async {
      await household();
      final before = DateTime.now().subtract(const Duration(hours: 10));
      await storage.setEpgLastUpdated(before);
      expect(storage.getGuideTimes(), isNull);
      expect(ContentDue.guidesDue(storage), all);
      await online(start().refreshAll);
      expect(asked, [mine, mine2]);
      expect(ContentDue.guidesDue(storage), {theirs});
    });

    test('the manager says the same as the saved setup', () async {
      await household();
      final temp = await Directory.systemTemp.createTemp('vesper_guides_');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
              const MethodChannel('plugins.flutter.io/path_provider'),
              (_) async => temp.path);
      final catalog = CatalogDatabase(databasePath: '${temp.path}/catalog.db');
      final manager = PlaylistManager(storage, catalog);
      await manager.init();
      addTearDown(() async {
        manager.dispose();
        await catalog.close();
        await temp.delete(recursive: true);
      });
      final guides = manager.profileGuides();
      expect(guides.own, {mine, mine2});
      expect(guides.all, all);
      expect(manager.epgSources().map((s) => s.url), [mine, mine2, theirs]);
      final saved = GuideTimes.ofDevice(storage);
      expect(saved.own, guides.own);
      expect(saved.all, guides.all);
    });
  });

  test('a playlist without a guide of its own: every guide is read', () {
    PlaylistProfile p(String id, String? guide) => PlaylistProfile(
        id: id,
        name: id,
        mode: 'm3u',
        m3uUrl: 'http://$id/list.m3u',
        epgUrl: guide,
        sortOrder: 0,
        createdAt: DateTime(2026));
    final here = [p('1', mine), p('2', null), p('3', theirs)];
    expect(GuideTimes.of(shown: here.take(1), here: here).own, {mine});
    expect(GuideTimes.of(shown: here.take(2), here: here).own, {mine, theirs});
  });

  test('the saved times never hold a guide link', () async {
    await everyoneRead(const Duration(hours: 1));
    expect(storage.getGuideTimes(), isNot(contains('http')));
  });
}
