// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/playlist_profile.dart';
import 'package:nox_iptv/models/xtream_series.dart';
import 'package:nox_iptv/screens/settings/playlist_like_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_editor_server.dart';
import 'package:nox_iptv/services/playlist_edits.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/playlist_session.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/vesper_ai/vesper_tools.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _RealHttp extends HttpOverrides {}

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

/// The TV side of an AI-app request: answers the confirm, records it.
class _Host implements VesperHost {
  bool answer = true;
  final questions = <String>[];
  @override
  Future<bool> confirm(String question, Map<String, Object?> args) async {
    var s = question;
    args.forEach((k, v) => s = s.replaceAll('{$k}', '$v'));
    questions.add(s);
    return answer;
  }

  @override
  Future<void> playChannel(Channel channel) async {}
  @override
  Future<void> openSeries(XtreamSeries series) async {}
  @override
  Future<bool> openSection(String section, {String? query}) async => true;
  @override
  void showMessage(String text) {}
}

/// The ways into Organize like another playlist: the settings page, the
/// playlist editor's routes and an AI app.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late PlaylistManager manager;
  late _DirStorage storage;
  late AppPreferences prefs;
  late PlaylistSession b;

  Future<void> add(String id, String name, List<(String, String, String)> rows,
      Directory temp) async {
    final file = File('${temp.path}/$id.m3u');
    await file.writeAsString([
      '#EXTM3U',
      for (final (i, r) in rows.indexed) ...[
        '#EXTINF:-1 tvg-id="${r.$1}" group-title="${r.$2}",${r.$3}',
        'http://$id/${i + 1}.ts',
      ],
      '',
    ].join('\n'));
    await manager.addPlaylist(PlaylistProfile(
      id: id,
      name: name,
      mode: 'm3u',
      m3uUrl: Uri.file(file.path).toString(),
      sortOrder: id == 'a' ? 0 : 1,
      createdAt: DateTime(2026),
    ));
    await manager.loadPlaylist(id);
  }

  Future<void> build() async {
    SharedPreferences.setMockInitialValues({});
    final temp = await Directory.systemTemp.createTemp('vesper_like_ui_');
    PlaylistManagerLike.debugUndoDir = temp;
    storage = _DirStorage(temp);
    await storage.init();
    prefs = AppPreferences(storage);
    await prefs.init();
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final catalog = CatalogDatabase(databasePath: '${temp.path}/catalog.db');
    addTearDown(() async {
      await catalog.close();
      await temp.delete(recursive: true);
    });
    manager = PlaylistManager(storage, catalog);
    await add(
        'a',
        'Tidy',
        [
          ('a1', 'Sports', 'TSN 1'),
          ('a2', 'Sports', 'RDS'),
          ('a3', 'Sports', 'The Moose Channel'),
          ('a4', 'News', 'CNN'),
          ('a5', 'News', 'Fox News'),
          ('a6', 'Local', 'Local 5'),
        ],
        temp);
    await add(
        'b',
        'Messy',
        [
          ('b4', 'US| NEWS', 'US: CNN HD'),
          ('b7', 'US| NEWS', 'US: FOX NEWS FHD'),
          ('b5', 'US| NEWS', 'US: LOCAL 5'),
          ('b1', 'CA| SPORTS', 'CA: TSN 1 FHD'),
          ('b2', 'CA| SPORTS', 'CA: RDS HD'),
          ('b6', 'CA| OTHER', 'CA: ORIGNAL'),
        ],
        temp);
    b = manager.editorSession('b')!;
  }

  List<String> shown(String group) => [
        for (final c in manager.visibleChannels(
            playlistId: 'b', groupTitle: group, category: 'tv'))
          c.name
      ];
  List<String> groups() => [
        for (final g in b.tvGroups)
          if (!g.isHidden) g.title
      ];

  group('editor routes', () {
    late PlaylistEditorServer server;
    late PlaybackService playback;
    late HttpClient client;

    setUp(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMessageHandler(
        'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
        (_) async => const StandardMessageCodec().encodeMessage([null]),
      );
      await build();
      PlaylistEditorServer.clearGroupUndo();
      playback = PlaybackService(storage, manager);
      server = PlaylistEditorServer(manager, playback, storage);
      await server.start();
      client = HttpOverrides.runWithHttpOverrides(HttpClient.new, _RealHttp());
    });
    tearDown(() async {
      client.close(force: true);
      await server.stop();
      server.dispose();
      playback.dispose();
      manager.dispose();
    });

    Future<Map> request(String path, [Object? body]) async {
      final req = await client.openUrl(body == null ? 'GET' : 'POST',
          Uri.parse(server.address!).resolve(path));
      req.headers.set('x-editor-code', server.code);
      if (body != null) {
        req.headers.contentType = ContentType.json;
        req.write(jsonEncode(body));
      }
      final res = await req.close();
      expect(res.statusCode, 200);
      return jsonDecode(await utf8.decoder.bind(res).join()) as Map;
    }

    test('preview saves nothing, a picked pair counts, undo puts it back',
        () async {
      final first = await request('/api/like?pl=b');
      expect(first['models'], [
        {'id': 'a', 'name': 'Tidy'}
      ]);
      expect(first['undo'], isNull);

      final plan = await request('/api/like/preview?pl=b', {'model': 'a'});
      final live = (plan['clean'] as Map)['live'] as Map;
      expect((live['found'], live['of']), (5, 6));
      expect(live['not_found'], [
        {'id': 'a3', 'name': 'The Moose Channel', 'group': 'Sports'}
      ]);
      expect(groups(), ['US| NEWS', 'CA| SPORTS', 'CA| OTHER']);

      expect(
          await request('/api/like?pl=b', {
            'model': 'a',
            'hideRest': true,
            'pairs': {'a3': 'b6'},
          }),
          {'ok': true});
      expect(groups(), ['Sports', 'News', 'Local']);
      expect(shown('Sports'), ['TSN 1', 'RDS', 'The Moose Channel']);
      expect(shown('News'), ['CNN', 'Fox News']);
      expect(server.lastChange, 'Messy');
      expect(
          ((await request('/api/like?pl=b'))['undo'] as Map)['model'], 'Tidy');

      expect(await request('/api/like/undo?pl=b', {}), {'ok': true});
      expect(groups(), ['US| NEWS', 'CA| SPORTS', 'CA| OTHER']);
      expect(shown('CA| OTHER'), ['CA: ORIGNAL']);
    });

    test('a refusal says why', () async {
      await manager.setPlaylistShown('a', false);
      expect((await request('/api/like/preview?pl=b', {'model': 'a'}))['error'],
          contains('Turn on both playlists'));
    });

    test('renaming a group later takes its moved channels along', () async {
      await request('/api/like?pl=b', {
        'model': 'a',
        'hideRest': true,
        'pairs': {'a3': 'b6'},
      });
      expect(shown('Sports'), hasLength(3));
      final g = await request('/api/groups?pl=b');
      expect([for (final o in g['order'] as List) (o as Map)['d']].take(3),
          ['Sports', 'News', 'Local']);
      await request('/api/groups?pl=b', {
        'names': {
          for (final x in (g['groups'] as List).cast<Map>())
            if (x['d'] != x['t'])
              x['t']: x['d'] == 'Sports' ? 'Hockey' : x['d'],
        },
        'order': ['Hockey', 'News', 'Local'],
        'hidden': <String>[],
      });
      expect(shown('Hockey'), ['TSN 1', 'RDS', 'The Moose Channel']);
      expect(shown('Sports'), isEmpty);
      // The tab's own Undo too.
      await request('/api/groups/undo?pl=b', {});
      expect(shown('Sports'), ['TSN 1', 'RDS', 'The Moose Channel']);
    });

    test('a group of moved channels only is renamed too', () async {
      await request('/api/like?pl=b', {'model': 'a', 'hideRest': true});
      expect(shown('Local'), ['Local 5']);
      final g = await request('/api/groups?pl=b');
      final order = [for (final o in g['order'] as List) (o as Map)['d']];
      expect(order, contains('Local'));
      await request('/api/groups?pl=b', {
        'names': {
          for (final x in (g['groups'] as List).cast<Map>())
            if (x['d'] != x['t']) x['t']: x['d'],
        },
        'moved': {'Local': 'My town'},
        'order': [for (final d in order) d == 'Local' ? 'My town' : d],
        'hidden': <String>[],
      });
      expect(shown('My town'), hasLength(1));
      expect(groups(), isNot(contains('Local')));
      await request('/api/groups/undo?pl=b', {});
      expect(groups(), contains('Local'));
      expect(shown('Local'), hasLength(1));
    });
  });

  group('AI app', () {
    late VesperToolbox box;
    late _Host host;

    setUp(() async {
      await build();
      host = _Host();
      box = VesperToolbox(
        playlist: manager,
        playback: PlaybackService(storage, manager),
        epg: EpgService(storage),
        storage: storage,
        prefs: prefs,
        host: host,
      );
      addTearDown(manager.dispose);
    });

    Future<Map<String, Object?>> edit(Map<String, Object?> args) =>
        box.call('playlist_editor', args, caller: VesperCaller.remoteApp);

    test('one call: preview, the pair it found itself, one question, undo',
        () async {
      final args = {
        'action': 'organize_like',
        'playlist': 'messy',
        'like_playlist': 'Tidy',
      };
      final preview = await edit({...args, 'preview': true});
      final live = preview['live'] as Map;
      expect((live['found'], live['of']), (5, 6));
      final missing = ((live['not_found'] as List).single as Map)['id'];
      expect(missing, 'a3');
      expect(host.questions, isEmpty);
      expect(groups(), hasLength(3));

      final found = await edit({
        'action': 'find_channels',
        'query': 'orignal',
        'playlist': 'Messy',
      });
      final here = ((found['channels'] as List).single as Map)['id'];
      final pairs = [
        {'like': missing, 'here': here}
      ];
      final done = await edit({...args, 'pairs': pairs});
      expect(done['changed'], isTrue);
      expect((done['live'] as Map)['found'], 6);
      expect(host.questions, [
        'An AI app wants to organize your playlist Messy like Tidy.',
      ]);
      expect(groups(), ['Sports', 'News', 'Local']);
      expect(shown('Sports'), ['TSN 1', 'RDS', 'The Moose Channel']);

      final back = await edit({'action': 'undo_organize', 'playlist': 'Messy'});
      expect(back['changed'], isTrue);
      expect(host.questions.last,
          'An AI app wants to put your playlist Messy back as it was.');
      expect(groups(), ['US| NEWS', 'CA| SPORTS', 'CA| OTHER']);
    });

    test('what it might be comes with the id a pair needs', () async {
      await add('c', 'Neat', [('c1', 'Nature', 'The Old Moose Channel')],
          storage.dir);
      await add(
          'd',
          'Wild',
          [
            ('d1', 'US| ANIMALS', 'US: MOOSE CLASSICS'),
            ('d2', 'US| ANIMALS', 'US: PARROTS'),
          ],
          storage.dir);
      final args = {
        'action': 'organize_like',
        'playlist': 'Wild',
        'like_playlist': 'Neat',
      };
      final live = (await edit({...args, 'preview': true}))['live'] as Map;
      final lost = (live['not_found'] as List).single as Map;
      expect(lost['maybe'], {'d1': 'US: MOOSE CLASSICS'});
      final done = await edit({
        ...args,
        'pairs': [
          {'like': lost['id'], 'here': (lost['maybe'] as Map).keys.single}
        ],
      });
      expect((done['live'] as Map)['found'], 1);
      expect([
        for (final c in manager.visibleChannels(
            playlistId: 'd', groupTitle: 'Nature', category: 'tv'))
          c.name
      ], [
        'The Old Moose Channel'
      ]);
    });

    test('the AI reads the groups, says which are the same, and it is kept',
        () async {
      final args = {'playlist': 'Messy', 'like_playlist': 'Tidy'};
      final lists = await edit({'action': 'like_groups', ...args});
      expect(host.questions, isEmpty);
      final like = (lists['like_groups'] as List).cast<Map>();
      expect([for (final g in like) g['group']], ['Sports', 'News', 'Local']);
      expect(like.first, {
        'group': 'Sports',
        'found': '2 of 3',
        'found_in': ['CA| SPORTS (2)'],
        'not_found': ['The Moose Channel'],
      });
      expect(lists['here_groups'],
          ['US| NEWS (3)', 'CA| SPORTS (2)', 'CA| OTHER (1)']);

      final preview = await edit({
        'action': 'organize_like',
        ...args,
        'preview': true,
        'groups': [
          {
            'like': 'Sports',
            'here': ['CA| OTHER']
          },
          {'like': 'Sprots', 'here': 'CA| OTHER'},
        ],
      });
      expect(preview['no_such_name'], ['Sprots']);
      // Said once: the settings page and the next call know it.
      expect((await manager.likeHints('a', 'b')).groups, {
        'Sports': ['CA| OTHER']
      });
      final done =
          await edit({'action': 'organize_like', ...args, 'hide_rest': false});
      expect(done['changed'], isTrue);
      expect(host.questions, hasLength(1));
      expect(b.edits.groupNames['CA| OTHER'], 'Sports');
    });

    test('no on the TV changes nothing; wrong pairs and names are refused',
        () async {
      host.answer = false;
      expect(
          (await edit({
            'action': 'organize_like',
            'playlist': 'Messy',
            'like_playlist': 'Tidy',
          }))['error'],
          'The viewer said no on the TV.');
      expect(groups(), hasLength(3));
      expect(await manager.likeUndoOf('b'), isNull);
      for (final bad in [
        {'like_playlist': 'Messy'},
        {'like_playlist': 'Nope'},
        {},
        {
          'like_playlist': 'Tidy',
          'pairs': [
            {'like': 'b::b5', 'here': 'b::b6'}
          ],
        },
        {
          'like_playlist': 'Tidy',
          'parts': ['radio'],
        },
      ]) {
        expect(
            (await edit({
              'action': 'organize_like',
              'playlist': 'Messy',
              'preview': true,
              ...bad,
            }))['error'],
            isNotNull,
            reason: '$bad');
      }
    });
  });

  group('settings page', () {
    Future<void> pump(WidgetTester tester) async {
      await tester.runAsync(build);
      addTearDown(() {
        manager.dispose();
        prefs.dispose();
      });
      // A TV box (1080p is 960x540).
      tester.view.physicalSize = const Size(960, 540);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MultiProvider(
        providers: [
          Provider<StorageService>.value(value: storage),
          ChangeNotifierProvider.value(value: prefs),
          ChangeNotifierProvider<PlaylistManager>.value(value: manager),
        ],
        child: const MaterialApp(home: PlaylistLikeScreen(playlistId: 'b')),
      ));
    }

    /// The comparing runs in an isolate: real time, then a frame.
    Future<void> until(WidgetTester tester, Finder what) async {
      for (var i = 0; i < 100; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 30)));
        await tester.pump(const Duration(milliseconds: 100));
        if (what.evaluate().isNotEmpty) return;
      }
      fail('$what never came');
    }

    bool focused(WidgetTester tester, Finder what) {
      final at = FocusManager.instance.primaryFocus?.context;
      return at != null &&
          find
              .descendant(
                  of: what,
                  matching: find.byElementPredicate((e) => e == at),
                  matchRoot: true)
              .evaluate()
              .isNotEmpty;
    }

    testWidgets(
        'one other playlist: compared at once; the remote reaches '
        'Organize, then Undo', (tester) async {
      await pump(tester);
      expect(find.text('Tidy'), findsOneWidget);
      await until(tester, find.text('5 of 6 channels found'));
      expect(find.text('Movies'), findsNothing);

      final go = find.ancestor(
          of: find.text('Organize Messy'),
          matching: find.byWidgetPredicate((w) => w is FilledButton));
      for (var i = 0; i < 12; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        if (go.evaluate().isNotEmpty && focused(tester, go)) break;
      }
      expect(focused(tester, go), isTrue);
      final box = FocusManager.instance.primaryFocus!.rect;
      expect(box.top >= 0 && box.bottom <= 540, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await until(tester, find.text('Messy is organized like Tidy now.'));
      expect(groups(), ['Sports', 'News', 'Local']);

      final undo = find.widgetWithText(ListTile, 'Put Messy back as it was');
      await tester.pumpAndSettle();
      expect(focused(tester, undo), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await until(tester, find.text('Messy is back as it was.'));
      expect(groups(), ['US| NEWS', 'CA| SPORTS', 'CA| OTHER']);
      expect(undo, findsNothing);
      await tester.pumpAndSettle();
      expect(focused(tester, find.widgetWithText(ListTile, 'Tidy')), isTrue);
    });

    testWidgets('the lists open and the rest can stay', (tester) async {
      await pump(tester);
      await until(tester, find.text('5 of 6 channels found'));
      final list = find.byType(Scrollable).first;
      final missing = find.text('Not found in Messy (1)');
      await tester.scrollUntilVisible(missing, 80, scrollable: list);
      await tester.tap(missing);
      await tester.pumpAndSettle();
      expect(find.text('The Moose Channel'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();

      final hide = find.text('Hide what Tidy doesn\'t have');
      await tester.scrollUntilVisible(hide, -80, scrollable: list);
      await tester.tap(hide);
      await tester.pumpAndSettle();
      expect(find.text('It stays, after the rest'), findsOneWidget);
      final go = find.ancestor(
          of: find.text('Organize Messy'),
          matching: find.byWidgetPredicate((w) => w is FilledButton));
      await tester.scrollUntilVisible(go, 80, scrollable: list);
      await tester.tap(go);
      await until(tester, find.text('Messy is organized like Tidy now.'));
      expect(groups().take(2), ['Sports', 'News']);
      expect(groups(), contains('CA| OTHER'));
      expect(b.edits.hidden, isEmpty);
    });
  });

  test('the page can carry an unsaved copy of the edits', () {
    // Category names the page doesn't draw survive its save.
    final e = PlaylistEdits(vodGroupNames: {'X': 'Y'});
    expect(PlaylistEdits.fromJson(e.toJson()).vodGroupNames, {'X': 'Y'});
  });
}
