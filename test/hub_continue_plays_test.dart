import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nox_iptv/models/archive_library.dart';
import 'package:nox_iptv/models/archive_models.dart';
import 'package:nox_iptv/screens/archive_playback.dart';
import 'package:nox_iptv/services/archive_api_service.dart';
import 'package:nox_iptv/services/archive_playback_preferences.dart';
import 'package:nox_iptv/services/archive_resume_source.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:nox_iptv/widgets/tv_menu_tile.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// OK on a Media Hub Continue Watching card starts the stream without the
/// source list (owner, 2026-12-29); the list comes when there is nothing to
/// go by, or from the small bar's button.

const _slow = 0, _fast = 1;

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

const _movie =
    ArchiveMeta(id: 'tt123', type: ArchiveType.movie, name: 'The Grinch');
final _show = ArchiveMeta(
    id: 'tt456',
    type: ArchiveType.series,
    name: 'Severance',
    videos: [
      for (var e = 1; e <= 3; e++)
        ArchiveVideo(
            id: 'tt456:1:$e', title: 'Episode $e', season: 1, episode: e)
    ]);

Map<String, dynamic> _row(String url, String name, {String? group}) => {
      'url': url,
      'name': name,
      'title': '$name file',
      if (group != null) 'behaviorHints': {'bingeGroup': group},
    };

/// Stops where the player would open: the pick is saved right before it.
class _Storage extends StorageService {
  final played = <String>[];
  bool _left = false;
  @override
  Future<void> setArchiveResumeSource(String channelId, String json,
      {String? viewerId}) async {
    await super.setArchiveResumeSource(channelId, json, viewerId: viewerId);
    if (!watching) return;
    played.add(channelId);
    _left = true;
  }

  bool watching = false;
  @override
  String getActiveViewerId() => _left ? 'gone' : super.getActiveViewerId();
}

/// Every link answers with [status] (the check that a saved stream still
/// opens).
class _Links extends HttpOverrides {
  _Links(this.status);
  final int status;
  @override
  HttpClient createHttpClient(SecurityContext? context) => _Client(status);
}

class _Client extends Fake implements HttpClient {
  _Client(this.status);
  final int status;
  @override
  Duration? connectionTimeout;
  @override
  Future<HttpClientRequest> getUrl(Uri url) async => _Request(status);
  @override
  void close({bool force = false}) {}
}

class _Request extends Fake implements HttpClientRequest {
  _Request(this.status);
  final int status;
  @override
  bool followRedirects = true;
  @override
  HttpHeaders get headers => _Headers();
  @override
  Future<HttpClientResponse> close() async => _Response(status);
}

class _Headers extends Fake implements HttpHeaders {
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {}
  @override
  String? value(String name) => null;
}

class _Response extends Fake implements HttpClientResponse {
  _Response(this.statusCode);
  @override
  final int statusCode;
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
  late _Storage storage;
  late ArchiveService hub;
  late List<Completer<http.Response>> replies;
  late List<String> log;
  late DebugPrintCallback print;

