import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nox_iptv/models/archive_models.dart';
import 'package:nox_iptv/models/hub_collection.dart';
import 'package:nox_iptv/services/archive_api_service.dart';
import 'package:nox_iptv/services/archive_cache.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:shared_preferences_platform_interface/types.dart';

/// Goal alerts re-read every setting each 30 s (`reloadPreferences`). Android
/// hands the same texts back as NEW String objects: Media Hub compared them by
/// identity, so it worked its collection tiles out again each time, a ~2 s
/// freeze every 30 s on the owner's Homatics (2026-12-23).
class _AndroidLikeStore extends SharedPreferencesStorePlatform {
  final _data = <String, Object>{};

  static Object _copy(Object v) =>
      v is String ? String.fromCharCodes(v.codeUnits) : v;

  @override
  Future<Map<String, Object>> getAll() async =>
      {for (final e in _data.entries) e.key: _copy(e.value)};

  @override
  Future<Map<String, Object>> getAllWithParameters(
          GetAllParameters parameters) =>
      getAll();

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    _data[key] = value;
    return true;
  }

  @override
  Future<bool> remove(String key) async {
    _data.remove(key);
    return true;
  }

  @override
  Future<bool> clear() async {
    _data.clear();
    return true;
  }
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

const _aio = ArchiveSource(
  manifestUrl: 'https://aio.example/abc/manifest.json',
  name: 'AIOMetadata',
  addonId: 'aio-metadata',
  listOnly: true,
  catalogs: [
    ArchiveCatalog(type: ArchiveType.movie, id: 'nf', name: 'Netflix'),
    ArchiveCatalog(
        type: ArchiveType.movie, id: 'latest.nf', name: 'Latest on Netflix'),
    ArchiveCatalog(type: ArchiveType.movie, id: 'dp', name: 'Disney+'),
  ],
);

const _tiles = [
  HubCollection(id: 'streaming', title: '🎬 Streaming', folders: [
    HubFolder(id: 'netflix', title: 'Netflix', sources: [
      HubCollectionSource(
          addonId: 'aio-metadata', catalogId: 'nf', type: 'movie'),
    ]),
  ]),
];

void main() {
  late StorageService storage;
  late ArchiveService service;

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.resetStatic();
    SharedPreferencesStorePlatform.instance = _AndroidLikeStore();
    storage = StorageService();
    await storage.init();
    await storage.setArchiveSourcesJson(jsonEncode([_aio.toJson()]));
    service = ArchiveService(storage,
        api: ArchiveApiService(
            client: MockClient((_) async => http.Response('{}', 404))),
        cache: _Cache());
    await service.saveCollections(_tiles);
  });
  tearDown(() => service.dispose());

  String? sources() => storage.getArchiveSourcesJson();

  test('the store hands equal texts back as new objects, like Android',
      () async {
    final before = sources();
    await storage.reloadPreferences();
    expect(sources(), before);
    expect(identical(sources(), before), isFalse);
  });

  test('a re-read with nothing changed works nothing out again', () async {
    final keys = service.collectionRowKeys();
    final rows = service.collectionRows();
    final list = service.collections;
    expect(keys, isNotEmpty);
    expect(service.collectionKeyRuns, 1);

    for (var i = 0; i < 3; i++) {
      await storage.reloadPreferences();
      expect(service.collections, same(list));
      expect(service.collectionRows(), same(rows));
      expect(service.collectionRowKeys(), same(keys));
    }
    expect(service.collectionKeyRuns, 1);
  });

  test('a changed collection shows, also when only a re-read brings it',
      () async {
    final keys = service.collectionRowKeys();
    await service.setCollectionEnabled('streaming', false);
    expect(service.collectionRows(), isEmpty);
    expect(service.collectionRowKeys(), isEmpty);

    // Another engine wrote it (the closed-app jobs): only the store knows.
    final on = jsonEncode({
      'list': [for (final c in _tiles) c.toJson()],
    });
    final store = SharedPreferencesStorePlatform.instance as _AndroidLikeStore;
    final key =
        store._data.keys.firstWhere((k) => '${store._data[k]}'.contains('🎬'));
    store._data[key] = on;
    expect(service.collectionRows(), isEmpty, reason: 'not read back yet');
    await storage.reloadPreferences();
    expect(service.collectionRows().single.folders.single.id, 'netflix');
    expect(service.collectionRowKeys(), keys);
  });

  test("a source's switch and its catalogs show at once", () async {
    final all = service.collectionRowKeys();
    expect(all, hasLength(2), reason: 'Netflix and Latest on Netflix');

    // One catalog fewer in the saved source.
    await storage.setArchiveSourcesJson(jsonEncode([
      _aio.copyWith(
          catalogs: [_aio.catalogs.first, _aio.catalogs.last]).toJson()
    ]));
    expect(service.collectionRowKeys(), hasLength(1));

    // Off for this profile only.
    await service.setEnabled(service.sources.single, false);
    expect(service.collectionRowKeys(), isEmpty);
    expect(service.collectionRows(), isEmpty);
    await service.setEnabled(service.sources.single, true);
    expect(service.collectionRowKeys(), hasLength(1));
  });

  test('the saved sources are decoded once, each caller gets its own list',
      () async {
    final first = service.sources;
    await storage.reloadPreferences();
    final again = service.sources;
    expect(again.single, same(first.single));
    expect(service.enabledSources.last, same(first.single));

    // A caller that changes its list changes nobody else's.
    again.clear();
    service.enabledSources.clear();
    expect(service.sources, hasLength(1));
    expect(service.enabledSources, isNotEmpty);

    // Renamed in the saved text: the next read has it.
    await storage.setArchiveSourcesJson(
        jsonEncode([_aio.toJson()..['name'] = 'Another name']));
    expect(service.sources.single.name, 'Another name');

    // Unreadable text = no sources, and a good one after it works again.
    await storage.setArchiveSourcesJson('not json');
    expect(service.sources, isEmpty);
    await storage.setArchiveSourcesJson(jsonEncode([_aio.toJson()]));
    expect(service.sources, hasLength(1));
  });

  test('a profile keeps its own switches when profiles change', () async {
    await service.setEnabled(service.sources.single, false);
    expect(service.sources.single.enabled, isFalse);
    await storage.setActiveViewerId('someone-else');
    final other = service.sources.single.enabled;
    await storage.setActiveViewerId('main');
    expect(service.sources.single.enabled, isFalse);
    await storage.setActiveViewerId('someone-else');
    expect(service.sources.single.enabled, other);
  });

  test('another profile starts fresh', () async {
    expect(service.collectionRowKeys(), isNotEmpty);
    await storage.setActiveViewerId('someone-else');
    expect(service.collections, isEmpty);
    expect(service.collectionRowKeys(), isEmpty);
  });
}
