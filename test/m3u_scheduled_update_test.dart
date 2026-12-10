import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/playlist_profile.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/content_updates.dart';
import 'package:nox_iptv/services/m3u_parser.dart';
import 'package:nox_iptv/services/m3u_refusal.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/playlist_session.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/xtream_switch.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// An M3U link is read again on a schedule like an Xtream login's catalog
/// (Dwayne's EPGenius list on Google Drive, 2026-12-10), and a bad answer
/// (Drive's web page, an empty or cut list) never replaces the saved list.
class _RealHttp extends HttpOverrides {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  String list(int n) => '#EXTM3U\n${[
        for (var i = 0; i < n; i++)
          '#EXTINF:-1 tvg-id="c$i" group-title="Live",Channel $i\n'
              'http://x/$i.ts\n'
      ].join()}';

  late HttpServer server;
  late String base;
  // What the next request to /list answers.
  var answer = list(3);
  var status = 200;

  setUpAll(() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    base = 'http://127.0.0.1:${server.port}';
    server.listen((req) async {
      req.response.statusCode = status;
      req.response.write(answer);
      await req.response.close();
    });
  });
  tearDownAll(() => server.close(force: true));

  late StorageService storage;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    storage = StorageService();
    await storage.init();
    answer = list(3);
    status = 200;
  });

  PlaylistProfile m3u(
          {String id = 'p',
          String? url,
          bool file = false,
          int hours = 24,
          bool enabled = true}) =>
      PlaylistProfile(
          id: id,
          name: id,
          mode: 'm3u',
          m3uUrl: url,
          localFile: file,
          sortOrder: 0,
          createdAt: DateTime(2026),
          syncFrequencyHours: hours,
          enabled: enabled);

  PlaylistSession session(PlaylistProfile p) => PlaylistSession(
      profile: p,
      storage: storage,
      catalogDb: CatalogDatabase(),
      favoriteIds: () => {},
      favoriteSeriesIds: () => {},
      isRestrictedViewer: () => false,
      onNotify: () {});

  /// The Send log lines [body] prints.
  Future<List<String>> logged(Future<void> Function() body) async {
    final lines = <String>[];
    final previous = debugPrint;
    debugPrint = (message, {wrapWidth}) {
      if (message != null) lines.add(message);
    };
    try {
      await body();
    } finally {
      debugPrint = previous;
    }
    return lines;
  }

  Future<void> daysAgo(String id, int days) => storage.setLastFullSyncAt(
      id, DateTime.now().subtract(Duration(days: days)));

  group('due', () {
    test('an M3U link starts its interval at the first look, then is due',
        () async {
      final s = session(m3u(url: '$base/list', hours: 6));
      expect(s.updatesOnSchedule, isTrue);
      // A link from before links had a schedule has no saved time: not due
      // at the launch after the update; its interval starts now.
      expect(storage.getLastFullSyncAt('p'), isNull);
      expect(s.needsFullSync(), isFalse);
      expect(storage.getLastFullSyncAt('p'), isNotNull);
      expect(s.needsFullSync(), isFalse);
      await storage.setLastFullSyncAt(
          'p', DateTime.now().subtract(const Duration(hours: 5)));
      expect(s.needsFullSync(), isFalse);
      // The closed-app job comes a quarter of the interval early.
      expect(s.needsFullSync(early: const Duration(hours: 2)), isTrue);
      await storage.setLastFullSyncAt(
          'p', DateTime.now().subtract(const Duration(hours: 7)));
      expect(s.needsFullSync(), isTrue);
    });

    test('an Xtream login with no saved time is still due at once', () {
      final x = session(PlaylistProfile(
          id: 'x',
          name: 'x',
          mode: 'xtream',
          xtreamServer: 'http://panel.example',
          xtreamUsername: 'u',
          xtreamPassword: 'p',
          sortOrder: 0,
          createdAt: DateTime(2026)));
      expect(x.needsFullSync(), isTrue);
      expect(storage.getLastFullSyncAt('x'), isNull,
          reason: 'only M3U links are seeded');
    });

    test('a playlist from a file, or with no link, is never due', () {
      expect(
          session(m3u(url: 'file:///x/list.m3u', file: true)).needsFullSync(),
          isFalse);
      expect(
          session(m3u(url: '$base/list', file: true)).needsFullSync(), isFalse);
      expect(session(m3u()).needsFullSync(), isFalse);
    });

    test('the closed-app job counts M3U links, not files', () async {
      await storage.setPlaylists([
        m3u(id: 'link', url: '$base/list'),
        m3u(id: 'file', url: 'file:///x/list.m3u', file: true),
        m3u(id: 'off', url: '$base/off', enabled: false),
      ]);
      await storage.setM3uEntries('link', 3);
      final due = ContentDue.playlists(storage);
      expect(due.keys, ['link']);
      // A link from before the schedule: its interval starts now.
      expect(ContentDue.playlistsDue(storage, DateTime.now()), 0);
      expect(
          ContentDue.playlistsDue(
              storage, DateTime.now().add(const Duration(days: 1))),
          1);
      await daysAgo('link', 3);
      expect(ContentDue.playlistsDue(storage, DateTime.now()), 1);
    });

    test('the closed-app job leaves a big or unknown saved list to launch',
        () async {
      await storage.setPlaylists([m3u(id: 'link', url: '$base/list')]);
      await daysAgo('link', 3);
      expect(ContentDue.playlists(storage), isEmpty,
          reason: 'its size is not known yet');
      await storage.setM3uEntries('link', 50001);
      expect(ContentDue.playlists(storage), isEmpty);
      await storage.setM3uEntries('link', 50000);
      expect(ContentDue.playlists(storage).keys, ['link']);
    });
  });

  group('a bad answer keeps the saved list', () {
    Future<PlaylistSession> loaded(int entries) async {
      answer = list(entries);
      final s = session(m3u(url: '$base/list'));
      await s.loadFromUrl('$base/list');
      expect(s.channels, hasLength(entries));
      expect(s.error, isNull);
      // A download starts the next interval.
      expect(storage.getLastFullSyncAt('p'), isNotNull);
      // ... which is long past now.
      await daysAgo('p', 3);
      return s;
    }

    /// A refused update may be tried again after min(interval, 2 h).
    Future<void> waitOut(String id) async {
      final r = storage.getM3uRefusal(id)!;
      await storage.setM3uRefusal(
          id,
          M3uRefusal(
              at: r.at.subtract(const Duration(hours: 3)),
              kind: r.kind,
              size: r.size,
              saved: r.saved,
              count: r.count));
    }

    Future<void> keeps(PlaylistSession s, String why) async {
      final before = storage.getLastFullSyncAt('p');
      final entries = s.channels.length;
      late bool done;
      final lines = await logged(() async {
        done = await s.runScheduledM3uUpdate();
      });
      expect(done, isFalse);
      expect(s.channels, hasLength(entries));
      expect(s.error, isNull, reason: 'the playlist does not show an error');
      expect(storage.getLastFullSyncAt('p'), before,
          reason: 'the saved update time stays');
      expect(storage.getM3uRefusal('p'), isNotNull);
      final line = lines.singleWhere((l) => l.startsWith('M3uUpdate:'));
      expect(line, startsWith('M3uUpdate: kept the saved list: '));
      expect(line, contains(why));
      expect(line, isNot(contains('127.0.0.1')));
      expect(line, isNot(contains('http')));
    }

    test('Google Drive\'s web page', () async {
      final s = await loaded(3);
      answer = '<!DOCTYPE html><html><body>Google Drive can\'t scan this '
          'file for viruses.</body></html>';
      await keeps(s, 'web page');
      expect(storage.getM3uRefusal('p')!.kind, 'html');
    });

    test('a web page behind a byte order mark', () async {
      final s = await loaded(3);
      answer = '﻿<!DOCTYPE html><html></html>';
      await keeps(s, 'web page');
    });

    test('an empty answer, and a list with no entry in it', () async {
      final s = await loaded(3);
      answer = '';
      await keeps(s, 'no playlist entries');
      expect(storage.getM3uRefusal('p')!.kind, 'empty');
      answer = '#EXTM3U\n';
      await keeps(s, 'no playlist entries');
    });

    test('an error status', () async {
      final s = await loaded(3);
      status = 403;
      answer = 'quota exceeded';
      await keeps(s, 'HTTP 403');
      expect(storage.getM3uRefusal('p')!.kind, 'other');
    });

    test('a refused update waits min(interval, 2 h), not every check',
        () async {
      final s = await loaded(3);
      answer = '<html>quota</html>';
      expect(s.needsFullSync(), isTrue);
      await s.runScheduledM3uUpdate();
      expect(s.needsFullSync(), isFalse, reason: 'tried a moment ago');
      await waitOut('p');
      expect(s.needsFullSync(), isTrue, reason: 'two hours later');
      // A short interval waits for itself.
      final quick = session(m3u(id: 'q', url: '$base/list', hours: 1));
      await daysAgo('q', 1);
      await storage.setM3uRefusal(
          'q',
          M3uRefusal(
              at: DateTime.now().subtract(const Duration(minutes: 70)),
              kind: 'html'));
      expect(quick.needsFullSync(), isTrue);
    });

    test('a list that lost four fifths of itself (a cut download)', () async {
      final s = await loaded(200);
      answer = list(20);
      await keeps(s, 'much smaller');
      expect(storage.getM3uRefusal('p')!.kind, 'cut');
      expect(storage.getM3uRefusal('p')!.count, 1);
      // A real change is taken: 200 -> 120 entries.
      await waitOut('p');
      answer = list(120);
      late bool done;
      final lines = await logged(() async {
        done = await s.runScheduledM3uUpdate();
      });
      expect(done, isTrue);
      expect(s.channels, hasLength(120));
      expect(s.needsFullSync(), isFalse);
      expect(storage.getM3uRefusal('p'), isNull, reason: 'cleared');
      expect(lines.where((l) => l.startsWith('M3uUpdate: 200 -> 120 entries')),
          hasLength(1));
    });

    test('the same smaller list three times in a row is the new list',
        () async {
      final s = await loaded(200);
      answer = list(20);
      await keeps(s, 'much smaller');
      await waitOut('p');
      // 22 is within a tenth of 20: the second answer of that size.
      answer = list(22);
      await keeps(s, 'much smaller');
      expect(storage.getM3uRefusal('p')!.count, 2);
      await waitOut('p');
      late bool done;
      final lines = await logged(() async {
        done = await s.runScheduledM3uUpdate();
      });
      expect(done, isTrue, reason: 'a lineup that really was cut');
      expect(s.channels, hasLength(22));
      expect(storage.getM3uRefusal('p'), isNull);
      expect(lines.any((l) => l.startsWith('M3uUpdate: took the smaller list')),
          isTrue);
    });

    test('another smaller size starts the count again', () async {
      final s = await loaded(200);
      answer = list(20);
      await keeps(s, 'much smaller');
      await waitOut('p');
      answer = list(30);
      await keeps(s, 'much smaller');
      expect(storage.getM3uRefusal('p')!.count, 1);
    });

    test('a good answer replaces the list and restarts the interval', () async {
      final s = await loaded(3);
      answer = list(5);
      late bool done;
      final lines = await logged(() async {
        done = await s.runScheduledM3uUpdate();
      });
      expect(done, isTrue);
      expect(s.channels, hasLength(5));
      expect(s.needsFullSync(), isFalse);
      expect(lines.singleWhere((l) => l.startsWith('M3uUpdate:')),
          matches(r'^M3uUpdate: 3 -> 5 entries, took \d+ s$'));
    });
  });

  test('M3uRefusal round trips and ignores a damaged value', () {
    final r = M3uRefusal(
        at: DateTime.fromMillisecondsSinceEpoch(1700000000000),
        kind: 'cut',
        size: 20,
        saved: 200,
        count: 2);
    final back = M3uRefusal.fromJsonString(
        '{"at":1700000000000,"kind":"cut","size":20,"saved":200,"count":2}')!;
    expect((back.kind, back.size, back.saved, back.count),
        (r.kind, r.size, r.saved, r.count));
    expect(M3uRefusal.fromJsonString('nonsense'), isNull);
    expect(M3uRefusal.fromJsonString(null), isNull);
    expect(M3uRefusal.least(40, null), 40);
    expect(M3uRefusal.least(null, r), isNull);
    expect(M3uRefusal.least(40, r), 18);
  });

  test('a manual download of a web page still says so', () async {
    answer = '<html>sign in</html>';
    final s = session(m3u(url: '$base/list'));
    await s.loadFromUrl('$base/list');
    expect(s.error, contains('web page'));
    expect(s.channels, isEmpty);
    // (flutter test answers every request of its own zone with HTTP 400.)
    await HttpOverrides.runWithHttpOverrides(() async {
      await expectLater(M3uParser.fetchAndParse('$base/list', playlistId: 'p'),
          throwsA(isA<M3uBadReplyError>()));
      // The saved copy read back at launch is taken as it is, even empty.
      final dir = await Directory.systemTemp.createTemp('m3u_saved_');
      addTearDown(() => dir.delete(recursive: true));
      final saved = File('${dir.path}/saved.m3u')..writeAsStringSync('');
      expect(
          await M3uParser.fetchAndParse(saved.uri.toString(),
              playlistId: 'p', verifyReply: false),
          isEmpty);
      await expectLater(
          M3uParser.fetchAndParse(saved.uri.toString(), playlistId: 'p'),
          throwsA(isA<M3uBadReplyError>()));
      // A byte order mark in front of a real list is no web page.
      saved.writeAsStringSync('﻿${list(2)}');
      expect(
          await M3uParser.fetchAndParse(saved.uri.toString(), playlistId: 'p'),
          hasLength(2));
    }, _RealHttp());
  });

  group('the manager', () {
    late Directory temp;
    late PlaylistManager manager;
    late List<String> asked;

    setUp(() async {
      temp = await Directory.systemTemp.createTemp('m3u_scheduled_');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
              const MethodChannel('plugins.flutter.io/path_provider'),
              (_) async => temp.path);
      // The catalog database and the import isolate, for real.
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      await databaseFactory.setDatabasesPath(temp.path);
      // The Xtream switch is asked for, and the panel says no.
      asked = [];
      XtreamSwitch.debugCheck = (server, user, pass, id) async {
        asked.add(id);
        throw const SocketException('refused');
      };
      addTearDown(() async {
        XtreamSwitch.debugCheck = null;
        // The database files may still be open on Windows.
        try {
          await temp.delete(recursive: true);
        } catch (_) {}
      });
    });

    Future<void> start(List<PlaylistProfile> profiles) async {
      await storage.setPlaylists(profiles);
      manager = PlaylistManager(storage, CatalogDatabase());
      addTearDown(manager.dispose);
      await manager.init();
    }

    test('updates due M3U links at launch and in the closed-app job', () async {
      answer = list(3);
      await start([
        m3u(id: 'link', url: '$base/list'),
        m3u(id: 'file', url: 'file:///x/list.m3u', file: true),
      ]);
      // A link from before the schedule: not due at this launch.
      expect(manager.needsFullSync(), isFalse);
      await daysAgo('link', 3);
      expect(manager.needsFullSync(), isTrue);
      // The launch sync reads due links, only those.
      answer = list(3);
      await manager.runFullCatalogSync(dueM3u: true);
      expect(manager.needsFullSync(), isFalse);
      expect(storage.getM3uEntries('link'), 3,
          reason: 'its size is kept for the closed-app job');
      // The closed-app job: one due, one updated.
      await daysAgo('link', 3);
      answer = list(4);
      final (synced, due) =
          await manager.runDueCatalogSync(early: true, closedApp: true);
      expect((synced, due), (1, 1));
      expect(manager.needsFullSync(), isFalse);
      expect(storage.getM3uEntries('link'), 4);
      // A bad answer: the saved list stays and it is not due again at once.
      await daysAgo('link', 3);
      answer = '<html>quota</html>';
      await manager.runFullCatalogSync(dueM3u: true);
      expect(manager.needsFullSync(), isFalse,
          reason: 'a refused update waits min(interval, 2 h)');
      expect(manager.m3uRefusalOf('link')!.kind, 'html');
      final r = manager.m3uRefusalOf('link')!;
      await storage.setM3uRefusal(
          'link',
          M3uRefusal(
              at: r.at.subtract(const Duration(hours: 3)), kind: r.kind));
      expect(manager.needsFullSync(), isTrue);
      answer = list(6);
      await manager.runFullCatalogSync(dueM3u: true);
      expect(manager.needsFullSync(), isFalse);
      expect(manager.m3uRefusalOf('link'), isNull);
    });

    test('only launch and Update Content switch a link to its Xtream login',
        () async {
      answer = list(3);
      final link = '$base/get.php?username=u&password=p&type=m3u_plus';
      await start([m3u(id: 'link', url: link)]);
      await manager.runFullCatalogSync(dueM3u: true);
      await storage.setM3uEntries('link', 3);
      asked.clear();
      manager.debugForgetXtreamAsked();
      await daysAgo('link', 3);
      final (synced, _) =
          await manager.runDueCatalogSync(early: true, closedApp: true);
      expect(synced, 1);
      expect(asked, isEmpty, reason: 'the closed-app job never switches');
      // (A refusal is remembered for a week per link: forget it.)
      await storage.setXtreamSwitchChecked('link', 'other link');
      manager.debugForgetXtreamAsked();
      await daysAgo('link', 3);
      await manager.runFullCatalogSync(dueM3u: true);
      expect(asked, ['link'], reason: 'the launch sync does');
    });

    test('the closed-app job leaves a big list to the launch, and says so',
        () async {
      await start([m3u(id: 'big', url: '$base/list')]);
      await daysAgo('big', 3);
      await storage.setM3uEntries('big', 120000);
      late (int, int) result;
      final lines = await logged(() async {
        result = await manager.runDueCatalogSync(early: true, closedApp: true);
      });
      expect(result, (0, 0));
      expect(
          lines.where((l) =>
              l.startsWith('M3uUpdate: "big" is due but has 120000 entries') &&
              l.endsWith('left for the next launch')),
          hasLength(1));
      expect(lines.join(), isNot(contains('127.0.0.1')));
      // The launch takes it.
      expect(manager.needsFullSync(), isTrue);
    });
  });
}
