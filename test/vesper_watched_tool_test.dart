import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nox_iptv/models/archive_models.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/series_details.dart';
import 'package:nox_iptv/models/xtream_series.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/archive_cache.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/tracker_api.dart';
import 'package:nox_iptv/services/vesper_ai/vesper_tools.dart';
import 'package:nox_iptv/services/vesper_ai/watch_list.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'native_live_zap_test.dart' show ZapStorage;

class _Host implements VesperHost {
  final questions = <String>[];
  bool answer = true;
  @override
  Future<bool> confirm(String question, Map<String, Object?> args) async {
    var s = question;
    args.forEach((k, v) => s = s.replaceAll('{$k}', '$v'));
    questions.add(s);
    return answer;
  }

  @override
  Future<void> playChannel(Channel channel) async {}
  @override
  Future<void> openSeries(XtreamSeries series) async {}
  @override
  Future<bool> openSection(String section, {String? query}) async => true;
  @override
  void showMessage(String text) {}
}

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
    manifestUrl: 'https://addon.example/manifest.json',
    name: 'Addon',
    catalogs: [
      ArchiveCatalog(type: ArchiveType.movie, id: 'all', name: 'All')
    ]);

final _future = DateTime.now().add(const Duration(days: 9));

/// Severance: S1E1 and S1E2 aired, S1E3 still to come.
class _Hub implements VesperHub {
  final show = HubTitle(
      _source.manifestUrl,
      const ArchiveMeta(
          id: 'tt11280740', type: ArchiveType.series, name: 'Severance'));
  final movie = HubTitle(
      _source.manifestUrl,
      const ArchiveMeta(
          id: 'tt0074285', type: ArchiveType.movie, name: 'Carrie'));
  late final episodes = [
    const ArchiveVideo(
        id: 'tt11280740:1:1',
        title: 'Good News',
        season: 1,
        episode: 1,
        released: '2022-02-18'),
    const ArchiveVideo(
        id: 'tt11280740:1:2', title: 'Half Loop', season: 1, episode: 2),
    ArchiveVideo(
        id: 'tt11280740:1:3',
        title: 'In Perpetuity',
        season: 1,
        episode: 3,
        released: _future.toIso8601String()),
  ];

  @override
  Future<List<HubTitle>> search(String query,
          {ArchiveType? type, int limit = 8}) async =>
      [
        if (type != ArchiveType.movie &&
            'severance'.contains(query.toLowerCase()))
          show,
        if (type != ArchiveType.series &&
            'carrie'.contains(query.toLowerCase()))
          movie,
      ];

  @override
  Future<HubTitle?> details(HubTitle title) async =>
      title.meta.id == show.meta.id
          ? HubTitle(
              show.sourceUrl,
              ArchiveMeta(
                  id: 'tt11280740',
                  type: ArchiveType.series,
                  name: 'Severance',
                  videos: episodes))
          : title;

  @override
  Future<List<ArchiveStreamOption>> streams(HubTitle title,
          {ArchiveVideo? episode}) async =>
      const [];
  @override
  Future<String> play(HubTitle title,
          {ArchiveVideo? episode, ArchiveStreamOption? option}) async =>
      'x';
  @override
  Future<void> openShow(HubTitle show) async {}
  @override
  List<(HubTitle, ArchiveVideo?)> continueWatching() => const [];
}

/// A playlist whose show "The Bear" has three episodes (the third airs
/// next week), without a provider.
class _Playlist extends PlaylistManager {
  _Playlist(super.storage, super.catalog);

  static Channel episode(int n) => Channel(
      id: 'p::xt_ep_$n',
      rawId: 'xt_ep_$n',
      playlistId: 'p',
      name: 'S01E0$n - Part $n',
      group: 'The Bear',
      url: 'https://example.com/series/$n.mkv')
    ..seriesId = 42
    ..seriesName = 'The Bear';

