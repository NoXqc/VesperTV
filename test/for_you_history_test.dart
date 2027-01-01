// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nox_iptv/models/archive_models.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/playlist_profile.dart';
import 'package:nox_iptv/models/xtream_series.dart';
import 'package:nox_iptv/services/archive_api_service.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/for_you.dart';
import 'package:nox_iptv/services/for_you_viewer.dart';
import 'package:nox_iptv/services/on_demand_match.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/tracker_api.dart';
import 'package:nox_iptv/services/tracker_sync.dart';
import 'package:nox_iptv/services/vesper_ai/watch_list.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// What `ForYouViewer` reads of a profile, with the app's own history,
/// favourites and watch list.
class _Storage extends StorageService {
  @override
  Future<void> writeCacheFile(String name, String content) async {}
}

Channel _movie(String id, String name, {String group = 'Movies', String? tmdb}) =>
    Channel(
        id: 'p::$id',
        rawId: id,
        playlistId: 'p',
        name: name,
        group: group,
        tmdbId: tmdb,
        url: 'https://example.test/$id.mkv',
        onDemand: true);
Channel _episode(int n) => Channel(
    id: 'p::xt_ep_$n',
    rawId: 'xt_ep_$n',
    playlistId: 'p',
    name: 'The Wire - S01E0$n',
    group: 'Series',
    seriesId: 7,
    seriesName: 'The Wire',
    url: 'https://example.test/e$n.mkv',
    onDemand: true);

class _Playlist extends PlaylistManager {
  _Playlist(StorageService storage, this.lists)
      : super(storage, CatalogDatabase());
  final ForYou lists;
  @override
  ForYou get forYou => lists;
  @override
  List<PlaylistProfile> get shownProfiles =>
      [
        PlaylistProfile(
            id: 'p',
            name: 'P',
            mode: 'xtream',
            sortOrder: 0,
            createdAt: DateTime(2026))
      ];
  @override
  bool isPlaylistEnabled(String playlistId) => true;
  @override
  bool canSeeMovie(Channel movie) => true;
  @override
  bool canSeeShow(XtreamSeries show) => true;
  @override
  Future<Map<String, XtreamSeries>> seriesByIds(List<String> ids) async => {
        for (final id in ids)
          id: XtreamSeries(
              seriesId: 7,
              playlistId: 'p',
              name: 'EN - The Wire (2002)',
              categoryId: 'Drama',
              tmdbId: '1438')
      };
  @override
  Future<List<Channel>> visibleVodByIds(Iterable<String> ids) async => [
        for (final id in ids) _movie(id.substring(3), 'EN - $id', tmdb: '949')
      ];
  @override
  Future<void> ensureFavoriteCatalogLoaded() async {}
  @override
  List<Channel> get favoriteMovies => [_movie('fav', 'Casino (1995)')];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(ForYouViewer.debugForget);
  _hubTest();
  late _Storage storage;
  late _Playlist playlist;
  late PlaybackService playback;
  late ForYouViewer viewer;
  late Directory temp;
  final asked = <List<ForYouAct>>[];

