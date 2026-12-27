import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nox_iptv/models/archive_models.dart';
import 'package:nox_iptv/services/archive_api_service.dart';
import 'package:nox_iptv/services/archive_cache.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/hub_search.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The Media Hub's search: movies and TV shows in one list (owner,
/// 2026-12-27).

class _Cache extends ArchiveCache {
  @override
  Future<List<ArchiveMeta>> read(String source, ArchiveCatalog catalog) async =>
      [];
}

ArchiveSource _source(String id, {bool? other}) => ArchiveSource(
        manifestUrl: 'https://$id.example/manifest.json',
        name: id,
        searchCatalogsChecked: true,
        otherChoice: other,
        catalogs: const [
          ArchiveCatalog(
              type: ArchiveType.movie,
              id: 'films',
              name: 'Films',
              searchable: true),
          ArchiveCatalog(
              type: ArchiveType.series,
              id: 'shows',
              name: 'Shows',
              searchable: true),
        ]);

ArchiveMeta _film(String id, String name, [String? year]) =>
    ArchiveMeta(id: id, type: ArchiveType.movie, name: name, year: year);
ArchiveMeta _show(String id, String name, [String? year]) =>
    ArchiveMeta(id: id, type: ArchiveType.series, name: name, year: year);

ArchiveRow _row(ArchiveSource source, List<ArchiveMeta> items) =>
    ArchiveRow(source: source, catalog: source.catalogs.first, items: items);

/// [answer]: (host, 'movie' or 'series', query) -> titles.
Future<(ArchiveService, StorageService)> _service(
    List<ArchiveSource> sources,
    FutureOr<List<ArchiveMeta>> Function(String host, String type, String q)
        answer,
    {Map<String, Object> prefs = const {}}) async {
  SharedPreferences.setMockInitialValues({
    ...prefs,
    AppConstants.keyArchiveSources:
        jsonEncode([for (final s in sources) s.toJson()]),
  });
  final storage = StorageService();
  await storage.init();
  final api = ArchiveApiService(client: MockClient((r) async {
    final path = r.url.pathSegments;
    final at = path.indexOf('catalog');
    if (at < 0) return http.Response('{}', 404);
    final q = Uri.decodeComponent(
        RegExp(r'search=([^/]*?)(\.json|&|$)').firstMatch(r.url.path)![1]!);
    final metas = await answer(r.url.host, path[at + 1], q);
    return http.Response(
        jsonEncode({
          'metas': [for (final m in metas) m.toJson()]
        }),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'});
  }));
  final service = ArchiveService(storage, api: api, cache: _Cache());
  addTearDown(() {
    service.dispose();
    api.close();
  });
  return (service, storage);
}

List<String> _names(HubSearch s) => [for (final h in s.hits) h.meta.name];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('films and shows at once, each best match first', () async {
    final (service, _) = await _service(
        [_source('a')],
        (_, type, q) => type == 'movie'
            ? [
                _film('tt1', 'The Office Party', '2016'),
                _film('tt2', 'Office Space', '1999'),
              ]
            : [
                _show('tt3', 'The Office UK', '2001'),
                _show('tt4', 'Office', '2005'),
              ]);
    final search = HubSearch(service);
    addTearDown(search.dispose);
    await search.search('office');
    expect(search.searching, isFalse);
    expect(_names(search).take(2), ['Office', 'Office Space']);
    expect(_names(search), hasLength(4));

    final shows = search.of(ArchiveType.series);
    expect([for (final h in shows) h.meta.name], ['Office', 'The Office UK']);
    expect([for (final h in search.of(ArchiveType.movie)) h.meta.name],
        ['Office Space', 'The Office Party']);
    // The same list until the titles change (the grid sorts it once).
    expect(identical(search.of(ArchiveType.series), shows), isTrue);
    await search.search('');
    expect(search.of(ArchiveType.series), isEmpty);
  });

  test('one card per title; a media server\'s copy stays its own', () {
    final a = _source('a'), b = _source('b');
    const server = ArchiveSource(
        manifestUrl: 'https://box.local',
        name: 'Living room',
        catalogs: [
          ArchiveCatalog(type: ArchiveType.movie, id: 'lib', name: 'Films')
        ],
        server: MediaServerLogin(
            kind: MediaServerKind.jellyfin,
            userId: 'u',
            userName: 'me',
            token: 't',
            deviceId: 'd'));
    final hits = HubSearch.mix('dune', [
      _row(a, [_film('tt1', 'Dune', '2021'), _film('tt9', 'Dune', '1984')]),
      _row(b, [
        _film('tmdb:438631', 'Dune', '2021'),
        _film('tt1', 'Dune: Part One', '2021'),
        _show('tt5', 'Dune', '2021'),
      ]),
      _row(server, [_film('lib-7', 'Dune', '2021')]),
    ]);
    expect([for (final h in hits) '${h.source.name} ${h.meta.id}'],
        unorderedEquals(['a tt1', 'a tt9', 'b tt5', 'Living room lib-7']));
    // The film first asked for is the one kept.
    expect(hits.first.meta.id, 'tt1');
    // Two films of one name and year, both known by their IMDb id, are two.
    final twins = HubSearch.mix('heat', [
      _row(a, [_film('tt1', 'Heat', '1995'), _film('tt2', 'Heat', '1995')])
    ]);
    expect(twins, hasLength(2));
  });

  test('titles come as sources answer; with the remote on them none moves',
      () async {
    final late = Completer<List<ArchiveMeta>>();
    final (service, _) = await _service(
        [_source('slow'), _source('fast')],
        (host, type, _) async => type == 'series'
            ? []
            : host.startsWith('slow')
                ? await late.future
                : [_film('tt1', 'Spider 2')]);
    final search = HubSearch(service);
    addTearDown(search.dispose);
    final first = Completer<void>();
    search.addListener(() {
      if (search.hits.isNotEmpty && !first.isCompleted) first.complete();
    });
    final done = search.search('spider');
    await first.future;
    expect(search.searching, isTrue);
    expect(_names(search), ['Spider 2']);
    search.keepOrder = true;
    late.complete([_film('tt2', 'Spider')]);
    await done;
    expect(_names(search), ['Spider 2', 'Spider']);
    expect([for (final s in search.sources) s.name], ['slow', 'fast']);
    search.source = search.sources.first.key;
    expect(_names(search), ['Spider']);
  });

  test('typing on: the titles before stay until the new ones come', () async {
    final answers = <String, Completer<List<ArchiveMeta>>>{};
    final (service, _) = await _service([_source('a')], (_, type, q) {
      if (type == 'series') return const [];
      return (answers[q] ??= Completer()).future;
    });
    final search = HubSearch(service);
    addTearDown(search.dispose);
    final one = search.search('he');
    await pumpEventQueue();
    answers['he']!.complete([_film('tt1', 'Her')]);
    await one;
    expect(_names(search), ['Her']);

    final two = search.search('hea');
    await pumpEventQueue();
    expect(search.stale, isTrue);
    expect(_names(search), ['Her']);
    // A third letter before the second search answered: it no longer counts.
    final three = search.search('heat');
    await pumpEventQueue();
    answers['hea']!.complete([_film('tt5', 'Heaven')]);
    await two;
    expect(_names(search), ['Her']);
    answers['heat']!.complete([_film('tt2', 'Heat')]);
    await three;
    expect(search.stale, isFalse);
    expect(_names(search), ['Heat']);

    await search.search('');
    expect(search.hits, isEmpty);
    expect(search.searching, isFalse);
  });

  test('nothing found: the titles before go too', () async {
    final (service, _) = await _service([_source('a')],
        (_, type, q) => q == 'her' ? [_film('tt1', 'Her')] : const []);
    final search = HubSearch(service);
    addTearDown(search.dispose);
    await search.search('her');
    await search.search('herzzz');
    expect(search.hits, isEmpty);
    expect(search.stale, isFalse);
  });

  test('sources under Other are never mixed in, and searched alone', () async {
    final asked = <String>{};
    final (service, _) = await _service(
        [_source('a'), _source('adult', other: true)], (host, type, _) {
      asked.add(host);
      return [_film('$host-1', 'Title of $host')];
    });
    final search = HubSearch(service);
    addTearDown(search.dispose);
    await search.search('title');
    expect(asked, {'a.example'});
    asked.clear();
    final other = HubSearch(service, other: true);
    addTearDown(other.dispose);
    await other.search('title');
    expect(asked, {'adult.example'});
  });

  test('recent searches: one list, the older two read along', () async {
    final (service, storage) =
        await _service([_source('a')], (_, __, ___) => const [],
            prefs: {
              AppConstants.keyArchiveRecentSearches: jsonEncode({
                'movie': ['Heat', 'Alien'],
                'series': ['the office', 'alien'],
              })
            });
    expect(service.recentSearches, ['Heat', 'Alien', 'the office']);
    await service.rememberSearch(' alien ');
    await service.rememberSearch('');
    expect(service.recentSearches, ['alien', 'Heat', 'the office']);
    for (var i = 0; i < 9; i++) {
      await service.rememberSearch('q$i');
    }
    expect(service.recentSearches, hasLength(8));
    expect(service.recentSearches.first, 'q8');
    await service.forgetRecentSearches();
    expect(service.recentSearches, isEmpty);
    expect(storage.getArchiveRecentSearchesJson(), '{}');
  });
}
