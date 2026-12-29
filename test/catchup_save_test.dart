// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/catchup.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/epg_program.dart';
import 'package:nox_iptv/models/playlist_profile.dart';
import 'package:nox_iptv/models/stream_drm.dart';
import 'package:nox_iptv/services/catchup_save.dart';
import 'package:nox_iptv/services/recording_service.dart';

final now = DateTime.utc(2026, 12, 24, 12, 0);

Channel live({
  int days = 3,
  CatchupKind? kind = CatchupKind.xc,
  String url = 'http://tv.example:8080/live/user/pass/7.ts',
  String? source,
  Map<String, String> headers = const {},
}) =>
    Channel(
      id: 'p1::espn',
      rawId: 'espn',
      playlistId: 'p1',
      name: 'ESPN',
      group: 'Sports',
      url: url,
      logoUrl: 'http://img.example/espn.png',
      streamId: '7',
      catchupDays: days,
      catchupKind: kind,
      catchupSource: source,
      httpHeaders: headers,
    );

EpgProgram show(DateTime start,
        {int minutes = 60, String title = 'The Game'}) =>
    EpgProgram(
      channelId: 'espn',
      title: title,
      start: start,
      stop: start.add(Duration(minutes: minutes)),
    );

final profile = PlaylistProfile(
  id: 'p1',
  name: 'Mine',
  mode: 'xtream',
  sortOrder: 0,
  createdAt: DateTime(2026),
  xtreamServer: 'http://tv.example:8080',
  xtreamUsername: 'user',
  xtreamPassword: 'pass',
  serverTimeOffsetMinutes: 60,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  CatchupSavePlan? plan(Channel c, EpgProgram p,
          {String ext = 'm3u8', int before = 0, int after = 0}) =>
      CatchupSavePlan.of(c, p, profile,
          now: now, ext: ext, before: before, after: after);

  group('what is asked for', () {
    final start = DateTime.utc(2026, 12, 23, 20);

    test("the replay's own links, then a later one for every minute", () {
      final p = plan(live(), show(start))!;
      expect(p.links, [
        'http://tv.example:8080/timeshift/user/pass/60/2026-12-23:21-00/7.m3u8',
        'http://tv.example:8080/timeshift/user/pass/60/2026-12-23:21-00/7.ts',
      ]);
      expect(p.later.length, 59);
      expect(p.later.first, (
        60,
        'http://tv.example:8080/timeshift/user/pass/59/2026-12-23:21-01/7.ts'
      ));
      expect(p.later.last.$1, 59 * 60);
      expect(p.span, const Duration(hours: 1));
      expect(p.startGone, isFalse);
      expect(p.leaves, start.add(const Duration(days: 3)));
      // A playlist that asks .ts from the start.
      expect(plan(live(), show(start), ext: 'ts')!.links, [
        'http://tv.example:8080/timeshift/user/pass/60/2026-12-23:21-00/7.ts'
      ]);
    });

    test('with Start early and Keep recording, as far as the archive goes', () {
      var p = plan(live(), show(start), before: 5, after: 30)!;
      expect(p.from, start.subtract(const Duration(minutes: 5)));
      expect(p.span, const Duration(minutes: 95));
      // Ended 10 min ago: 8 of the 30 extra minutes are there.
      p = plan(live(), show(DateTime.utc(2026, 12, 24, 10, 50)), after: 30)!;
      expect(p.until, DateTime.utc(2026, 12, 24, 11, 58));
      expect(p.ready, now);
      // Ended a minute ago: whole, a minute from now.
      p = plan(live(), show(DateTime.utc(2026, 12, 24, 10, 59)), after: 30)!;
      expect(p.until, DateTime.utc(2026, 12, 24, 11, 59));
      expect(p.ready, now.add(const Duration(minutes: 1)));
    });

    test('its start already left the archive: from what is still there', () {
      final p = plan(
          live(), show(DateTime.utc(2026, 12, 21, 11, 30), minutes: 90),
          before: 5)!;
      expect(p.startGone, isTrue);
      expect(p.from, DateTime.utc(2026, 12, 21, 12, 2));
      expect(p.span, const Duration(minutes: 58));
    });

    test('a long one: at most ~120 later links', () {
      final p =
          plan(live(), show(DateTime.utc(2026, 12, 23, 1), minutes: 600))!;
      expect(p.later.length, lessThanOrEqualTo(120));
      expect(p.later.first.$1, 300);
    });

    test('not on now, to come, out of the archive, protected, no catch-up', () {
      expect(plan(live(), show(DateTime.utc(2026, 12, 24, 11, 30))), isNull);
      expect(plan(live(), show(DateTime.utc(2026, 12, 24, 13))), isNull);
      expect(plan(live(), show(DateTime.utc(2026, 12, 21, 10))), isNull);
      expect(plan(live(days: 0), show(start)), isNull);
      expect(
          plan(
              live(headers: const {
                StreamDrm.headerKey: '{"system":"widevine"}'
              }),
              show(start)),
          isNull);
    });

    test('other kinds of catch-up: their own link', () {
      final p = plan(
          live(
              kind: CatchupKind.shift, url: 'http://m3u.example/espn.m3u8?t=1'),
          show(start))!;
      expect(p.links, [
        'http://m3u.example/espn.m3u8?t=1'
            '&utc=${start.millisecondsSinceEpoch ~/ 1000}'
            '&lutc=${now.millisecondsSinceEpoch ~/ 1000}'
      ]);
    });
  });

  group('in the recordings', () {
    const bridge = MethodChannel('vespertv/recorder');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    late Directory directory;
    late RecordingService service;
    late DateTime time;
    var free = 10 << 30;
    final calls = <MethodCall>[];
    var active = <Map<String, Object>>[];
    final start = DateTime.utc(2026, 12, 23, 20);

    setUp(() async {
      directory = await Directory.systemTemp.createTemp('vesper-catchup-');
      time = now.toLocal();
      free = 10 << 30;
      active = [];
      messenger.setMockMethodCallHandler(bridge, (call) async {
        calls.add(call);
        return switch (call.method) {
          'active' => active,
          'storage' => [
              {
                'path': '${directory.path}/Recordings',
                'free': free,
                'total': 20 << 30,
                'removable': false
              }
            ],
          'schedule' => true,
          _ => null,
        };
      });
      service = RecordingService.forTesting(directory, now: () => time);
      await service.init();
      calls.clear();
    });

    tearDown(() async {
      service.dispose();
      messenger.setMockMethodCallHandler(bridge, null);
      await directory.delete(recursive: true);
    });

    List<Map<String, dynamic>> lastSchedule() => [
          for (final m in jsonDecode(calls
              .where((c) => c.method == 'schedule')
              .last
              .arguments['items'] as String) as List)
            Map<String, dynamic>.from(m as Map)
        ];

    Future<void> status(RecordingEntry r, Map<String, Object> m) async {
      final f = File(service.statusPathOf(r));
      await f.parent.create(recursive: true);
      await f.writeAsString(
          jsonEncode({'updatedAt': time.millisecondsSinceEpoch + 1000, ...m}));
      await service.refreshStatus();
    }

    Future<RecordingEntry> save({Channel? channel, DateTime? at}) =>
        service.saveCatchup(plan(channel ?? live(), show(start))!,
            at: at, maxConnections: 1);

    test('goes to the recorder with everything the replay uses', () async {
      final r = await save(
          channel: live(headers: const {'User-Agent': 'Mine', 'X-Other': 'y'}));
      expect(r.title, 'The Game');
      expect(r.channelName, 'ESPN');
      expect(r.channelLogo, 'http://img.example/espn.png');
      expect(r.gameStart, start.toLocal());
      expect(r.gameEnd, start.add(const Duration(hours: 1)).toLocal());
      expect(r.isChannel, isTrue);
      expect(r.isDownload, isFalse);
      final item = lastSchedule().single;
      expect(item['kind'], 'catchup');
      expect(item['url'], endsWith('.m3u8'));
      expect(item['alt'], endsWith('.ts'));
      expect((item['later'] as List).length, 59);
      expect(item['endAt'], 0);
      expect(item['durationSec'], 3600);
      expect(item['account'], 'p1');
      expect(item['maxConnections'], 1);
      expect(item['headers'], {'User-Agent': 'Mine'});
      expect(item['path'], endsWith('.ts'));
      expect(item['startAt'], time.millisecondsSinceEpoch);
      // Asked again: the one there is.
      expect(await save(), same(r));
      expect(service.items.length, 1);
      expect(service.catchupFor(live(), show(start)), same(r));
      expect(service.catchupFor(live(), show(now)), isNull);
    });

    test('no agent chosen: the player\'s, as the replay sends', () async {
      await save();
      expect(
          (lastSchedule().single['headers'] as Map)['User-Agent'], isNotEmpty);
    });

    test('later: not before the archive has it; kept over a restart', () async {
      final soon = CatchupSavePlan.of(
          live(), show(DateTime.utc(2026, 12, 24, 10, 59)), profile,
          now: now, ext: 'm3u8')!;
      final a = await service.saveCatchup(soon);
      expect(a.startAt, time.add(const Duration(minutes: 1)));
      final at = time.add(const Duration(hours: 9));
      final b = await save(at: at);
      expect(b.startAt, at);
      service.dispose();
      service = RecordingService.forTesting(directory, now: () => time);
      await service.init();
      final again = service.catchupFor(live(), show(start))!;
      expect(again.later, b.later);
      expect(again.alt, b.alt);
      expect(again.isCatchup, isTrue);
      expect(again.toJson(), b.toJson());
    });

    test('never taken for a live recording of the channel', () async {
      final r = await save();
      active = [
        {'id': r.id, 'bytes': 10}
      ];
      await status(r, {'state': 'downloading', 'bytes': 10, 'total': 100});
      expect(r.state, RecState.recording);
      expect(service.recordingOf(live()), isNull);
      expect(
          service.conflictFor(
              Channel(
                  id: 'p1::tsn',
                  rawId: 'tsn',
                  playlistId: 'p1',
                  name: 'TSN',
                  group: '',
                  url: ''),
              [profile]),
          isNull);
      // It doesn't stand in the way of a programme to record...
      final next = show(now.add(const Duration(hours: 1)));
      expect(service.programmeConflict(live(), next, 1), isNull);
      await service.recordProgramme(live(), next);
      // ...and gets no extra minutes of its own while it waits.
      expect(r.endAt, start.add(const Duration(days: 3)).toLocal());
      // Home's Recordings & downloads: once it's there.
      expect(RecordingService.recentForHome(service.items), isEmpty);
      await status(r, {'state': 'done', 'bytes': 100, 'total': 100});
      expect(RecordingService.recentForHome(service.items), [r]);
      expect(RecordingService.detailsOf(r)['kind'], 'channel');
      expect(RecordingService.detailsOf(r)['title'], 'The Game');
      expect(RecordingService.detailsOf(r)['group'], 'ESPN');
      // Finished: its links are gone from the list on disk, but one.
      expect(r.toJson().containsKey('later'), isFalse);
      // Nor is it asked for again with the next change.
      await service.recordChannel(live());
      expect(lastSchedule().map((m) => m['id']), isNot(contains(r.id)));
    });

    test('cut in the middle: carries on by hand, and after a restart',
        () async {
      final r = await save();
      await status(
          r, {'state': 'downloading', 'bytes': 40, 'total': 100, 'sec': 1400});
      // The process is gone.
      expect(r.state, RecState.interrupted);
      expect(r.savedSec, 1400);
      expect(r.canSaveRest, isTrue);
      service.dispose();
      service = RecordingService.forTesting(directory, now: () => time);
      calls.clear();
      await service.init();
      expect(lastSchedule().single['id'], r.id);
      expect(lastSchedule().single['path'], r.path);

      final again = service.items.single;
      await service.stop(again);
      expect(again.state, RecState.stopped);
      expect(lastSchedule(), isEmpty);
      time = time.add(const Duration(minutes: 5));
      expect(await save(), same(again));
      expect(again.state, RecState.scheduled);
      expect(again.endAt, start.add(const Duration(days: 3)).toLocal());
      expect(lastSchedule().single['id'], r.id);
      // Its status still says stopped until the recorder starts again.
      await service.refreshStatus();
      expect(again.state, RecState.scheduled);
    });

    test('what is missing is said; the rest only when it may be there',
        () async {
      final r = await save();
      await status(r, {
        'state': 'done',
        'bytes': 40,
        'total': 40,
        'sec': 1800,
        'short': 1800
      });
      expect(r.shortSec, 1800);
      expect(r.canSaveRest, isFalse);
      await status(r, {
        'state': 'done',
        'bytes': 40,
        'total': 80,
        'short': 1800,
        'error': 'Storage almost full'
      });
      expect(r.canSaveRest, isTrue);
    });

    test('refused with nothing saved: asked again, a fresh one', () async {
      final r = await save();
      await status(r, {
        'state': 'failed',
        'bytes': 0,
        'error': 'This programme is not available in catch-up.'
      });
      time = time.add(const Duration(seconds: 1));
      final again = await save();
      expect(again, isNot(same(r)));
      expect(service.items, [again]);
    });

    test('never started before it left the archive: missed', () async {
      final r = await save(at: time.add(const Duration(hours: 9)));
      time = time.add(const Duration(days: 4));
      await service.refreshStatus();
      expect(r.state, RecState.missed);
    });

    test('no room: refused before anything is asked', () async {
      free = 100 << 20;
      await expectLater(save(), throwsStateError);
      expect(service.items, isEmpty);
      expect(calls.where((c) => c.method == 'schedule'), isEmpty);
    });

    test('the player opens the playlist: the save gives its connection back',
        () async {
      final r = await save();
      r.state = RecState.recording;
      calls.clear();
      await service.yieldConnection(live());
      expect([for (final c in calls) c.method], ['policy', 'yield']);
      expect(calls.first.arguments['streams'], {'p1': 1});
      // Another playlist's: nothing to give back.
      calls.clear();
      await service.yieldConnection(Channel(
          id: 'p2::x',
          rawId: 'x',
          playlistId: 'p2',
          name: 'X',
          group: '',
          url: ''));
      expect(calls, isEmpty);
    });

    test('the recorder hears what plays before anything starts', () async {
      // The same channel for a while: said once, and forgotten by now.
      service.playerChanged(playing: true, account: 'p1');
      await Future<void>.delayed(Duration.zero);
      List<String> said() => [
            for (final c in calls)
              if (c.method == 'policy' || c.method == 'schedule') c.method
          ];
      calls.clear();
      final r = await save();
      expect(said(), ['policy', 'schedule']);
      expect(calls.firstWhere((c) => c.method == 'policy').arguments['streams'],
          {'p1': 1});
      // A movie download too.
      r.state = RecState.done;
      calls.clear();
      await service.download([
        const DownloadItem(
            sourceId: 'p1::xt_vod_42',
            title: 'Some Movie',
            url: 'http://provider.example/movie/u/p/42.mkv',
            playlistId: 'p1',
            maxConnections: 1,
            durationSec: 7200),
      ]);
      expect(said(), ['policy', 'schedule']);
    });

    test('one for tonight: what plays is said again just before it', () async {
      final r = await save(at: time.add(const Duration(hours: 5)));
      bool asks(Duration before) =>
          RecordingService.asksWhatPlays(r, r.startAt.subtract(before));
      expect(asks(const Duration(hours: 1)), isFalse);
      expect(asks(const Duration(seconds: 90)), isTrue);
      expect(asks(const Duration(seconds: -90)), isTrue);
      r.state = RecState.queued;
      expect(asks(const Duration(hours: 1)), isTrue);
      r.state = RecState.done;
      expect(asks(Duration.zero), isFalse);
    });

    test('recordings and downloads are sent as before', () async {
      await service.recordChannel(live(), program: 'News', untilStopped: true);
      await service.download([
        const DownloadItem(
            sourceId: 'p1::xt_vod_42',
            title: 'Some Movie',
            url: 'http://provider.example/movie/u/p/42.mkv',
            playlistId: 'p1',
            maxConnections: 1,
            durationSec: 7200),
      ]);
      final sent = {
        for (final m in lastSchedule()) m['kind'] ?? '': m.keys.toSet()
      };
      const common = {
        'id', 'url', 'path', 'statusPath', 'title', 'startAt', 'endAt', //
        'account', 'minFreeBytes', 'maxBytes',
      };
      expect(sent, {
        '': common,
        'download': {
          ...common, 'kind', 'headers', 'maxConnections', 'durationSec', //
        },
      });
      final json = service.items.firstWhere((r) => r.isDownload).toJson().keys;
      for (final k in ['alt', 'later', 'savedSec', 'shortSec']) {
        expect(json, isNot(contains(k)));
      }
    });
  });
}
