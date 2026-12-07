import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/archive_models.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/screens/home_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/archive_cache.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/home_rows.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/vesper_ai/watch_list.dart';
import 'package:nox_iptv/services/viewer_profile_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'native_live_zap_test.dart' show ZapStorage;
import 'wide_guide_back_test.dart' show GuidePlaylist;

class _Cache extends ArchiveCache {
  @override
  Future<List<ArchiveMeta>> read(
          String sourceKey, ArchiveCatalog catalog) async =>
      const [];
  @override
  Future<DateTime?> fetchedAt(String sourceKey, ArchiveCatalog catalog) async =>
      null;
  @override
  Future<void> write(String sourceKey, ArchiveCatalog catalog,
      List<ArchiveMeta> items) async {}
}

const _source = ArchiveSource(
    manifestUrl: 'https://source.example/manifest.json',
    name: 'Source',
    catalogs: [
      ArchiveCatalog(type: ArchiveType.movie, id: 'all', name: 'All')
    ]);

/// Critical (Discord, 2026-12-06): the playlists' Continue Watching on Home
/// and the Media Hub's in a row of its own, each one hidden on its own; and
/// a Done check on the watch list.
void main() {
  testWidgets(
      'Continue Watching: playlists and Media Hub in two rows; watch list Done',
      (tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
            'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
            (_) async => const StandardMessageCodec().encodeMessage([null]));
    SharedPreferences.setMockInitialValues({
      AppConstants.keyArchiveSources: jsonEncode([_source.toJson()])
    });
    final storage = ZapStorage();
    await storage.init();
    // Saved before the split: Continue Watching shown, the rest hidden. The
    // Media Hub's row comes in right under it, shown like it.
    await storage.setHomeRows([
      'continue',
      'watchlist',
      for (final kind in HomeRowKind.values)
        if (kind != HomeRowKind.continueWatching &&
            kind != HomeRowKind.watchList &&
            kind != HomeRowKind.hubContinue)
          '-${kind.id}',
    ]);
    final playlist = GuidePlaylist(storage);
    final playback = PlaybackService(storage, playlist);
    final prefs = AppPreferences(storage);
    await prefs.init();
    prefs.isTelevision = true;
    final viewers = ViewerProfileService(storage, playlist, playback);
    final epg = EpgService(storage);
    final archive = ArchiveService(storage, cache: _Cache());

    // A playlist movie part-way through, and a Media Hub one.
    final heat = Channel(
        id: 'p::xt_vod_5',
        rawId: 'xt_vod_5',
        playlistId: 'p',
        name: 'Heat',
        group: 'Movies',
        url: 'https://example.com/movie/5.mkv');
    await playback.recordWatched(heat);
    await storage.setLastPosition(heat.id, 60000);
    await archive.recordWatched(_source,
        const ArchiveMeta(id: 'tt1', type: ArchiveType.movie, name: 'Dune'));

    // The watch list: two titles still to watch.
    Channel movie(int id, String name) => Channel(
        id: 'p::xt_vod_$id',
        rawId: 'xt_vod_$id',
        playlistId: 'p',
        name: name,
        group: 'Movies',
        url: 'https://example.com/movie/$id.mkv');
    final list = WatchList.instance;
    await list.add(storage, WatchListItem(channel: movie(7, 'Ronin')));
    await list.add(storage, WatchListItem(channel: movie(8, 'Thief')));

    await tester.pumpWidget(MultiProvider(providers: [
      Provider<StorageService>.value(value: storage),
      ChangeNotifierProvider<PlaylistManager>.value(value: playlist),
      ChangeNotifierProvider<PlaybackService>.value(value: playback),
      ChangeNotifierProvider<AppPreferences>.value(value: prefs),
      ChangeNotifierProvider<ViewerProfileService>.value(value: viewers),
      ChangeNotifierProvider<EpgService>.value(value: epg),
      ChangeNotifierProvider<ArchiveService>.value(value: archive),
    ], child: const MaterialApp(home: HomeScreen())));
    await tester.pumpAndSettle();

    // A card's name under it (the hero above the rows repeats the focused
    // card's name).
    final cards = find.byWidgetPredicate(
        (w) => w.runtimeType.toString() == '_HomeCard',
        description: 'Home card');
    Finder card(String text) =>
        find.descendant(of: cards, matching: find.text(text));
    double top(String text) => tester.getTopLeft(find.text(text).first).dy;
    double cardTop(String text) => tester.getTopLeft(card(text)).dy;
    double cardLeft(String text) => tester.getTopLeft(card(text)).dx;
    expect(find.text('Continue Watching'), findsOneWidget);
    expect(find.text('Continue Watching · Media Hub'), findsOneWidget);
    expect(card('Heat'), findsOneWidget);
    expect(card('Dune'), findsOneWidget);
    // Heat in the first row, Dune in the Media Hub's, under it.
    expect(cardTop('Heat'), lessThan(top('Continue Watching · Media Hub')));
    expect(top('Continue Watching · Media Hub'), lessThan(cardTop('Dune')));
    expect(cardTop('Dune'), lessThan(top('Watch list')));

    // Hold OK on Dune > Hide this row: only the Media Hub's row goes.
    await tester.longPress(card('Dune'));
    await tester.pumpAndSettle();
    expect(find.text('Remove from history'), findsOneWidget);
    await tester.tap(find.text('Hide this row'));
    await tester.pumpAndSettle();
    expect(find.text('Continue Watching · Media Hub'), findsNothing);
    expect(card('Dune'), findsNothing);
    expect(find.text('Continue Watching'), findsOneWidget);
    expect(card('Heat'), findsOneWidget);
    expect(HomeRows.load(storage).hidden, contains(HomeRowKind.hubContinue));
    expect(HomeRows.load(storage).hidden,
        isNot(contains(HomeRowKind.continueWatching)));

    // Watch list: newest first (Thief, Ronin); hold OK > Mark as done (the
    // first choice) puts a check on Thief and moves it after Ronin.
    expect(cardTop('Thief'), closeTo(cardTop('Ronin'), 1));
    expect(cardLeft('Thief'), lessThan(cardLeft('Ronin')));
    expect(find.byIcon(Icons.check_circle), findsNothing);
    await tester.longPress(card('Thief'));
    await tester.pumpAndSettle();
    expect(find.text('Remove from watch list'), findsOneWidget);
    await tester.tap(find.text('Mark as done'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.check_circle), findsOneWidget);
    expect(cardLeft('Thief'), greaterThan(cardLeft('Ronin')));
    expect(list.load(storage).map((i) => (i.title, i.isDone)),
        [('Ronin', false), ('Thief', true)]);

    // And back: Mark as not done.
    await tester.longPress(card('Thief'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mark as not done'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.check_circle), findsNothing);
    expect(list.load(storage).every((i) => !i.isDone), isTrue);

    await tester.pumpWidget(const SizedBox.shrink());
    viewers.dispose();
    playback.dispose();
    playlist.dispose();
    epg.dispose();
    archive.dispose();
    prefs.dispose();
  });
}
