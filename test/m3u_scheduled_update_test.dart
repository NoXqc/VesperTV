import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/playlist_profile.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/content_updates.dart';
import 'package:nox_iptv/services/m3u_parser.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/playlist_session.dart';
import 'package:nox_iptv/services/storage_service.dart';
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

  group('due', () {
    test('an M3U link is due like an Xtream login: never, now, not yet',
        () async {
      final s = session(m3u(url: '$base/list', hours: 6));
      expect(s.updatesOnSchedule, isTrue);
      expect(s.needsFullSync(), isTrue);
      await storage.setLastFullSyncAt(
          'p', DateTime.now().subtract(const Duration(hours: 5)));
      expect(s.needsFullSync(), isFalse);
      // The closed-app job comes a quarter of the interval early.
      expect(s.needsFullSync(early: const Duration(hours: 2)), isTrue);
      await storage.setLastFullSyncAt(
          'p', DateTime.now().subtract(const Duration(hours: 7)));
      expect(s.needsFullSync(), isTrue);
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
      final due = ContentDue.playlists(storage);
      expect(due.keys, ['link']);
      expect(ContentDue.playlistsDue(storage, DateTime.now()), 1);
      await storage.setLastFullSyncAt('link', DateTime.now());
      expect(ContentDue.playlistsDue(storage, DateTime.now()), 0);
      expect(
          ContentDue.playlistsDue(
              storage, DateTime.now().add(const Duration(days: 1))),
          1);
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
      await storage.setLastFullSyncAt(
          'p', DateTime.now().subtract(const Duration(days: 3)));
      return s;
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
          reason: 'still due at the next check');
      expect(s.needsFullSync(), isTrue);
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
    });

    test('an empty answer, and a list with no entry in it', () async {
      final s = await loaded(3);
      answer = '';
      await keeps(s, 'no playlist entries');
      answer = '#EXTM3U\n';
      await keeps(s, 'no playlist entries');
    });

    test('an error status', () async {
      final s = await loaded(3);
      status = 403;
      answer = 'quota exceeded';
      await keeps(s, 'HTTP 403');
    });

    test('a list that lost four fifths of itself (a cut download)', () async {
      final s = await loaded(200);
      answer = list(20);
      await keeps(s, 'much smaller');
      // A real change is taken: 200 -> 120 entries.
      answer = list(120);
      late bool done;
      final lines = await logged(() async {
        done = await s.runScheduledM3uUpdate();
      });
      expect(done, isTrue);
      expect(s.channels, hasLength(120));
      expect(s.needsFullSync(), isFalse);
      expect(lines.where((l) => l.startsWith('M3uUpdate: 200 -> 120 entries')),
          hasLength(1));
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
    }, _RealHttp());
  });

  test('the manager updates due M3U links at launch and in the closed-app job',
      () async {
    final temp = await Directory.systemTemp.createTemp('m3u_scheduled_');
    addTearDown(() async {
      // The database files may still be open on Windows.
      try {
        await temp.delete(recursive: true);
      } catch (_) {}
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (_) async => temp.path);
    // The catalog database and the import isolate, for real.
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    await databaseFactory.setDatabasesPath(temp.path);
    answer = list(3);
    await storage.setPlaylists([
      m3u(id: 'link', url: '$base/list'),
      m3u(id: 'file', url: 'file:///x/list.m3u', file: true),
    ]);
    final manager = PlaylistManager(storage, CatalogDatabase());
    addTearDown(manager.dispose);
    await manager.init();
    await storage.setLastFullSyncAt(
        'link', DateTime.now().subtract(const Duration(days: 3)));
    expect(manager.needsFullSync(), isTrue);
    // The closed-app job: one due, one updated.
    answer = list(4);
    final (synced, due) = await manager.runDueCatalogSync(early: true);
    expect((synced, due), (1, 1));
    expect(manager.needsFullSync(), isFalse);
    // The launch sync reads due links too, only those.
    await storage.setLastFullSyncAt(
        'link', DateTime.now().subtract(const Duration(days: 3)));
    answer = '<html>quota</html>';
    await manager.runFullCatalogSync(dueM3u: true);
    expect(manager.needsFullSync(), isTrue,
        reason: 'a bad answer leaves it due');
    answer = list(6);
    await manager.runFullCatalogSync(dueM3u: true);
    expect(manager.needsFullSync(), isFalse);
  });
}
