// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/l10n/l10n.dart';
import 'package:nox_iptv/screens/music/music_downloads_ui.dart';
import 'package:nox_iptv/screens/music/music_page_screen.dart';
import 'package:nox_iptv/screens/music/music_settings_parts.dart';
import 'package:nox_iptv/screens/music/music_storage_screen.dart';
import 'package:nox_iptv/screens/music/music_tabs.dart';
import 'package:nox_iptv/screens/music/music_widgets.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/music/music_catalog.dart';
import 'package:nox_iptv/services/music/music_downloads.dart';
import 'package:nox_iptv/services/music/music_library.dart';
import 'package:nox_iptv/services/music/music_models.dart';
import 'package:nox_iptv/services/music/music_player.dart';
import 'package:nox_iptv/services/music/ytm_client.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/youtube_streams.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'music_downloads_test.dart' show FakePhone, song;

const _album = MusicCollection(
    id: 'MPREalbum',
    kind: MusicCollectionKind.album,
    title: 'Harvest',
    subtitle: 'Neil Young');

/// An album of three songs, the third on a second part.
class _Ytm extends YtmClient {
  _Ytm() : super(country: () => 'US');

  bool offline = false;
  int parts = 0;

  @override
  Future<MusicPage> page(String id, {String? params}) async {
    if (offline) throw const MusicUnavailable('offline');
    return MusicPage(
        id: id,
        title: 'Harvest',
        kind: MusicCollectionKind.album,
        subtitle: 'Album • 1972',
        tracks: [song('a'), song('b')],
        continuation: 'part2');
  }

  @override
  Future<List<MusicShelf>> home() async =>
      offline ? throw const MusicUnavailable('offline') : const [];

  @override
  Future<List<MusicCollection>> moods() async =>
      offline ? throw const MusicUnavailable('offline') : const [];

  @override
  Future<({List<MusicTrack> tracks, String? continuation})> more(String token,
      {MusicPage? page}) async {
    parts++;
    return (tracks: [song('c')], continuation: null);
  }
}

