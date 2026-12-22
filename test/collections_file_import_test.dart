import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nox_iptv/models/archive_models.dart';
import 'package:nox_iptv/models/hub_collection.dart';
import 'package:nox_iptv/services/archive_cache.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/hub_direct_catalogs.dart';
import 'package:nox_iptv/services/phone_pairing_service.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Owner, 2026-12-21: "I can't add my strand collection" - a Shipflix pack
/// of 396 KB (7 rows, 99 tiles, 1,540 catalogs). The phone page took 16 KB
/// at most, cut the text at 4,000 characters and took its spaces out.
class _MemCache extends ArchiveCache {
  @override
  Future<List<ArchiveMeta>> read(String sourceKey, ArchiveCatalog c) async =>
      const [];
  @override
  Future<DateTime?> fetchedAt(String sourceKey, ArchiveCatalog c) async => null;
  @override
  Future<void> write(
      String sourceKey, ArchiveCatalog c, List<ArchiveMeta> items) async {}
}

Map<String, dynamic> _discover(String name, String media, List<int> genres) => {
      'tmdbDiscover': {
        '_0': {
          'mediaType': media,
          'name': name,
          'sortBy': 'popularity.desc',
          'genres': genres,
          'excludeGenres': [16, 10764],
          'excludeKeywords': [210024, 222243],
          'networks': [2552],
          'voteCountGte': 0,
          'companies': [],
          'keywords': [],
        }
      }
    };

/// A pack as Shipflix writes it, [tiles] tiles in one row.
List<Map<String, dynamic>> _pack(int tiles) => [
      {
        'id': '4BBB05CB-2059-556A-A186-FDD77404A2BF',
        'title': 'Streaming Services',
        'isEnabled': true,
        'sortOrder': 6,
        'style': 'collections_row',
        'source': {
          'group': {
            '_0': {
              'title': 'Streaming Services',
              'contentSources': [
                for (var i = 0; i < tiles; i++)
                  {
                    'id': 'tile-$i',
                    'title': 'Apple TV+ $i',
                    'sources': [
                      // One TMDB genre under two names, as in the real pack.
                      _discover('Action Series', 'tv', [10759]),
                      _discover('Adventure Series', 'tv', [10759]),
                      _discover('Comedy Series', 'tv', [35]),
                    ],
                    'coverImageURL': 'https://cdn.example/$i.webp',
                    'hideTitle': true,
                    'tileShape': 'wide',
                  }
              ],
              'hideTitle': true,
              'tileShape': 'wide',
            }
          }
        }
      }
    ];

Future<int> _send(PhonePairingSession session, Object data) async {
  final client = HttpClient();
  try {
    final request =
        await client.postUrl(Uri.parse(session.lanUrl!).replace(fragment: ''));
    request.headers.contentType = ContentType.json;
    request.add(utf8.encode(jsonEncode(data)));
    final response = await request.close();
    await response.drain<void>();
    return response.statusCode;
  } finally {
    client.close(force: true);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<PhonePairingSession?> open(PairingKind kind) async {
    final previous = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = previous);
    final session = PhonePairingSession(kind: kind);
    addTearDown(session.stop);
    await session.start();
    if (session.lanUrl == null) markTestSkipped('No private LAN interface');
    return session.lanUrl == null ? null : session;
  }

  for (final kind in [PairingKind.collections, PairingKind.link]) {
    test('a 400 KB pack reaches the TV whole (${kind.name} page)', () async {
      final session = await open(kind);
      if (session == null) return;
      final text = jsonEncode(_pack(520));
      expect(text.length, greaterThan(400 * 1024));
      final result = session.results.first;
      expect(await _send(session, {'mode': 'collections', 'link': text}), 204);
      expect((await result).link, text);
    });
  }

  test('a file over 2 MB is refused, never cut short; other pages take none',
      () async {
    expect(
        PairingResult.fromJson({
          'mode': 'collections',
          'link': '[${'x' * PairingKind.collectionsMaxChars}]'
        }),
        isNull);
    expect(PairingKind.collections.isWifiOnly, isTrue);
    final session = await open(PairingKind.apiKey);
    if (session == null) return;
    expect(await _send(session, {'mode': 'collections', 'link': '[{}]'}), 400);
  });

  test('the phone page picks a file and leaves pasted text as it is', () async {
    final html = await rootBundle.loadString('assets/pair/pair.html');
    expect(html, contains('=== "collections"'));
    expect(html, contains('mode: "collections"'));
  });

  test('jsonIn: a title line or a code fence around the file is fine', () {
    expect(HubCollection.jsonIn('document:\n[{"id":"a"}]\n'), '[{"id":"a"}]');
    expect(HubCollection.jsonIn('```json\n{"collections":[]}\n```'),
        '{"collections":[]}');
    expect(HubCollection.jsonIn('https://x.example/a.json?q=[1]'), isNull);
    expect(HubCollection.jsonIn('stremio://x.example/{"a":1}/manifest.json'),
        isNull);
    expect(HubCollection.jsonIn('just words'), isNull);
  });

  test('one query under two names is one row on the tile\'s page', () async {
    SharedPreferences.setMockInitialValues({AppConstants.keyTmdbApiKey: 'k'});
    final storage = StorageService();
    await storage.init();
    final asked = <String>[];
    final service = ArchiveService(storage, cache: _MemCache(),
        directCatalogs: HubDirectCatalogs(client: MockClient((r) async {
      asked.add(r.url.queryParameters['with_genres']!);
      return http.Response(
          jsonEncode({
            'total_pages': 1,
            'results': [
              {'id': 1, 'name': 'Show', 'first_air_date': '2025-01-01'}
            ]
          }),
          200);
    })));
    addTearDown(service.dispose);
    expect(await service.importCollectionsJson(jsonEncode(_pack(1))), 1);
    final folder = service.collections.single.folders.single;
    expect(folder.sources, hasLength(3));
    await service.loadFolder(folder);
    final rows = service.folderRows(folder);
    expect([for (final r in rows) r.title], ['Action Series', 'Comedy Series']);
    expect({for (final r in rows) r.key}, hasLength(2));
    expect(asked, ['10759', '35']);
  });

  test('Hide their catalogs from the rows follows its switch', () async {
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService();
    await storage.init();
    final service = ArchiveService(storage, cache: _MemCache());
    addTearDown(service.dispose);
    expect(service.collectionsHideRows, isTrue);
    await service.importCollectionsJson(jsonEncode(_pack(1)));
    await service.setCollectionsHideRows(false);
    expect(service.collectionsHideRows, isFalse);
    expect(service.collections, hasLength(1));
    await service.setCollectionsHideRows(true);
    expect(service.collectionsHideRows, isTrue);
  });
}
