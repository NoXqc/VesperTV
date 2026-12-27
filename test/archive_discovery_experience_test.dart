import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nox_iptv/models/archive_models.dart';
import 'package:nox_iptv/services/archive_discovery_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
      'collections, recommendations and cast load on demand; identify only chosen title',
      () async {
    final requested = <String>[];
    final api = ArchiveDiscoveryService(client: MockClient((r) async {
      requested.add(r.url.path);
      final Object data = switch (r.url.path) {
        '/3/find/tt10' => {
            'movie_results': [
              {'id': 10}
            ]
          },
        '/3/movie/10' => {
            'credits': {
              'cast': [
                {'id': 99, 'name': 'Actor', 'character': 'Lead'}
              ]
            },
            'recommendations': {
              'results': [
                {'id': 20, 'title': 'Related', 'release_date': '2020-01-01'}
              ]
            },
            'belongs_to_collection': {'id': 100}
          },
        '/3/collection/100' => {
            'name': 'Franchise',
            'parts': [
              {'id': 10, 'title': 'Original'},
              {'id': 11, 'title': 'Sequel'}
            ]
          },
        '/3/movie/20/external_ids' => {'imdb_id': 'tt20'},
        '/3/person/99/combined_credits' => {
            'cast': [
              {'id': 20, 'title': 'Related', 'media_type': 'movie'},
              {'id': 30, 'name': 'A show', 'media_type': 'tv'},
              {'id': 40, 'title': 'Adult', 'media_type': 'movie', 'adult': true}
            ]
          },
        _ => {},
      };
      return http.Response(jsonEncode(data), 200);
    }));
    const meta =
        ArchiveMeta(id: 'tt10', name: 'Original', type: ArchiveType.movie);
    final result = await api.discover(meta, 'fixture-key', 'en');
    expect(result.collection.single.name, 'Sequel');
    expect(result.related.single.name, 'Related');
    expect(result.cast.single.role, 'Lead');
    expect(requested, isNot(contains('/3/movie/20/external_ids')));
    expect(
        (await api.identify(result.related.single, 'fixture-key', 'en')).imdb,
        'tt20');
    final credits = await api.credits(result.cast.single, 'fixture-key', 'en');
    expect(credits.map((m) => m.type), [ArchiveType.movie, ArchiveType.series]);
    api.dispose();
  });
}
