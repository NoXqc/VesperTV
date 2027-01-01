// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/screens/recordings_screen.dart';
import 'package:nox_iptv/screens/usb_videos_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/recording_service.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/usb_videos.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'catchup_save_fakes.dart';

/// The Recordings tab with a USB drive plugged in (owner, 2026-12-31: "Add
/// it"): one press to allow, the films, the drive's folders.
class _Playlists extends PlaylistManager {
  _Playlists(StorageService storage) : super(storage, CatalogDatabase());
  @override
  Future<void> ensureLiveChannelsLoaded() async {}
  @override
  List<Channel> visibleChannels(
          {String? playlistId, String? groupTitle, required String category}) =>
      const [];
}

const _native = MethodChannel('vespertv/usb_videos');
const _root = '/storage/ABCD-1234';

void main() {
  late StorageService storage;
  late List<String> calls;
  var granted = false;
  var blocked = false;
  var plugged = true;
  var files = <String>[];

  setUp(() {
    granted = blocked = false;
    plugged = true;
    files = [];
    calls = [];
    RecordingService.debugDownloadsSupported = true;
    RecordingService.debugInstance = FakeRecordings();
    UsbVideos.debugSupported = true;
  });

  tearDown(() {
    RecordingService.debugDownloadsSupported = null;
    RecordingService.debugInstance = null;
    UsbVideos.debugSupported = null;
  });

  Future<void> show(WidgetTester tester, Widget home) async {
    tester.view.physicalSize = const Size(960, 540);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_native,
        (call) async {
      calls.add(call.method);
      return switch (call.method) {
        'state' => {
            'granted': granted,
            'blocked': blocked,
            'drives': [
              if (plugged) {'id': 'ABCD-1234', 'name': 'SanDisk USB drive'}
            ],
          },
        'ask' => granted = true,
        'list' => {
            'files': jsonEncode([
              for (final (i, f) in files.indexed)
                {
                  'path': '$_root/$f',
                  'size': 5 << 30,
                  'modified': i * 1000,
                  'durationMs': 7200000,
                  'drive': 'ABCD-1234'
                }
            ]),
            'scanning': false,
          },
        _ => null,
      };
    });
    UsbVideos.debugInstance = UsbVideos();
    SharedPreferences.setMockInitialValues({});
    storage = StorageService();
    await storage.init();
    final playlists = _Playlists(storage);
    addTearDown(playlists.dispose);
    final prefs = AppPreferences(storage);
    await prefs.init();
    await tester.pumpWidget(MultiProvider(
      providers: [
        Provider.value(value: storage),
        ChangeNotifierProvider.value(value: prefs),
        ChangeNotifierProvider<PlaylistManager>.value(value: playlists),
      ],
      child: MaterialApp(home: home),
    ));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
  }

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pumpAndSettle();
  }

  testWidgets('no drive: nothing about one', (tester) async {
    plugged = false;
    await show(tester, const RecordingsScreen());
    expect(find.textContaining('USB'), findsNothing);
    expect(find.textContaining('Nothing recorded yet'), findsOneWidget);
    expect(calls, isNot(contains('list')));
  });

  testWidgets('a drive: OK once to allow, then its films', (tester) async {
    files = [
      'Movies/The.Batman.2022.2160p.mkv',
      'Movies/Alien.mkv',
      'Dark/S01E01.mkv',
    ];
    await show(tester, const RecordingsScreen());
    expect(find.text('ON SANDISK USB DRIVE'), findsOneWidget);
    expect(find.text('The Batman'), findsNothing);
    expect(calls, isNot(contains('ask')), reason: 'never asked by itself');

    await press(tester, LogicalKeyboardKey.select);
    expect(calls, contains('ask'));
    expect(find.text('Show the videos on it'), findsNothing);
    expect(find.text('The Batman'), findsOneWidget);
    expect(find.text('2022 · 2 h 00 · 4K · 5.0 GB'), findsOneWidget);
    expect(find.text('Alien'), findsOneWidget);
    expect(find.text('DARK'), findsOneWidget);
    expect(find.textContaining('by folder'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('refused for good: OK opens Android\'s page', (tester) async {
    blocked = true;
    await show(tester, const RecordingsScreen());
    expect(find.textContaining('under Permissions, allow photos'),
        findsOneWidget);
    await press(tester, LogicalKeyboardKey.select);
    expect(calls, contains('settings'));
    expect(calls, isNot(contains('ask')));
  });

  testWidgets('a started film first, with what is left; many = by folder',
      (tester) async {
    granted = true;
    files = [
      for (var i = 1; i <= 20; i++) 'Movies/Film $i.mkv',
      'Shows/Dark.S01E01.mkv',
      'Shows/Dark.S01E02.mkv',
    ];
    await show(tester, const RecordingsScreen());
    // The newest twelve, then everything.
    expect(find.text('Film 20'), findsOneWidget);
    expect(find.text('Film 1'), findsNothing);
    final film = UsbVideos.instance.videos
        .firstWhere((v) => v.title == 'Film 1')
        .channel;
    await storage.setLastPosition(film.id, 3600000);
    await storage.setLastDuration(film.id, 7200000);
    await UsbVideos.instance.refresh();
    await tester.pumpAndSettle();
    expect(find.text('Film 1'), findsOneWidget);
    expect(find.text('60 min left'), findsOneWidget);

    await tester.scrollUntilVisible(
        find.text('All 22 videos, by folder'), 200,
        scrollable: find.byType(Scrollable).first);
    await tester.ensureVisible(find.text('All 22 videos, by folder'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('All 22 videos, by folder'));
    await tester.pumpAndSettle();
    expect(find.byType(UsbVideosScreen), findsOneWidget);
    expect(find.text('Movies'), findsOneWidget);
    expect(find.text('20 videos'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the remote: into a folder, Back up to it, then out',
      (tester) async {
    granted = true;
    files = [
      'Movies/A.mkv',
      'Movies/B.mkv',
      'Shows/Dark.S01E10.mkv',
      'Shows/Dark.S01E02.mkv',
    ];
    await show(
        tester,
        Builder(
            builder: (context) => TextButton(
                autofocus: true,
                onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => const UsbVideosScreen(
                        drive: UsbDrive('ABCD-1234', 'SanDisk USB drive')))),
                child: const Text('open'))));
    await press(tester, LogicalKeyboardKey.select);
    await press(tester, LogicalKeyboardKey.arrowDown);
    await press(tester, LogicalKeyboardKey.select);
    expect(find.text('SanDisk USB drive › Shows'), findsOneWidget);
    expect(find.text('Movies'), findsNothing);
    final rows = tester
        .widgetList<Text>(find.textContaining('Dark · '))
        .map((t) => t.data)
        .toList();
    expect(rows, ['Dark · S1 E2', 'Dark · S1 E10']);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Movies'), findsOneWidget);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'usb-entry');
    expect(
        find.descendant(
            of: find.ancestor(
                of: find.byWidgetPredicate((w) =>
                    w is Focus && w.focusNode?.debugLabel == 'usb-entry'),
                matching: find.byKey(const ValueKey('usb-folder-Shows'))),
            matching: find.text('Shows')),
        findsOneWidget,
        reason: 'back on the folder it was in');

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(UsbVideosScreen), findsNothing);
  });

  testWidgets('pulled out while its page is open: it says so', (tester) async {
    granted = true;
    files = ['A.mkv', 'B.mkv'];
    await show(tester,
        const UsbVideosScreen(drive: UsbDrive('ABCD-1234', 'USB drive')));
    await tester.pumpAndSettle();
    expect(find.text('A'), findsOneWidget);
    plugged = false;
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        _native.name,
        const StandardMethodCodec()
            .encodeMethodCall(const MethodCall('changed')),
        (_) {});
    await tester.pumpAndSettle();
    expect(find.text('A'), findsNothing);
    expect(find.textContaining("isn't plugged in"), findsOneWidget);
  });
}