  setUp(() async {
    asked.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
            'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
            (_) async => const StandardMessageCodec().encodeMessage([null]));
    SharedPreferences.setMockInitialValues({});
    storage = _Storage();
    await storage.init();
    temp = await Directory.systemTemp.createTemp('vesper-foryou-h-');
    playlist = _Playlist(storage, _Recorder(asked, temp));
    playback = PlaybackService(storage, playlist);
    viewer = ForYouViewer(
        playlist: playlist,
        storage: storage,
        playback: playback,
        debugPlaylistIds: ['p', 'another profile\'s']);
  });
  tearDown(() async {
    playback.dispose();
    playlist.dispose();
    await temp.delete(recursive: true);
  });

  Future<void> watch(Channel c, double of) async {
    await playback.recordWatched(c);
    await storage.setLastPosition(c.id, (of * 100000).round());
    await storage.setLastDuration(c.id, 100000);
  }

  test('films: history, star, watch list, Trakt; never an adult group',
      () async {
    await watch(_movie('xt_vod_1', 'Heat (1995)'), 0.9);
    await watch(_movie('xt_vod_2', 'Something (2020)', group: 'XXX | Films'), 1);
    await watch(_episode(1), 1);
    await WatchList.instance.add(
        storage, WatchListItem(channel: _movie('xt_vod_3', 'Ronin (1998)')));
    final trackers = TrackerHistory()
      ..watchedLog.add(TrackerWatched(
          service: 'Trakt',
          title: 'Thief', year: '1981', at: DateTime.now()));
    final acts = await viewer.actsOf(ArchiveType.movie, trackers);
    expect([for (final a in acts) '${a.signal.name} ${a.ref}'], [
      'played p::xt_vod_1',
      'tracker tracker:thief',
      'favourite p::fav',
      'watchList p::xt_vod_3',
    ]);
    expect(acts.first.tmdb, '949', reason: 'from the catalog');
    expect(acts.first.fraction, closeTo(0.9, 0.01));
    expect(acts.first.at, isNotNull);
  });

  test('a show is one title, its episodes counted', () async {
    for (var n = 1; n <= 3; n++) {
      await watch(_episode(n), 1);
    }
    await watch(_movie('xt_vod_1', 'Heat (1995)'), 0.9);
    final acts = await viewer.actsOf(ArchiveType.series, null);
    expect(acts.single.name, 'EN - The Wire (2002)');
    expect(acts.single.tmdb, '1438');
    expect(acts.single.episodes, 3);
    expect(acts.single.signal, ForYouSignal.played);
  });

  test('made for the playlists and the profile in use, off = nothing at all',
      () async {
    await watch(_movie('xt_vod_1', 'Heat (1995)'), 0.9);
    await viewer.refresh();
    expect(asked, hasLength(2), reason: 'films and shows');
    await viewer.refresh();
    expect(asked, hasLength(2), reason: 'Home asks at every load');
    await viewer.refresh(force: true);
    expect(asked, hasLength(4));
    asked.length = 2;
    final lists = playlist.lists as _Recorder;
    expect(lists.viewers, {AppConstants.mainViewerId});
    expect(lists.playlists, {'p'});
    await storage.setForYou(false);
    await viewer.refresh(force: true);
    expect(asked, hasLength(2));
    expect(viewer.titles(ArchiveType.movie).picks, isEmpty);
    await viewer.setOn(false);
    expect(lists.forgot, [AppConstants.mainViewerId]);
  });

  test('Not interested: kept per profile, the newest 500', () async {
    for (var i = 0; i < 510; i++) {
      await storage.addForYouNot('tt$i');
    }
    await storage.addForYouNot('tt300');
    expect(storage.getForYouNot(), hasLength(500));
    expect(storage.getForYouNot().last, 'tt300');
    expect(storage.getForYouNot(), isNot(contains('tt0')));
    await storage.setActiveViewerId('kid');
    expect(storage.getForYouNot(), isEmpty);
    expect(storage.getForYou(), isTrue);
  });
}