  @override
  Future<SeriesEpisodesResult> loadSeriesEpisodes(XtreamSeries series,
          {bool plotOnly = false}) async =>
      (
        episodes: {
          1: [episode(1), episode(2), episode(3)]
        },
        plot: null,
        details: SeriesDetails(episodes: {
          'p::xt_ep_1': const EpisodeDetails(
              season: 1,
              episodeNumber: 1,
              title: 'System',
              durationSeconds: 1800),
          'p::xt_ep_2': const EpisodeDetails(
              season: 1,
              episodeNumber: 2,
              title: 'Hands',
              durationSeconds: 1800),
          'p::xt_ep_3': EpisodeDetails(
              season: 1,
              episodeNumber: 3,
              title: 'Brigade',
              airDate: _future.toIso8601String().substring(0, 10)),
        }),
      );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late VesperToolbox box;
  late _Host host;
  late StorageService storage;
  late PlaybackService playback;
  late ArchiveService archive;
  final bear = XtreamSeries(
      seriesId: 42, playlistId: 'p', name: 'The Bear', categoryId: '1');

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      AppConstants.keyArchiveSources: jsonEncode([_source.toJson()])
    });
    final temp = await Directory.systemTemp.createTemp('vesper_watched_');
    addTearDown(() => temp.delete(recursive: true));
    storage = ZapStorage();
    await storage.init();
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final catalog = CatalogDatabase(databasePath: '${temp.path}/catalog.db');
    addTearDown(catalog.close);
    final manager = _Playlist(storage, catalog);
    addTearDown(manager.dispose);
    final prefs = AppPreferences(storage);
    await prefs.init();
    host = _Host();
    playback = PlaybackService(storage, manager);
    archive = ArchiveService(storage, cache: _Cache());
    box = VesperToolbox(
      playlist: manager,
      playback: playback,
      epg: EpgService(storage),
      storage: storage,
      prefs: prefs,
      host: host,
      hub: _Hub(),
      archive: archive,
    );
  });

  Future<void> watch(String id, double fraction, {int ms = 1800000}) async {
    await storage.setLastDuration(id, ms);
    await storage.setLastPosition(id, (ms * fraction).round());
  }

  test('episodes: a playlist show with watched, resume point and aired',
      () async {
    await watch('p::xt_ep_1', 1);
    await watch('p::xt_ep_2', 0.5);
    final r = await box
        .call('watched', {'action': 'episodes', 'ref': box.refFor(bear)});
    expect(r['error'], isNull);
    expect(r['title'], 'The Bear');
    expect(r['episodes_watched'], 1);
    expect(r['episodes_aired'], 2);
    expect(r['finished'], isFalse);
    final next = r['next_episode'] as Map;
    expect(next['episode'], 2);
    expect(next['title'], 'Hands');
    expect(next['percent'], 50);
    final eps = (r['episodes'] as List).cast<Map>();
    expect(eps[0]['watched'], isTrue);
    expect(eps[1]['watched'], isFalse);
    expect(eps[1]['percent'], 50);
    expect(eps[1]['position_min'], 15);
    expect(eps[1]['duration_min'], 30);
    expect(eps[2]['aired'], isFalse);
    expect(eps[0]['ref'], startsWith('e'));
  });

  test('episodes and mark: a Media Hub show, by name', () async {
    final r =
        await box.call('watched', {'action': 'episodes', 'name': 'severance'});
    expect(r['source'], 'Media Hub');
    expect((r['episodes'] as List).length, 3);
    expect(r['episodes_aired'], 2);

    final m = await box.call(
        'watched',
        {
          'action': 'mark',
          'name': 'severance',
          'season': 1,
          'episode': 1,
        },
        caller: VesperCaller.remoteApp);
    expect(m['changed'], isTrue);
    expect(host.questions.single,
        'An AI app wants to mark Severance S01E01 as watched.');
    expect(
        storage.isFullyWatched(
            ArchiveService.channelId(_source, 'tt11280740:1:1', episode: true)),
        isTrue);
    final again =
        await box.call('watched', {'action': 'episodes', 'name': 'severance'});
    expect(((again['episodes'] as List).first as Map)['watched'], isTrue);
    expect(again['episodes_watched'], 1);
  });

  test('mark: an episode ref unwatched; a No on the TV changes nothing',
      () async {
    await watch('p::xt_ep_1', 1);
    final r = await box
        .call('watched', {'action': 'episodes', 'ref': box.refFor(bear)});
    final ref = ((r['episodes'] as List).first as Map)['ref'] as String;
    host.answer = false;
    final no = await box.call(
        'watched', {'action': 'mark', 'ref': ref, 'watched': false},
        caller: VesperCaller.remoteApp);
    expect(no['error'], contains('said no'));
    expect(storage.isFullyWatched('p::xt_ep_1'), isTrue);
    host.answer = true;
    final yes = await box.call(
        'watched', {'action': 'mark', 'ref': ref, 'watched': false},
        caller: VesperCaller.remoteApp);
    expect(yes['changed'], isTrue);
    expect(yes['trakt_simkl'], contains('not sent'));
    expect(storage.isFullyWatched('p::xt_ep_1'), isFalse);
    // The viewer's own Vesper doesn't ask.
    host.questions.clear();
    await box.call('watched', {'action': 'mark', 'ref': ref});
    expect(host.questions, isEmpty);
    expect(storage.isFullyWatched('p::xt_ep_1'), isTrue);
  });

  test('watchlist: progress, finished and an honest last watched date',
      () async {
    Channel movie(int n, String name) => Channel(
        id: 'p::xt_vod_$n',
        rawId: 'xt_vod_$n',
        playlistId: 'p',
        name: name,
        group: 'Movies',
        url: 'https://example.com/movie/$n.mkv');
    final heat = movie(1, 'Heat'), ronin = movie(2, 'Ronin');
    await playback.recordWatched(heat);
    await watch(heat.id, 0.4);
    await watch('p::xt_ep_1', 1);
    await watch('p::xt_ep_2', 1);
    final list = WatchList.instance;
    await list.add(storage, WatchListItem(channel: ronin));
    await list.add(storage, WatchListItem(channel: heat));
    await list.add(storage, WatchListItem(series: bear));
    await list.add(storage, WatchListItem(hub: _Hub().show));

    final r = await box.call('watched', {'action': 'watchlist'});
    final items = {
      for (final i in (r['watchlist'] as List).cast<Map>()) i['title']: i
    };
    expect(items['Heat']!['percent'], 40);
    expect(items['Heat']!['finished'], isFalse);
    expect(items['Heat']!['last_watched_source'], 'this TV');
    expect(items['Ronin']!['percent'], 0);
    expect(items['Ronin']!['last_watched'], 'unknown');
    // Every aired episode watched: finished, the next one not aired yet.
    final show = items['The Bear']!;
    expect(show['episodes_watched'], 2);
    expect(show['episodes_aired'], 2);
    expect(show['finished'], isTrue);
    expect((show['next_episode'] as Map)['aired'], isFalse);
    // Positions set by hand have no play date.
    expect(show['last_watched'], 'unknown');
    expect(items['Severance']!['source'], 'Media Hub');
    expect(items['Severance']!['episodes_watched'], 0);
  });

  test('history: finished titles of the last days, with their source',
      () async {
    final old = Channel(
        id: 'p::xt_vod_9',
        rawId: 'xt_vod_9',
        playlistId: 'p',
        name: 'Old Film',
        group: 'Movies',
        url: 'https://example.com/movie/9.mkv');
    final film = Channel(
        id: 'p::xt_vod_8',
        rawId: 'xt_vod_8',
        playlistId: 'p',
        name: 'New Film',
        group: 'Movies',
        url: 'https://example.com/movie/8.mkv');
    final half = Channel(
        id: 'p::xt_vod_7',
        rawId: 'xt_vod_7',
        playlistId: 'p',
        name: 'Half Film',
        group: 'Movies',
        url: 'https://example.com/movie/7.mkv');
    for (final c in [old, film, half]) {
      await playback.recordWatched(c);
    }
    await storage.setPlayedAt(
        old.id,
        DateTime.now()
            .subtract(const Duration(days: 45))
            .millisecondsSinceEpoch);
    await watch(old.id, 1);
    await watch(film.id, 0.97);
    await watch(half.id, 0.5);
    await playback.recordWatched(_Playlist.episode(1));
    await watch('p::xt_ep_1', 1);

    final r = await box.call('watched', {'action': 'history'});
    final titles = [for (final i in (r['history'] as List).cast<Map>()) i];
    expect(titles.map((i) => i['title']), ['The Bear', 'New Film']);
    expect(titles.first['season'], 1);
    expect(titles.first['episode'], 1);
    expect(titles.every((i) => i['source'] == 'this TV'), isTrue);
    expect(r['note'], contains('No Trakt / Simkl account'));
    final wider = await box.call('watched', {'action': 'history', 'days': 60});
    expect((wider['history'] as List).length, 3);
  });

  test('continue: the Home rows, playlists and Media Hub', () async {
    final heat = Channel(
        id: 'p::xt_vod_5',
        rawId: 'xt_vod_5',
        playlistId: 'p',
        name: 'Heat',
        group: 'Movies',
        url: 'https://example.com/movie/5.mkv');
    await playback.recordWatched(heat);
    await watch(heat.id, 0.25, ms: 8000000);
    await archive.recordWatched(_source,
        const ArchiveMeta(id: 'tt1', type: ArchiveType.movie, name: 'Dune'));
    final r = await box.call('watched', {'action': 'continue'});
    final playlists = (r['playlists'] as List).cast<Map>();
    expect(playlists.single['title'], 'Heat');
    expect(playlists.single['percent'], 25);
    expect(playlists.single['position_min'], 33);
    final hub = (r['media_hub'] as List).cast<Map>();
    expect(hub.single['title'], 'Dune');
    expect(hub.single['source'], 'Media Hub · Addon');
  });

  test('vesper_help has the watched topic', () {
    expect(vesperHelpTopics['watched'], contains('mark'));
    expect(vesperHelpTopics['overview'], contains('watched'));
  });

  test('Trakt history keeps titles and watched dates', () async {
    final now = DateTime.now().toUtc();
    final api = TrackerApi(client: MockClient((req) async {
      Object body = const [];
      switch (req.url.path) {
        case '/sync/watched/shows':
          if (req.url.queryParameters['page'] == '1') {
            body = [
              {
                'show': {
                  'title': 'The Bear',
                  'year': 2022,
                  'ids': {'tmdb': 136315}
                },
                'seasons': [
                  {
                    'number': 1,
                    'episodes': [
                      {
                        'number': 2,
                        'last_watched_at': now
                            .subtract(const Duration(days: 2))
                            .toIso8601String()
                      }
                    ]
                  }
                ]
              }
            ];
          }
        case '/sync/watched/movies':
          if (req.url.queryParameters['page'] == '1') {
            body = [
              {
                'last_watched_at':
                    now.subtract(const Duration(days: 1)).toIso8601String(),
                'movie': {
                  'title': 'Heat',
                  'year': 1995,
                  'ids': {'imdb': 'tt0113277'}
                }
              }
            ];
          }
      }
      return http.Response(jsonEncode(body), 200,
          headers: {'x-pagination-page-count': '1'});
    }));
    final h = await api.fetchHistory(
        const TrackerLogin(kind: TrackerKind.trakt, accessToken: 'T'));
    expect(h.watchedLog.map((w) => w.title), ['Heat', 'The Bear']);
    expect(h.watchedLog.first.service, 'Trakt');
    expect(h.watchedLog.last.isEpisode, isTrue);
    expect(h.watchedLog.last.episode, 2);
    expect(h.movieWatched(['imdb:tt0113277']), isTrue);
  });
}
