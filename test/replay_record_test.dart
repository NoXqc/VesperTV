// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/epg_program.dart';
import 'package:nox_iptv/screens/remote_button_actions.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/catchup_session.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/recording_service.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/widgets/catchup_save_sheet.dart';
import 'package:nox_iptv/widgets/player_controls.dart';
import 'package:nox_iptv/widgets/top_notice_overlay.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player_hdr/video_player_hdr.dart';

import 'catchup_save_fakes.dart';

/// Record while a replay plays: the options row's tile, a phone's More, the
/// remote's Record button.
class _Controller extends VideoPlayerHdrController {
  _Controller() : super.networkUrl(Uri.parse('https://example.com/replay')) {
    value = const VideoPlayerHdrValue(
        duration: Duration(hours: 1),
        position: Duration(minutes: 10),
        isInitialized: true,
        size: Size(1920, 1080));
  }
  @override
  bool isVideoTrackSupportAvailable() => false;
  @override
  bool isAudioTrackSupportAvailable() => false;
}

class _Epg extends EpgService {
  _Epg(super.storage);
  List<EpgProgram> rows = const [];
  @override
  List<EpgProgram> getPrograms(String channelId) => rows;
}

void main() {
  late StorageService storage;
  late PlaylistManager playlists;
  late PlaybackService playback;
  late _Epg epg;
  late FakeRecordings recordings;
  final nav = GlobalKey<NavigatorState>();

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
            'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
            (_) async => const StandardMessageCodec().encodeMessage([null]));
    recordings = FakeRecordings();
    RecordingService.debugDownloadsSupported = true;
    RecordingService.debugInstance = recordings;
    TopNotice.current.value = null;
    SharedPreferences.setMockInitialValues({});
    storage = StorageService();
    await storage.init();
    playlists = PlaylistManager(storage, CatalogDatabase());
    playback = PlaybackService(storage, playlists);
    epg = _Epg(storage);
  });
  tearDown(() {
    RecordingService.debugDownloadsSupported = null;
    RecordingService.debugInstance = null;
    playback.controller = null;
    playback.catchup = null;
    playback.dispose();
    playlists.dispose();
    epg.dispose();
  });

  /// A replay of a one hour show that started [ago], 10 min in.
  void replay(Duration ago) {
    final start = DateTime.now().subtract(ago);
    epg.rows = [
      EpgProgram(
          channelId: 'espn',
          title: 'The Game',
          start: start,
          stop: start.add(const Duration(hours: 1)))
    ];
    playback
      ..controller = _Controller()
      ..catchup = CatchupSession(
          live: live(),
          requestStart: start,
          channel: Channel(
              id: 'cu_1',
              rawId: 'cu_1',
              playlistId: 'p1',
              name: 'ESPN',
              group: '',
              url: 'http://tv.example/replay.ts'));
  }

  Future<void> pump(WidgetTester tester, {bool phone = false}) async {
    tester.view.physicalSize =
        phone ? const Size(412, 900) : const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final prefs = AppPreferences(storage);
    await prefs.init();
    await tester.pumpWidget(MultiProvider(
      providers: [
        Provider.value(value: storage),
        ChangeNotifierProvider.value(value: prefs),
        ChangeNotifierProvider<PlaylistManager>.value(value: playlists),
        ChangeNotifierProvider.value(value: playback),
        ChangeNotifierProvider<EpgService>.value(value: epg),
      ],
      child: MaterialApp(
          navigatorKey: nav,
          home: Scaffold(
              body: Align(
            alignment: Alignment.bottomCenter,
            child: PlayerControls(
              insetForSystemBars: true,
              touchLayout: phone,
              optionsRow: !phone,
              controller: playback.controller!,
              title: 'ESPN',
              channelId: 'espn',
              isLive: false,
              onToggleMore: () {},
            ),
          ))),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets("the options row's tile and a phone's More", (tester) async {
    replay(const Duration(hours: 3));
    await pump(tester);
    expect(find.text('Record'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await pump(tester, phone: true);
    expect(find.text('Record'), findsNothing);
    await tester.tap(find.text('More'));
    await tester.pumpAndSettle();
    expect(find.text('Record'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('no tile without a replay, nor where nothing records',
      (tester) async {
    replay(const Duration(hours: 3));
    playback.catchup = null;
    await pump(tester);
    expect(find.text('Record'), findsNothing);
    replay(const Duration(hours: 3));
    RecordingService.debugDownloadsSupported = false;
    await tester.pumpWidget(const SizedBox());
    await pump(tester);
    expect(find.text('Record'), findsNothing);
  });

  testWidgets('a show still on: said, nothing asked', (tester) async {
    replay(const Duration(minutes: 40));
    await pump(tester);
    await tester.tap(find.text('Record'));
    await tester.pumpAndSettle();
    expect(TopNotice.current.value!.text, startsWith('This show is still on'));
    expect(find.text('Record now'), findsNothing);
    await tester.pump(const Duration(seconds: 6));
  });

  test('the hour, when the guide has no show there', () {
    epg.rows = const [];
    final at = DateTime.now().subtract(const Duration(hours: 5));
    final show = replayedShow(epg, live(), at);
    expect(show.title, '');
    expect(show.start, DateTime(at.year, at.month, at.day, at.hour));
    expect(show.stop.difference(show.start), const Duration(hours: 1));
    // The hour on now ends now: what there is.
    expect(
        replayedShow(epg, live(), DateTime.now()).stop.isAfter(DateTime.now()),
        isFalse);
  });

  testWidgets("the remote's Record: a replay that is over, else live as before",
      (tester) async {
    final said = <String>[];
    final actions = RemoteButtonActions(
        navigatorKey: nav,
        playback: playback,
        prefs: AppPreferences(storage),
        epg: epg,
        toolbox: () => null,
        openVesper: () {},
        toast: said.add);
    replay(const Duration(hours: 3));
    await pump(tester);
    unawaited(actions.run('record'));
    await tester.pumpAndSettle();
    expect(find.text('Record now'), findsOneWidget);
    expect(said, isEmpty);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(recordings.saved.single.$1.programme.title, 'The Game');

    // Still on: the live channel, not the catch-up.
    replay(const Duration(minutes: 40));
    unawaited(actions.run('record'));
    await tester.pumpAndSettle();
    expect(find.text('Record now'), findsNothing);
    expect(recordings.saved, hasLength(1));
    await tester.pump(const Duration(seconds: 6));
  });
}
