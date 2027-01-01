import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nox_iptv/models/archive_models.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/screens/archive_playback.dart';
import 'package:nox_iptv/screens/desktop_player_screen.dart';
import 'package:nox_iptv/services/archive_api_service.dart';
import 'package:nox_iptv/services/archive_playback_preferences.dart';
import 'package:nox_iptv/services/archive_resume_source.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Next episode in the player on a Media Hub show: it goes on with the stream
/// playing, or the one most like it, and never opens the source list while
/// something fits (owner, 2026-12-29).

const _picked = 0, _other = 1;

ArchiveSource _source(int i) => ArchiveSource(
        manifestUrl: 'https://source$i.example/manifest.json',
        name: 'Source $i',
        searchCatalogsChecked: true,
        imdbResources: const {
          'stream': ['movie', 'series']
        },
        catalogs: const [
          ArchiveCatalog(type: ArchiveType.movie, id: 'movies', name: 'Movies')
        ]);

final _show = ArchiveMeta(
    id: 'tt456',
    type: ArchiveType.series,
    name: 'Severance',
    videos: [
      for (var e = 1; e <= 3; e++)
        ArchiveVideo(
            id: 'tt456:1:$e', title: 'Episode $e', season: 1, episode: e)
    ]);

Map<String, dynamic> _row(String id, String name, String title,
        {String? group}) =>
    {
      'url': 'https://cdn.example/$id',
      'name': name,
      'title': title,
      if (group != null) 'behaviorHints': {'bingeGroup': group},
    };

/// [source] -1 = the viewer's own playlists (IPTV copies in Sources).
ArchiveStreamOption _option(Map<String, dynamic> row, [int source = _picked]) =>
    ArchiveStreamOption(
        source: source < 0 ? ArchiveService.iptvSource : _source(source),
        stream: ArchiveStream.fromJson(row)!);

/// Takes the player's route off before it builds (it needs libmpv) and keeps
/// what it was given.
class _Player extends NavigatorObserver {
  DesktopPlayerScreen? screen;
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is! MaterialPageRoute || previousRoute == null) return;
    final page = route.builder(navigator!.context);
    if (page is! DesktopPlayerScreen) return;
    screen = page;
    scheduleMicrotask(() => navigator!.removeRoute(route));
  }
}

class _Links extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) => _Client();
}

class _Client extends Fake implements HttpClient {
  @override
  Duration? connectionTimeout;
  @override
  Future<HttpClientRequest> getUrl(Uri url) async => _Request();
  @override
  void close({bool force = false}) {}
}

class _Request extends Fake implements HttpClientRequest {
  @override
  bool followRedirects = true;
  @override
  HttpHeaders get headers => _Headers();
  @override
  Future<HttpClientResponse> close() async => _Response();
}

class _Headers extends Fake implements HttpHeaders {
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {}
  @override
  String? value(String name) => null;
}

class _Response extends Fake implements HttpClientResponse {
  @override
  int get statusCode => 206;
  @override
  bool get isRedirect => false;
  @override
  int get contentLength => -1;
  @override
  HttpHeaders get headers => _Headers();
  @override
  StreamSubscription<List<int>> listen(void Function(List<int>)? onData,
          {Function? onError, void Function()? onDone, bool? cancelOnError}) =>
      const Stream<List<int>>.empty().listen(onData);
}

