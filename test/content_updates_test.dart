import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/playlist_profile.dart';
import 'package:nox_iptv/models/xtream_category.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/content_updates.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/playlist_session.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/xtream_api_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Settings > Startup > Update while VesperTV is closed: what's due comes
/// from the saved times alone, the runner does the guide then the due
/// playlists, and a stopped run never counts as a full sync.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late StorageService storage;
  final now = DateTime(2026, 11, 16, 12);

  PlaylistProfile playlist(String id,
          {String mode = 'xtream', String? epg, bool enabled = true}) =>
      PlaylistProfile(
          id: id,
          name: id,
          mode: mode,
          epgUrl: epg,
          enabled: enabled,
          sortOrder: 0,
          syncFrequencyHours: 6,
          createdAt: DateTime(2026));

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    storage = StorageService();
    await storage.init();
    await storage.setRefreshInterval(180);
  });

  group('ContentDue', () {
    test('nothing configured: nothing due', () {
      expect(ContentDue.guideDue(storage, now), isFalse);
      expect(ContentDue.playlistsDue(storage, now), 0);
      expect(ContentDue.next(storage, now), isNull);
    });

    test('a guide never refreshed and a playlist never synced are due',
        () async {
      await storage.setPlaylists([playlist('a', epg: 'http://x/epg.xml')]);
      expect(ContentDue.guideDue(storage, now), isTrue);
      expect(ContentDue.playlistsDue(storage, now), 1);
    });

    // Owner, 2026-12-03: with Every hour picked, the closed app updates
    // the guide every 3 hours at most (the app's own timer stays hourly).
    test('Every hour: closed, the guide is due every 3 hours at most',
        () async {
      // M3U: no playlist sync due, only the guide.
      await storage
          .setPlaylists([playlist('a', mode: 'm3u', epg: 'http://x/epg.xml')]);
      await storage.setRefreshInterval(60);
      expect(storage.getRefreshInterval(), 60);
      await storage.setEpgLastUpdated(now);
      expect(ContentDue.guideInterval(storage), const Duration(hours: 3));
      expect(ContentDue.guideDue(storage, now.add(const Duration(hours: 1))),
          isFalse);
      expect(
          ContentDue.guideDue(
              storage, now.add(const Duration(hours: 2, minutes: 59))),
          isFalse);
      expect(ContentDue.guideDue(storage, now.add(const Duration(hours: 3))),
          isTrue);
      expect(ContentDue.next(storage, now), now.add(const Duration(hours: 3)));
      // Longer intervals are kept as they are.
      await storage.setRefreshInterval(720);
      expect(ContentDue.guideInterval(storage), const Duration(hours: 12));
      expect(ContentDue.guideDue(storage, now.add(const Duration(hours: 3))),
          isFalse);
    });

    test('recent ones are not, and next is the earliest', () async {
      await storage.setPlaylists([
        playlist('a', epg: 'http://x/epg.xml'),
        playlist('b'),
      ]);
      await storage.setEpgLastUpdated(now.subtract(const Duration(hours: 1)));
      await storage.setLastFullSyncAt(
          'a', now.subtract(const Duration(hours: 3)));
      await storage.setLastFullSyncAt(
          'b', now.subtract(const Duration(hours: 1)));
      expect(ContentDue.guideDue(storage, now), isFalse);
      expect(ContentDue.playlistsDue(storage, now), 0);
      // a: 6 h after its sync less 1.5 h early (a quarter of 6 h) = 1.5 h
      // from now; the guide: 2 h; b: 3.5 h.
      expect(ContentDue.next(storage, now),
          now.add(const Duration(hours: 1, minutes: 30)));
      expect(
          ContentDue.playlistsDue(storage, now.add(const Duration(hours: 2))),
          1);
      expect(ContentDue.guideDue(storage, now.add(const Duration(hours: 2))),
          isTrue);
    });

    // Owner, 2026-11-27: "I still get the update content prompt on launch".
    // A sync starts the next interval, so one done at launch came due again
    // right around the next launch: the job syncs a little before.
    test('the job syncs a playlist before it is due, not at launch', () async {
      expect(ContentDue.earlyFor(const Duration(hours: 1)),
          const Duration(minutes: 15));
      expect(ContentDue.earlyFor(const Duration(hours: 6)),
          const Duration(hours: 1, minutes: 30));
      // Owner, 2026-12-10: a quarter of the interval, at most 12 h.
      expect(ContentDue.earlyFor(const Duration(days: 1)),
          const Duration(hours: 6));
      expect(ContentDue.earlyFor(const Duration(hours: 72)),
          const Duration(hours: 12));
      expect(ContentDue.earlyFor(const Duration(days: 7)),
          const Duration(hours: 12));

      await storage.setPlaylists([
        PlaylistProfile(
            id: 'daily',
            name: 'daily',
            mode: 'xtream',
            enabled: true,
            sortOrder: 0,
            syncFrequencyHours: 24,
            createdAt: DateTime(2026)),
      ]);
      // Synced at last night's launch, 22 h ago: the launch check says not
      // due for 2 more hours; the job already takes it.
      await storage.setLastFullSyncAt(
          'daily', now.subtract(const Duration(hours: 22)));
      expect(ContentDue.playlistsDue(storage, now), 1);
      expect(ContentDue.next(storage, now),
          now.subtract(const Duration(hours: 4)));
      // 17 h ago: not yet (the job's time, 6 h early, is 1 h away).
      await storage.setLastFullSyncAt(
          'daily', now.subtract(const Duration(hours: 17)));
      expect(ContentDue.playlistsDue(storage, now), 0);
      expect(ContentDue.next(storage, now), now.add(const Duration(hours: 1)));
    });

    test('disabled playlists and M3U playlists never sync', () async {
      await storage.setPlaylists([
        playlist('off', enabled: false, epg: 'http://x/off.xml'),
        playlist('m3u', mode: 'm3u'),
      ]);
      expect(ContentDue.playlistsDue(storage, now), 0);
      // The disabled one's guide doesn't count either.
      expect(ContentDue.guideDue(storage, now), isFalse);
    });
  });

  // Owner, 2026-12-10: VesperTV on screen all day, the job skipped every
  // hour, the next launch asked "Update content now?". "Playing = in use".
  group('on screen (runInApp onScreen)', () {
    test('not in use: runs the guide and the due playlists', () async {
      await storage.setPlaylists([playlist('a', epg: 'http://x/epg.xml')]);
      final steps = <String>[];
      final outcome = await ContentUpdates.runInApp(
        storage: storage,
        onScreen: true,
        inUse: () => null,
        refreshGuide: () async {
          steps.add('guide');
          return true;
        },
        syncPlaylists: (stop) async {
          steps.add('sync');
          return (1, 1);
        },
      );
      expect(steps, ['guide', 'sync']);
      expect(outcome.result, 'ok');
      expect(ContentUpdates.lastInUse, isNull);
      expect(ContentUpdates.screenDiagnostics(storage),
          contains('not in use, ran'));
    });

    test('in use: busy at once, nothing runs', () async {
      await storage.setPlaylists([playlist('a', epg: 'http://x/epg.xml')]);
      final outcome = await ContentUpdates.runInApp(
        storage: storage,
        onScreen: true,
        inUse: () => 'player',
        refreshGuide: () async => fail('no guide'),
        syncPlaylists: (stop) async => fail('no sync'),
      );
      expect(outcome.result, 'busy(in_use)');
      expect(ContentUpdates.screenDiagnostics(storage),
          contains('in use (player)'));
    });

    test('a key press mid-run stops it between steps', () async {
      await storage.setPlaylists([playlist('a', epg: 'http://x/epg.xml')]);
      String? why;
      var stopSeen = false;
      final outcome = await ContentUpdates.runInApp(
        storage: storage,
        onScreen: true,
        inUse: () => why,
        refreshGuide: () async {
          why = 'remote 0 min ago'; // the viewer pressed a key
          return true;
        },
        syncPlaylists: (stop) async {
          stopSeen = stop();
          return (0, 1);
        },
      );
      expect(stopSeen, isFalse, reason: 'the sync never started');
      expect(outcome.result, 'stopped(in_use)');
      expect(outcome.guide, 'updated');
      expect(outcome.synced, 0, reason: 'not a full sync');
    });

    test('hidden (not on screen): in use is not asked', () async {
      await storage.setPlaylists([playlist('a', epg: 'http://x/epg.xml')]);
      final outcome = await ContentUpdates.runInApp(
        storage: storage,
        inUse: () => 'recording',
        refreshGuide: () async => true,
        syncPlaylists: (stop) async => (1, 1),
      );
      expect(outcome.result, 'ok');
    });

    test('the early window: 72 h, 24 h and 6 h playlists', () async {
      PlaylistProfile every(String id, int hours) => PlaylistProfile(
          id: id,
          name: id,
          mode: 'xtream',
          enabled: true,
          sortOrder: 0,
          syncFrequencyHours: hours,
          createdAt: DateTime(2026));
      await storage.setPlaylists([every('h72', 72), every('h24', 24), every('h6', 6)]);
      final last = now.subtract(const Duration(hours: 1));
      for (final id in ['h72', 'h24', 'h6']) {
        await storage.setLastFullSyncAt(id, last);
      }
      final due = ContentDue.playlists(storage);
      expect(due['h72'], last.add(const Duration(hours: 60)));
      expect(due['h24'], last.add(const Duration(hours: 18)));
      expect(due['h6'], last.add(const Duration(hours: 4, minutes: 30)));
      expect(ContentUpdates.screenDiagnostics(storage),
          allOf(contains('72 h -> 12 h early'), contains('24 h -> 6 h early'),
              contains('6 h -> 1.5 h early')));
    });
  });

  group('ContentUpdateRunner', () {
    test('nothing due: loads nothing', () async {
      var prepared = false;
      final outcome = await ContentUpdateRunner(
        storage: storage,
        prepare: () async => prepared = true,
        refreshGuide: () async => fail('no guide'),
        syncPlaylists: () async => fail('no sync'),
        now: () => now,
      ).run();
      expect(outcome.result, 'nothing_due');
      expect(prepared, isFalse);
    });

    test('guide first, then the due playlists', () async {
      await storage.setPlaylists([playlist('a', epg: 'http://x/epg.xml')]);
      final steps = <String>[];
      final outcome = await ContentUpdateRunner(
        storage: storage,
        prepare: () async => steps.add('prepare'),
        refreshGuide: () async {
          steps.add('guide');
          return true;
        },
        syncPlaylists: () async {
          steps.add('sync');
          return (1, 1);
        },
        now: () => now,
      ).run();
      expect(steps, ['prepare', 'guide', 'sync']);
      expect(outcome.toJson(),
          {'result': 'ok', 'guide': 'updated', 'synced': 1, 'due': 1});
    });

    test('a failed guide or an unfinished playlist is partial', () async {
      await storage.setPlaylists([playlist('a', epg: 'http://x/epg.xml')]);
      final outcome = await ContentUpdateRunner(
        storage: storage,
        refreshGuide: () async => false,
        syncPlaylists: () async => (0, 1),
        now: () => now,
      ).run();
      expect(outcome.result, 'partial');
      expect(outcome.guide, 'failed');
    });

    test('stopped (the app opened): nothing more starts', () async {
      await storage.setPlaylists([playlist('a', epg: 'http://x/epg.xml')]);
      final outcome = await ContentUpdateRunner(
        storage: storage,
        stopReason: () => 'app_opened',
        refreshGuide: () async => fail('no guide'),
        syncPlaylists: () async => fail('no sync'),
        now: () => now,
      ).run();
      expect(outcome.toJson(), {
        'result': 'stopped(app_opened)',
        'guide': 'stopped',
        'synced': 0,
        'due': 1
      });
    });
  });

  group('PlaylistSession stop', () {
    late Directory temp;
    late HttpServer server;
    CatalogDatabase? catalog;

    setUp(() async {
      HttpOverrides.global = null; // the test binding fakes HTTP otherwise
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      temp = await Directory.systemTemp.createTemp('vesper-closed-');
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        request.response
          ..headers.contentType = ContentType.json
          ..write('[]')
          ..close();
      });
    });

    tearDown(() async {
      await server.close(force: true);
      await catalog?.close();
      await temp.delete(recursive: true);
    });

    PlaylistSession session() {
      final s = PlaylistSession(
          profile: playlist('p'),
          storage: storage,
          catalogDb: catalog =
              CatalogDatabase(databasePath: '${temp.path}/catalog.db'),
          favoriteIds: () => {},
          favoriteSeriesIds: () => {},
          isRestrictedViewer: () => false,
          onNotify: () {});
      s.xtreamApi = XtreamApiService(
          server: 'http://127.0.0.1:${server.port}',
          username: 'u',
          password: 'p',
          playlistId: 'p');
      s.vodCategories = [
        for (var i = 0; i < 12; i++) XtreamCategory(id: '$i', name: 'Movies $i')
      ];
      return s;
    }

    test('a stopped pass is not a full sync', () async {
      final s = session();
      var asked = 0;
      final done = await s.refreshAllCategories(stop: () => ++asked > 3);
      expect(done, isFalse);
      expect(storage.getLastFullSyncAt('p'), isNull);
      expect(s.needsFullSync(), isTrue);
    });

    test('a pass that runs to the end is', () async {
      final s = session();
      expect(await s.refreshAllCategories(stop: () => false), isTrue);
      expect(storage.getLastFullSyncAt('p'), isNotNull);
      expect(s.needsFullSync(), isFalse);
    });

    test('due early for the job: needsFullSync(early:)', () async {
      final s = session();
      await storage.setLastFullSyncAt(
          'p', DateTime.now().subtract(const Duration(hours: 5)));
      expect(s.needsFullSync(), isFalse);
      expect(s.needsFullSync(early: const Duration(hours: 1, minutes: 30)),
          isTrue);
    });

    // Send logs (onn 4K Pro, SHIELD): "app result=partial playlists=0/1
    // took=0s" every hour. With the app hidden, the launch's catalog warm-up
    // was still going and a forced pass gave up at once.
    test('a forced pass waits for the warm-up running, then updates', () async {
      final s = session();
      s.isWarmingCatalog = true;
      final pass = s.refreshAllCategories(stop: () => false);
      await Future<void>.delayed(const Duration(milliseconds: 700));
      expect(storage.getLastFullSyncAt('p'), isNull);
      s.isWarmingCatalog = false;
      expect(await pass, isTrue);
      expect(storage.getLastFullSyncAt('p'), isNotNull);
    });

    test('stopped while it waits for the warm-up: not a full sync', () async {
      final s = session();
      s.isWarmingCatalog = true;
      var asked = 0;
      expect(await s.refreshAllCategories(stop: () => ++asked > 2), isFalse);
      expect(storage.getLastFullSyncAt('p'), isNull);
    });
  });

  group('in the app (Back left it running)', () {
    test('the job waits for the full sync already running', () async {
      final manager = PlaylistManager(storage, CatalogDatabase());
      addTearDown(manager.dispose);
      final release = Completer<void>();
      final running = manager.debugRunAsFullSync(() => release.future);
      var done = false;
      final job = manager
          .runDueCatalogSync(stop: () => false)
          .whenComplete(() => done = true);
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      expect(done, isFalse, reason: 'it gave up at once before');
      release.complete();
      await running;
      expect(await job, (0, 0));
    });

    test('the job stopping while it waits returns', () async {
      final manager = PlaylistManager(storage, CatalogDatabase());
      addTearDown(manager.dispose);
      final release = Completer<void>();
      final running = manager.debugRunAsFullSync(() => release.future);
      expect(await manager.runDueCatalogSync(stop: () => true), (0, 0));
      release.complete();
      await running;
    });
  });
}
