import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/playlist_profile.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/playlist_edits.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/utils/group_hides.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// di5cord20 (Discord, Infinity playlist, 2026-12-10): "hiding a Movie group
/// (Bollywood) hides it's TV Shows equivalent. I also didn't see an option
/// to rename Movie/TV Show groups". Hides and renames of Movies / TV Shows
/// categories are per tab now.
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

  @override
  Future<void> deleteCacheFile(String name) async {
    final f = File('${dir.path}/$name.json');
    if (await f.exists()) await f.delete();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMessageHandler(
          'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
          (_) async => const StandardMessageCodec().encodeMessage([null]));

  late PlaylistManager manager;
  late StorageService storage;

  /// A playlist with a Movies and a TV Shows category both named
  /// "Bollywood", and a live group of that name too. [saved]: the hidden
  /// groups an older build left (bare titles).
  Future<void> open({Set<String>? saved}) async {
    SharedPreferences.setMockInitialValues({});
    final temp = await Directory.systemTemp.createTemp('vesper_vod_hides_');
    addTearDown(() => temp.delete(recursive: true));
    storage = _DirStorage(temp);
    await storage.init();
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final catalog = CatalogDatabase(databasePath: '${temp.path}/catalog.db');
    addTearDown(catalog.close);
    manager = PlaylistManager(storage, catalog);
    addTearDown(manager.dispose);
    // A category load notifies a moment later: before the dispose.
    addTearDown(() => Future<void>.delayed(const Duration(milliseconds: 2500)));
    final file = File('${temp.path}/home.m3u');
    await file.writeAsString([
      '#EXTM3U',
      '#EXTINF:-1 tvg-id="b4u" group-title="Bollywood",B4U Movies',
      'http://x/live/u/p/1.ts',
      '#EXTINF:-1 group-title="Bollywood",Lagaan (2001)',
      'http://x/movie/u/p/10.mkv',
      '#EXTINF:-1 group-title="Action",Heat (1995)',
      'http://x/movie/u/p/11.mkv',
      '#EXTINF:-1 group-title="Bollywood",Taarak Mehta S01 E01',
      'http://x/series/u/p/20.mkv',
      '',
    ].join('\n'));
    await manager.addPlaylist(PlaylistProfile(
        id: 'home',
        name: 'home',
        mode: 'm3u',
        m3uUrl: Uri.file(file.path).toString(),
        enabled: true,
        sortOrder: 0,
        createdAt: DateTime(2026)));
    if (saved != null) await storage.setHiddenGroups('home', saved);
    await manager.loadPlaylist('home');
  }

  bool hidden(String type, String title) => switch (type) {
        'vod' => manager.vodGroups,
        'series' => manager.seriesGroups,
        _ => manager.tvGroups,
      }
          .firstWhere((g) => g.title == title)
          .isHidden;

  // The M3U's catalog is in the database: each category loads on demand.
  Future<List<String>> movies() async {
    await manager.ensureCategoriesLoaded(
        'home', const ['Bollywood', 'Action'], 'vod');
    return [
      for (final c in manager.visibleChannels(category: 'vod')) c.name,
    ];
  }

  Future<List<String>> shows() async {
    await manager.ensureCategoriesLoaded('home', const ['Bollywood'], 'series');
    return [for (final s in manager.visibleSeries()) s.name];
  }

  test('hiding a Movies category leaves the TV Shows one of that name',
      () async {
    await open();
    expect(await movies(), containsAll(['Lagaan (2001)', 'Heat (1995)']));
    expect(await shows(), ['Taarak Mehta']);

    await manager.setGroupHidden('home', 'Bollywood', true, type: 'vod');
    expect(hidden('vod', 'Bollywood'), isTrue);
    expect(hidden('series', 'Bollywood'), isFalse);
    expect(hidden('tv', 'Bollywood'), isFalse);
    expect(await movies(), ['Heat (1995)']);
    expect(await shows(), ['Taarak Mehta']);

    // And the other way round.
    await manager.setGroupHidden('home', 'Bollywood', false, type: 'vod');
    await manager.setGroupHidden('home', 'Bollywood', true, type: 'series');
    expect(hidden('vod', 'Bollywood'), isFalse);
    expect(hidden('series', 'Bollywood'), isTrue);
    expect(await shows(), isEmpty);
    // A Live TV hide no longer reaches Movies / TV Shows either.
    await manager.setGroupHidden('home', 'Bollywood', true);
    expect(hidden('tv', 'Bollywood'), isTrue);
    expect(hidden('vod', 'Bollywood'), isFalse);
  });

  test('an older hide (a bare title) keeps hiding every tab until changed',
      () async {
    await open(saved: {'Bollywood'});
    expect(hidden('tv', 'Bollywood'), isTrue);
    expect(hidden('vod', 'Bollywood'), isTrue);
    expect(hidden('series', 'Bollywood'), isTrue);
    // Saved in the new form once (older builds still read the bare title).
    final saved = storage.getHiddenGroups('home');
    expect(saved, contains(GroupHides.mark));
    expect(saved, contains('Bollywood'));

    // Shown on TV Shows only: Movies and Live TV stay hidden.
    await manager.setGroupHidden('home', 'Bollywood', false, type: 'series');
    expect(hidden('series', 'Bollywood'), isFalse);
    expect(hidden('vod', 'Bollywood'), isTrue);
    expect(hidden('tv', 'Bollywood'), isTrue);
    expect(manager.isGroupSavedHidden('home', 'vod', 'Bollywood'), isTrue);
  });

  test('a renamed category keeps its hide, order and star, on its tab only',
      () async {
    await open();
    await manager.setGroupHidden('home', 'Bollywood', true, type: 'vod');
    await manager.renameCategory('home', 'vod', 'Bollywood', 'Indian films');

    final vod = manager.vodGroups.firstWhere((g) => g.title == 'Bollywood');
    expect(vod.shownTitle, 'Indian films');
    expect(vod.isHidden, isTrue);
    final series =
        manager.seriesGroups.firstWhere((g) => g.title == 'Bollywood');
    expect(series.shownTitle, 'Bollywood');
    expect(manager.categoryLabel('home', 'series', 'Bollywood'), isNull);
    // The editor layer keeps it (synced with the playlist's edits).
    final edits = PlaylistEdits.decode(storage.getPlaylistEditsJson('home'));
    expect(edits.vodGroupNames, {'Bollywood': 'Indian films'});
    expect(edits.seriesGroupNames, isEmpty);
    expect(PlaylistEdits.fromJson(edits.toJson()).vodGroupNames,
        {'Bollywood': 'Indian films'});

    // Use the provider's name.
    await manager.renameCategory('home', 'vod', 'Bollywood', '');
    expect(manager.categoryLabel('home', 'vod', 'Bollywood'), isNull);
    expect(manager.vodGroups.firstWhere((g) => g.title == 'Bollywood').isHidden,
        isTrue);
  });

  test('GroupHides: upgrade once, count names once', () {
    final old = {'Bollywood', 'NEWS'};
    final up = GroupHides.upgrade(old);
    expect(up, containsAll([...old, GroupHides.mark]));
    expect(GroupHides.titlesOn('vod', up), ['Bollywood', 'NEWS']);
    expect(identical(GroupHides.upgrade(up), up), isTrue);
    expect(GroupHides.count(old), 2);
    expect(GroupHides.count(up), 2);
    expect(GroupHides.forSaving({...up}..remove(GroupHides.mark)),
        contains(GroupHides.mark));
    expect(GroupHides.forSaving({GroupHides.mark}), isEmpty);
    expect(GroupHides.isOlder(old), isTrue);
    expect(GroupHides.isOlder(up), isFalse);
    final perTab = {GroupHides.mark, GroupHides.key('series', 'Anime')};
    expect(GroupHides.titlesOn('vod', perTab), isEmpty);
    expect(GroupHides.titlesOn('tv', perTab), isEmpty);
    expect(GroupHides.titlesOn('series', perTab), ['Anime']);
  });

  test('GroupHides: a set as saved and as held in memory', () {
    // Only a Movies hide: forSaving leaves the mark out (no bare title).
    final moviesOnly =
        GroupHides.forSaving({GroupHides.key('vod', 'Bollywood')});
    expect(moviesOnly.contains(GroupHides.mark), isFalse);
    expect(GroupHides.titlesOn('vod', moviesOnly), ['Bollywood']);
    expect(GroupHides.titlesOn('series', moviesOnly), isEmpty);
    expect(GroupHides.count(moviesOnly), 1);
    // The session's set holds no mark: a Live group and a Movies category
    // stay on their own tabs (the launcher search scope reads this).
    final inMemory = {'Sports', GroupHides.key('vod', 'Bollywood')};
    expect(GroupHides.titlesIn('vod', inMemory), ['Bollywood']);
    expect(GroupHides.titlesIn('series', inMemory), isEmpty);
    expect(GroupHides.titlesIn('tv', inMemory), ['Sports']);
  });
}
