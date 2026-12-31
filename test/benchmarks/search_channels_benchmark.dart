// flutter test test/benchmarks/search_channels_benchmark.dart
// What Live TV search does before it looks at a name: gathering every
// channel, hidden groups included, on a real PlaylistManager.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/playlist_profile.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _DirStorage extends StorageService {
  _DirStorage(this.dir);
  final Directory dir;
  @override
  Future<String> rawCachePath(String name, String ext) async =>
      '${dir.path}/$name.$ext';
  @override
  Future<String?> cacheFilePath(String name) async {
    final f = File('${dir.path}/$name.json');
    return await f.exists() ? f.path : null;
  }

  @override
  Future<void> writeCacheFile(String name, String content) =>
      File('${dir.path}/$name.json').writeAsString(content);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('gathering', () async {
    SharedPreferences.setMockInitialValues({});
    final temp = await Directory.systemTemp.createTemp('vesper_gather_');
    addTearDown(() => temp.delete(recursive: true));
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (_) async => temp.path);
    const count = 60000;
    final file = File('${temp.path}/list.m3u');
    final text = StringBuffer('#EXTM3U\n');
    for (var i = 0; i < count; i++) {
      text
        ..writeln('#EXTINF:-1 tvg-id="c$i" group-title="G${i % 300}",Name $i')
        ..writeln('http://x/$i.ts');
    }
    await file.writeAsString('$text');
    final storage = _DirStorage(temp);
    await storage.init();
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final catalog = CatalogDatabase(databasePath: '${temp.path}/catalog.db');
    addTearDown(catalog.close);
    final manager = PlaylistManager(storage, catalog);
    addTearDown(manager.dispose);
    await manager.addPlaylist(PlaylistProfile(
        id: 'p',
        name: 'Home',
        mode: 'm3u',
        m3uUrl: Uri.file(file.path).toString(),
        sortOrder: 0,
        createdAt: DateTime(2026)));
    await manager.loadPlaylist('p');
    for (var g = 0; g < 200; g++) {
      await manager.setGroupHidden('p', 'G$g', true);
    }
    int ms(void Function() f) {
      final sw = Stopwatch()..start();
      f();
      return sw.elapsedMilliseconds;
    }

    for (final hidden in [false, true]) {
      await storage.setSearchHiddenGroups(hidden);
      manager.notifyListeners();
      final shown = ms(() => manager.visibleChannels(category: 'tv'));
      final first = ms(() => manager.searchChannels());
      final again = ms(() => manager.searchChannels());
      // ignore: avoid_print
      print('hidden searched $hidden: ${manager.searchChannels().length} '
          'channels; shown list $shown, gathering $first, again $again ms');
    }
  }, timeout: const Timeout(Duration(seconds: 80)));
}
