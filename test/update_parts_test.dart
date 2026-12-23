// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/playlist_profile.dart';
import 'package:nox_iptv/models/viewer_profile.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/content_updates.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/playlist_session.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/update_parts.dart';
import 'package:nox_iptv/services/xtream_bulk_list.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Update content by part (Neon, GitHub: "VOD and Series are fairly stable,
/// Live TV needs several updates a day"): which of Live TV, Movies and TV
/// Shows an update reads, and Live TV's own interval.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late StorageService storage;
  final now = DateTime(2026, 12, 20, 12);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    storage = StorageService();
    await storage.init();
  });

  PlaylistProfile profile({
    bool live = true,
    bool vod = true,
    bool series = true,
    int? liveHours,
    int hours = 24,
    String id = 'p',
    String server = 'http://127.0.0.1:1',
  }) =>
      PlaylistProfile(
        id: id,
        name: id,
        mode: 'xtream',
        xtreamServer: server,
        xtreamUsername: 'u',
        xtreamPassword: 'p',
        sortOrder: 0,
        createdAt: DateTime(2026),
        syncFrequencyHours: hours,
        updateLive: live,
        updateVod: vod,
        updateSeries: series,
        liveSyncHours: liveHours,
      );

  group('the profile', () {
    test('a playlist nobody touched saves exactly what it always did', () {
      final json = profile().toJson();
      expect(json.containsKey('updateOff'), isFalse);
      expect(json.containsKey('liveSyncHours'), isFalse);
      final back = PlaylistProfile.fromJson(json);
      expect(back.updateLive && back.updateVod && back.updateSeries, isTrue);
      expect(back.liveSyncHours, isNull);
      expect(back.customUpdateParts, isFalse);
    });

    test('a playlist from an older build reads as every part on', () {
      final json = profile().toJson()
        ..remove('updateOff')
        ..remove('liveSyncHours');
      expect(PlaylistProfile.fromJson(json).customUpdateParts, isFalse);
    });

    test('the choices survive a save, an edit and an Edit login', () {
      final p = PlaylistProfile.fromJson(
          profile(vod: false, series: false, liveHours: 3).toJson());
      expect(p.updateLive, isTrue);
      expect(p.updateVod, isFalse);
      expect(p.updateSeries, isFalse);
      expect(p.liveSyncHours, 3);
      expect(p.customUpdateParts, isTrue);
      final renamed = p.copyWith(name: 'Renamed', autoSync: true);
      expect(renamed.updateVod, isFalse);
      expect(renamed.liveSyncHours, 3);
      final login = p.withLogin(
          name: 'p',
          mode: 'xtream',
          xtreamServer: 'http://other',
          xtreamUsername: 'u2',
          xtreamPassword: 'p2');
      expect(login.updateSeries, isFalse);
      expect(login.liveSyncHours, 3);
    });

    test('Live TV can follow the playlist\'s interval again', () {
      final p = profile(liveHours: 3);
      expect(p.copyWith(clearLiveSyncHours: true).liveSyncHours, isNull);
      expect(p.copyWith(updateLive: false).liveSyncHours, 3,
          reason: 'switching a part off keeps its interval');
    });

    test('a nonsense interval or list in the JSON is ignored', () {
      final json = profile().toJson()
        ..['liveSyncHours'] = 'often'
        ..['updateOff'] = 'live';
      final p = PlaylistProfile.fromJson(json);
      expect(p.liveSyncHours, isNull);
      expect(p.updateLive, isTrue);
    });
  });

  group('what is due', () {
    Future<void> lastFull(String id, Duration ago) =>
        storage.setLastFullSyncAt(id, now.subtract(ago));
    Future<void> lastLive(String id, Duration ago) =>
        storage.setLastLiveSyncAt(id, now.subtract(ago));

    test('never updated: everything is due', () {
      final due = UpdateSchedule.due(storage, profile(), now: now);
      expect(due, UpdateParts.all);
    });

    test('the usual settings read all three whenever one is due', () async {
      final p = profile();
      await lastFull('p', const Duration(hours: 30));
      expect(UpdateSchedule.due(storage, p, now: now), UpdateParts.all);
      await lastFull('p', const Duration(hours: 5));
      expect(UpdateSchedule.due(storage, p, now: now), UpdateParts.none);
    });

    test('Live TV rides on the whole update\'s time until it has its own',
        () async {
      final p = profile();
      await lastFull('p', const Duration(hours: 5));
      expect(UpdateSchedule.lastLive(storage, p),
          now.subtract(const Duration(hours: 5)));
      await lastLive('p', const Duration(hours: 30));
      expect(UpdateSchedule.due(storage, p, now: now), UpdateParts.all,
          reason: 'Live TV was last read 30 h ago');
    });

    test('Live TV every 3 h, the rest every day: only what is due', () async {
      final p = profile(liveHours: 3);
      await lastFull('p', const Duration(hours: 5));
      await lastLive('p', const Duration(hours: 5));
      expect(UpdateSchedule.due(storage, p, now: now),
          const UpdateParts(live: true, vod: false, series: false));
      await lastLive('p', const Duration(hours: 1));
      expect(UpdateSchedule.due(storage, p, now: now), UpdateParts.none);
      await lastFull('p', const Duration(hours: 25));
      expect(UpdateSchedule.due(storage, p, now: now),
          const UpdateParts(live: false, vod: true, series: true));
    });

    test('a part that is off is never due, whatever its age', () async {
      final p = profile(vod: false, liveHours: 1);
      await lastFull('p', const Duration(days: 40));
      await lastLive('p', const Duration(days: 40));
      expect(UpdateSchedule.due(storage, p, now: now),
          const UpdateParts(live: true, vod: false, series: true));
      final live = profile(live: false, liveHours: 1);
      expect(UpdateSchedule.liveDue(storage, live), isNull);
    });

    test('everything off: nothing is ever due', () async {
      final p = profile(live: false, vod: false, series: false);
      expect(UpdateSchedule.due(storage, p, now: now), UpdateParts.none);
      expect(UpdateSchedule.nextDue(storage, p), isNull);
    });

    test('the closed-app job runs ahead of each part by its own interval',
        () async {
      final p = profile(liveHours: 4);
      await lastFull('p', const Duration(hours: 1));
      await lastLive('p', const Duration(hours: 1));
      // Live: 4 h interval, 1 h early; movies / shows: 24 h, 6 h early.
      final due =
          UpdateSchedule.nextDue(storage, p, early: ContentDue.earlyFor);
      expect(due,
          now.subtract(const Duration(hours: 1)).add(const Duration(hours: 3)));
    });

    test('the earliest part sets the playlist\'s next update', () async {
      final p = profile(liveHours: 3);
      await lastFull('p', const Duration(hours: 2));
      await lastLive('p', const Duration(hours: 2));
      expect(UpdateSchedule.nextDue(storage, p),
          now.subtract(const Duration(hours: 2)).add(const Duration(hours: 3)));
    });
  });

  group('an update', () {
    late Directory temp;
    late HttpServer server;
    late CatalogDatabase catalog;
    final requests = <String>[];

    setUp(() async {
      HttpOverrides.global = null; // the test binding fakes HTTP otherwise
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      temp = await Directory.systemTemp.createTemp('vesper-parts-');
      // The cache files go in the temp folder, not path_provider's.
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
              const MethodChannel('plugins.flutter.io/path_provider'),
              (_) async => temp.path);
      XtreamBulkList.debugDirectory = temp;
      requests.clear();
      catalog = CatalogDatabase(databasePath: '${temp.path}/catalog.db');
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) {
        final q = request.uri.queryParameters;
        final action = q['action'] ?? '';
        final category = q['category_id'];
        requests.add(category == null ? action : '$action $category');
        Object body = const [];
        switch (action) {
          case '':
            body = {
              'user_info': {
                'auth': 1,
                'status': 'Active',
                'max_connections': '2',
                'exp_date': '0',
              },
              'server_info': {},
            };
          case 'get_live_categories':
            body = [
              {'category_id': '1', 'category_name': 'News'},
            ];
          case 'get_live_streams':
            body = [
              for (var i = 0; i < 3; i++)
                {
                  'stream_id': 10 + i,
                  'name': 'Channel $i',
                  'category_id': '1',
                  'stream_icon': '',
                  'epg_channel_id': 'c$i',
                }
            ];
          case 'get_vod_categories':
            body = [
              {'category_id': '5', 'category_name': 'Action'},
            ];
          case 'get_series_categories':
            body = [
              {'category_id': '7', 'category_name': 'Drama'},
            ];
          case 'get_vod_streams':
            body = [
              {
                'stream_id': 500,
                'name': 'A movie',
                'category_id': '5',
                'category_ids': [5],
                'container_extension': 'mkv',
                'added': '1700000000',
              }
            ];
          case 'get_series':
            body = [
              {
                'series_id': 700,
                'name': 'A show',
                'category_id': '7',
                'last_modified': '1700000000',
              }
            ];
        }
        request.response
          ..headers.contentType = ContentType.json
          ..write(jsonEncode(body))
          ..close();
      });
    });

    tearDown(() async {
      XtreamBulkList.debugDirectory = null;
      await server.close(force: true);
      await catalog.close();
      await temp.delete(recursive: true);
    });

    PlaylistSession session(PlaylistProfile p) => PlaylistSession(
        profile: p,
        storage: storage,
        catalogDb: catalog,
        favoriteIds: () => {},
        favoriteSeriesIds: () => {},
        isRestrictedViewer: () => false,
        onNotify: () {});

    PlaylistProfile local({
      bool live = true,
      bool vod = true,
      bool series = true,
      int? liveHours,
    }) =>
        profile(
            live: live,
            vod: vod,
            series: series,
            liveHours: liveHours,
            server: 'http://127.0.0.1:${server.port}');

    bool asked(String prefix) => requests.any((r) => r.startsWith(prefix));

    test('Live TV only: no movie or show request, only its time is saved',
        () async {
      final s = session(local(vod: false, series: false));
      expect(await s.runFullCatalogSync(), isTrue);
      expect(asked('get_live_categories'), isTrue);
      expect(asked('get_live_streams'), isTrue);
      expect(asked('get_vod'), isFalse);
      expect(asked('get_series'), isFalse);
      expect(s.liveChannels, hasLength(3));
      expect(storage.getLastLiveSyncAt('p'), isNotNull);
      expect(storage.getLastFullSyncAt('p'), isNull,
          reason: 'Movies and TV Shows were not read');
    });

    test('Movies and TV Shows only: the channel list is left alone', () async {
      final s = session(local(live: false));
      expect(await s.runFullCatalogSync(), isTrue);
      expect(asked('get_live'), isFalse);
      expect(asked('get_vod_categories'), isTrue);
      expect(asked('get_series_categories'), isTrue);
      expect(await catalog.getVodCategory('p', 'Action'), hasLength(1));
      expect(storage.getLastFullSyncAt('p'), isNotNull);
      expect(storage.getLastLiveSyncAt('p'), isNull);
    });

    test('Movies only: no TV Show request at all', () async {
      final s = session(local(live: false, series: false));
      expect(await s.runFullCatalogSync(), isTrue);
      expect(asked('get_vod_categories'), isTrue);
      expect(asked('get_vod_streams'), isTrue);
      expect(asked('get_series'), isFalse);
    });

    test('with every part on it reads everything, as it always did', () async {
      final s = session(local());
      expect(await s.runFullCatalogSync(), isTrue);
      for (final action in [
        'get_live_categories',
        'get_live_streams',
        'get_vod_categories',
        'get_series_categories',
        'get_vod_streams',
        'get_series',
      ]) {
        expect(asked(action), isTrue, reason: action);
      }
      expect(storage.getLastFullSyncAt('p'), isNotNull);
      expect(storage.getLastLiveSyncAt('p'), isNotNull);
    });

    test('parts asked for by the schedule, not the switches, win', () async {
      final s = session(local());
      expect(
          await s.runFullCatalogSync(
              parts: const UpdateParts(live: true, vod: false, series: false)),
          isTrue);
      expect(asked('get_vod'), isFalse);
      expect(asked('get_series'), isFalse);
    });

    test('everything off: nothing is requested and nothing is saved', () async {
      final s = session(local(live: false, vod: false, series: false));
      expect(await s.runFullCatalogSync(), isFalse);
      expect(requests, isEmpty);
      expect(storage.getLastFullSyncAt('p'), isNull);
    });

    test('a failed login saves no update time for Live TV', () async {
      final s = session(local(vod: false, series: false));
      await server.close(force: true);
      expect(await s.runFullCatalogSync(), isFalse);
      expect(storage.getLastLiveSyncAt('p'), isNull);
    });

    test('a custom playlist reads only its due parts', () async {
      final p = local(liveHours: 3);
      await storage.setPlaylists([p]);
      await storage.setLastFullSyncAt('p', DateTime.now());
      await storage.setLastLiveSyncAt(
          'p', DateTime.now().subtract(const Duration(hours: 4)));
      final s = session(p);
      expect(s.needsFullSync(), isTrue, reason: 'Live TV is due');
      expect(s.dueParts(),
          const UpdateParts(live: true, vod: false, series: false));
      expect(await s.runFullCatalogSync(parts: s.dueParts()), isTrue);
      expect(asked('get_live_streams'), isTrue);
      expect(asked('get_vod'), isFalse);
      expect(s.needsFullSync(), isFalse, reason: 'just read');
    });

    group('through the manager', () {
      late PlaylistManager manager;
      setUp(() {
        manager = PlaylistManager(storage, catalog);
        addTearDown(manager.dispose);
      });

      test('the closed-app job reads Live TV alone when only it is due',
          () async {
        await manager.addPlaylist(local(liveHours: 3));
        await storage.setLastFullSyncAt('p', DateTime.now());
        await storage.setLastLiveSyncAt(
            'p', DateTime.now().subtract(const Duration(hours: 4)));
        expect(ContentDue.playlistsDue(storage, DateTime.now()), 1);
        final (synced, due) = await manager.runDueCatalogSync(
            early: true, closedApp: true, stop: () => false);
        expect((synced, due), (1, 1));
        expect(asked('get_live_streams'), isTrue);
        expect(asked('get_vod'), isFalse);
        expect(asked('get_series'), isFalse);
        expect(ContentDue.playlistsDue(storage, DateTime.now()), 0);
      });

      test('Update Content by hand follows the switches', () async {
        await manager.addPlaylist(local(vod: false));
        await manager.runFullCatalogSync();
        expect(asked('get_live_streams'), isTrue);
        expect(asked('get_series_categories'), isTrue);
        expect(asked('get_vod'), isFalse);
      });

      test(
          'the launch update leaves a playlist with its own parts alone '
          'when none of them is due', () async {
        await manager.addPlaylist(local(liveHours: 3));
        await storage.setLastFullSyncAt('p', DateTime.now());
        await storage.setLastLiveSyncAt('p', DateTime.now());
        await manager.runFullCatalogSync(dueM3u: true);
        expect(requests, isEmpty);
      });

      test('at a set time every part that is on is read, due or not', () async {
        await manager.addPlaylist(local(series: false));
        await storage.setLastFullSyncAt('p', DateTime.now());
        await storage.setLastLiveSyncAt('p', DateTime.now());
        final (synced, due) = await manager.runDueCatalogSync(
            all: true, closedApp: true, stop: () => false);
        expect((synced, due), (1, 1));
        expect(asked('get_live_streams'), isTrue);
        expect(asked('get_vod_categories'), isTrue);
        expect(asked('get_series'), isFalse);
      });

      // Owner, 2026-12-23: "a bunch of update catalog right now but I only
      // have one playlist active": the launch question was about his one, the
      // answer read the five every profile on the box uses.
      group('the playlists only other profiles use', () {
        final hourAgo = DateTime.now().subtract(const Duration(hours: 1));
        final dueSince = DateTime.now().subtract(const Duration(hours: 30));
        final longDue = DateTime.now().subtract(const Duration(days: 5));

        bool readNow(String id) =>
            storage.getLastFullSyncAt(id)?.isAfter(hourAgo) ?? false;

        Future<void> household({bool theirsRead = true}) async {
          await storage.setViewerProfiles([
            ViewerProfile.main(),
            ViewerProfile(
                id: 'wife',
                name: 'Wife',
                colorIndex: 1,
                isRestricted: false,
                createdAt: DateTime(2026))
          ]);
          final server = local().xtreamServer!;
          // Theirs first in the list: order must not matter.
          await manager.addPlaylist(profile(id: 'theirs', server: server));
          await manager.addPlaylist(profile(id: 'mine', server: server));
          await manager.setPlaylistShown('theirs', false);
          await storage.setLastFullSyncAt('mine', dueSince);
          if (theirsRead) await storage.setLastFullSyncAt('theirs', dueSince);
          requests.clear();
        }

        test('the launch update leaves them to their own updates', () async {
          await household();
          expect(manager.needsFullSync(), isTrue);
          await manager.runFullCatalogSync(dueM3u: true);
          expect(readNow('mine'), isTrue);
          expect(readNow('theirs'), isFalse);
          expect(manager.needsFullSync(), isFalse, reason: 'not asked again');
          // The job while nobody uses the device still gets them.
          expect(
              await manager.runDueCatalogSync(
                  early: true, closedApp: true, stop: () => false),
              (1, 1));
          expect(readNow('theirs'), isTrue);
        });

        test('Update Content by hand too', () async {
          await household();
          await manager.runFullCatalogSync();
          expect(readNow('mine'), isTrue);
          expect(readNow('theirs'), isFalse);
        });

        test('one no update reached for days joins the launch, after mine',
            () async {
          await household();
          await storage.setLastFullSyncAt('theirs', longDue);
          await manager.runFullCatalogSync();
          expect(readNow('theirs'), isFalse, reason: 'never by hand');
          await storage.setLastFullSyncAt('mine', dueSince);
          await manager.runFullCatalogSync(dueM3u: true);
          expect(readNow('theirs'), isTrue);
          expect(
              storage
                  .getLastFullSyncAt('mine')!
                  .isAfter(storage.getLastFullSyncAt('theirs')!),
              isFalse);
        });

        test('one just switched on from another device waits too', () async {
          await household(theirsRead: false);
          await manager.runFullCatalogSync(dueM3u: true);
          expect(readNow('mine'), isTrue);
          expect(storage.getLastFullSyncAt('theirs'), isNull);
          expect(ContentDue.playlistsDue(storage, DateTime.now()), 1,
              reason: 'the idle job reads it');
        });

        test('Clear cache emptied theirs as well: everyProfile', () async {
          await household();
          await manager.runFullCatalogSync(everyProfile: true);
          expect(readNow('mine'), isTrue);
          expect(readNow('theirs'), isTrue);
        });
      });

      test('a playlist with every part off is never counted or updated',
          () async {
        await manager
            .addPlaylist(local(live: false, vod: false, series: false));
        expect(manager.needsFullSync(), isFalse);
        expect(ContentDue.playlists(storage), isEmpty);
        expect(ContentDue.next(storage, DateTime.now()), isNull);
        expect(await manager.runDueCatalogSync(all: true, stop: () => false),
            (0, 0));
        await manager.runFullCatalogSync();
        expect(requests, isEmpty);
      });
    });
  });
}