  Future<void> pump(WidgetTester tester, ArchiveContinueItem item,
      {bool page = false}) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    log = [];
    print = debugPrint;
    debugPrint = (m, {wrapWidth}) => log.add(m ?? '');
    // Made here: the test's own clock runs what waits on them.
    replies = List.generate(2, (_) => Completer<http.Response>());
    final playlists = PlaylistManager(storage, CatalogDatabase());
    await tester.pumpWidget(MultiProvider(
        providers: [
          Provider<StorageService>.value(value: storage),
          ChangeNotifierProvider.value(value: hub),
          ChangeNotifierProvider(
              create: (_) => PlaybackService(storage, playlists)),
        ],
        child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: ThemeData(
                colorScheme: ColorScheme.fromSeed(
                    seedColor: const Color(0xFFE6B84A),
                    primary: const Color(0xFFE6B84A),
                    brightness: Brightness.dark)),
            home: Builder(
                builder: (ctx) => Scaffold(
                    body: TextButton(
                        autofocus: true,
                        onPressed: () => page
                            ? playArchiveTitle(ctx,
                                source: item.source, meta: item.meta)
                            : openArchiveContinuation(ctx, item),
                        child: const Text('Card')))))));
    if (page) {
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.select);
    } else {
      await tester.tap(find.text('Card'));
    }
    storage.watching = true;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> answer(
      WidgetTester tester, int source, List<Map<String, dynamic>> rows) async {
    replies[source].complete(http.Response(jsonEncode({'streams': rows}), 200));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> done(WidgetTester tester) async {
    debugPrint = print;
    expect(tester.takeException(), isNull);
    for (final r in replies) {
      if (!r.isCompleted) r.complete(http.Response('{"streams":[]}', 200));
    }
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  }

  final bar = find.byKey(const ValueKey('archive-show-list'));
  final list = find.byIcon(Icons.play_circle_outline);
  final sources = find.textContaining('Source ');

  /// What was played last time (or for the episode before).
  Future<void> pickedBefore(ArchiveMeta meta, Map<String, dynamic> row,
      {ArchiveVideo? episode, int position = 0}) async {
    final id = hub
        .channelFor(_source(_fast), meta, const ArchiveStream(),
            episode: episode)
        .id;
    await ArchiveResumeSource(storage, id).remember(ArchiveStreamOption(
        source: _source(_fast), stream: ArchiveStream.fromJson(row)!));
    if (position > 0) await storage.setLastPosition(id, position);
  }

  ArchiveContinueItem item(ArchiveMeta meta, {ArchiveVideo? episode}) =>
      ArchiveContinueItem(source: _source(_fast), meta: meta, episode: episode);

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      AppConstants.keyArchiveSources:
          jsonEncode([_source(_slow).toJson(), _source(_fast).toJson()])
    });
    storage = _Storage();
    await storage.init();
    hub = ArchiveService(storage,
        api: ArchiveApiService(
            client: MockClient((r) => r.url.path.contains('/stream/')
                ? replies[int.parse(
                        RegExp(r'source(\d)').firstMatch(r.url.host)![1]!)]
                    .future
                : Future.value(http.Response('{}', 404)))));
    HttpOverrides.global = _Links(206);
  });
  tearDown(() {
    HttpOverrides.global = null;
    hub.dispose();
  });

  String choice() => log.lastWhere((l) => l.startsWith('ArchiveResume:'));

  testWidgets('a started film: no list, plays as soon as its source answered',
      (tester) async {
    await pickedBefore(_movie, _row('https://cdn.example/old', '4K remux'),
        position: 60000);
    await pump(tester, item(_movie));
    expect(bar, findsOneWidget);
    expect(find.text('Starting The Grinch…'), findsOneWidget);
    expect(sources, findsNothing);

    // The slow source never answers here.
    await answer(tester, _fast, [
      _row('https://cdn.example/other', '1080p'),
      _row('https://cdn.example/new', '4K remux'),
    ]);
    expect(list, findsNothing);
    expect(bar, findsNothing);
    expect(storage.played, hasLength(1));
    expect(choice(), contains('state=description via=resume'));
    await done(tester);
  });

  testWidgets('left in its first seconds: the same stream too', (tester) async {
    await pickedBefore(_movie, _row('https://cdn.example/a', '4K remux'));
    await pump(tester, item(_movie));
    await answer(tester, _fast, [
      _row('https://cdn.example/other', '1080p'),
      _row('https://cdn.example/a', '4K remux'),
    ]);
    expect(storage.played, hasLength(1));
    expect(choice(), contains('state=exactUrl via=resume'));
    await done(tester);
  });

  testWidgets('the next episode follows the release of the one before',
      (tester) async {
    await pickedBefore(
        _show, _row('https://cdn.example/s1e1', '4K', group: 'aio|2160p|web'),
        episode: _show.videos[0]);
    await pump(tester, item(_show, episode: _show.videos[1]));
    expect(find.text('Starting Severance…'), findsOneWidget);
    expect(find.text('S1 E2 · Episode 2'), findsOneWidget);
    await answer(tester, _fast, [
      _row('https://cdn.example/big', '4K', group: 'aio|2160p|remux'),
      _row('https://cdn.example/s1e2', '4K', group: 'aio|2160p|web'),
    ]);
    expect(storage.played, hasLength(1));
    expect(choice(), contains('via=release'));
    final id = storage.played.single;
    expect(jsonDecode(storage.getArchiveResumeSource(id)!)['group'], isNotNull);
    await done(tester);
  });

  testWidgets('the release is gone: the one most like it, once all answered',
      (tester) async {
    await pickedBefore(
        _show, _row('https://cdn.example/s1e1', '4K', group: 'aio|2160p|web'),
        episode: _show.videos[0]);
    await pump(tester, item(_show, episode: _show.videos[1]));
    await answer(tester, _fast, [
      _row('https://cdn.example/b', '1080p', group: 'aio|1080p|web'),
      _row('https://cdn.example/a', '4K', group: 'aio|2160p|remux'),
    ]);
    expect(bar, findsOneWidget);
    expect(storage.played, isEmpty);
    await answer(tester, _slow, []);
    expect(bar, findsNothing);
    expect(list, findsNothing);
    expect(storage.played, hasLength(1));
    expect(choice(), contains('via=closest'));
    await done(tester);
  });

  testWidgets('nothing within Maximum quality: the list', (tester) async {
    await const ArchivePlaybackPreferences(maxHeight: 720).save(storage);
    await pickedBefore(
        _show, _row('https://cdn.example/s1e1', '4K', group: 'aio|2160p|web'),
        episode: _show.videos[0]);
    await pump(tester, item(_show, episode: _show.videos[1]));
    await answer(tester, _fast, [
      _row('https://cdn.example/a', '4K', group: 'aio|2160p|remux'),
      _row('https://cdn.example/b', '1080p', group: 'aio|1080p|web'),
    ]);
    await answer(tester, _slow, []);
    expect(bar, findsNothing);
    expect(list, findsNWidgets(2));
    expect(storage.played, isEmpty);
    // The remote is on the first stream.
    final tile = FocusManager.instance.primaryFocus!.context!
        .findAncestorWidgetOfExactType<TvMenuTile>();
    expect(tile?.title, '4K');
    await done(tester);
  });

  testWidgets('the saved stream no longer opens: the list says so',
      (tester) async {
    HttpOverrides.global = _Links(404);
    await pickedBefore(_movie, _row('https://cdn.example/a', '4K remux'),
        position: 60000);
    await pump(tester, item(_movie));
    await answer(tester, _fast, [
      _row('https://cdn.example/a', '4K remux'),
      _row('https://cdn.example/b', '1080p'),
      _row('https://cdn.example/c', '720p'),
    ]);
    expect(bar, findsNothing);
    expect(list, findsNWidgets(2));
    expect(find.textContaining("Couldn't replay the stream you picked"),
        findsOneWidget);
    expect(storage.played, isEmpty);
    await done(tester);
  });

  testWidgets('nothing picked here yet: the list, as before', (tester) async {
    await pump(tester, item(_show, episode: _show.videos[1]));
    expect(bar, findsNothing);
    expect(sources, findsWidgets);
    await done(tester);
  });

  testWidgets('OK on the bar opens the list, not a second press on the card',
      (tester) async {
    await pickedBefore(_movie, _row('https://cdn.example/a', '4K remux'),
        position: 60000);
    await pump(tester, item(_movie));
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(bar, findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump(const Duration(milliseconds: 100));
    expect(bar, findsNothing);
    // The list is the viewer's now: nothing starts by itself.
    await answer(tester, _fast, [
      _row('https://cdn.example/a', '4K remux'),
      _row('https://cdn.example/b', '1080p'),
    ]);
    await answer(tester, _slow, []);
    expect(list, findsNWidgets(2));
    expect(storage.played, isEmpty);
    await done(tester);
  });

  testWidgets('a title page: letting go of OK over the list changes nothing',
      (tester) async {
    await const ArchivePlaybackPreferences(autoPlay: true).save(storage);
    await pump(tester, item(_movie), page: true);
    expect(bar, findsNothing);
    await answer(tester, _fast, [_row('https://cdn.example/a', '4K')]);
    // The stream took the remote while OK was still down.
    await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
    await answer(tester, _slow, [_row('https://cdn.example/b', '1080p')]);
    expect(storage.played, hasLength(1));
    await done(tester);
  });

  testWidgets('Back on the bar: nothing plays', (tester) async {
    await pickedBefore(_movie, _row('https://cdn.example/a', '4K remux'),
        position: 60000);
    await pump(tester, item(_movie));
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(bar, findsNothing);
    await answer(tester, _fast, [_row('https://cdn.example/a', '4K remux')]);
    expect(storage.played, isEmpty);
    await done(tester);
  });

  test('a stream that names no release group goes by its name', () async {
    ArchiveStreamOption o(int source, String name, [String? group]) =>
        ArchiveStreamOption(
            source: _source(source),
            stream: ArchiveStream(
                url: 'https://cdn.example/$name',
                name: name,
                bingeGroup: group));
    final resume = ArchiveResumeSource(storage, 'e1');
    await resume.remember(o(_fast, 'TB 4K'));
    final release = resume.lastRelease(['e2', 'e1'])!;
    final options = [o(_slow, 'TB 4K'), o(_fast, 'TB HD'), o(_fast, 'TB 4K')];
    expect(
        ArchiveResumeSource.sameRelease(release, options), same(options.last));
    expect(ArchiveResumeSource.sameRelease(release, options, byName: false),
        isNull);
    // A pick saved before releases were: its size, else nothing to follow.
    await storage.setArchiveResumeSource('e2', '{"source":"x","url":"y"}');
    expect(resume.lastRelease(['e2', 'e1']), isNull);
    await storage.setArchiveResumeSource(
        'e2', '{"source":"x","url":"y","bytes":5}');
    expect(resume.lastRelease(['e2', 'e1'])?['bytes'], 5);
  });
}
