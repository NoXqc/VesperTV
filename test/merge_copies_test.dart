import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/playlist_profile.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/desktop_mini_player.dart';
import 'package:nox_iptv/services/live_sources.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_edits.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Owner, 2026-12-27: "merge channels. Then all copies ends up in one
/// channel with the copies available in the right source drawer and where
/// they could assign the *main* one after testing the streams quality."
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
  Future<String?> readCacheFile(String name) async {
    final f = File('${dir.path}/$name.json');
    return await f.exists() ? f.readAsString() : null;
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

ProbeResult _played(int height) => ProbeResult(
    ok: true, at: DateTime.now(), height: height, width: height * 16 ~/ 9);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory temp;
  late _DirStorage storage;
  late PlaylistManager manager;

  Future<void> write(String id, List<(String?, String, String, String)> rows) =>
      File('${temp.path}/$id.m3u').writeAsString([
        '#EXTM3U',
        for (final (tvg, group, name, url) in rows) ...[
          '#EXTINF:-1 tvg-id="${tvg ?? ''}" group-title="$group",$name',
          url,
        ],
        '',
      ].join('\n'));

  // Two providers with the same channels. The second one's ESPN is the good
  // one, under a name the app doesn't take for a copy of "Sports Zone".
  const one = <(String?, String, String, String)>[
    ('espnhd', 'US SPORTS', 'ESPN HD', 'http://one/live/u/p/1.ts'),
    ('espnfhd', 'US SPORTS', 'ESPN FHD', 'http://one/live/u/p/2.ts'),
    ('espnsd', 'US SPORTS', 'ESPN SD', 'http://one/live/u/p/3.ts'),
    ('tsn', 'CA SPORTS', 'TSN 1', 'http://one/live/u/p/4.ts'),
  ];
  const two = <(String?, String, String, String)>[
    ('b1', 'EXTRA', 'ESPN 4K', 'http://two/live/a/b/91.ts'),
    ('b2', 'EXTRA', 'Sports Zone', 'http://two/live/a/b/92.ts'),
    ('b3', 'NEWS', 'CNN HD', 'http://two/live/a/b/93.ts'),
  ];

  PlaylistProfile profile(String id, int order) => PlaylistProfile(
      id: id,
      name: 'List $id',
      mode: 'm3u',
      m3uUrl: Uri.file('${temp.path}/$id.m3u').toString(),
      sortOrder: order,
      createdAt: DateTime(2026));

  Future<PlaylistManager> open() async {
    final catalog = CatalogDatabase(
        databasePath: '${temp.path}/${DateTime.now().microsecondsSinceEpoch}');
    addTearDown(catalog.close);
    final m = PlaylistManager(storage, catalog);
    addTearDown(m.dispose);
    return m;
  }

  setUp(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
            'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
            (_) async => const StandardMessageCodec().encodeMessage([null]));
    SharedPreferences.setMockInitialValues({});
    temp = await Directory.systemTemp.createTemp('vesper_merge_');
    addTearDown(() => temp.delete(recursive: true));
    await write('p', one);
    await write('q', two);
    storage = _DirStorage(temp);
    await storage.init();
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    manager = await open();
    await manager.addPlaylist(profile('p', 0));
    await manager.addPlaylist(profile('q', 1));
    await manager.loadPlaylist('p');
    await manager.loadPlaylist('q');
  });

  List<String> shown([PlaylistManager? m]) =>
      [for (final c in (m ?? manager).visibleChannels(category: 'tv')) c.name];
  Channel ch(String name, [PlaylistManager? m]) {
    for (final p in ['p', 'q']) {
      for (final id in [
        for (final (id, _, _, _) in [...one, ...two]) id!,
        for (var i = 0; i < 9; i++) 'ch_$i',
      ]) {
        final c = (m ?? manager).resolveChannelLink((playlistId: p, rawId: id));
        if (c?.name == name) return c!;
      }
    }
    throw StateError('no $name');
  }

  List<String> sources(Channel c, [PlaylistManager? m]) =>
      [for (final s in (m ?? manager).liveSourcesFor(c)) s.url];

  test('the copies found are ticked; a backup picked by hand is not', () async {
    expect(await manager.addLiveFallback(ch('ESPN HD'), ch('TSN 1')), isTrue);
    final found = manager.mergeCandidatesFor(ch('ESPN HD'));
    expect({
      for (final f in found) f.channel.name: f.ticked
    }, {
      'TSN 1': false,
      'ESPN FHD': true,
      'ESPN SD': true,
      'ESPN 4K': true,
    });
  });

  test('merge: one channel in the list, its copies are its sources', () async {
    final into = ch('ESPN HD');
    final count = await manager
        .mergeCopies(into, [ch('ESPN FHD'), ch('ESPN SD'), ch('Sports Zone')]);
    expect(count, 3);
    expect(shown(), ['ESPN HD', 'TSN 1', 'ESPN 4K', 'CNN HD']);
    // A group left empty goes; EXTRA still has ESPN 4K.
    expect(manager.tvGroups.map((g) => g.title), contains('EXTRA'));

    // Its own stream plays first until another one is picked, then the
    // copies, best name first; the odd one is there as well.
    expect(sources(into), [
      'http://one/live/u/p/1.ts',
      'http://one/live/u/p/2.ts',
      'http://two/live/a/b/92.ts',
      'http://one/live/u/p/3.ts',
      'http://two/live/a/b/91.ts',
    ]);
    // The first row is tagged Main, the others can be made it.
    final rows = (await liveSourceRows(manager, into)).rows;
    expect(
        [for (final r in rows) r.$2.main], [true, false, false, false, false]);
    expect(rows.first.$2.mainId, isNull);
    expect(rows[1].$2.mainId, 'p::espnfhd');

    // The page opened again: what is merged is ticked, nothing else.
    final again = manager.mergeCandidatesFor(into);
    expect([
      for (final f in again)
        if (f.ticked) f.channel.name
    ], [
      'ESPN FHD',
      'ESPN SD',
      'Sports Zone'
    ]);

    // Unticked = back in the list.
    await manager.mergeCopies(into, [ch('ESPN FHD')]);
    expect(shown(), contains('Sports Zone'));
    expect(shown(), isNot(contains('ESPN FHD')));

    await manager.separateCopies(into);
    expect(shown(), hasLength(7));
    expect(manager.mergedIdsOf(into), isEmpty);
  });

  test('the main one plays for the channel, which stays itself', () async {
    final into = ch('ESPN HD');
    await manager.mergeCopies(into, [ch('ESPN FHD'), ch('Sports Zone')]);
    expect(await manager.setMainSource(into, 'q::b2'), isTrue);

    expect(into.url, 'http://two/live/a/b/92.ts');
    expect(into.streamPlaylistId, 'q',
        reason: 'the other subscription: its connection, DNS, User agent');
    expect((into.id, into.playlistId, into.name, into.group, into.epgId),
        ('p::espnhd', 'p', 'ESPN HD', 'US SPORTS', 'espnhd'));
    expect(into.ownStream.url, 'http://one/live/u/p/1.ts');
    expect(into.toJson()['url'], 'http://one/live/u/p/1.ts',
        reason: 'the saved list keeps its own address');

    // Its own stream is a source like the others now.
    expect(sources(into), [
      'http://two/live/a/b/92.ts',
      'http://one/live/u/p/2.ts',
      'http://one/live/u/p/1.ts',
      'http://one/live/u/p/3.ts',
      'http://two/live/a/b/91.ts',
    ]);
    final rows = (await liveSourceRows(manager, into)).rows;
    expect(rows.first.$2.channel.name, 'Sports Zone');
    expect(rows.first.$2.playlist, 'List q');
    expect(rows.first.$2.main, isTrue);
    final own = rows.firstWhere((r) => r.$1.url.endsWith('/1.ts'));
    expect(own.$2.mainId, 'p::espnhd');

    // Another source picked by hand plays exactly that, on its account.
    final picked =
        into.copyWith(url: 'http://one/live/u/p/2.ts', streamPlaylistId: 'p');
    expect((picked.url, picked.streamPlaylistId, picked.mainStream),
        ('http://one/live/u/p/2.ts', 'p', null));

    // The list downloaded again, then the app restarted: still the main one.
    await manager.loadPlaylist('p');
    await manager.loadPlaylist('q');
    expect(ch('ESPN HD').url, 'http://two/live/a/b/92.ts');
    final next = await open();
    await next.init();
    await next.loadPlaylist('q');
    await next.loadPlaylist('p');
    expect(ch('ESPN HD', next).url, 'http://two/live/a/b/92.ts');
    expect(shown(next), isNot(contains('Sports Zone')));

    // Its own again.
    expect(await manager.setMainSource(ch('ESPN HD'), 'p::espnhd'), isTrue);
    expect(ch('ESPN HD').url, 'http://one/live/u/p/1.ts');
    expect(manager.mainIdOf(ch('ESPN HD')), isNull);
  });

  test('a main one without a merge works too, and only while it is there',
      () async {
    final tsn = ch('TSN 1');
    expect(await manager.setMainSource(tsn, 'q::b3'), isTrue);
    expect(tsn.url, 'http://two/live/a/b/93.ts');
    expect(shown(), contains('CNN HD'), reason: 'nothing merged away');
    expect(await manager.setMainSource(tsn, 'q::nope'), isFalse);

    // Its playlist off: the channel plays its own stream meanwhile.
    await manager.setPlaylistShown('q', false);
    expect(tsn.url, 'http://one/live/u/p/4.ts');
    await manager.setPlaylistShown('q', true);
    expect(ch('TSN 1').url, 'http://two/live/a/b/93.ts');
  });

  test('the channel that stays is off: its copies are listed again', () async {
    await manager.mergeCopies(ch('ESPN HD'), [ch('Sports Zone')]);
    expect(shown(), isNot(contains('Sports Zone')));
    await manager.setPlaylistShown('p', false);
    expect(shown(), contains('Sports Zone'));
    await manager.setPlaylistShown('p', true);
    expect(shown(), isNot(contains('Sports Zone')));
  });

  test('Hide lower-quality copies never hides the channel that stays',
      () async {
    await storage.setPlaylistEditsJson(
        'p', PlaylistEdits(hideLowerCopies: true).encode());
    manager.applyActiveViewer();
    expect(shown().where((n) => n.startsWith('ESPN')), ['ESPN FHD', 'ESPN 4K']);
    // The worse one stays, the better one is merged into it.
    await manager.mergeCopies(ch('ESPN HD'), [ch('ESPN FHD')]);
    expect(shown(), contains('ESPN HD'));
    expect(shown(), isNot(contains('ESPN FHD')));
  });

  test('Combine playlists: a merged copy\'s twins do not come back', () async {
    await storage.setMergePlaylists(true);
    manager.recomputeMerge();
    expect(shown(), isNot(contains('ESPN 4K')));
    await manager.mergeCopies(
        ch('TSN 1'), [ch('ESPN HD'), ch('ESPN FHD'), ch('ESPN SD')]);
    expect(shown(), ['TSN 1', 'Sports Zone', 'CNN HD']);
    // The lower playlist's own merge keeps its channel.
    await manager.separateCopies(ch('TSN 1'));
    await manager.mergeCopies(ch('ESPN 4K'), [ch('Sports Zone')]);
    expect(shown(), contains('ESPN 4K'));
  });

  test('a source tried by hand gives its quality to itself', () async {
    final into = ch('ESPN HD');
    await manager.mergeCopies(into, [ch('ESPN FHD'), ch('Sports Zone')]);
    // As the players play a picked source: the channel with its address.
    final tried =
        into.copyWith(url: 'http://two/live/a/b/92.ts', streamPlaylistId: 'q');
    await manager.recordMeasured(tried, _played(2160));
    await manager.recordMeasured(into, _played(720));
    expect(manager.measuredOf(ch('Sports Zone'))?.height, 2160);
    expect(manager.measuredOf(into)?.height, 720);
    // The best measured copy is the first backup.
    expect(sources(into)[1], 'http://two/live/a/b/92.ts');

    await manager.setMainSource(into, 'q::b2');
    expect(manager.measuredOf(into)?.height, 2160, reason: 'what plays for it');
    expect(manager.measuredOf(into.ownStream)?.height, 720);
    // On a backup server of the main one's account: still that copy.
    await manager.recordMeasured(
        into.copyWith(url: 'http://backup/live/a/b/92.ts'), _played(1080));
    expect(manager.measuredOf(ch('Sports Zone'))?.height, 1080);
    expect(manager.measuredOf(into.ownStream)?.height, 720);
    // Multiview's lighter copy: its own 720p counts.
    expect([
      for (final (c, p) in manager.measuredCopiesOf(into))
        if (p != null) (c.url, p.height)
    ], [
      ('http://one/live/u/p/1.ts', 720)
    ]);
  });

  test('a merge merged into another one, and a copy taken over', () async {
    await manager.mergeCopies(ch('ESPN HD'), [ch('ESPN SD')]);
    await manager.mergeCopies(ch('TSN 1'), [ch('CNN HD')]);
    await manager.setMainSource(ch('ESPN HD'), 'p::espnsd');
    // ESPN HD (with its copy) into ESPN 4K, and TSN 1's only copy too.
    expect(
        await manager.mergeCopies(ch('ESPN 4K'), [ch('ESPN HD'), ch('CNN HD')]),
        3);
    expect(manager.mergedIdsOf(ch('ESPN 4K')),
        ['p::espnhd', 'q::b3', 'p::espnsd']);
    expect(manager.mergedIdsOf(ch('ESPN HD')), isEmpty);
    expect(manager.mainIdOf(ch('ESPN HD')), isNull);
    expect(manager.mergedIdsOf(ch('TSN 1')), isEmpty);
    expect(shown(), ['ESPN FHD', 'TSN 1', 'ESPN 4K', 'Sports Zone']);
    // The main one unticked: the channel's own stream again.
    await manager.setMainSource(ch('ESPN 4K'), 'p::espnhd');
    await manager.mergeCopies(ch('ESPN 4K'), [ch('CNN HD')]);
    expect(ch('ESPN 4K').url, 'http://two/live/a/b/91.ts');
    expect(shown(), contains('ESPN HD'));
  });

  test('a favourite merged away gives its star to the channel', () async {
    await manager.setLiveFavorites([ch('ESPN FHD')], true);
    await manager.mergeCopies(ch('ESPN HD'), [ch('ESPN FHD')]);
    expect(manager.isChannelFavorited('p::espnhd'), isTrue);
    expect([for (final c in manager.orderedFavoriteLiveChannels()) c.name],
        ['ESPN HD']);
    expect([for (final c in manager.favoriteLiveChannels) c.name], ['ESPN HD']);
    // A star given on a hidden copy's group brings no copy back either.
    await manager.setGroupFavorited('p', 'US SPORTS', true);
    expect([for (final c in manager.orderedFavoriteLiveChannels()) c.name],
        ['ESPN HD', 'ESPN SD']);
    await manager.separateCopies(ch('ESPN HD'));
    expect([for (final c in manager.favoriteLiveChannels) c.name],
        ['ESPN HD', 'ESPN FHD']);
  });

  test('an M3U that moves its lines: the merge follows its channels', () async {
    const rows = [
      (null, 'G', 'Alpha HD', 'http://one/live/u/p/11.ts'),
      (null, 'G', 'Alpha FHD', 'http://one/live/u/p/12.ts'),
      (null, 'G', 'Beta', 'http://one/live/u/p/13.ts'),
    ];
    await write('p', rows);
    await manager.loadPlaylist('p');
    await manager.mergeCopies(ch('Alpha HD'), [ch('Alpha FHD'), ch('Beta')]);
    await manager.setMainSource(ch('Alpha HD'), ch('Alpha FHD').id);
    expect(shown().take(1), ['Alpha HD']);

    await write('p', [
      (null, 'G', 'New one', 'http://one/live/u/p/10.ts'),
      ...rows,
    ]);
    await manager.loadPlaylist('p');
    expect(shown().take(2), ['New one', 'Alpha HD']);
    expect(shown(), isNot(contains('Beta')));
    expect(ch('Alpha HD').url, 'http://one/live/u/p/12.ts');
    expect(ch('New one').url, 'http://one/live/u/p/10.ts');
  });

  test('a new main one never changes what a player has open', () async {
    final playback = PlaybackService(storage, manager);
    addTearDown(playback.dispose);
    final into = ch('ESPN HD');
    playback.currentChannel = into;
    DesktopMiniPlayer.instance.channel.value = into;
    addTearDown(() => DesktopMiniPlayer.instance.channel.value = null);
    manager.streamChanging.add(DesktopMiniPlayer.instance.keepStream);
    await manager.setMainSource(into, 'p::espnfhd');
    expect(into.url, 'http://one/live/u/p/2.ts');
    expect(playback.currentChannel?.id, into.id);
    expect(playback.currentChannel?.url, 'http://one/live/u/p/1.ts');
    expect(DesktopMiniPlayer.instance.channel.value?.url,
        'http://one/live/u/p/1.ts');
  });

  // A big list is read after the last channel already plays.
  Future<void> noListsSaved() async {
    for (final f in temp.listSync().whereType<File>()) {
      final name = f.uri.pathSegments.last;
      // Not the open databases (numbers).
      if (!name.startsWith(RegExp('recently_played|[0-9]'))) await f.delete();
    }
  }

  test('a launch resumes the last channel on its main one', () async {
    final playback = PlaybackService(storage, manager);
    await playback.init();
    await playback.recordWatched(ch('ESPN HD'));
    await playback.recordWatched(ch('TSN 1'));
    // Picked while it is the last channel; nothing plays it again.
    await manager.setMainSource(ch('ESPN HD'), 'q::b2');
    await pumpEventQueue();
    Channel last(PlaybackService p) =>
        p.recentlyPlayed.firstWhere((c) => c.id == 'p::espnhd');
    expect(last(playback).url, 'http://two/live/a/b/92.ts');

    // Restarted: the history is read before any list is loaded.
    Future<(PlaylistManager, PlaybackService)> restart() async {
      await noListsSaved();
      final m = await open();
      await m.init();
      expect(m.resolveChannelLink((playlistId: 'p', rawId: 'espnhd')), isNull,
          reason: 'no list yet');
      final p = PlaybackService(storage, m);
      addTearDown(p.dispose);
      await p.init();
      return (m, p);
    }

    var (m, p) = await restart();
    expect((last(p).url, last(p).streamPlaylistId, last(p).name),
        ('http://two/live/a/b/92.ts', 'q', 'ESPN HD'));
    // The lists come in, one after the other: nothing changes under it.
    final early = last(p);
    await write('p', one);
    await write('q', two);
    await m.loadPlaylist('p');
    expect(identical(last(p), early), isTrue);
    await m.loadPlaylist('q');
    expect(identical(last(p), early), isTrue);
    expect(ch('TSN 1', m).url, 'http://one/live/u/p/4.ts');

    // Undone: its own stream, also at the next launch.
    await m.setMainSource(ch('ESPN HD', m), 'p::espnhd');
    await pumpEventQueue();
    expect(early.url, 'http://two/live/a/b/92.ts',
        reason: 'a player keeps what it has open');
    expect(last(p).url, 'http://one/live/u/p/1.ts');
    (m, p) = await restart();
    expect(last(p).url, 'http://one/live/u/p/1.ts');
    playback.dispose();
  });

  test('a saved main one that is no longer it does not play', () async {
    final playback = PlaybackService(storage, manager);
    addTearDown(playback.dispose);
    await playback.init();
    await manager.setMainSource(ch('ESPN HD'), 'q::b2');
    await playback.recordWatched(ch('ESPN HD'));
    // Undone on another device, then synced while this one was closed: the
    // history file still has the old one.
    final file = File('${temp.path}/recently_played.json');
    final saved = await file.readAsString();
    expect(saved, contains('two/live/a/b/92.ts'));
    await manager.setMainSource(ch('ESPN HD'), 'p::espnhd');
    await pumpEventQueue();
    await file.writeAsString(saved);
    await noListsSaved();
    final m = await open();
    await m.init();
    final p = PlaybackService(storage, m);
    addTearDown(p.dispose);
    await p.init();
    expect(p.recentlyPlayed.single.url, 'http://one/live/u/p/1.ts');
  });

  test('another profile\'s main ones never write into its history', () async {
    final playback = PlaybackService(storage, manager);
    addTearDown(playback.dispose);
    await playback.init();
    await playback.recordWatched(ch('ESPN HD'));
    // A profile switch: the viewer changes, its main copies come, and only
    // then is its history read.
    await storage.setActiveViewerId('kim');
    await manager.setMainSource(ch('ESPN HD'), 'q::b2');
    await pumpEventQueue();
    expect(
        File('${temp.path}/recently_played_vp_kim.json').existsSync(), isFalse);
  });

  test('the layer keeps merges through JSON, bad ones left out', () {
    final e = PlaylistEdits.fromJson({
      'merged': {
        'a': ['p::b', 'nope', 3],
        'x': 'y',
        'full': [for (var i = 0; i < 50; i++) 'p::$i'],
      },
      'mains': {'a': 'p::b', 'c': 'nope', 'd': 4},
    });
    expect(e.isEmpty, isFalse);
    expect(e.merged['a'], ['p::b']);
    expect(e.merged.keys, ['a', 'full']);
    expect(e.merged['full'], hasLength(PlaylistEdits.maxMerged));
    expect(e.mains, {'a': 'p::b'});
    final again = PlaylistEdits.fromJson(e.toJson());
    expect(
        (again.merged, again.mains).toString(), (e.merged, e.mains).toString());
    expect(e.namedChannels, contains('p::b'));
  });
}