/// The Media Hub's rows from its own history, without a single playlist.
void _hubTest() {
  testWidgets('the Media Hub alone: its rows, and what takes a title out',
      (tester) async {
    await tester.runAsync(() async {
      const addon = ArchiveSource(
        manifestUrl: 'https://addon.example/manifest.json',
        name: 'Add-on',
        imdbResources: {
          'stream': ['movie', 'series']
        },
      );
      SharedPreferences.setMockInitialValues({
        AppConstants.keyArchiveSources: jsonEncode([addon.toJson()]),
      });
      final storage = _Storage();
      await storage.init();
      final temp = await Directory.systemTemp.createTemp('vesper-hub-');
      final lists = ForYou(CatalogDatabase(),
          client: MockClient((request) async => http.Response(
              jsonEncode([
                if (request.url.path == '/movies/tt1/related')
                  for (var i = 10; i < 30; i++)
                    {
                      'title': 'Like $i',
                      'year': 2015,
                      'ids': {'imdb': 'tt$i', 'tmdb': i},
                      'genres': ['action'],
                      'rating': 7.5,
                      'votes': 900,
                      'released': '2015-05-01',
                    }
              ]),
              200)),
          folder: () async => temp);
      final playlist = _Playlist(storage, lists);
      final playback = PlaybackService(storage, playlist);
      final archive = ArchiveService(storage,
          api: ArchiveApiService(
              client: MockClient((_) async => http.Response('{}', 404))));
      final viewer = ForYouViewer(
          playlist: playlist,
          storage: storage,
          playback: playback,
          archive: archive,
          debugPlaylistIds: const []);
      archive.suggestions = viewer;
      lists.addListener(archive.suggestionsChanged);

      const heat =
          ArchiveMeta(id: 'tt1', type: ArchiveType.movie, name: 'Heat');
      await archive.recordWatched(addon, heat);
      await TrackerSync.setLocalWatched(
          storage, ArchiveService.channelId(addon, 'tt1', episode: false),
          watched: true);
      expect(archive.suggests, isTrue);
      expect(archive.rows(ArchiveType.movie).where((r) => r.suggested), isEmpty);

      await viewer.hubOpened();
      ForYouHubTitles now() => viewer.hubTitles(ArchiveType.movie);
      expect(now().becauseOf, 'Heat');
      // A star (Casino) is a second title that says something: both rows.
      expect(now().picks, hasLength(10));
      expect(now().because, hasLength(10));
      expect(identical(now(), now()), isTrue, reason: 'asked at every build');
      expect([
        for (final r in archive.rows(ArchiveType.movie))
          if (r.suggested) r.title
      ], ['Recommended for you', 'Because you watched Heat']);

      List<String> ids() =>
          [for (final m in [...now().picks, ...now().because]) m.id];
      final [a, b, c, ...] = now().because;
      await viewer.hubRefuse(a.id);
      expect(ids(), isNot(contains(a.id)));
      await archive.recordWatched(ArchiveService.suggestedSource, b);
      expect(ids(), isNot(contains(b.id)));
      await TrackerSync.setLocalWatched(
          storage,
          ArchiveService.channelId(ArchiveService.suggestedSource, c.id,
              episode: false),
          watched: true);
      viewer.hubMarked();
      expect(ids(), isNot(contains(c.id)));
      expect(ids().toSet(), hasLength(17));

      await storage.setForYou(false);
      expect(ids(), isEmpty);
      await storage.setForYou(true);
      // Out of the history: no row says it was watched.
      await archive.removeFromHistory(addon, heat);
      expect(now().becauseOf, isNull);

      archive.dispose();
      playback.dispose();
      await temp.delete(recursive: true);
    });
  });
}

class _Recorder extends ForYou {
  _Recorder(this.asked, Directory temp)
      : super(CatalogDatabase(),
            client: MockClient((_) async => http.Response(jsonEncode([]), 200)),
            folder: () async => temp);
  final List<List<ForYouAct>> asked;
  final viewers = <String>{}, playlists = <String>{};
  final forgot = <String>[];

  @override
  Future<void> refresh(String viewer, ArchiveType type,
      List<String> playlistIds, List<ForYouAct> acts,
      {Set<String> watched = const {}, bool hub = false, bool force = false, DateTime? at}) async {
    asked.add(acts);
    viewers.add(viewer);
    playlists.addAll(playlistIds);
  }

  @override
  Future<void> forget(String viewer) async => forgot.add(viewer);

  @override
  ForYouTitles rowsOf(String viewer, ArchiveType type,
          {required bool Function(OnDemandCopy copy) sees,
          required bool Function(OnDemandCopy copy) seen,
          required bool Function(String ref) known,
          Set<String> refused = const {}}) =>
      const ForYouTitles();
}
