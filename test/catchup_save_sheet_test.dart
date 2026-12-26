// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/epg_program.dart';
import 'package:nox_iptv/models/playlist_profile.dart';
import 'package:nox_iptv/models/stream_drm.dart';
import 'package:nox_iptv/screens/recordings_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/recording_service.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/widgets/catchup_save_sheet.dart';
import 'package:nox_iptv/widgets/download_sheet.dart';
import 'package:nox_iptv/widgets/top_notice_overlay.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'catchup_save_fakes.dart';

class _Playlists extends PlaylistManager {
  _Playlists(StorageService storage, this.max)
      : super(storage, CatalogDatabase());
  final int? max;
  @override
  List<PlaylistProfile> get profiles => [
        PlaylistProfile(
            id: 'p1',
            name: 'Mine',
            mode: 'xtream',
            sortOrder: 0,
            createdAt: DateTime(2026),
            xtreamServer: 'http://tv.example:8080',
            xtreamUsername: 'user',
            xtreamPassword: 'pass',
            maxConnections: max)
      ];
  @override
  Future<void> ensureLiveChannelsLoaded() async {}
  @override
  List<Channel> visibleChannels(
          {String? playlistId, String? groupTitle, required String category}) =>
      const [];
}

void main() {
  late FakeRecordings recordings;
  late BuildContext page;

  setUp(() {
    recordings = FakeRecordings();
    RecordingService.debugDownloadsSupported = true;
    RecordingService.debugInstance = recordings;
    TopNotice.current.value = null;
  });
  tearDown(() {
    RecordingService.debugDownloadsSupported = null;
    RecordingService.debugInstance = null;
  });

  Future<void> pump(WidgetTester tester,
      {int? maxConnections = 1,
      Size size = const Size(960, 540),
      Widget? home}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService();
    await storage.init();
    final playlists = _Playlists(storage, maxConnections);
    addTearDown(playlists.dispose);
    final prefs = AppPreferences(storage);
    await prefs.init();
    await tester.pumpWidget(MultiProvider(
      providers: [
        Provider.value(value: storage),
        ChangeNotifierProvider.value(value: prefs),
        ChangeNotifierProvider<PlaylistManager>.value(value: playlists),
      ],
      child: MaterialApp(
          home: home ??
              Scaffold(body: Builder(builder: (context) {
                page = context;
                return const SizedBox();
              }))),
    ));
    await tester.pump();
  }

  Future<void> open(WidgetTester tester, Channel c, EpgProgram p,
      {bool inPlayer = false}) async {
    unawaited(
        openCatchupSave(page, c, p, service: recordings, inPlayer: inPlayer));
    await tester.pumpAndSettle();
  }

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pumpAndSettle();
  }

  group('the sheet', () {
    testWidgets('says what it takes, OK records now', (tester) async {
      await pump(tester);
      final p = show();
      await open(tester, live(), p);
      expect(tester.takeException(), isNull);
      expect(find.text('The Game'), findsOneWidget);
      expect(find.textContaining('one connection to your provider'),
          findsOneWidget);
      expect(find.textContaining('In the catch-up until'), findsOneWidget);
      expect(find.textContaining('With the extra minutes'), findsOneWidget);
      expect(find.textContaining('40.0 GB free'), findsOneWidget);
      expect(find.textContaining('The beginning already'), findsNothing);
      expect(find.text('Waits for a free connection'), findsNothing);

      await press(tester, LogicalKeyboardKey.select);
      final (plan, at, max) = recordings.saved.single;
      expect(plan.programme, same(p));
      expect(at, isNull);
      expect(max, 1);
      expect(plan.links.first, endsWith('.m3u8'));
      expect(find.text('Record now'), findsNothing);
      expect(TopNotice.current.value!.text, contains('The Game'));
    });

    testWidgets('later: the usual time, Right half an hour more',
        (tester) async {
      await pump(tester, maxConnections: 3);
      await open(tester, live(), show());
      final first = RecordingService.nextStart(120, DateTime.now());
      expect(
          find.text(downloadStartLabel(first, DateTime.now())), findsOneWidget);
      await press(tester, LogicalKeyboardKey.arrowDown);
      await press(tester, LogicalKeyboardKey.arrowRight);
      final next = RecordingService.nextStart(150, DateTime.now());
      expect(
          find.text(downloadStartLabel(next, DateTime.now())), findsOneWidget);
      await press(tester, LogicalKeyboardKey.select);
      final (_, at, max) = recordings.saved.single;
      expect(at, next);
      expect(max, 3);
    });

    testWidgets('leaving the archive within the hour: now only',
        (tester) async {
      await pump(tester);
      // Two days of catch-up, on 2 days less 50 min ago.
      await open(tester, live(),
          show(ago: const Duration(days: 1, hours: 22, minutes: 10)));
      expect(find.text('Record now'), findsOneWidget);
      expect(find.byIcon(Icons.nightlight_round), findsNothing);
    });

    testWidgets('the beginning already gone is said', (tester) async {
      await pump(tester);
      await open(tester, live(),
          show(ago: const Duration(days: 1, hours: 23, minutes: 30)));
      expect(find.textContaining('The beginning already left the catch-up'),
          findsOneWidget);
    });

    testWidgets("the account's connection in use is said first",
        (tester) async {
      recordings.streams = {'p1': 1};
      await pump(tester);
      await open(tester, live(), show());
      expect(find.text('Waits for a free connection'), findsOneWidget);
      Navigator.of(page).pop();
      await tester.pumpAndSettle();
      // Two allowed, one in use.
      await pump(tester, maxConnections: 2);
      await open(tester, live(), show());
      expect(find.text('Waits for a free connection'), findsNothing);
    });

    testWidgets('no room, protected, gone: said, nothing saved',
        (tester) async {
      await pump(tester);
      recordings.room = false;
      await open(tester, live(), show());
      expect(find.text('Record now'), findsNothing);
      expect(TopNotice.current.value!.text, 'Not enough free space to record');
      recordings.room = true;
      await open(
          tester,
          live(headers: const {StreamDrm.headerKey: '{"system":"widevine"}'}),
          show());
      expect(TopNotice.current.value!.text,
          "This channel's catch-up can't be saved.");
      await open(tester, live(), show(ago: const Duration(days: 3)));
      expect(TopNotice.current.value!.text,
          'This programme is not available in catch-up.');
      expect(recordings.saved, isEmpty);
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('fits a phone, upright and on its side', (tester) async {
      for (final size in const [Size(360, 700), Size(760, 360)]) {
        await pump(tester, size: size);
        await open(tester, live(), show());
        expect(tester.takeException(), isNull, reason: '$size');
        expect(find.text('Record now'), findsOneWidget);
        Navigator.of(page).pop();
        await tester.pumpAndSettle();
      }
    });
  });

  group('one already there', () {
    testWidgets('on its way: Stop, not a second one', (tester) async {
      await pump(tester);
      final p = show();
      recordings.list.add(entry(p.start,
          state: RecState.recording, savedSec: 1800, bytes: 900 << 20));
      await open(tester, live(), p, inPlayer: true);
      expect(find.text('Record now'), findsNothing);
      expect(find.textContaining('50% · 900 MB'), findsOneWidget);
      // Playing it would open a second player over this one.
      expect(find.text('Play'), findsNothing);
      await press(tester, LogicalKeyboardKey.select);
      expect(recordings.did, ['stop']);
      expect(recordings.saved, isEmpty);
    });

    testWidgets('stopped part way: the rest, while the catch-up has it',
        (tester) async {
      await pump(tester);
      final p = show();
      recordings.list.add(entry(p.start,
          state: RecState.stopped, savedSec: 900, bytes: 400 << 20));
      await open(tester, live(), p, inPlayer: true);
      await press(tester, LogicalKeyboardKey.select);
      expect(recordings.did, ['resume']);

      recordings.did.clear();
      recordings.list.single.endAt =
          DateTime.now().subtract(const Duration(hours: 1));
      unawaited(
          catchupSaveMenu(page, recordings.list.single, service: recordings));
      await tester.pumpAndSettle();
      expect(find.text('Save the rest'), findsNothing);
      expect(find.text('Play'), findsOneWidget);
      expect(find.text('Delete recording'), findsOneWidget);
    });

    testWidgets(
        'whole, from the player: only said, never one press from '
        'Delete', (tester) async {
      await pump(tester);
      final p = show();
      recordings.list.add(entry(p.start, bytes: 1 << 30));
      await open(tester, live(), p, inPlayer: true);
      expect(find.text('Delete recording'), findsNothing);
      expect(TopNotice.current.value!.text, startsWith('Already recorded'));
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('one that came to nothing is asked for again', (tester) async {
      await pump(tester);
      final p = show();
      recordings.list.add(entry(p.start,
          state: RecState.failed,
          error: 'This programme is not available in catch-up.'));
      await open(tester, live(), p);
      expect(find.text('Record now'), findsOneWidget);
    });

    testWidgets('with minutes missing: how many, and why', (tester) async {
      await pump(tester);
      final p = show();
      recordings.list.add(entry(p.start, bytes: 1 << 30, shortSec: 170));
      await open(tester, live(), p);
      expect(
          find.textContaining(
              '3 min are missing: the catch-up did not have them.'),
          findsOneWidget);
    });
  });

  test('its state in words', () {
    final start = DateTime(2026, 12, 24, 20);
    final now = DateTime(2026, 12, 25, 10);
    String of(RecordingEntry r) => catchupSaveStatus(r, now);
    expect(of(entry(start, state: RecState.queued, note: 'connection')),
        'Waits for a free connection');
    expect(of(entry(start, state: RecState.queued, note: 'tunnel')),
        'Waits for WireGuard');
    expect(of(entry(start, state: RecState.queued, note: 'queue')),
        'Waiting its turn');
    expect(
        of(entry(start,
            state: RecState.recording, savedSec: 3599, bytes: 1 << 30)),
        '99% · 1.0 GB');
    expect(of(entry(start, bytes: 1 << 30)), 'Thu, Dec 24 · 1.0 GB');
    expect(of(entry(start, bytes: 1 << 30, shortSec: 61)),
        'Thu, Dec 24 · 2 min missing');
    expect(of(entry(start, state: RecState.stopped, savedSec: 360, bytes: 1)),
        'Stopped · 10%');
    expect(of(entry(start, state: RecState.failed)), 'Failed');
  });

  test('why it stopped never shows an address or the recorder\'s own words',
      () {
    expect(catchupSaveProblem(''), '');
    expect(catchupSaveProblem('Storage almost full'), 'Storage almost full');
    expect(catchupSaveProblem('The provider refused the download (HTTP 403)'),
        'The provider refused the recording (HTTP 403)');
    expect(catchupSaveProblem('segment HTTP 502'),
        'The provider refused the recording (HTTP 502)');
    expect(catchupSaveProblem('Failed host lookup: tv.example:8080/user/pass'),
        'The connection was cut.');
  });

  test('offered for a show that is over and still in the catch-up', () {
    final now = DateTime.now();
    expect(offersCatchupSave(live(), show(), now, recordings), isTrue);
    expect(offersCatchupSave(live(days: 0), show(), now, recordings), isFalse);
    expect(
        offersCatchupSave(
            live(), show(ago: const Duration(minutes: -10)), now, recordings),
        isFalse);
    expect(
        offersCatchupSave(
            live(), show(ago: const Duration(days: 3)), now, recordings),
        isFalse);
    // Apple TV, iPhone, Mac, Linux: no recorder, no menu row.
    RecordingService.debugDownloadsSupported = false;
    expect(offersCatchupSave(live(), show(), now, recordings), isFalse);
    // Already saved, out of the catch-up since: its menu stays.
    RecordingService.debugDownloadsSupported = true;
    final old = show(ago: const Duration(days: 3));
    recordings.list.add(entry(old.start, bytes: 1 << 30));
    expect(offersCatchupSave(live(), old, now, recordings), isTrue);
  });

  test('plays its own file, also while it comes in: never the live tap', () {
    final start = DateTime.now().subtract(const Duration(hours: 3));
    final saving = entry(start, state: RecState.recording, bytes: 5000);
    expect(recordingToPlay(saving)!.url, '/rec/the_game.ts');
    expect(recordingToPlay(entry(start, state: RecState.recording)), isNull);
    // A live recording still going plays live, as before.
    final going =
        entry(start, state: RecState.recording, bytes: 5000, kind: '');
    expect(recordingToPlay(going)!.id, 'p1::espn');
    expect(recordingToPlay(going)!.url, 'http://tv.example/x.ts');
    expect(recordingToPlay(entry(start, bytes: 5000, kind: ''))!.url,
        '/rec/the_game.ts');
  });

  group('the Recordings page', () {
    testWidgets('its own section on the way, with the recordings once in',
        (tester) async {
      final start = DateTime.now().subtract(const Duration(hours: 4));
      recordings.list.addAll([
        entry(start,
            state: RecState.recording, savedSec: 1800, bytes: 900 << 20),
        entry(start, bytes: 1 << 30, shortSec: 120),
      ]);
      await pump(tester,
          size: const Size(1280, 720), home: const RecordingsScreen());
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
      expect(find.text('SAVING FROM CATCH-UP'), findsOneWidget);
      expect(find.text('50% · 900 MB'), findsOneWidget);
      expect(find.text('RECORDED'), findsOneWidget);
      expect(find.textContaining('2 min missing'), findsOneWidget);
      // Nothing records live: no Recording now, no red.
      expect(find.text('RECORDING NOW'), findsNothing);
      expect(tester.widget<Text>(find.text('50% · 900 MB')).style!.color,
          Colors.white);

      // OK on the one on its way: its menu, never the live recorder's tap.
      await tester.tap(find.text('50% · 900 MB'));
      await tester.pumpAndSettle();
      expect(find.text('Stop recording'), findsOneWidget);
      expect(find.text('Watch live'), findsNothing);
    });
  });
}