/// Offline listening's buttons, page and settings (Android phones; owner,
/// 2026-12-25: "Another thing to add to VMusik would be offline listening").
void main() {
  late Directory dir;
  late FakePhone phone;
  late MusicDownloads downloads;
  late AppPreferences prefs;
  late _Ytm ytm;

  Future<void> setUpApp(WidgetTester tester) async {
    L10n.code = 'en';
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService();
    MusicSettingsCard.debugReset();
    MusicCatalog.debugOverride = ytm = _Ytm();
    await tester.runAsync(() async {
      await storage.init();
      prefs = AppPreferences(storage);
      await prefs.init();
      dir = await Directory.systemTemp.createTemp('vmusik_screens');
      phone = FakePhone(dir);
      downloads = MusicDownloads(
          port: phone,
          resolve: (id) async => MusicAudioStream(
              playlist: Uri.parse('https://a.example/$id.m3u8'),
              until: DateTime(2030)),
          forget: (_) {},
          refused: () => false,
          saver: () => false,
          viewer: () => 'main',
          rest: Duration.zero);
      await downloads.load();
    });
    MusicLibrary.instance = MusicLibrary(storage);
    MusicPlayer.storageHook = storage;
    MusicDownloads.instance = downloads;
    addTearDown(() async {
      MusicDownloads.instance = null;
      MusicCatalog.debugOverride = null;
      MusicLibrary.instance = null;
      MusicPlayer.storageHook = null;
      MusicPlayer.instance.debugReset();
    });
  }

  /// The files are real: what a press starts goes on in turns of real time
  /// and of the test's own clock.
  Future<void> work(WidgetTester tester) async {
    for (var i = 0; i < 40; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)));
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
    await work(tester);
    await tester.runAsync(() => dir.delete(recursive: true));
  }

  Future<void> show(WidgetTester tester, Widget page) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ChangeNotifierProvider.value(
        value: prefs, child: MaterialApp(home: page)));
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  testWidgets('an album: Download takes all of it, then Remove',
      (tester) async {
    await setUpApp(tester);
    await show(tester, const MusicPageScreen(item: _album));
    await tester.tap(find.byIcon(Icons.download).first);
    await work(tester);
    await work(tester);
    expect(ytm.parts, 1, reason: 'the songs further down too');
    expect(downloads.listOf('MPREalbum')!.songs, ['a', 'b', 'c']);
    expect(downloads.songs, hasLength(3));
    expect(find.byIcon(Icons.download), findsNothing);
    // The button, and a mark on each row.
    expect(find.byIcon(Icons.download_done), findsNWidgets(4));

    await tester.tap(find.byIcon(Icons.download_done).first);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Remove Harvest from this phone?'), findsOneWidget);
    await tester.tap(find.text('Remove'));
    await work(tester);
    expect(downloads.songs, isEmpty);
    expect(find.byIcon(Icons.download), findsOneWidget);
    await close(tester);
  });

  testWidgets('on the way: how many are here, and Stop', (tester) async {
    await setUpApp(tester);
    phone.gate = Completer();
    await show(tester, const MusicPageScreen(item: _album));
    await tester.tap(find.byIcon(Icons.download).first);
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)));
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('0 / 3'), findsOneWidget);
    await tester.ensureVisible(find.text('0 / 3'));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.text('0 / 3'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('Stop downloading'));
    await work(tester);
    expect(downloads.waiting, 0);
    expect(downloads.listOf('MPREalbum'), isNull);
    expect(find.byIcon(Icons.download), findsOneWidget);
    await close(tester);
  });

  testWidgets('no internet: the album shows the songs that are here',
      (tester) async {
    await setUpApp(tester);
    await tester.runAsync(() async {
      await downloads.keep([song('a'), song('b')],
          list: const MusicKeptList(
              id: 'MPREalbum',
              title: 'Harvest',
              songs: ['a', 'b', 'c'],
              page: _album));
      await downloads.debugSettled();
    });
    ytm.offline = true;
    await show(tester, const MusicPageScreen(item: _album));
    expect(find.text('No internet: the songs on this phone'), findsOneWidget);
    expect(find.text('Song a'), findsOneWidget);
    expect(find.text('Song b'), findsOneWidget);
    // Its list here is short: no Download that would forget the third song.
    expect(find.byIcon(Icons.download), findsNothing);
    await close(tester);
  });

  testWidgets('the Downloaded page: songs, lists, why they wait',
      (tester) async {
    await setUpApp(tester);
    await show(
        tester, const MusicPageScreen(local: MusicLocalKind.downloaded));
    expect(find.textContaining('Press Download on an album'), findsOneWidget);

    await tester.runAsync(() async {
      await downloads.keep([song('a'), song('b')],
          list: const MusicKeptList(
              id: 'MPREalbum',
              title: 'Harvest',
              songs: ['a', 'b'],
              page: _album));
      await downloads.debugSettled();
      phone.net = (online: true, wifi: false);
      phone.go(phone.net!);
      await downloads.keep([song('c')]);
      await downloads.debugSettled();
    });
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Harvest'), findsOneWidget);
    expect(find.text('Song a', skipOffstage: false), findsOneWidget);
    expect(find.text('Song c', skipOffstage: false), findsNothing);
    expect(find.textContaining('Waiting for Wi-Fi'), findsOneWidget);
    await tester.tap(find.text('Stop'));
    await work(tester);
    expect(find.text('Stopped: 1 song to go'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await work(tester);
    expect(downloads.waiting, 0);
    expect(find.text('Resume'), findsNothing);
    await close(tester);
  });

  testWidgets('a song menu: Download, then Remove download', (tester) async {
    await setUpApp(tester);
    await show(tester, const MusicPageScreen(item: _album));
    await tester.longPress(find.text('Song a'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.ensureVisible(find.text('Download').last);
    await tester.tap(find.text('Download').last);
    await work(tester);
    expect(downloads.stateOf('a'), MusicKeepState.kept);
    expect(downloads.lists, isEmpty);
    await tester.longPress(find.text('Song a'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.ensureVisible(find.text('Remove download'));
    await tester.tap(find.text('Remove download'));
    await work(tester);
    expect(downloads.stateOf('a'), MusicKeepState.none);
    await close(tester);
  });

  testWidgets('a long list is asked about, with its size', (tester) async {
    await setUpApp(tester);
    await show(
        tester,
        Scaffold(
            body: Builder(
                builder: (context) => TextButton(
                    onPressed: () => keepMusic(context,
                        [for (var i = 0; i < 120; i++) song('s$i')]),
                    child: const Text('go')))));
    await tester.tap(find.text('go'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Download 120 songs?'), findsOneWidget);
    expect(find.textContaining('About '), findsOneWidget);
    expect(find.textContaining('Not all of them fit'), findsNothing);
    await tester.tap(find.text('Cancel'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(downloads.waiting, 0);

    downloads.setLimitMb(500);
    await tester.tap(find.text('go'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('Not all of them fit'), findsNothing);
    await tester.tap(find.text('Cancel'));
    await tester.pump(const Duration(milliseconds: 400));
    await close(tester);
  });

  testWidgets('V-Musik settings > Storage: Wi-Fi, space, delete all',
      (tester) async {
    await setUpApp(tester);
    await tester.runAsync(() async {
      await downloads.keep([song('a')]);
      await downloads.debugSettled();
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (_) async => dir.path);
    await show(tester, const MusicStorageScreen());
    expect(find.textContaining('Downloads: 1 song'), findsOneWidget);
    expect(find.textContaining('downloads no songs'), findsNothing);
    final bar = find.byWidgetPredicate(
        (w) => w is ColoredBox && w.color == const Color(0xFFD9825B));
    expect(tester.getSize(bar).height, 14);
    expect(find.text('Downloaded songs stay inside VesperTV, on this phone only.'),
        findsOneWidget);
    await tester.ensureVisible(find.text('Download on Wi-Fi only'));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.text('Download on Wi-Fi only'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(downloads.wifiOnly, isFalse);
    await tester.ensureVisible(find.text('Delete all downloads'));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.text('Delete all downloads'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('Remove'));
    await work(tester);
    expect(downloads.count, 0);
    expect(find.text('Delete all downloads'), findsNothing);
    await close(tester);
  });

  testWidgets('Home without internet: the downloaded songs stand first',
      (tester) async {
    await setUpApp(tester);
    await tester.runAsync(() async {
      await downloads.keep([song('a')]);
      await downloads.debugSettled();
      await MusicLibrary.instance!.notePlay(song('p'));
    });
    ytm.offline = true;
    await show(tester, const Scaffold(body: MusicHomeTab(tv: false)));
    await work(tester);
    expect(find.text('Downloaded songs'), findsOneWidget);
    expect(find.text('Song a'), findsOneWidget);
    await close(tester);
  });

  testWidgets('Library: the Downloaded card, only where songs can be kept',
      (tester) async {
    await setUpApp(tester);
    await show(tester, const Scaffold(body: MusicLibraryTab(tv: false)));
    expect(find.text('Downloaded'), findsOneWidget);
    await tester.runAsync(() async {
      await downloads.keep([song('a')]);
      await downloads.debugSettled();
    });
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('1 song'), findsOneWidget);

    MusicDownloads.instance = null;
    await tester.pumpWidget(const SizedBox());
    await show(tester, const Scaffold(body: MusicLibraryTab(tv: false)));
    expect(find.text('Downloaded'), findsNothing);
    await show(tester, const MusicPageScreen(item: _album));
    expect(find.byIcon(Icons.download), findsNothing);
    expect(find.byType(MusicKeptMark), findsNothing);
    expect(find.byType(SongRow), findsWidgets);
    await close(tester);
  });
}
