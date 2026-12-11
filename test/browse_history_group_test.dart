// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/epg_program.dart';
import 'package:nox_iptv/models/m3u_group.dart';
import 'package:nox_iptv/models/xtream_series.dart';
import 'package:nox_iptv/screens/tv_home_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/device_memory_service.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/viewer_profile_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:nox_iptv/widgets/poster_card.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Owner, 2026-12-11: the Movies tab's watch history only showed in All's
/// Continue Watching row, and its cards had no Remove from watch history.

class _Storage extends StorageService {
  @override
  Future<void> writeCacheFile(String name, String content) async {}
}

Channel _movie(String id, String name, String group) => Channel(
    id: 'p::$id',
    rawId: id,
    playlistId: 'p',
    name: name,
    group: group,
    url: 'https://example.com/$id.mp4',
    onDemand: true);

class _Movies extends PlaylistManager {
  _Movies(StorageService storage) : super(storage, CatalogDatabase());

  final action = [
    _movie('xt_vod_1', 'Alpha', 'Action'),
    _movie('xt_vod_2', 'Bravo', 'Action'),
    _movie('xt_vod_3', 'Charlie', 'Action'),
  ];

  @override
  List<M3uGroup> get vodGroups =>
      [M3uGroup(title: 'Action', playlistId: 'p', channels: action)];

  @override
  bool isPlaylistEnabled(String playlistId) => playlistId == 'p';

  @override
  bool canSeeMovie(Channel movie) => movie.group != 'Hidden';

  @override
  Future<Map<String, XtreamSeries>> seriesByIds(List<String> ids) async =>
      const {};
}

class _NoGuide extends EpgService {
  _NoGuide(super.storage);

  @override
  List<EpgProgram> getPrograms(String channelId) => [];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    DeviceTypeService.television = true;
    addTearDown(() => DeviceTypeService.television = false);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
            'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
            (_) async => const StandardMessageCodec().encodeMessage([null]));
  });

  Future<(PlaybackService, AppPreferences)> pumpMovies(
      WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({
      AppConstants.keyShowClock: false,
    });
    final storage = _Storage();
    await storage.init();
    final prefs = AppPreferences(storage);
    await prefs.init();
    prefs.isTelevision = true;
    prefs.keepGroupsOpen = true;
    prefs.setHideWhatsNew(true);
    final playlist = _Movies(storage);
    final playback = PlaybackService(storage, playlist);
    // Watched: Alpha, a hidden film, then Charlie (newest first: Charlie,
    // the hidden one, Alpha).
    for (final c in [
      _movie('xt_vod_1', 'Alpha', 'Action'),
      _movie('xt_vod_9', 'Secret', 'Hidden'),
      _movie('xt_vod_3', 'Charlie', 'Action'),
    ]) {
      await playback.recordWatched(c);
    }
    final epg = _NoGuide(storage);
    final viewers = ViewerProfileService(storage, playlist, playback);
    await tester.pumpWidget(MultiProvider(providers: [
      Provider<StorageService>.value(value: storage),
      ChangeNotifierProvider.value(value: prefs),
      ChangeNotifierProvider<PlaylistManager>.value(value: playlist),
      ChangeNotifierProvider.value(value: playback),
      ChangeNotifierProvider<EpgService>.value(value: epg),
      ChangeNotifierProvider.value(value: viewers),
    ], child: const MaterialApp(home: TvHomeScreen(initialTab: 'Movies'))));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 16));
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      playback.dispose();
      viewers.dispose();
      playlist.dispose();
      prefs.dispose();
      epg.dispose();
      await tester.pump();
    });
    return (playback, prefs);
  }

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pumpAndSettle();
  }

  Finder row(String label) => find.descendant(
      of: find.byWidgetPredicate(
          (w) => w.runtimeType.toString() == '_SelectableRow'),
      matching: find.text(label));

  Future<void> press(WidgetTester tester, Finder f) async {
    Focus.of(tester.element(f.first)).requestFocus();
    await settle(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await settle(tester);
  }

  Future<void> hold(WidgetTester tester, Finder f) async {
    Focus.of(tester.element(f.first)).requestFocus();
    await settle(tester);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.select);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.select);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
    await settle(tester);
  }

  List<String> cards(WidgetTester tester) => [
        for (final e in find.byType(PosterCard).evaluate())
          (e.widget as PosterCard).title
      ];

  testWidgets('History lists the watched films the profile sees, newest first',
      (tester) async {
    await pumpMovies(tester);
    expect(row('History'), findsOneWidget);
    await press(tester, row('History'));
    expect(cards(tester), ['Charlie', 'Alpha']);
  });

  testWidgets('hold OK on a History card > Remove from watch history',
      (tester) async {
    final (playback, _) = await pumpMovies(tester);
    await press(tester, row('History'));
    await hold(
        tester,
        find.descendant(
            of: find.byType(PosterCard), matching: find.text('Charlie')));
    final remove = find.text('Remove from watch history');
    expect(remove, findsOneWidget);
    await tester.tap(remove);
    await settle(tester);
    expect(cards(tester), ['Alpha']);
    expect(playback.recentlyPlayed.map((c) => c.rawId),
        isNot(contains('xt_vod_3')));
  });

  testWidgets('the switch hides History', (tester) async {
    final (_, prefs) = await pumpMovies(tester);
    await press(tester, row('History'));
    prefs.setHideBrowseHistory(true);
    await settle(tester);
    expect(row('History'), findsNothing);
    expect(cards(tester), containsAll(['Alpha', 'Bravo', 'Charlie']),
        reason: 'back to the rows');
  });
}
