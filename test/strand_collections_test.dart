import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nox_iptv/models/archive_models.dart';
import 'package:nox_iptv/models/hub_collection.dart';
import 'package:nox_iptv/models/viewer_profile.dart';
import 'package:nox_iptv/screens/settings/hub_collections_pane.dart';
import 'package:nox_iptv/services/archive_api_service.dart';
import 'package:nox_iptv/services/archive_cache.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/hub_direct_catalogs.dart';
import 'package:nox_iptv/services/hub_remote.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:nox_iptv/widgets/collection_tile.dart';
import 'package:nox_iptv/widgets/fanned_poster_cover.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MemCache extends ArchiveCache {
  final Map<String, List<ArchiveMeta>> _store = {};

  @override
  Future<List<ArchiveMeta>> read(
          String sourceKey, ArchiveCatalog catalog) async =>
      _store['$sourceKey|${catalog.wire}|${catalog.id}'] ?? const [];

  @override
  Future<DateTime?> fetchedAt(String sourceKey, ArchiveCatalog catalog) async =>
      null;

  @override
  Future<void> write(
      String sourceKey, ArchiveCatalog catalog, List<ArchiveMeta> items) async {
    _store['$sourceKey|${catalog.wire}|${catalog.id}'] = items;
  }
}

final _strandExport = [
  {
    'id': 'strand.franchises',
    'title': 'Franchises',
    'isEnabled': true,
    'sortOrder': 2,
    'style': 'collections_row',
    'source': {
      'group': {
        '_0': {
          'contentSources': [
            {
              'id': 'bad-boys',
              'title': 'Bad Boys',
              'coverImageURL': 'https://cdn.example/bad-boys.webp',
              'backgroundImageURL': 'https://cdn.example/bad-boys-bg.webp',
              'hideTitle': true,
              'showsSourceRows': true,
              'tileShape': 'poster',
              'sources': [
                {
                  'tmdbCollection': {
                    '_0': {
                      'collectionId': 14890,
                      'name': 'Bad Boys Collection',
                      'sortBy': 'original',
                    }
                  }
                }
              ],
            }
          ]
        }
      }
    }
  },
  {
    'id': 'strand.streaming',
    'title': 'Streaming',
    'isEnabled': true,
    'sortOrder': 1,
    'style': 'collections_row',
    'source': {
      'group': {
        '_0': {
          'contentSources': [
            {
              'id': 'apple-tv',
              'title': 'Apple TV+',
              'coverImageURL': 'https://cdn.example/apple.webp',
              'backgroundImageURL': 'https://cdn.example/apple-bg.webp',
              'hideTitle': false,
              'showsSourceRows': true,
              'tileShape': 'wide',
              'sources': [
                {
                  'tmdbDiscover': {
                    '_0': {
                      'name': 'Popular Movies',
                      'mediaType': 'movie',
                      'sortBy': 'popularity.desc',
                      'genres': [28, 12],
                      'genresMatchAny': true,
                      'excludeGenres': [99, 16],
                      'companies': [127928],
                      'keywords': [210024],
                      'keywordsMatchAll': false,
                      'excludeKeywords': [155477],
                      'originalLanguage': 'es|pt',
                      'originCountry': ['MX', 'BR'],
                      'voteCountGte': 50,
                      'voteAverageGte': 7.2,
                      'releaseDateGte': '2024-01-01',
                      'releaseDateLte': '2026-12-31',
                      'watchProviders': [350],
                      'watchRegion': 'AU',
                    }
                  }
                },
                {
                  'tmdbList': {
                    '_0': {
                      'itemCount': 0,
                      'listId': 8687275,
                      'listName': 'The Headliner',
                      'mediaType': 'movie',
                      'sortBy': 'rating',
                    }
                  }
                },
              ],
            },
            {
              'id': 'trakt-only',
              'title': 'AMC+',
              'hideTitle': false,
              'tileShape': 'wide',
              'sources': [
                {
                  'traktList': {
                    '_0': {
                      'isPublic': true,
                      'itemCount': 0,
                      'listId': '35016391',
                      'listName': 'AMC+ Hits',
                      'listSlug': '35016391',
                      'username': '',
                    }
                  }
                }
              ],
            }
          ]
        }
      }
    }
  },
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Strand / Shipflix HubCollection parsing', () {
    test('parses shelves sorted by sortOrder and all 4 direct source kinds',
        () {
      final list = HubCollection.parseExport(_strandExport,
          link: 'https://example.org/strand.json');
      expect(list.length, 2);
      // sortOrder 1 (Streaming) comes before sortOrder 2 (Franchises).
      expect(list[0].id, 'strand.streaming');
      expect(list[0].label, 'Streaming');
      expect(list[0].hasDirectSources, isTrue);
      expect(list[0].needsTmdbKey, isTrue);
      expect(list[0].link, 'https://example.org/strand.json');

      final apple = list[0].folders[0];
      expect(apple.title, 'Apple TV+');
      expect(apple.shape, HubTileShape.landscape);
      expect(apple.coverUrl, 'https://cdn.example/apple.webp');
      expect(apple.backdropUrl, 'https://cdn.example/apple-bg.webp');
      expect(apple.sources.length, 2);

      final discover = apple.sources[0];
      expect(discover.kind, HubCollectionSourceKind.tmdbDiscover);
      expect(discover.type, 'movie');
      expect(discover.displayName, 'Popular Movies');
      expect(discover.params?['watchProviders'], [350]);
      expect(discover.params?['watchRegion'], 'AU');
      expect(discover.params?['originCountry'], ['MX', 'BR']);
      expect(discover.params?['genresMatchAny'], isTrue);

      final tmdbList = apple.sources[1];
      expect(tmdbList.kind, HubCollectionSourceKind.tmdbList);
      expect(tmdbList.displayName, 'The Headliner');
      expect(tmdbList.params?['listId'], '8687275');
      expect(tmdbList.params?['sortBy'], 'rating');

      final trakt = list[0].folders[1].sources.single;
      expect(trakt.kind, HubCollectionSourceKind.traktList);
      expect(trakt.needsTmdbKey, isFalse);
      expect(trakt.displayName, 'AMC+ Hits');
      expect(trakt.params?['listId'], '35016391');

      final badBoys = list[1].folders.single;
      expect(badBoys.shape, HubTileShape.poster);
      expect(badBoys.hideTitle, isTrue);
      expect(
          badBoys.sources.single.kind, HubCollectionSourceKind.tmdbCollection);
      expect(badBoys.sources.single.params?['collectionId'], '14890');
    });

    test('round-trips direct sources cleanly through toJson / fromJson', () {
      final parsed = HubCollection.parseExport(_strandExport);
      for (final c in parsed) {
        final again =
            HubCollection.fromJson(jsonDecode(jsonEncode(c.toJson())));
        expect(again, isNotNull);
        expect(again!.id, c.id);
        expect(again.folders.length, c.folders.length);
        for (var i = 0; i < c.folders.length; i++) {
          final a = c.folders[i];
          final b = again.folders[i];
          expect(b.shape, a.shape);
          expect(b.coverUrl, a.coverUrl);
          expect(b.backdropUrl, a.backdropUrl);
          expect(b.sources.length, a.sources.length);
          for (var j = 0; j < a.sources.length; j++) {
            expect(b.sources[j].kind, a.sources[j].kind);
            expect(b.sources[j].directKey, a.sources[j].directKey);
            expect(b.sources[j].displayName, a.sources[j].displayName);
          }
        }
      }
    });

    test('parses a single Strand shelf object', () {
      final parsed = HubCollection.parseExport(_strandExport.first);
      expect(parsed.length, 1);
      expect(parsed.single.id, 'strand.franchises');
    });
  });

  group('HubDirectCatalogs', () {
    test('builds exact TMDB discover query params for movie and TV', () {
      final movieQ = HubDirectCatalogs.buildTmdbDiscoverQuery(
        {
          'sortBy': 'first_air_date.desc',
          'genres': [28, 12],
          'genresMatchAny': true,
          'excludeGenres': [99, 16],
          'companies': [127928, 420],
          'keywords': [210024, 999],
          'keywordsMatchAll': true,
          'excludeKeywords': [155477],
          'originalLanguage': 'es|pt',
          'originCountry': ['MX', 'BR'],
          'voteCountGte': 50,
          'voteAverageGte': 7.5,
          'releaseDateGte': '2024-01-01',
          'releaseDateLte': '2026-12-31',
          'watchProviders': [350, 8],
          'watchRegion': 'AU',
        },
        isSeries: false,
        apiKey: 'k123',
        language: 'en',
        page: 2,
      );
      expect(movieQ['sort_by'], 'primary_release_date.desc');
      expect(movieQ['with_genres'], '28|12');
      expect(movieQ['without_genres'], '99,16');
      expect(movieQ['with_companies'], '127928|420');
      expect(movieQ['with_keywords'], '210024,999');
      expect(movieQ['without_keywords'], '155477');
      expect(movieQ['with_original_language'], 'es|pt');
      expect(movieQ['with_origin_country'], 'MX|BR');
      expect(movieQ['vote_count.gte'], '50');
      expect(movieQ['vote_average.gte'], '7.5');
      expect(movieQ['primary_release_date.gte'], '2024-01-01');
      expect(movieQ['primary_release_date.lte'], '2026-12-31');
      expect(movieQ['with_watch_providers'], '350|8');
      expect(movieQ['watch_region'], 'AU');
      expect(movieQ['page'], '2');

      final tvQ = HubDirectCatalogs.buildTmdbDiscoverQuery(
        {
          'sortBy': 'primary_release_date.desc',
          'genres': [16],
          'networks': [56, 13],
          'year': 2025,
        },
        isSeries: true,
        apiKey: 'k123',
        language: 'en',
        page: 1,
      );
      expect(tvQ['sort_by'], 'first_air_date.desc');
      expect(tvQ['with_networks'], '56|13');
      expect(tvQ['first_air_date_year'], '2025');
    });

    test('fetches tmdbDiscover, tmdbList, tmdbCollection, and traktList',
        () async {
      final seenUrls = <Uri>[];
      final client = MockClient((req) async {
        seenUrls.add(req.url);
        if (req.url.host == 'api.themoviedb.org' &&
            req.url.path == '/3/discover/movie') {
          return http.Response(
            jsonEncode({
              'page': 1,
              'total_pages': 2,
              'results': [
                {
                  'id': 550,
                  'title': 'Fight Club',
                  'poster_path': '/p550.jpg',
                  'backdrop_path': '/b550.jpg',
                  'release_date': '1999-10-15',
                  'vote_average': 8.4,
                  'genre_ids': [18, 53],
                  'overview': 'First rule.',
                }
              ],
            }),
            200,
          );
        }
        if (req.url.host == 'api.themoviedb.org' &&
            req.url.path == '/3/list/8687275') {
          return http.Response(
            jsonEncode({
              'items': [
                {
                  'id': 1,
                  'media_type': 'movie',
                  'title': 'Lower Rated',
                  'vote_average': 6.1,
                  'release_date': '2024-05-01',
                },
                {
                  'id': 2,
                  'media_type': 'movie',
                  'title': 'Top Rated',
                  'vote_average': 8.9,
                  'release_date': '2023-01-01',
                },
                {
                  'id': 3,
                  'media_type': 'tv',
                  'name': 'Filtered Out Show',
                  'vote_average': 9.5,
                },
              ],
            }),
            200,
          );
        }
        if (req.url.host == 'api.themoviedb.org' &&
            req.url.path == '/3/collection/14890') {
          return http.Response(
            jsonEncode({
              'parts': [
                {
                  'id': 9737,
                  'title': 'Bad Boys',
                  'poster_path': '/bb1.jpg',
                  'release_date': '1995-04-07',
                },
                {
                  'id': 8961,
                  'title': 'Bad Boys II',
                  'poster_path': '/bb2.jpg',
                  'release_date': '2003-07-18',
                },
              ],
            }),
            200,
          );
        }
        if (req.url.host == 'api.trakt.tv' &&
            req.url.path == '/lists/35016391/items') {
          return http.Response(
            jsonEncode([
              {
                'type': 'show',
                'show': {
                  'title': 'Mad Men',
                  'year': 2007,
                  'ids': {'imdb': 'tt0804503', 'tmdb': 1104},
                  'genres': ['drama'],
                }
              },
              {
                'type': 'movie',
                'movie': {
                  'title': 'Drive',
                  'year': 2011,
                  'ids': {'imdb': 'tt0780504', 'tmdb': 64690},
                  'genres': ['crime', 'drama'],
                }
              },
            ]),
            200,
          );
        }
        if (req.url.host == 'api.trakt.tv' &&
            req.url.path == '/users/gary/lists/top-picks/items') {
          return http.Response(
            jsonEncode([
              {
                'type': 'movie',
                'movie': {
                  'title': 'Alien',
                  'year': 1979,
                  'ids': {'imdb': 'tt0078748'},
                }
              }
            ]),
            200,
          );
        }
        return http.Response('{}', 404);
      });

      final direct = HubDirectCatalogs(client: client);
      final parsed = HubCollection.parseExport(_strandExport);
      final apple = parsed[0].folders[0];
      final traktFolder = parsed[0].folders[1];
      final badBoys = parsed[1].folders[0];

      final discovered =
          await direct.fetch(apple.sources[0], tmdbKey: 'secret');
      expect(discovered.length, 1);
      expect(discovered.single.id, 'tmdb:550');
      expect(discovered.single.name, 'Fight Club');
      expect(discovered.single.genres, ['Drama', 'Thriller']);
      expect(discovered.single.posterUrl,
          'https://image.tmdb.org/t/p/w500/p550.jpg');

      final listed = await direct.fetch(apple.sources[1], tmdbKey: 'secret');
      expect(listed.map((m) => m.name).toList(), ['Top Rated', 'Lower Rated']);

      final franchise =
          await direct.fetch(badBoys.sources.single, tmdbKey: 'secret');
      expect(
          franchise.map((m) => m.name).toList(), ['Bad Boys', 'Bad Boys II']);

      final traktItems = await direct.fetch(traktFolder.sources.single);
      expect(traktItems.length, 2);
      expect(traktItems[0].id, 'tt0804503');
      expect(traktItems[0].type, ArchiveType.series);
      expect(traktItems[1].id, 'tt0780504');
      expect(traktItems[1].type, ArchiveType.movie);

      final userTrakt = await direct.fetch(const HubCollectionSource(
        type: 'movie',
        kind: HubCollectionSourceKind.traktList,
        params: {'username': 'gary', 'listSlug': 'top-picks'},
      ));
      expect(userTrakt.single.id, 'tt0078748');
      expect(seenUrls.any((u) => u.path == '/users/gary/lists/top-picks/items'),
          isTrue);
    });

    test('resolveMeta resolves tmdb:<id> to IMDb id and caches lookup',
        () async {
      var tmdbCalls = 0;
      final client = MockClient((req) async {
        if (req.url.path == '/3/movie/550') {
          tmdbCalls++;
          return http.Response(
            jsonEncode({
              'id': 550,
              'title': 'Fight Club',
              'external_ids': {'imdb_id': 'tt0137523'},
              'poster_path': '/p550.jpg',
              'runtime': 139,
            }),
            200,
          );
        }
        return http.Response('{}', 404);
      });
      final direct = HubDirectCatalogs(client: client);
      const preview = ArchiveMeta(
        id: 'tmdb:550',
        type: ArchiveType.movie,
        name: 'Fight Club',
        posterUrl: 'https://image.tmdb.org/t/p/w500/p550.jpg',
      );
      String? requestedImdb;
      Future<ArchiveMeta?> fakeCinemeta(ArchiveType type, String id) async {
        requestedImdb = id;
        return ArchiveMeta(
          id: id,
          imdbId: id,
          type: type,
          name: 'Fight Club',
          description: 'From Cinemeta',
        );
      }

      final first = await direct.resolveMeta(preview,
          tmdbKey: 'secret', fetchCinemeta: fakeCinemeta);
      expect(requestedImdb, 'tt0137523');
      expect(first?.imdbId, 'tt0137523');
      // Preserves preview art when Cinemeta omitted posterUrl.
      expect(first?.posterUrl, 'https://image.tmdb.org/t/p/w500/p550.jpg');
      expect(tmdbCalls, 1);

      // Second call uses cached IMDb id without hitting TMDB again.
      final second = await direct.resolveMeta(preview,
          tmdbKey: 'secret', fetchCinemeta: fakeCinemeta);
      expect(second?.imdbId, 'tt0137523');
      expect(tmdbCalls, 1);
    });
  });

  group('review before the merge (2026-12-21)', () {
    test('a failed request never says the address: the TMDB key is in it',
        () async {
      final direct = HubDirectCatalogs(
          client: MockClient((req) async =>
              throw http.ClientException('Connection reset', req.url)));
      const src = HubCollectionSource(
          type: 'movie', kind: HubCollectionSourceKind.tmdbDiscover);
      Object? error;
      try {
        await direct.fetch(src, tmdbKey: 'SECRETKEY');
      } catch (e) {
        error = e;
      }
      expect(error, isNotNull);
      expect('$error', isNot(contains('SECRETKEY')));
      expect('$error', isNot(contains('api_key')));
    });

    test('a page that gave a title less is not asked for again', () {
      expect(HubDirectCatalogs.pageAfter(0, 20), 1);
      expect(HubDirectCatalogs.pageAfter(20, 20), 2);
      expect(HubDirectCatalogs.pageAfter(19, 20), 2);
      expect(HubDirectCatalogs.pageAfter(77, 40), 3);
    });

    test('a kids profile gets no direct tiles', () async {
      SharedPreferences.setMockInitialValues({});
      final storage = StorageService();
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
      final service = ArchiveService(storage,
          cache: _MemCache(),
          directCatalogs: HubDirectCatalogs(
              client: MockClient((_) async => http.Response('[]', 200))));
      addTearDown(service.dispose);
      await service.importCollectionsJson(jsonEncode(_strandExport));
      expect(service.collectionRows(ArchiveType.movie), isNotEmpty);
      await storage.setActiveViewerId('kid');
      await service.importCollectionsJson(jsonEncode(_strandExport));
      expect(service.collections, isNotEmpty);
      expect(service.collectionRows(ArchiveType.movie), isEmpty);
    });
  });

  group('ArchiveService & HubRemote Strand integration', () {
    test(
        'imports pasted Strand JSON, respects TMDB key, loads direct folder, and warms preview posters',
        () async {
      SharedPreferences.setMockInitialValues({});
      final storage = StorageService();
      await storage.init();

      final mockClient = MockClient((req) async {
        if (req.url.host == 'api.trakt.tv' &&
            req.url.path == '/lists/35016391/items') {
          return http.Response(
            jsonEncode([
              {
                'type': 'movie',
                'movie': {
                  'title': 'Drive',
                  'year': 2011,
                  'ids': {'imdb': 'tt0780504'},
                }
              },
              {
                'type': 'show',
                'show': {
                  'title': 'Mad Men',
                  'year': 2007,
                  'ids': {'imdb': 'tt0804503'},
                }
              },
            ]),
            200,
          );
        }
        if (req.url.host == 'api.themoviedb.org' &&
            req.url.path == '/3/collection/14890') {
          return http.Response(
            jsonEncode({
              'parts': [
                {
                  'id': 9737,
                  'title': 'Bad Boys',
                  'poster_path': '/bb1.jpg',
                }
              ],
            }),
            200,
          );
        }
        if (req.url.host == 'api.themoviedb.org' &&
            req.url.path == '/3/movie/9737') {
          return http.Response(
            jsonEncode({
              'id': 9737,
              'title': 'Bad Boys',
              'external_ids': {'imdb_id': 'tt0112442'},
              'runtime': 119,
            }),
            200,
          );
        }
        if (req.url.host == 'v3-cinemeta.strem.io' &&
            req.url.path.contains('tt0112442')) {
          return http.Response(
            jsonEncode({
              'meta': {
                'id': 'tt0112442',
                'type': 'movie',
                'name': 'Bad Boys',
                'imdb_id': 'tt0112442',
              }
            }),
            200,
          );
        }
        return http.Response('{}', 404);
      });

      final service = ArchiveService(
        storage,
        api: ArchiveApiService(client: mockClient),
        cache: _MemCache(),
        directCatalogs: HubDirectCatalogs(client: mockClient),
      );
      HubRemote.instance.attach(service, storage);

      // Import via Phone Remote hub/add with pasted raw JSON.
      final res = await HubRemote.instance.handle(
        'hub/add',
        {'links': jsonEncode(_strandExport)},
      );
      expect(res['error'], isNull);
      expect(service.collections.length, 2);

      // Without TMDB key: Trakt tile (AMC+) is immediately ready; TMDB-only tiles wait for TMDB key.
      expect(service.hasAny(ArchiveType.movie), isTrue);
      final rowsNoKey = service.collectionRows(ArchiveType.movie);
      expect(rowsNoKey.length, 1);
      expect(rowsNoKey.single.folders.map((f) => f.title).toList(), ['AMC+']);

      // Warm preview posters for coverless AMC+ tile.
      final amc = rowsNoKey.single.folders.single;
      expect(amc.coverUrl, isNull);
      service.warmFolderPreview(amc);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final previews = service.folderPreviewPosters(amc);
      expect(previews.length, 2);
      expect(previews.first, contains('tt0780504'));

      // Set TMDB API key -> TMDB-backed tiles appear immediately!
      await storage.setTmdbApiKey('test-tmdb-key');
      final rowsWithKey = service.collectionRows(ArchiveType.movie);
      expect(rowsWithKey.length, 2);
      expect(rowsWithKey[0].folders.map((f) => f.title).toList(),
          ['Apple TV+', 'AMC+']);
      expect(rowsWithKey[1].folders.single.title, 'Bad Boys');

      // Opening Bad Boys loads TMDB collection and resolves meta -> IMDb id!
      final badBoys = rowsWithKey[1].folders.single;
      await service.loadFolder(badBoys);
      final folderRows = service.folderRows(badBoys);
      expect(folderRows.length, 1);
      expect(folderRows.single.items.single.id, 'tmdb:9737');

      final fullMeta = await service.meta(
        folderRows.single.source,
        folderRows.single.items.single,
      );
      expect(fullMeta?.imdbId, 'tt0112442');
    });

    testWidgets(
        'HubCollectionsPane shows ready count and TMDB hint when key missing',
        (tester) async {
      SharedPreferences.setMockInitialValues({
        AppConstants.keyTmdbApiKey: '',
      });
      final storage = StorageService();
      await storage.init();
      final service = ArchiveService(storage, cache: _MemCache());
      await service.importCollectionsJson(jsonEncode([_strandExport.first]));
      final help = ValueNotifier<String?>(null);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<StorageService>.value(value: storage),
            ChangeNotifierProvider<ArchiveService>.value(value: service),
          ],
          child: MaterialApp(
            home: Scaffold(body: HubCollectionsPane(help: help)),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('0 of 1 tiles ready'), findsOneWidget);
      // Focus the collection row to trigger the help text.
      final rowFinder =
          find.byKey(const ValueKey('collection-strand.franchises'));
      expect(rowFinder, findsOneWidget);
      final focusable = find.descendant(
        of: rowFinder,
        matching: find.byType(InkWell),
      );
      final inkWell = tester.widget<InkWell>(focusable.first);
      inkWell.onFocusChange?.call(true);
      expect(
        help.value,
        'Add your TMDB API key in Settings > Media Hub > TMDB to load these tiles.',
      );
    });
  });

  group('FannedPosterCover & CollectionTile', () {
    Widget fakePoster(String url, int decodeWidth) => DecoratedBox(
          key: ValueKey('poster-$url'),
          decoration: const BoxDecoration(color: Color(0xFF334466)),
        );

    testWidgets(
        'renders fanned posters across 1–4 items and all shapes with zero BackdropFilter',
        (tester) async {
      for (final shape in HubTileShape.values) {
        for (final count in [0, 1, 2, 3, 4]) {
          final focusNode = FocusNode();
          addTearDown(focusNode.dispose);
          final posters = [
            for (var i = 0; i < count; i++) 'https://img.example/p$i.jpg',
          ];
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                backgroundColor: Colors.black,
                body: Center(
                  child: CollectionTile(
                    folder: HubFolder(
                      id: 'f-$shape-$count',
                      title: 'Sci-Fi Classics',
                      emoji: '🚀',
                      shape: shape,
                      hideTitle: count == 4,
                      sources: const [
                        HubCollectionSource(
                          type: 'movie',
                          kind: HubCollectionSourceKind.tmdbDiscover,
                        ),
                      ],
                    ),
                    focusNode: focusNode,
                    onTap: () {},
                    previewPosters: posters,
                    previewImageBuilder: fakePoster,
                  ),
                ),
              ),
            ),
          );
          await tester.pump();
          expect(tester.takeException(), isNull);
          expect(find.byType(FannedPosterCover), findsOneWidget);
          expect(find.byType(BackdropFilter), findsNothing);
          if (count == 0) {
            expect(find.text('🚀\nSci-Fi Classics'), findsOneWidget);
          } else {
            final expectedVisible =
                (shape != HubTileShape.landscape && count > 3) ? 3 : count;
            for (var i = 0; i < expectedVisible; i++) {
              expect(
                find.byKey(ValueKey('poster-https://img.example/p$i.jpg')),
                findsOneWidget,
              );
            }
          }
          if (count == 4) {
            // hideTitle: true -> title drawn inside the fanned cover overlay.
            expect(find.text('🚀 Sci-Fi Classics'), findsOneWidget);
          }
        }
      }
    });
  });
}