void main() {
  late StorageService storage;
  late ArchiveService hub;
  late Map<int, List<Map<String, dynamic>>> rows;
  late List<String> log;
  Channel? resolved;

  // Episode 1 as the owner had it: 4K HDR, French, 8 GB.
  final playing = _row('e1', 'TB⚡ 2160p',
      'Severance.S01E01.VFF.2160p.HDR10.HEVC-ONE.mkv 💾 8.2 GB',
      group: 'aio|2160p|ONE');

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      AppConstants.keyArchiveSources:
          jsonEncode([_source(_picked).toJson(), _source(_other).toJson()])
    });
    storage = StorageService();
    await storage.init();
    rows = {_picked: [], _other: []};
    hub = ArchiveService(storage,
        api: ArchiveApiService(
            client: MockClient((r) async => r.url.path.contains('/stream/')
                ? http.Response.bytes(
                    utf8.encode(jsonEncode({
                      'streams': rows[int.parse(
                          RegExp(r'source(\d)').firstMatch(r.url.host)![1]!)]
                    })),
                    200)
                : http.Response('{}', 404))));
    HttpOverrides.global = _Links();
  });
  tearDown(() {
    HttpOverrides.global = null;
    hub.dispose();
  });

  final list = find.byIcon(Icons.play_circle_outline);

  /// Plays episode 1 from [playing], then presses Next episode. Null while
  /// (or because) the list is up.
  Future<Channel?> next(WidgetTester tester,
      {Map<String, dynamic>? from, int source = _picked}) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    log = [];
    final print = debugPrint;
    debugPrint = (m, {wrapWidth}) => log.add(m ?? '');
    final player = _Player();
    final videos = {
      for (final v in _show.videos)
        hub
            .channelFor(_source(_picked), _show, const ArchiveStream(),
                episode: v)
            .id: v
    };
    final queue = [
      for (final v in _show.videos)
        hub.channelFor(_source(_picked), _show, const ArchiveStream(),
            episode: v)
    ];
    final playlists = PlaylistManager(storage, CatalogDatabase());
    await tester.pumpWidget(MultiProvider(
        providers: [
          Provider<StorageService>.value(value: storage),
          ChangeNotifierProvider.value(value: hub),
          ChangeNotifierProvider(
              create: (_) => PlaybackService(storage, playlists)),
        ],
        child: MaterialApp(
            navigatorObservers: [player],
            home: Builder(
                builder: (ctx) => Scaffold(
                    body: TextButton(
                        onPressed: () => playArchiveTitle(ctx,
                            source: _source(_picked),
                            meta: _show,
                            episode: _show.videos.first,
                            queue: queue,
                            videosById: videos,
                            chosen: _option(from ?? playing, source)),
                        child: const Text('Play')))))));
    await tester.tap(find.text('Play'));
    for (var i = 0; i < 8 && player.screen == null; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    resolved = null;
    unawaited(
        player.screen!.resolveQueued!(queue[1]).then((c) => resolved = c));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    debugPrint = print;
    expect(tester.takeException(), isNull);
    return resolved;
  }

  Future<void> done(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  }

  String choice() => log.lastWhere((l) => l.startsWith('ArchiveResume:'));

  testWidgets('the same release plays', (tester) async {
    rows[_picked] = [
      _row('big', 'TB⚡ 2160p', 'S01E02.VFF.2160p.HDR10.HEVC-TWO 8.2 GB',
          group: 'aio|2160p|TWO'),
      _row('same', 'TB⚡ 2160p', 'S01E02.VFF.2160p.HDR10.HEVC-ONE 9.9 GB',
          group: 'aio|2160p|ONE'),
    ];
    expect((await next(tester))?.url, 'https://cdn.example/same');
    expect(choice(), contains('via=release'));
    await done(tester);
  });

  testWidgets('the same release, listed by another source only',
      (tester) async {
    rows[_picked] = [
      _row('two', 'TB⚡ 2160p', 'S01E02.VFF.2160p.HDR10.HEVC-TWO 8.2 GB',
          group: 'aio|2160p|TWO'),
    ];
    rows[_other] = [
      _row('same', 'TB⚡ 2160p', 'S01E02.VFF.2160p.HDR10.HEVC-ONE 8.0 GB',
          group: 'aio|2160p|ONE'),
    ];
    expect((await next(tester))?.url, 'https://cdn.example/same');
    await done(tester);
  });

  testWidgets('no such release: the one most like it, not the list',
      (tester) async {
    rows[_picked] = [
      _row('remux', 'TB⚡ 2160p', 'S01E02.VFF.2160p.HDR10.REMUX.HEVC 31 GB',
          group: 'aio|2160p|REMUX'),
      _row('wait', 'TB⏳ 2160p', 'S01E02.VFF.2160p.HDR10.HEVC-TWO 8.2 GB',
          group: 'aio|2160p|wait'),
      _row('english', 'TB⚡ 2160p', 'S01E02.2160p.HDR10.HEVC-TWO 8.2 GB',
          group: 'aio|2160p|TWO'),
      _row('hd', 'TB⚡ 1080p', 'S01E02.VFF.1080p.HEVC-TWO 8.2 GB',
          group: 'aio|1080p|TWO'),
      _row('close', 'TB⚡ 2160p', 'S01E02.VFF.2160p.HDR10.HEVC-TWO 9.1 GB',
          group: 'aio|2160p|vff|TWO'),
    ];
    expect((await next(tester))?.url, 'https://cdn.example/close');
    expect(list, findsNothing);
    expect(choice(), contains('via=closest'));
    await done(tester);
  });

  testWidgets('no such release with Largest file on: the largest',
      (tester) async {
    await storage.setArchiveAutoLargest(true);
    rows[_picked] = [
      _row('close', 'TB⚡ 2160p', 'S01E02.VFF.2160p.HDR10.HEVC-TWO 8.2 GB',
          group: 'aio|2160p|TWO'),
      _row('remux', 'TB⚡ 2160p', 'S01E02.VFF.2160p.HDR10.REMUX.HEVC 31 GB',
          group: 'aio|2160p|REMUX'),
    ];
    expect((await next(tester))?.url, 'https://cdn.example/remux');
    await done(tester);
  });

  testWidgets('nothing within Maximum quality: the list, once', (tester) async {
    await const ArchivePlaybackPreferences(maxHeight: 720).save(storage);
    rows[_picked] = [
      _row('a', 'TB⚡ 2160p', 'S01E02.2160p 8 GB', group: 'aio|2160p|TWO'),
      _row('b', 'TB⚡ 1080p', 'S01E02.1080p 4 GB', group: 'aio|1080p|TWO'),
    ];
    expect(await next(tester), isNull);
    expect(list, findsNWidgets(2));
    await tester.binding.handlePopRoute();
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(list, findsNothing);
    await done(tester);
  });

  group('a playlist that never answers', () {
    setUp(() async {
      await storage.setHubIptvSources(true);
      hub.iptvStreams = (_, __, ___) => Completer<List<ArchiveStream>>().future;
    });

    testWidgets('does not hold the same release', (tester) async {
      rows[_picked] = [
        _row('same', 'TB⚡ 2160p', 'S01E02.VFF.2160p 9 GB',
            group: 'aio|2160p|ONE'),
      ];
      expect((await next(tester))?.url, 'https://cdn.example/same');
      await done(tester);
    });

    testWidgets('does not hold the closest one', (tester) async {
      rows[_picked] = [
        _row('hd', 'TB⚡ 1080p', 'S01E02.VFF.1080p 4 GB',
            group: 'aio|1080p|TWO'),
        _row('close', 'TB⚡ 2160p', 'S01E02.VFF.2160p.HDR10.HEVC 9 GB',
            group: 'aio|2160p|TWO'),
      ];
      expect((await next(tester))?.url, 'https://cdn.example/close');
      await done(tester);
    });

    testWidgets('does not hold a source without release groups',
        (tester) async {
      rows[_other] = [_row('other', 'Server', 'S01E02 4K')];
      rows[_picked] = [_row('own', 'Server', 'S01E02')];
      expect((await next(tester, from: _row('e1', 'Server', 'S01E01')))?.url,
          'https://cdn.example/own');
      await done(tester);
    });

    testWidgets('is waited for when nothing else has the episode',
        (tester) async {
      expect(await next(tester), isNull);
      expect(list, findsNothing);
      expect(log.where((l) => l.startsWith('ArchiveResume:')), hasLength(1));
      await done(tester);
    });

    testWidgets('is waited for when its copy is the one playing',
        (tester) async {
      rows[_picked] = [_row('addon', 'TB⚡ 1080p', 'S01E02.1080p 4 GB')];
      expect(
          await next(tester,
              from: _row('e1', 'IPTV', 'Severance S01E01'), source: -1),
          isNull);
      await done(tester);
    });
  });

  testWidgets('an episode left in the middle waits for its own stream',
      (tester) async {
    await storage.setHubIptvSources(true);
    final copies = Completer<List<ArchiveStream>>();
    hub.iptvStreams = (_, __, ___) => copies.future;
    final id = hub
        .channelFor(_source(_picked), _show, const ArchiveStream(),
            episode: _show.videos[1])
        .id;
    final copy = _option(_row('copy', 'IPTV', 'Severance S01E02'), -1);
    await ArchiveResumeSource(storage, id).remember(copy);
    await storage.setLastPosition(id, 60000);
    rows[_picked] = [
      _row('same', 'TB⚡ 2160p', 'S01E02.VFF.2160p 9 GB',
          group: 'aio|2160p|ONE'),
    ];
    expect(await next(tester), isNull);
    copies.complete([copy.stream]);
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(resolved?.url, 'https://cdn.example/copy');
    await done(tester);
  });

  group('closestRelease', () {
    String? closest(Map<String, dynamic> last, List<Map<String, dynamic>> next,
            {Map? release}) =>
        ArchiveResumeSource.closestRelease(
            release ?? ArchiveResumeSource.releaseOf(_option(last)),
            [for (final row in next) _option(row)])?.stream.name;

    test('an untagged release is English: never a Russian dub', () {
      expect(
          closest(_row('e1', 'a', 'S01E01.2160p 8 GB'), [
            _row('1', 'ru', 'S01E02.2160p.Russian 8 GB'),
            _row('2', 'hd', 'S01E02.1080p 3 GB'),
          ]),
          'hd');
      expect(
          closest(_row('e1', 'a', 'S01E01.2160p 8 GB'), [
            _row('1', 'multi', 'S01E02.2160p.MULTi 9 GB'),
            _row('2', 'hd', 'S01E02.1080p 3 GB'),
          ]),
          'multi');
    });

    test('a whole season\'s link comes last', () {
      expect(
          closest(_row('e1', 'a', 'Show.S01E01.1080p 3 GB'), [
            _row('1', 'pack', 'Show.S01.1080p 3 GB'),
            _row('2', 'episode', 'Show.S01E02.720p 1 GB'),
          ]),
          'episode');
    });

    test('its own source before another one', () {
      final last = ArchiveResumeSource.releaseOf(
          _option(_row('e1', 'a', 'S01E01.2160p 8 GB')));
      final own = _option(_row('1', 'own', 'S01E02.1080p 3 GB'));
      final other = _option(_row('2', 'other', 'S01E02.2160p 8 GB'), _other);
      expect(ArchiveResumeSource.closestRelease(last, [other, own]), same(own));
      expect(ArchiveResumeSource.closestRelease(last, [other]), same(other));
      expect(ArchiveResumeSource.closestRelease(last, const []), isNull);
    });

    test('a pick saved by an older build goes by its size', () {
      final saved = {
        'source': ArchiveResumeSource.releaseOf(
            _option(_row('e1', 'a', 'x')))['source'],
        'bytes': 8000000000,
      };
      expect(
          closest(const {}, [
            _row('1', 'big', 'S01E02.2160p 31 GB'),
            _row('2', 'near', 'S01E02.2160p 7.4 GB'),
            _row('3', 'none', 'S01E02.2160p'),
          ], release: saved),
          'near');
    });
  });
}
