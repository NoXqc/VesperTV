// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/l10n/l10n.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/series_details.dart';
import 'package:nox_iptv/models/xtream_series.dart';
import 'package:nox_iptv/screens/series_detail_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/device_memory_service.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/recording_service.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'catchup_save_fakes.dart';
import 'wide_guide_back_test.dart' show GuidePlaylist;

class _Downloads extends FakeRecordings {
  final done = <String>{};
  @override
  RecordingEntry? downloadFor(String sourceId) => !done.contains(sourceId)
      ? null
      : RecordingEntry(
          id: sourceId,
          title: 'Kept',
          league: '',
          gameKey: '',
          leagueId: '',
          gameStart: DateTime(2026),
          startAt: DateTime(2026),
          endAt: DateTime(2026),
          channelId: sourceId,
          channelName: '',
          playlistId: 'archive',
          url: '',
          path: '/rec/$sourceId.mkv',
          kind: 'download',
          state: RecState.done);
}

/// Critical (Discord, 2026-12-29, Android tablet): a show's Download offered
/// the next episode to watch or a whole season, never the ones picked: a
/// finger highlights no episode, and another season opened with a tap still
/// gave the next episode's.
void main() {
  late StorageService storage;
  late AppPreferences prefs;
  late GuidePlaylist playlist;
  late PlaybackService playback;
  late _Downloads downloads;
  late List<List<String>> asked;

  Channel episode(int s, int n) => Channel(
      id: 'archive::s${s}e$n',
      rawId: 's${s}e$n',
      playlistId: 'archive',
      name: 'Part $n of $s',
      group: 'Show',
      url: '');
  final seasons = {
    for (var s = 1; s <= 2; s++) s: [for (var n = 1; n <= 5; n++) episode(s, n)]
  };

  setUp(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
            'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
            (_) async => const StandardMessageCodec().encodeMessage([null]));
    SharedPreferences.setMockInitialValues({});
    await L10n.apply('en');
    storage = StorageService();
    await storage.init();
    prefs = AppPreferences(storage);
    await prefs.init();
    playlist = GuidePlaylist(storage);
    playback = PlaybackService(storage, playlist);
    downloads = _Downloads();
    asked = [];
    RecordingService.debugDownloadsSupported = true;
    RecordingService.debugInstance = downloads;
  });

  tearDown(() {
    playback.dispose();
    playlist.dispose();
    prefs.dispose();
    DeviceTypeService.television = false;
    RecordingService.debugDownloadsSupported = false;
    RecordingService.debugInstance = null;
  });

  Future<void> open(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MultiProvider(
        providers: [
          Provider.value(value: storage),
          ChangeNotifierProvider.value(value: prefs),
          ChangeNotifierProvider<PlaylistManager>.value(value: playlist),
          ChangeNotifierProvider.value(value: playback),
        ],
        child: MaterialApp(
            home: SeriesDetailScreen(
          series: XtreamSeries(
              seriesId: 0,
              playlistId: 'archive',
              name: 'Show',
              categoryId: 'archive'),
          showFavorite: false,
          loadEpisodes: () async => (
            episodes: seasons,
            plot: null,
            details: SeriesDetails(episodes: {
              for (final MapEntry(key: s, value: list) in seasons.entries)
                for (final (i, e) in list.indexed)
                  e.id: EpisodeDetails(
                      season: s, episodeNumber: i + 1, title: e.name)
            })
          ),
          playEpisode: (_, __) async {},
          downloadEpisodes: (_, episodes) async {
            asked.add([for (final e in episodes) e.rawId]);
            return null;
          },
        ))));
    await tester.pumpAndSettle();
  }

  Future<void> close(WidgetTester tester) async {
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  }

  Future<void> tap(WidgetTester tester, Finder what) async {
    await tester.tap(what);
    await tester.pumpAndSettle();
  }

  const tablet = Size(1280, 800);
  const phone = Size(400, 860);
  final downloadButton = find.byIcon(Icons.download_rounded);

  testWidgets('tablet: tick episodes of the season that is open',
      (tester) async {
    await open(tester, tablet);
    await tap(tester, find.text('Season 2').first);
    await tap(tester, downloadButton);
    expect(find.text('This episode: S2E1'), findsOneWidget);
    expect(find.text('Season 2: all 5 episodes'), findsOneWidget);
    await tap(tester, find.text('Choose episodes…'));
    expect(find.text('Tick the episodes to download'), findsOneWidget);
    // Ticked in any order: downloaded in the show's.
    await tap(tester, find.text('E4 · Part 4 of 2'));
    await tap(tester, find.text('E2 · Part 2 of 2'));
    await tap(tester, find.text('E5 · Part 5 of 2'));
    await tap(tester, find.text('E5 · Part 5 of 2'));
    await tap(tester, find.text('Download 2 episodes'));
    expect(asked, [
      ['s2e2', 's2e4']
    ]);
    await close(tester);
  });

  testWidgets('phone: hold an episode > Download', (tester) async {
    await open(tester, phone);
    final row = find.textContaining('Part 3 of 1');
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    await tester.longPress(row);
    await tester.pumpAndSettle();
    expect(find.text('Mark as watched'), findsOneWidget);
    await tap(tester, find.text('Download').last);
    expect(asked, [
      ['s1e3']
    ]);
    expect(storage.isFullyWatched('archive::s1e3'), isFalse);

    // And the list, from the Download button.
    await tester.ensureVisible(downloadButton);
    await tester.pumpAndSettle();
    await tap(tester, downloadButton);
    await tap(tester, find.text('Choose episodes…'));
    await tap(tester, find.text('E1 · Part 1 of 1'));
    await tap(tester, find.text('E2 · Part 2 of 1'));
    await tap(tester, find.text('Download 2 episodes'));
    expect(asked.last, ['s1e1', 's1e2']);
    await close(tester);
  });

  testWidgets('what is downloaded already is left out, and says so',
      (tester) async {
    downloads.done.addAll(['archive::s1e1', 'archive::s1e3']);
    await open(tester, tablet);
    await tap(tester, downloadButton);
    expect(find.text('Season 1: the 3 not downloaded yet'), findsOneWidget);
    await tap(tester, find.text('Choose episodes…'));
    expect(find.text('E3 · Part 3 of 1'), findsNothing);
    await tap(tester, find.text('E4 · Part 4 of 1'));
    await tap(tester, find.text('Download').last);
    expect(asked, [
      ['s1e4']
    ]);
    await tester.longPress(find.textContaining('Part 3 of 1').first);
    await tester.pumpAndSettle();
    await tap(tester, find.text('Downloaded'));
    expect(find.text('Delete download'), findsOneWidget);
    expect(asked, hasLength(1));
    await close(tester);
  });

  testWidgets('remote: hold stays the watched toggle, the list by arrows',
      (tester) async {
    DeviceTypeService.television = true;
    prefs.isTelevision = true;
    await open(tester, const Size(960, 540));
    await tester.longPress(find.textContaining('Part 2 of 1').first);
    await tester.pumpAndSettle();
    expect(storage.isFullyWatched('archive::s1e2'), isTrue);
    expect(asked, isEmpty);

    await tap(tester, downloadButton);
    await tap(tester, find.text('Choose episodes…'));
    expect(find.text('OK: tick · Right: download · Back: cancel'),
        findsOneWidget);
    Future<void> press(LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
    }

    await press(LogicalKeyboardKey.select);
    await press(LogicalKeyboardKey.arrowDown);
    await press(LogicalKeyboardKey.arrowDown);
    await press(LogicalKeyboardKey.select);
    await press(LogicalKeyboardKey.arrowRight);
    await press(LogicalKeyboardKey.select);
    expect(asked, [
      ['s1e1', 's1e3']
    ]);
    await close(tester);
  });

  testWidgets('Back in the list downloads nothing', (tester) async {
    await open(tester, tablet);
    await tap(tester, downloadButton);
    await tap(tester, find.text('Choose episodes…'));
    await tap(tester, find.text('E4 · Part 4 of 1'));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(asked, isEmpty);
    expect(find.text('Tick the episodes to download'), findsNothing);
    await close(tester);
  });
}
