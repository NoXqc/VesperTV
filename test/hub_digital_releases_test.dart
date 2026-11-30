import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nox_iptv/models/archive_models.dart';
import 'package:nox_iptv/models/viewer_profile.dart';
import 'package:nox_iptv/services/archive_cache.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/hub_digital_releases.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/tracker_api.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Cache extends ArchiveCache {
  @override
  Future<DateTime?> fetchedAt(String sourceKey, ArchiveCatalog catalog) async =>
      null;

  @override
  Future<List<ArchiveMeta>> read(
          String sourceKey, ArchiveCatalog catalog) async =>
      const [];

  @override
  Future<void> write(String sourceKey, ArchiveCatalog catalog,
      List<ArchiveMeta> items) async {}
}

/// Owner, 2026-11-29: "a what's new to media hub but we'd need to target the
/// digital releases not what's in theater", then "can't this be used instead
/// of having a user adding a TMDB API key?": Trakt's streaming calendar,
/// keyless for the viewer. Fixtures follow what the calendar answered on
/// 2026-11-29 (extended=full).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final today = DateTime(2026, 11, 29);

  Map<String, dynamic> entry(String title, int year, String digital,
          {int votes = 100, String? imdb}) =>
      {
        'released': digital,
        'movie': {
          'title': title,
          'year': year,
          'ids': {'trakt': votes, 'imdb': imdb ?? 'tt${10000 + votes}'},
          'overview': 'About $title',
          'released': '$year-06-19',
          'runtime': 104,
          'genres': ['animation', 'science-fiction'],
          'votes': votes,
          'rating': 7.5,
        },
      };

  HubDigitalReleases service(List<Map<String, dynamic>> calendar,
      {required List<http.Request> asked}) {
    final client = MockClient((req) async {
      asked.add(req);
      return http.Response(jsonEncode(calendar), 200);
    });
    return HubDigitalReleases(client: client);
  }

  test("asks Trakt's streaming calendar for the last 30 days, app id only",
      () async {
    final asked = <http.Request>[];
    final digital =
        service([entry('Toy Story 5', 2026, '2026-10-30')], asked: asked);
    final items = await digital.fetch(ArchiveType.movie, now: today);
    final req = asked.single;
    expect(req.url.toString(),
        'https://api.trakt.tv/calendars/all/streaming/2026-10-30/31?extended=full');
    expect(req.headers['trakt-api-key'], kTraktClientId);
    expect(req.headers['trakt-api-version'], '2');
    expect(req.headers.containsKey('Authorization'), isFalse,
        reason: 'no viewer sign-in');
    final m = items.single;
    expect(m.id, 'tt10100', reason: 'IMDb ids: stream add-ons need them');
    expect(m.imdb, 'tt10100');
    expect(m.type, ArchiveType.movie);
    expect(m.name, 'Toy Story 5');
    expect(m.released, '2026-10-30', reason: 'the digital date: NEW tag');
    expect(m.year, '2026');
    expect(m.genres, ['Animation', 'Science Fiction']);
    expect(m.runtime, '104 min');
    expect(
        m.posterUrl, 'https://images.metahub.space/poster/medium/tt10100/img');
  });

  test('new films only, most watched first, IMDb id needed, 40 at most', () {
    final items = HubDigitalReleases.pick([
      entry('The Hobbit: An Unexpected Journey', 2012, '2026-11-02',
          votes: 90000),
      entry('Obsession', 2026, '2026-10-30', votes: 43043),
      entry('The Housemaid', 2025, '2026-11-05', votes: 27895),
      entry('Spider-Man: Brand New Day', 2026, '2026-11-13', votes: 44347),
      entry('No IMDb', 2026, '2026-11-13', votes: 50000, imdb: ''),
      // The same film twice in the window (two services) = once.
      entry('Obsession', 2026, '2026-11-20', votes: 43043),
      for (var i = 0; i < 50; i++)
        entry('Small $i', 2026, '2026-11-10', votes: i + 1),
    ], today);
    expect(items.take(3).map((m) => m.name),
        ['Spider-Man: Brand New Day', 'Obsession', 'The Housemaid']);
    expect(items.map((m) => m.name), isNot(contains('No IMDb')));
    expect(items.map((m) => m.name),
        isNot(contains('The Hobbit: An Unexpected Journey')),
        reason: 'a service adding an old film is not a new release');
    expect(items, hasLength(HubDigitalReleases.maxTitles));
  });

  test('shows: new seasons and new series, one card per show', () {
    Map<String, dynamic> premiere(String title, int season, String aired,
            {int votes = 100, String network = 'Netflix'}) =>
        {
          'first_aired': '${aired}T01:00:00.000Z',
          'episode': {'season': season, 'number': 1},
          'show': {
            'title': title,
            'year': 2026,
            'ids': {'imdb': 'tt${20000 + votes}'},
            'overview': 'About $title',
            'network': network,
            'genres': ['drama'],
            'votes': votes,
          },
        };
    final items = HubDigitalReleases.pickShows([
      premiere('The Body', 1, '2026-11-11', votes: 1817),
      premiere('The Rings of Power', 3, '2026-11-11',
          votes: 16884, network: 'Prime Video'),
      // Its second premiere in the window (another country) = one card.
      premiere('The Rings of Power', 3, '2026-11-12',
          votes: 16884, network: 'Prime Video'),
    ]);
    expect(items.map((m) => m.name), ['The Rings of Power', 'The Body']);
    expect(items.first.type, ArchiveType.series);
    expect(items.first.released, '2026-11-11');
    expect(items.first.logoUrl,
        'https://images.metahub.space/logo/medium/tt36884/img');
    final note = HubDigitalReleases.noteOf(items.first.id)!;
    expect(note.season, 3);
    expect(note.network, 'Prime Video');
    expect(HubDigitalReleases.noteOf(items.last.id)!.season, 1);
  });

  test('once a day', () async {
    final asked = <http.Request>[];
    final digital =
        service([entry('Runner', 2026, '2026-11-27')], asked: asked);
    await digital.fetch(ArchiveType.movie, now: today);
    await digital.fetch(ArchiveType.movie,
        now: today.add(const Duration(hours: 5)));
    expect(asked, hasLength(1));
    await digital.fetch(ArchiveType.movie,
        now: today.add(const Duration(days: 1)));
    expect(asked, hasLength(2));
  });

  group('the Media Hub row', () {
    const streams = ArchiveSource(
        manifestUrl: 'https://streams.example/manifest.json',
        name: 'Streams',
        catalogProviderUrl: ArchiveCatalogProvider.baseUrl);

    late StorageService storage;
    late ArchiveService archive;

    Future<void> start({bool streamSource = true, bool cinemeta = true}) async {
      SharedPreferences.setMockInitialValues({
        AppConstants.keyArchiveSources:
            jsonEncode([if (streamSource) streams.toJson()]),
        AppConstants.keyArchiveCinemetaCatalog: cinemeta,
      });
      storage = StorageService();
      await storage.init();
      await storage.setViewerProfiles([
        ViewerProfile.main(),
        ViewerProfile(
            id: 'kid',
            name: 'Kid',
            colorIndex: 1,
            isRestricted: true,
            createdAt: DateTime(2026)),
      ]);
      archive = ArchiveService(storage,
          cache: _Cache(),
          digital: service([
            for (var i = 1; i <= 10; i++)
              entry('Film $i', 2026, '2026-11-20', votes: i)
          ], asked: []));
      addTearDown(archive.dispose);
    }

    test('no key needed: the first Movies row with a stream add-on', () async {
      await start();
      expect(archive.enabledSources.first.manifestUrl, HubDigitalReleases.url);
      await archive.refresh();
      final rows = archive.rows(ArchiveType.movie);
      expect(rows.first.title, "What's New");
      expect(rows.first.items, hasLength(10));
      expect(rows.first.items.first.name, 'Film 10', reason: 'most watched');
      expect(rows.first.source.listOnly, isTrue,
          reason: 'Cinemeta pages, every stream add-on asked');
      expect(archive.rows(ArchiveType.series), isEmpty);
      expect(archive.sources.map((s) => s.manifestUrl),
          isNot(contains(HubDigitalReleases.url)),
          reason: 'never in the sources list, never saved');
    });

    test('no stream add-on, a kids profile or built-in rows off: no row',
        () async {
      await start(streamSource: false);
      expect(archive.enabledSources, isEmpty);
      await start(cinemeta: false);
      expect(archive.enabledSources.map((s) => s.manifestUrl),
          isNot(contains(HubDigitalReleases.url)));
      await start();
      await storage.setActiveViewerId('kid');
      expect(archive.enabledSources, isEmpty);
    });

    test('hidden with Customize Media Hub like any row', () async {
      await start();
      await archive.refresh();
      final row = archive.rows(ArchiveType.movie).first;
      await archive.setRowFlag(row.key, 'hidden', true);
      expect(archive.rows(ArchiveType.movie).map((r) => r.title),
          isNot(contains("What's New")));
    });
  });
}
