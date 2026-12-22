// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nox_iptv/models/archive_models.dart';
import 'package:nox_iptv/services/archive_api_service.dart';
import 'package:nox_iptv/services/archive_posters.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/vesper_ai/watch_list.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// uzumaki (Discord, 2026-12-22): "Mission: Possible" found in the Media Hub
/// search with its poster, put on the watch list, no picture there. The
/// source's own details had none and replaced the search's.
const _source = ArchiveSource(
    manifestUrl: 'https://own.example/manifest.json',
    name: 'Own',
    catalogs: [
      ArchiveCatalog(type: ArchiveType.movie, id: 'all', name: 'All')
    ]);

const _found = ArchiveMeta(
    id: 'tt14140954',
    type: ArchiveType.movie,
    name: 'Mission: Possible',
    posterUrl: 'https://posters.example/found.jpg',
    year: '2021',
    rating: '6.5');

void main() {
  late StorageService storage;
  late Map<String, Object?> details;

  Future<ArchiveService> service() async {
    SharedPreferences.setMockInitialValues({
      AppConstants.keyArchiveSources: jsonEncode([_source.toJson()])
    });
    storage = StorageService();
    await storage.init();
    final s = ArchiveService(storage,
        api: ArchiveApiService(
            client: MockClient((req) async => req.url.path.contains('/meta/')
                ? http.Response(jsonEncode({'meta': details}), 200)
                : http.Response('{}', 404))));
    addTearDown(s.dispose);
    return s;
  }

  tearDown(() => ArchivePosters.pattern = '');

  test('details without a poster keep the search result\'s', () async {
    details = {
      'id': 'tt14140954',
      'type': 'movie',
      'name': 'Mission: Possible',
      'description': 'The long text.',
    };
    final full = await (await service()).meta(_source, _found);
    expect(full!.description, 'The long text.');
    expect(full.posterUrl, 'https://posters.example/found.jpg');
    expect(full.year, '2021');
    expect(full.rating, '6.5');
  });

  test('details with their own poster and rating win on the page', () async {
    details = {
      'id': 'tt14140954',
      'type': 'movie',
      'name': 'Mission: Possible',
      'poster': 'https://posters.example/own.jpg',
      'imdbRating': '6.1',
    };
    final full = await (await service()).meta(_source, _found);
    expect(full!.posterUrl, 'https://posters.example/own.jpg');
    expect(full.rating, '6.1');
    // On the watch list: the poster of the card it was opened from.
    expect(full.filledFrom(_found, previewPoster: true).posterUrl,
        'https://posters.example/found.jpg');
  });

  test('a poster service fills nothing in for good', () async {
    details = {'id': 'tt14140954', 'type': 'movie', 'name': 'M'};
    ArchivePosters.pattern = 'https://service.example/{imdb_id}.jpg';
    final full = await (await service()).meta(_source, _found);
    expect(full!.posterUrl, 'https://service.example/tt14140954.jpg');
    expect(full.originalPosterUrl, 'https://posters.example/found.jpg');
  });

  test('saved without a poster before the fix: its IMDb one', () async {
    await service();
    const imdb =
        'https://images.metahub.space/poster/medium/tt14140954/img';
    await WatchList.instance.add(
        storage,
        WatchListItem(
            hub: const HubTitle(
                'https://own.example/manifest.json',
                ArchiveMeta(
                    id: 'tt14140954',
                    type: ArchiveType.movie,
                    name: 'Mission: Possible'))));
    expect(WatchList.instance.load(storage).single.posterUrl, imdb);
    // No IMDb number: nothing to look up.
    expect(
        WatchListItem(
                hub: const HubTitle(
                    's',
                    ArchiveMeta(
                        id: 'own:1', type: ArchiveType.movie, name: 'X')))
            .posterUrl,
        isNull);
  });
}
