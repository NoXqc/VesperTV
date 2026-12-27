// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/playlist_profile.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/playlist_edits.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/playlist_session.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/user_groups.dart';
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

  @override
  Future<void> deleteCacheFile(String name) async {
    final f = File('${dir.path}/$name.json');
    if (await f.exists()) await f.delete();
  }
}

/// Written, but nothing in it: as good as never written.
bool _empty(Object? v) =>
    v == '{}' ||
    v == '{"groups":[],"moves":{},"order":{}}' ||
    v is List && v.isEmpty;

/// Organize like another playlist, end to end on two real M3U playlists: A
/// the way the viewer set it up, B as a provider writes it.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late PlaylistManager manager;
  late _DirStorage storage;
  late SharedPreferences prefs;
  late PlaylistSession a, b;

  var n = 0;
  List<String> line(String group, String name, {String? id, String? url}) => [
        '#EXTINF:-1 ${id == null ? '' : 'tvg-id="$id" '}'
            'group-title="$group",$name',
        url ?? 'http://x/${n++}.ts',
      ];

  Future<void> add(String id, List<List<String>> rows) async {
    final file = File('${storage.dir.path}/$id.m3u');
    await file
        .writeAsString(['#EXTM3U', for (final r in rows) ...r, ''].join('\n'));
    await manager.addPlaylist(PlaylistProfile(
      id: id,
      name: 'Playlist $id',
      mode: 'm3u',
      m3uUrl: Uri.file(file.path).toString(),
      sortOrder: id == 'a' ? 0 : 1,
      createdAt: DateTime(2026),
    ));
    await manager.loadPlaylist(id);
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final temp = await Directory.systemTemp.createTemp('vesper_like_');
    PlaylistManagerLike.debugUndoDir = temp;
    addTearDown(() => temp.delete(recursive: true));
    storage = _DirStorage(temp);
    await storage.init();
    prefs = await SharedPreferences.getInstance();
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final catalog = CatalogDatabase(databasePath: '${temp.path}/catalog.db');
    addTearDown(catalog.close);
    manager = PlaylistManager(storage, catalog);
    n = 0;
    await add('a', [
      line('Canada Sports', 'TSN 1', id: 'a-tsn1'),
      line('Canada Sports', 'TSN 2', id: 'a-tsn2'),
      line('Canada Sports', 'RDS', id: 'a-rds'),
      line('News', 'CNN', id: 'a-cnn'),
      line('News', 'BBC News', id: 'a-bbc'),
      line('Docs', 'Discovery', id: 'a-disc'),
      line('Shopping', 'Shop TV', id: 'a-shop'),
      line('Action', 'Heat (1995)', url: 'http://x/movie/u/p/1.mkv'),
      line('Kids', 'Shrek (2001)', url: 'http://x/movie/u/p/2.mkv'),
    ]);
    await add('b', [
      line('UK| MIX', 'UK: BBC NEWS HD', id: 'b-bbc'),
      line('UK| MIX', 'UK: DAVE', id: 'b-dave'),
      line('UK| MIX', 'UK: QUEST', id: 'b-quest'),
      line('UK| MIX', 'UK: BLAZE', id: 'b-blaze'),
      line('UK| MIX', 'UK: DISCOVERY CHANNEL', id: 'b-disc'),
      line('CA| SPORTS', 'CA: TSN 1 FHD', id: 'b-tsn1'),
      line('CA| SPORTS', 'CA: TSN 1 SD', id: 'b-tsn1sd'),
      line('CA| SPORTS', 'CA: TSN 2 FHD', id: 'b-tsn2'),
      line('CA| SPORTS', 'CA: FISHING', id: 'b-fish'),
      line('CA| SPORTS', 'CA: RDS HD', id: 'b-rds'),
      line('US| NEWS', 'US: CNN HD', id: 'b-cnn'),
      line('US| NEWS', 'US: LOCAL 5', id: 'b-loc'),
      line('US| SHOPPING', 'US: SHOP TV', id: 'b-shop'),
      line('EN - KIDS', 'Shrek (2001)', url: 'http://y/movie/u/p/9.mkv'),
      line('EN - ACTION', 'Heat (1995)', url: 'http://y/movie/u/p/8.mkv'),
      line('AR - FILM', 'Film (2001)', url: 'http://y/movie/u/p/7.mkv'),
    ]);
    a = manager.editorSession('a')!;
    b = manager.editorSession('b')!;
    // A's own set-up: RDS first and renamed, TSN 2 hidden, Shopping hidden.
    await manager.setChannelOrder(
        'a', 'Canada Sports', ['a::a-rds', 'a::a-tsn1', 'a::a-tsn2']);
    await a.saveEdits(
        PlaylistEdits(names: {'a-rds': 'RDS Sports'}, numbers: {'a-rds': 33}));
    await a.toggleChannelHidden('a-tsn2');
    await a.setGroupHidden('Shopping', true);
    await a.setGroupColor('Canada Sports', 'red');
    await a
        .setTvGroupLayout(order: ['News', 'Canada Sports', 'Docs', 'Shopping']);
  });

  List<String> names(String group) => [
        for (final c in manager.visibleChannels(
            playlistId: 'b', groupTitle: group, category: 'tv'))
          c.name
      ];
  List<String> groups({bool hidden = false}) => [
        for (final g in b.tvGroups)
          if (g.isHidden == hidden) g.title
      ];

  /// Everything saved, minus the identities kept beside it (they only grow).
  Map<String, Object?> saved() => {
        for (final k in prefs.getKeys())
          if (!k.contains('saved_l') && !k.contains('live_gen'))
            if (prefs.get(k) case final v when !_empty(v)) k: v
      };

  test('B takes A\'s groups, names, order and hides; undo puts it back',
      () async {
    final before = saved();
    final preview = await manager.previewLike('a', 'b');
    final live = preview.livePlan(true)!;
    expect((live.found, live.wanted), (5, 5));
    expect(preview.moviePlan(true)!.found, 2);
    expect(saved(), before, reason: 'a preview saves nothing');

    await manager.applyLike(preview, hideRest: true);
    expect(groups(), ['News', 'Canada Sports', 'Docs']);
    expect(names('News'), ['CNN', 'BBC News']);
    expect(names('Canada Sports'), ['RDS Sports', 'TSN 1']);
    expect(names('Docs'), ['Discovery']);
    expect(b.edits.numbers, {'b-rds': 33});
    expect(b.groupColors['Canada Sports'], 'red');
    // Everything B shows now is A's.
    expect(
        [
          for (final c
              in manager.visibleChannels(playlistId: 'b', category: 'tv'))
            c.rawId
        ]..sort(),
        ['b-bbc', 'b-cnn', 'b-disc', 'b-rds', 'b-tsn1']);
    expect(b.edits.fallbacks['b-tsn1'], ['b::b-tsn1sd']);
    // Counts and the groups column agree.
    expect(manager.liveGroupCount('b', 'Docs'), 1);
    expect(manager.liveGroupCount('b', 'News'), 2);

    final movies = [
      for (final g in b.vodGroups)
        if (!g.isHidden) g.shownTitle
    ];
    expect(movies, ['Action', 'Kids']);

    // The same again changes nothing, and still says what it hides.
    final once = saved();
    final second = await manager.previewLike('a', 'b');
    expect(second.livePlan(true)!.hidden, live.hidden);
    expect(second.moviePlan(true)!.hidden, preview.moviePlan(true)!.hidden);
    expect(second.livePlan(true)!.leftGroups, live.leftGroups);
    await manager.applyLike(second, hideRest: true);
    expect(saved(), once);

    // Run again the other way: what the first run hid is back, as if this
    // were the first.
    await manager.applyLike(await manager.previewLike('a', 'b'),
        hideRest: false);
    expect(b.edits.hidden, {'b-tsn2'}); // hidden on A too
    expect(groups(), contains('UK| MIX'));

    // One undo goes back to before all of it.
    expect((await manager.likeUndoOf('b'))!.model, 'Playlist a');
    expect(await manager.undoLike('b'), isTrue);
    expect(saved(), before);
    expect(await manager.likeUndoOf('b'), isNull);
    expect(await manager.undoLike('b'), isFalse);
  });

  test('changed by hand after a run: the next run keeps that', () async {
    await manager.applyLike(await manager.previewLike('a', 'b'),
        hideRest: true);
    await b.toggleChannelHidden('b-cnn');
    await b.setGroupFavorited('Docs', true);
    final mine = saved();
    await manager.applyLike(await manager.previewLike('a', 'b'),
        hideRest: false);
    expect(await manager.undoLike('b'), isTrue);
    expect(saved(), mine);
  });

  test('undo after one run: exactly as before, own changes too', () async {
    // B had its own renames, hides, order and a placement.
    await b.saveEdits(PlaylistEdits(
        names: {'b-dave': 'Dave'},
        groupNames: {'US| NEWS': 'America'},
        hidden: {'b-quest'}));
    await manager.placeChannels([
      for (final c in b.allLiveChannels)
        if (c.rawId == 'b-loc') c
    ], const GroupRef.provider('b', 'UK| MIX'), copy: false);
    await b.setGroupHidden('CA| SPORTS', true);
    await b.setGroupFavorited('America', true);
    final before = saved();
    final lists = {for (final g in b.tvGroups) g.title: names(g.title)};

    await manager.applyLike(await manager.previewLike('a', 'b'),
        hideRest: true);
    expect(groups(), ['News', 'Canada Sports', 'Docs']);
    expect(names('Canada Sports'), ['RDS Sports', 'TSN 1']);
    expect(b.favoritedGroups, {'News'});

    expect(await manager.undoLike('b'), isTrue);
    expect(saved(), before);
    expect({for (final g in b.tvGroups) g.title: names(g.title)}, lists);
  });

  test('without hiding: A\'s first, the rest after it', () async {
    await manager.applyLike(await manager.previewLike('a', 'b'),
        hideRest: false);
    expect(groups().take(3), ['News', 'Canada Sports', 'Docs']);
    expect(groups(), contains('UK| MIX'));
    expect(groups(hidden: true), ['Shopping']);
    // The other copy right after its channel, then what A doesn't have.
    // TSN 2 is hidden on A.
    expect(names('Canada Sports'),
        ['RDS Sports', 'TSN 1', 'CA: TSN 1 SD', 'CA: FISHING']);
    expect(names('UK| MIX'), ['UK: DAVE', 'UK: QUEST', 'UK: BLAZE']);
    expect(names('News'), ['CNN', 'BBC News', 'US: LOCAL 5']);
  });

  test('own groups: B\'s channel joins A\'s; stars are never hidden', () async {
    await manager.createUserGroup('Mine');
    await manager.moveChannelToGroup(
        a.allLiveChannels.firstWhere((c) => c.rawId == 'a-cnn'), 'Mine');
    final fish = b.allLiveChannels.firstWhere((c) => c.rawId == 'b-fish');
    await manager.toggleFavorite(fish);
    await manager.applyLike(await manager.previewLike('a', 'b'),
        hideRest: true);
    expect([
      for (final c
          in manager.visibleChannels(groupTitle: 'Mine', category: 'tv'))
        c.id
    ], [
      'a::a-cnn',
      'b::b-cnn'
    ]);
    expect(names('Canada Sports'), ['RDS Sports', 'TSN 1', 'CA: FISHING']);
    expect(await manager.undoLike('b'), isTrue);
    expect([
      for (final c
          in manager.visibleChannels(groupTitle: 'Mine', category: 'tv'))
        c.id
    ], [
      'a::a-cnn'
    ]);
  });

  test('locks: A\'s lock comes along, B\'s locked groups are left alone',
      () async {
    await a.setGroupLocked('Docs', true);
    await b.setGroupLocked('US| NEWS', true);
    final preview = await manager.previewLike('a', 'b');
    // What A locked isn't named; what B locked wasn't looked at.
    expect(preview.livePlan(true)!.missing.map((m) => m.name), ['CNN']);
    expect(preview.livePlan(true)!.loose, isEmpty);
    await manager.applyLike(preview, hideRest: true);
    expect(b.hasGroupLock('Docs'), isTrue);
    expect(b.hasGroupLock('US| NEWS'), isTrue);
    expect(b.edits.groupNames.containsKey('US| NEWS'), isFalse);
    expect(names('Docs'), isEmpty);
    await manager.undoLike('b');
    expect(b.hasGroupLock('Docs'), isTrue, reason: 'undo never opens a lock');
  });

  test('listed twice on A: a copy on B; a second run and undo take it along',
      () async {
    await add('c', [
      line('Sports', 'TSN 1', id: 'c1'),
      line('Sports', 'RDS', id: 'c2'),
      line('Canada', 'TSN 1', id: 'c3'),
      line('Canada', 'CTV', id: 'c4'),
    ]);
    await add('d', [
      line('CA| SPORTS', 'CA: TSN 1 HD', id: 'd1'),
      line('CA| SPORTS', 'CA: RDS HD', id: 'd2'),
      line('CA| GENERAL', 'CA: CTV HD', id: 'd4'),
    ]);
    List<String> of(String group) => [
          for (final c in manager.visibleChannels(
              playlistId: 'd', groupTitle: group, category: 'tv'))
            c.name
        ];
    final before = saved();
    for (var run = 0; run < 2; run++) {
      await manager.applyLike(await manager.previewLike('c', 'd'),
          hideRest: true);
      expect(of('Sports'), ['TSN 1', 'RDS'], reason: 'run $run');
      expect(of('Canada'), ['TSN 1', 'CTV'], reason: 'run $run');
    }
    expect(await manager.undoLike('d'), isTrue);
    expect(saved(), before);

    // The other way round: it moves away and is listed at home once more.
    await add('e', [
      line('Canada', 'TSN 1', id: 'e3'),
      line('Canada', 'CTV', id: 'e4'),
      line('Sports', 'RDS', id: 'e2'),
      line('Sports', 'TSN 1', id: 'e1'),
    ]);
    await manager.applyLike(await manager.previewLike('e', 'd'),
        hideRest: true);
    expect(of('Canada'), ['TSN 1', 'CTV']);
    expect(of('Sports'), ['RDS', 'TSN 1']);
  });

  test('a group\'s name without decoration means all its copies', () async {
    await add('c', [line('Sports', 'TSN 1', id: 'c1')]);
    await add('d', [
      line('UK| SPORT ᴴᴰ ⱽᴵᴾ', 'UK: SKY 1', id: 'd1'),
      line('UK| SPORT ᴿᴬᵂ ⁶⁰ᶠᵖˢ', 'UK: SKY 2', id: 'd2'),
      line('UK| SPORT EVENTS', 'UK: SKY 3', id: 'd3'),
    ]);
    final lists = manager
        .likeGroupLists(await manager.previewLike('c', 'd', suggest: true));
    expect(lists['here_groups'], ['UK| SPORT (2)', 'UK| SPORT EVENTS (1)']);
    Map<String, List<String>> said(String here) => manager
        .readLikeHints('c', 'd', groups: {
          'Sports': [here]
        })
        .hints
        .groups;
    expect(said('UK| SPORT'), {
      'Sports': ['UK| SPORT ᴴᴰ ⱽᴵᴾ', 'UK| SPORT ᴿᴬᵂ ⁶⁰ᶠᵖˢ']
    });
    expect(said('UK| SPORT ᴴᴰ ⱽᴵᴾ'), {
      'Sports': ['UK| SPORT ᴴᴰ ⱽᴵᴾ']
    });
  });

  test('what somebody said is kept, and counts again', () async {
    final said = manager.readLikeHints('a', 'b', groups: {
      'docs': ['UK| MIX'],
      'Nope': ['UK| MIX'],
    }, movies: {
      'Kids': ['AR - FILM'],
    }, pairs: {
      'a-disc': 'b-dave',
    });
    expect(said.unknown, ['Nope']);
    expect(said.hints.groups, {
      'Docs': ['UK| MIX']
    });
    await manager.rememberLike('a', 'b', said.hints);

    var preview = await manager.previewLike('a', 'b');
    expect(preview.livePlan(true)!.pairs['a-disc'], 'b-dave');
    expect(preview.livePlan(false)!.groupNames['UK| MIX'], 'Docs');
    expect(preview.moviePlan(true)!.names['AR - FILM'], 'Kids');

    // More later adds to it, and changes what it says again.
    await manager.rememberLike(
        'a',
        'b',
        manager.readLikeHints('a', 'b', movies: {
          'Kids': ['EN - KIDS'],
        }).hints);
    final all = await manager.likeHints('a', 'b');
    expect(all.pairs.keys, ['a-disc']);
    expect(all.movies, {'EN - KIDS': 'Kids'});

    // An update gave that line another channel: the pair is ignored.
    await manager.rememberLike(
        'a',
        'b',
        const LikeHints(
            pairs: {'a-disc': (to: 'b-dave', like: 'X', here: 'Y')}));
    preview = await manager.previewLike('a', 'b');
    expect(preview.livePlan(true)!.pairs['a-disc'], 'b-disc');

    // The same channel of B given to another one: the last word counts.
    await manager.rememberLike('a', 'b',
        manager.readLikeHints('a', 'b', pairs: {'a-cnn': 'b-dave'}).hints);
    expect((await manager.likeHints('a', 'b')).pairs.keys, ['a-cnn']);

    await manager.forgetLike('a', 'b');
    expect((await manager.likeHints('a', 'b')).isEmpty, isTrue);
  });

  test('movies: the same titles inside say which category it is', () async {
    await add('c', [
      for (var i = 0; i < 6; i++)
        line('Cinema', 'Film $i', id: 'm$i', url: 'http://x/movie/u/p/3$i.mkv'),
      line('Old', 'Classic', id: 'm9', url: 'http://x/movie/u/p/39.mkv'),
    ]);
    await add('d', [
      line('Old', 'Another', id: 'z9', url: 'http://y/movie/u/p/49.mkv'),
      for (var i = 0; i < 6; i++)
        line('VOD 77', 'EN | Film $i',
            id: 'm$i', url: 'http://y/movie/u/p/4$i.mkv'),
    ]);
    final plan =
        (await manager.previewLike('c', 'd', live: false)).moviePlan(true)!;
    expect(plan.names, {'VOD 77': 'Cinema', 'Old': 'Old'});
    expect(plan.order, ['VOD 77', 'Old']);
  });

  test('refused: the same playlist, one turned off, a Kids profile', () async {
    Future<LikeProblem?> why(String x, String y) async {
      try {
        await manager.previewLike(x, y);
        return null;
      } on LikeException catch (e) {
        return e.problem;
      }
    }

    expect(await why('b', 'b'), LikeProblem.off);
    await manager.setPlaylistShown('a', false);
    expect(await why('a', 'b'), LikeProblem.off);
    expect(manager.likeModels('b'), isEmpty);
    await manager.setPlaylistShown('a', true);
    expect(manager.likeModels('b').map((p) => p.id), ['a']);
    expect(await why('a', 'b'), isNull);
  });

  test('a group renamed on the TV that only holds moved channels', () async {
    await manager.applyLike(await manager.previewLike('a', 'b'),
        hideRest: true);
    expect(await manager.renameLiveGroup('b', 'Docs', 'Documentaries'),
        'Documentaries');
    expect(groups(), ['News', 'Canada Sports', 'Documentaries']);
    expect(names('Documentaries'), ['Discovery']);
  });
}
