import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/archive_models.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/hub_direct_catalogs.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Owner, 2026-12-23: "I started a movie from one of th strand collection and
/// it didn't show to my continue watching / recently watched". It was saved
/// under the collections' own source, which is in no list of sources.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<(StorageService, ArchiveService)> setUp(
      List<ArchiveSource> sources) async {
    SharedPreferences.setMockInitialValues({
      AppConstants.keyArchiveSources:
          jsonEncode([for (final s in sources) s.toJson()])
    });
    final storage = StorageService();
    await storage.init();
    return (storage, ArchiveService(storage));
  }

  const addon = ArchiveSource(
      manifestUrl: 'https://addon.example/manifest.json', name: 'Addon');
  const strand = HubDirectCatalogs.source;
  const movie =
      ArchiveMeta(id: 'tt0113497', name: 'Jumanji', type: ArchiveType.movie);
  const show = ArchiveMeta(
      id: 'tt0903747',
      name: 'A show',
      type: ArchiveType.series,
      videos: [
        ArchiveVideo(id: 'tt0903747:1:1', title: 'One', season: 1, episode: 1),
        ArchiveVideo(id: 'tt0903747:1:2', title: 'Two', season: 1, episode: 2),
      ]);

  test('a movie from a Strand tile: Continue watching and Recently watched',
      () async {
    final (storage, hub) = await setUp(const [addon]);
    await hub.recordWatched(strand, movie);
    final id = ArchiveService.channelId(strand, movie.id, episode: false);
    await storage.setLastPosition(id, 600000);

    final item = hub.continueWatching(ArchiveType.movie).single;
    expect(item.meta.name, 'Jumanji');
    expect(item.resume, isTrue);
    expect(HubDirectCatalogs.isSource(item.source), isTrue,
        reason: 'it opens and resumes as it was played');
    expect(hub.recentlyWatched().single.meta.id, movie.id);
    hub.dispose();
  });

  test('a show from a Strand tile: its next episode', () async {
    final (_, hub) = await setUp(const [addon]);
    await hub.recordWatched(strand, show, episode: show.videos.first);
    final item = hub.continueWatching(ArchiveType.series).single;
    expect(item.episode?.id, show.videos.first.id);
    hub.dispose();
  });

  test('the same movie from an add-on row is one card', () async {
    final (_, hub) = await setUp(const [addon]);
    await hub.recordWatched(addon, movie);
    await hub.recordWatched(strand, movie);
    expect(hub.recentlyWatched(), hasLength(1));
    expect(hub.continueWatching(ArchiveType.movie), hasLength(1));
    hub.dispose();
  });

  test('titleSource: enabled sources and the tiles own one, nothing else',
      () async {
    final off = addon.copyWith(enabled: false);
    final (_, hub) = await setUp(const [addon]);
    expect(hub.titleSource(addon.manifestUrl)?.name, 'Addon');
    expect(hub.titleSource(strand.manifestUrl), isNotNull);
    expect(hub.titleSource('https://gone.example/manifest.json'), isNull);
    expect(hub.titleSource(null), isNull);
    // Never a source of rows, search or streams.
    expect(hub.enabledSources.any(HubDirectCatalogs.isSource), isFalse);
    hub.dispose();

    // Nothing left to play it with: hidden, like any other source's titles.
    final (_, none) = await setUp([off]);
    await none.recordWatched(strand, movie);
    expect(none.enabledSources, isEmpty);
    expect(none.titleSource(strand.manifestUrl), isNull);
    expect(none.recentlyWatched(), isEmpty);
    none.dispose();
  });
}
