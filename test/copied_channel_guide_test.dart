// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/catchup.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/playlist_profile.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/user_groups.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Several_Arrival_7174 (Reddit, LOG-Y9H3FR, 1.0.79): channels copied into
/// a group of their own, the provider's group hidden: 56 of 66 had no
/// guide, whatever they were linked to. The update asked for 5765 channels
/// while the group was hidden, 5800 once it was shown: a guide's channels
/// were picked by the group they came from, not by where they are listed.
class _DirStorage extends StorageService {
  _DirStorage(this.dir);
  final Directory dir;
  @override
  Future<String?> cacheFilePath(String name) async {
    final f = File('${dir.path}/$name.json');
    return await f.exists() ? f.path : null;
  }

  @override
  Future<void> writeCacheFile(String name, String content) =>
      File('${dir.path}/$name.json').writeAsString(content);
}

const _guide = 'http://guide.example/x.xml';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // Xtream and M3U lists have code of their own for Favourites.
  for (final mode in ['xtream', 'm3u']) {
    group(mode, () => _tests(mode));
  }
}

void _tests(String mode) {
  late PlaylistManager manager;
  const uk = 'UK | Free to air';
  const channels = [
    ('bbc1', uk),
    ('bbc2', uk),
    ('itv', uk),
    ('news', 'News'),
  ];

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final temp = await Directory.systemTemp.createTemp('vesper_copyguide_');
    addTearDown(() async {
      try {
        await temp.delete(recursive: true);
      } catch (_) {}
    });
    final file = File('${temp.path}/list.m3u');
    await file.writeAsString([
      '#EXTM3U',
      for (final (id, group) in channels) ...[
        '#EXTINF:-1 tvg-id="$id" catchup="xc" catchup-days="5" '
            'group-title="$group",$id',
        'http://x/live/u/p/$id.ts',
      ],
      '',
    ].join('\n'));
    final storage = _DirStorage(temp);
    await storage.init();
    await storage.writeCacheFile(
        'xtream_live_channels_p',
        jsonEncode([
          for (final (id, group) in channels)
            Channel(
              id: 'p::$id',
              rawId: id,
              playlistId: 'p',
              name: id,
              group: group,
              url: 'http://x/live/u/p/$id.ts',
              catchupDays: 5,
              catchupKind: CatchupKind.xc,
            ).toJson(),
        ]));
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final catalog = CatalogDatabase(databasePath: '${temp.path}/catalog.db');
    addTearDown(catalog.close);
    manager = PlaylistManager(storage, catalog);
    addTearDown(manager.dispose);
    await manager.addPlaylist(PlaylistProfile(
        id: 'p',
        name: 'Home',
        mode: mode,
        m3uUrl: Uri.file(file.path).toString(),
        epgUrl: _guide,
        sortOrder: 0,
        createdAt: DateTime(2026)));
    if (mode == 'm3u') await manager.loadPlaylist('p');
    await manager.editorSession('p')!.ensureLiveChannelsLoaded();
    await manager.createUserGroup('Mine');
  });

  Channel ch(String raw) => manager
      .editorSession('p')!
      .allLiveChannels
      .firstWhere((c) => c.rawId == raw);
  Set<String> asked() => manager.guideFilters()[_guide]!;
  List<String> listed(String group) => [
        for (final c in manager.visibleChannels(
            playlistId: 'p', groupTitle: group, category: 'tv'))
          c.rawId
      ];
  Future<void> copy(List<String> ids) => manager.placeChannels(
      [for (final i in ids) ch(i)], const GroupRef.own('Mine'),
      copy: true);

  test('copied into an own group, the provider\'s group hidden: still asked',
      () async {
    await copy(['bbc1', 'bbc2']);
    await manager.setGroupHidden('p', uk, true);
    expect(asked(), {'bbc1', 'bbc2', 'news'},
        reason: 'not itv: only in the hidden group');
    // The update asks with the same rule while VesperTV is closed.
    expect(manager.knownChannelIdsFor('p'), asked());
  });

  test('its guide link too', () async {
    await copy(['bbc1']);
    await manager.setGroupHidden('p', uk, true);
    await manager.setEpgIdOverride(ch('bbc1'), 'BBC.One.uk');
    expect(asked(), {'BBC.One.uk', 'news'});
  });

  test('and its past days, for the catch-up', () async {
    await copy(['bbc1']);
    await manager.setGroupHidden('p', uk, true);
    expect(manager.catchupDaysByEpgId(), {'bbc1': 5, 'news': 5});
  });

  test('moved: as before', () async {
    await manager
        .placeChannels([ch('bbc1')], const GroupRef.own('Mine'), copy: false);
    await manager.setGroupHidden('p', uk, true);
    expect(asked(), {'bbc1', 'news'});
  });

  test('a copy nobody sees is not asked for', () async {
    await copy(['bbc1', 'bbc2']);
    await manager.setGroupHidden('p', uk, true);
    // Hidden one by one.
    await manager.toggleChannelHidden(ch('bbc2'));
    expect(asked(), {'bbc1', 'news'});
    // Its group deleted.
    await manager.deleteUserGroup('Mine');
    expect(asked(), {'news'});
  });

  test('copied into a provider group: while that one is shown', () async {
    await manager.placeChannels(
        [ch('bbc1')], const GroupRef.provider('p', 'News'),
        copy: true);
    await manager.setGroupHidden('p', uk, true);
    expect(listed('News'), containsAll(['bbc1', 'news']));
    expect(asked(), {'bbc1', 'news'});
    await manager.setGroupHidden('p', 'News', true);
    expect(asked(), isEmpty);
  });

  test('a starred copy is in Favourites', () async {
    await copy(['bbc1']);
    await manager.setGroupHidden('p', uk, true);
    await manager.toggleFavorite(ch('bbc1'));
    expect([for (final c in manager.orderedFavoriteLiveChannels()) c.rawId],
        ['bbc1']);
  });
}
