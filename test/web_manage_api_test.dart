// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

// Manage on the web, what a logged-in page can do (services/web_manage/
// web_manage_api.dart): a new address is tried before anything is saved, no
// password or link goes to the page, another profile's names and hides never
// touch the channels on screen, and nothing here switches a profile.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/playlist_profile.dart';
import 'package:nox_iptv/models/viewer_profile.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/cloud_sync.dart';
import 'package:nox_iptv/services/cloud_sync_service.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_edits.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/sync_device_choice.dart';
import 'package:nox_iptv/services/user_groups.dart';
import 'package:nox_iptv/services/viewer_profile_service.dart';
import 'package:nox_iptv/services/web_manage/web_manage_api.dart';
import 'package:nox_iptv/services/xtream_api_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _main = AppConstants.mainViewerId;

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

class _Sync extends CloudSyncService {
  _Sync(super.storage);
  final log = <String>[];
  final hidden = <String, Set<String>?>{
    'bed': {'vpkid'},
    'phone': null,
  };
  bool away = false;
  String? guest;
  bool answers = true;

  /// What the others wrote since the last sync.
  void Function()? comesIn;

  @override
  SyncStatus get status => SyncStatus.on;
  @override
  bool get isMothership => true;
  @override
  String? get ownSlot => 'here';
  @override
  SyncMothership? get mothership => const SyncMothership('here', 1);
  @override
  Future<String?> deviceName() async => 'Living room';
  @override
  bool canEdit(String slot) => true;
  @override
  bool isSharedHere(String viewerId) => viewerId == guest;
  @override
  SyncDeviceChoice choiceOf(String slot) =>
      SyncDeviceChoice(name: slot, profilesHidden: hidden[slot]);
  @override
  Future<void> setProfilesHiddenOn(String slot, Set<String> ids) async {
    log.add('hidden $slot ${ids.toList()..sort()}');
    hidden[slot] = ids;
  }

  @override
  Future<SyncDeviceSlots> devices() async {
    if (away) throw const SocketException('no');
    final at = DateTime(2026, 12, 28);
    return SyncDeviceSlots(6, [
      SyncDeviceSlot(id: 'bed', seen: at),
      SyncDeviceSlot(id: 'here', seen: at, you: true),
      SyncDeviceSlot(id: 'phone', seen: at),
    ]);
  }

  @override
  Future<void> freshenProfile(String viewerId) async => log.add('in $viewerId');
  @override
  Future<void> noteManaged(Iterable<String> slots) async =>
      log.add('note ${(slots.toList()..sort()).join(',')}');
  @override
  Future<bool> syncFresh() async {
    log.add('sync');
    if (answers) comesIn?.call();
    return answers;
  }
}

class _Manager extends PlaylistManager {
  _Manager(super.storage, super.db);
  final loads = <String>[];
  bool real = false;
  @override
  Future<void> loadPlaylistQuietly(String playlistId) async {
    loads.add(playlistId);
    if (real) await super.loadPlaylistQuietly(playlistId);
  }

  @override
  Future<void> warmAllCategories(String playlistId) async =>
      loads.add('all $playlistId');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory temp;
  late StorageService storage;
  late _Manager playlists;
  late ViewerProfileService viewers;
  late _Sync sync;
  late WebManageApi api;
  late List<String> tried, nudged;
  Object? refusal;
  PlaylistProfile? panel;
  var reads = true;

  setUp(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
            'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
            (_) async => const StandardMessageCodec().encodeMessage([null]));
    WebManageApi.tellAfter = const Duration(milliseconds: 5);
    SharedPreferences.setMockInitialValues({});
    temp = await Directory.systemTemp.createTemp('vesper_web_');
    storage = _DirStorage(temp);
    await storage.init();
    ViewerProfile profile(String id, String name, {bool kids = false}) =>
        ViewerProfile(
            id: id,
            name: name,
            colorIndex: 1,
            isRestricted: kids,
            createdAt: DateTime(2026));
    await storage.setViewerProfiles([
      ViewerProfile.main(),
      profile('vpsam', 'Sam'),
      profile('vpkid', 'Kid', kids: true),
    ]);
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final catalog = CatalogDatabase(databasePath: '${temp.path}/catalog.db');
    playlists = _Manager(storage, catalog);
    final playback = PlaybackService(storage, playlists);
    viewers = ViewerProfileService(storage, playlists, playback);
    addTearDown(() async {
      viewers.dispose();
      playback.dispose();
      playlists.dispose();
      await catalog.close();
      await temp.delete(recursive: true);
    });
    final file = File('${temp.path}/home.m3u');
    await file.writeAsString([
      '#EXTM3U',
      for (final (id, group, name) in [
        ('tsn1', 'SPORTS', 'TSN 1'),
        ('rds', 'SPORTS', 'RDS'),
        ('cnn', 'NEWS', 'CNN'),
        ('cp24', 'NEWS', 'CP24'),
        ('x1', 'XXX', 'Night 1'),
      ]) ...[
        '#EXTINF:-1 tvg-id="$id" group-title="$group",$name',
        'http://x.example/$id.ts',
      ],
      '',
    ].join('\n'));
    await playlists.addPlaylist(PlaylistProfile(
        id: 'home',
        name: 'Home',
        mode: 'm3u',
        m3uUrl: Uri.file(file.path).toString(),
        sortOrder: 0,
        createdAt: DateTime(2026)));
    await playlists.loadPlaylist('home');
    await playlists.addPlaylist(PlaylistProfile(
        id: 'panel',
        name: 'Panel',
        mode: 'xtream',
        xtreamServer: 'http://one.example:8080',
        xtreamUsername: 'anna',
        xtreamPassword: 'geheim',
        epgUrl:
            'http://one.example:8080/xmltv.php?username=anna&password=geheim',
        backupServers: ['http://two.example'],
        userAgentPreset: 'custom',
        userAgentCustom: 'Test/1',
        sortOrder: 1,
        createdAt: DateTime(2026)));
    await playlists.addPlaylist(PlaylistProfile(
        id: 'link',
        name: 'Link',
        mode: 'm3u',
        m3uUrl: 'http://lists.example/a.m3u?token=geheim',
        epgUrl: 'http://guides.example/g.xml?key=geheim',
        sortOrder: 2,
        createdAt: DateTime(2026)));
    sync = _Sync(storage);
    tried = [];
    nudged = [];
    refusal = null;
    panel = null;
    reads = true;
    api = WebManageApi(
        storage: storage,
        sync: sync,
        viewers: viewers,
        playlists: playlists,
        nudge: (slots) async => nudged.add((slots.toList()..sort()).join(',')),
        tryLogin: (p) async {
          tried.add('${p.xtreamServer} ${p.xtreamUsername} '
              '${p.xtreamPassword}');
          if (refusal case final e?) throw e;
        },
        tryLink: (p) async {
          tried.add('link ${p.m3uUrl}');
          if (refusal case final e?) throw e;
          return reads;
        },
        asXtream: (p) async => panel);
  });

  PlaylistProfile list(String id) =>
      playlists.profiles.firstWhere((p) => p.id == id);

  /// That profile opens on this TV.
  Future<void> open(String id) async {
    await storage.setActiveViewerId(id);
    playlists.applyActiveViewer();
  }

  /// The part that runs behind the answer.
  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 60));

  test('the overview: names and hosts, never a password or a link', () async {
    final o = await api.handle('overview', {});
    final all = jsonEncode(o);
    expect(all, isNot(contains('geheim')));
    expect(all, isNot(contains('a.m3u')));
    expect(o['ship'], 'Living room');
    expect(o['max'], 6);
    final devices = o['devices'] as List;
    expect([for (final d in devices) d['id']], ['here', 'bed', 'phone']);
    expect(devices[0]['you'], isTrue);
    expect(devices[1]['shown'], [_main, 'vpsam']);
    expect(devices[2]['editable'], isFalse, reason: 'not known yet');
    final lists = {for (final l in o['lists'] as List) l['id']: l as Map};
    expect(lists['panel'], {
      'id': 'panel',
      'name': 'Panel',
      'kind': 'xtream',
      'server': 'http://one.example:8080',
      'user': 'anna',
    });
    expect(lists['link']!['host'], 'lists.example');
    expect(lists['link']!['guide'], 'guides.example');
    expect((o['profiles'] as List).last['kids'], isTrue);
  });

  test('no list of devices and none known: it says so', () async {
    sync.away = true;
    expect(await api.handle('overview', {}), {'error': 'sync'});
    sync.away = false;
    await api.handle('overview', {});
    // Asked before: the last one it had.
    sync.away = true;
    expect((await api.handle('overview', {}))['devices'], hasLength(3));
    expect(await api.handle('nonsense', {}), {'error': 'unknown'});
  });

  group('who sees what', () {
    test('a profile on a device, a playlist for a profile', () async {
      final o = await api.handle('save', {
        'shown': [
          ['bed', 'vpkid', true],
          ['bed', _main, true],
        ],
        'uses': [
          ['vpkid', 'panel', false],
          ['vpsam', 'nope', true],
        ],
      });
      expect(o['refused'], isNull);
      expect(sync.log, ['hidden bed []']);
      expect(playlists.playlistViewers('panel'), {_main, 'vpsam'});
      final kid = (o['profiles'] as List).firstWhere((p) => p['id'] == 'vpkid');
      expect(kid['lists'], isNot(contains('panel')));
      await settle();
      expect(sync.log.skip(1), ['sync', 'note bed,phone', 'sync']);
      expect(nudged, ['bed,phone']);
      expect(viewers.active.id, _main);
    });

    test('no answer from the sync: the devices are told with the next save',
        () async {
      Future<void> save(bool on) => api.handle('save', {
            'uses': [
              ['vpsam', 'panel', on]
            ],
          });
      sync.answers = false;
      await save(false);
      await settle();
      expect(sync.log, ['sync'], reason: 'no note over an old copy');
      expect(nudged, isEmpty);
      sync.answers = true;
      await api.handle('save', {
        'shown': [
          ['bed', 'vpkid', true]
        ],
      });
      await settle();
      expect(nudged, ['bed,phone']);
    });

    test('the page opens with what a device said since the last sync',
        () async {
      Future<Object?> known() async {
        final o = await api.handle('overview', {});
        return (o['devices'] as List)
            .firstWhere((d) => d['id'] == 'phone')['known'];
      }

      expect(await known(), isFalse);
      sync.comesIn = () => sync.hidden['phone'] = {};
      expect(await known(), isTrue);
    });

    test('the sync\'s rules hold: last profile, in use, unknown device',
        () async {
      final o = await api.handle('save', {
        'shown': [
          ['bed', _main, false],
          ['bed', 'vpsam', false],
          ['here', _main, false],
          ['phone', _main, false],
          ['gone', _main, false],
        ],
      });
      final why = [for (final r in o['refused'] as List) r['why']];
      expect(why, unorderedEquals(['lastProfile', 'inUse', 'unknown']));
      expect(sync.hidden['bed'], hasLength(2));
    });

    test('a profile swapped for another on a device that has one', () async {
      sync.hidden['bed'] = {'vpkid', 'vpsam'};
      final o = await api.handle('save', {
        'shown': [
          ['bed', _main, false],
          ['bed', 'vpsam', true],
        ],
      });
      expect(o['refused'], isNull);
      expect(sync.hidden['bed'], {_main, 'vpkid'});
    });

    test('a profile from another home is left alone', () async {
      sync.guest = 'vpsam';
      final o = await api.handle('save', {
        'uses': [
          ['vpsam', 'panel', false]
        ],
      });
      expect((o['refused'] as List).single['why'], 'shared');
      expect(playlists.playlistViewers('panel'), contains('vpsam'));
    });

    test('broken requests change nothing', () async {
      for (final bad in [
        {'shown': 'x'},
        {
          'shown': [
            ['bed', 'vpkid'],
            [1, 2, 3],
            null
          ]
        },
      ]) {
        final o = await api.handle('save', bad);
        expect(o['refused'], isNull);
      }
      expect(sync.log, isEmpty);
    });
  });

  group('a playlist\'s login', () {
    test('a new address, the password kept: tried first, id and settings stay',
        () async {
      final o = await api.handle('editList', {
        'id': 'panel',
        'name': 'Panel',
        'server': 'new.example:80',
        'user': 'anna',
        'pass': '',
      });
      expect(o['error'], isNull);
      expect(jsonEncode(o), isNot(contains('geheim')));
      expect(tried, ['http://new.example:80 anna geheim']);
      final p = list('panel');
      expect(p.xtreamServer, 'http://new.example:80');
      expect(p.xtreamPassword, 'geheim');
      expect(p.epgUrl, contains('new.example'));
      expect(p.epgUrl, contains('username=anna'));
      expect(p.backupServers, ['http://two.example'],
          reason: 'the same account, moved');
      expect(p.userAgentCustom, 'Test/1');
      await settle();
      expect(playlists.loads, ['panel']);
      expect(sync.log, ['sync', 'note bed,phone', 'sync']);
    });

    test('an address that doesn\'t answer: nothing changed', () async {
      final before = jsonEncode(list('panel').toJson());
      for (final (e, why) in <(Object, String)>[
        (TimeoutException('x'), 'noAnswer'),
        (const SocketException('x'), 'noAnswer'),
        (const XtreamHttpError(403, 'no'), 'login'),
        (const XtreamHttpError(502, 'no'), 'noAnswer'),
        (Exception('Invalid Xtream username/password'), 'login'),
      ]) {
        refusal = e;
        expect(
            await api.handle('editList', {
              'id': 'panel',
              'server': 'http://new.example',
              'pass': 'other'
            }),
            {'error': why});
      }
      expect(jsonEncode(list('panel').toJson()), before);
      await settle();
      expect(playlists.loads, isEmpty);
      expect(sync.log, isEmpty);
    });

    test('another provider: its backup servers go', () async {
      await api.handle('editList', {
        'id': 'panel',
        'server': 'http://other.example',
        'user': 'bob',
        'pass': 'word',
      });
      expect(list('panel').backupServers, isEmpty);
      expect(list('panel').xtreamUsername, 'bob');
    });

    test('a whole get.php link in the address field', () async {
      await api.handle('editList', {
        'id': 'panel',
        'server':
            'http://three.example:8080/get.php?username=u3&password=p3&type=m3u_plus',
        'user': 'anna',
      });
      expect(tried.single, 'http://three.example:8080 u3 p3');
    });

    test('only the name: no server is asked, nothing is read again', () async {
      final o = await api.handle('editList', {
        'id': 'panel',
        'name': 'Our TV',
        'server': 'http://one.example:8080',
        'user': 'anna',
        'pass': '',
      });
      expect(o['error'], isNull);
      expect(tried, isEmpty);
      expect(list('panel').name, 'Our TV');
      await settle();
      expect(playlists.loads, isEmpty);
    });

    test('an M3U link: a new one is tried, left empty it stays', () async {
      await api.handle('editList', {'id': 'link', 'name': 'L', 'link': ''});
      expect(tried, isEmpty);
      expect(list('link').m3uUrl, 'http://lists.example/a.m3u?token=geheim');
      expect(list('link').epgUrl, contains('guides.example'),
          reason: 'its own guide stays');
      reads = false;
      expect(
          await api.handle(
              'editList', {'id': 'link', 'link': 'http://b.example/page'}),
          {'error': 'noPlaylist'});
      reads = true;
      await api
          .handle('editList', {'id': 'link', 'link': 'http://b.example/b.m3u'});
      expect(list('link').m3uUrl, 'http://b.example/b.m3u');
      expect(list('link').isXtream, isFalse);
    });

    test('its own guide: typed, taken away, a wrong one', () async {
      await api.handle(
          'editList', {'id': 'panel', 'guide': 'https://g.example/x.xml'});
      expect(list('panel').epgUrl, 'https://g.example/x.xml');
      // A new server leaves the viewer's own guide alone.
      await api
          .handle('editList', {'id': 'panel', 'server': 'http://new.example'});
      expect(list('panel').epgUrl, 'https://g.example/x.xml');
      await api.handle('editList', {'id': 'panel', 'ownGuide': true});
      expect(list('panel').epgUrl, contains('new.example'));
      expect(await api.handle('editList', {'id': 'panel', 'guide': 'nothing'}),
          {'error': 'guideLink'});
    });

    test('the login of another playlist, a playlist that is gone', () async {
      await playlists.addPlaylist(PlaylistProfile(
          id: 'two',
          name: 'Two',
          mode: 'xtream',
          xtreamServer: 'http://two.example',
          xtreamUsername: 'anna',
          xtreamPassword: 'x',
          sortOrder: 3,
          createdAt: DateTime(2026)));
      expect(
          await api.handle(
              'editList', {'id': 'panel', 'server': 'http://two.example'}),
          {'error': 'copy', 'name': 'Two'});
      expect(await api.handle('editList', {'id': 'nope'}), {'error': 'gone'});
      expect(await api.handle('editList', {'id': 'panel', 'server': 'http://'}),
          {'error': 'address'});
    });
  });

  group('a new playlist', () {
    test('Xtream: tried, added, for the people picked', () async {
      final o = await api.handle('addList', {
        'kind': 'xtream',
        'name': 'New',
        'server': 'new.example:8080',
        'user': 'u',
        'pass': 'p',
        'people': [_main],
      });
      final id = o['id'] as String;
      final p = list(id);
      expect(p.isXtream, isTrue);
      expect(p.epgUrl, contains('xmltv.php'));
      expect(playlists.playlistViewers(id), {_main});
      expect(jsonEncode(o), isNot(contains('xmltv')));
      await settle();
      expect(playlists.loads, [id, 'all $id']);
      expect(sync.log, ['sync', 'note bed,phone', 'sync']);
    });

    test('refused: nothing added', () async {
      refusal = const XtreamHttpError(401, 'no');
      final n = playlists.profiles.length;
      Map<String, Object?> ask(Map<String, Object?> more) => {
            'kind': 'xtream',
            'server': 'new.example',
            'user': 'u',
            'pass': 'p',
            'people': [_main],
            ...more
          };
      Future<Object?> why(Map<String, Object?> more) async =>
          (await api.handle('addList', ask(more)))['error'];
      expect(await why({}), 'login');
      expect(await why({'pass': ''}), 'fields');
      expect(await why({'server': ''}), 'address');
      expect(await why({'people': <String>[]}), 'nobody');
      expect(await why({'kind': 'message', 'message': 'hello'}), 'message');
      expect(await why({'kind': 'm3u', 'link': 'x'}), 'address');
      expect(await why({'kind': 'y'}), 'fields');
      expect(await why({'server': 'http://one.example:8080', 'user': 'anna'}),
          'copy');
      expect(playlists.profiles, hasLength(n));
    });

    test('a provider\'s message: the first address that answers', () async {
      var n = 0;
      api = WebManageApi(
          storage: storage,
          sync: sync,
          viewers: viewers,
          playlists: playlists,
          tryLogin: (p) async {
            if (n++ == 0) throw TimeoutException('x');
          },
          tryLink: (_) async => true,
          asXtream: (_) async => null);
      final o = await api.handle('addList', {
        'kind': 'message',
        'name': 'From a message',
        'message': 'Portal: http://dead.example:8080\n'
            'Backup: http://alive.example:8080\n'
            'Username: u77\nPassword: p77\n',
        'people': [_main, 'vpsam', 'vpkid'],
      });
      expect(o['error'], isNull);
      final p = list(o['id'] as String);
      expect(p.xtreamServer, 'http://alive.example:8080');
      expect(p.xtreamUsername, 'u77');
      expect(playlists.playlistViewers(p.id), hasLength(3));
    });

    test('a link: a panel\'s becomes its login, another stays a link',
        () async {
      final o = await api.handle('addList', {
        'kind': 'm3u',
        'link': 'http://c.example/c.m3u',
        'people': [_main],
      });
      expect(list(o['id'] as String).name, 'c.example');
      expect(list(o['id'] as String).isXtream, isFalse);
    });
  });

  group('channels', () {
    Future<Map<String, Object?>> ask(String method, String profile,
            [Map<String, Object?> more = const {}]) =>
        api.handle(method, {'profile': profile, 'list': 'home', ...more});
    List<String> onScreen(String group) => [
          for (final c in playlists.visibleChannels(
              playlistId: 'home', groupTitle: group, category: 'tv'))
            c.name
        ];
    Map<String, Map> byTitle(Map<String, Object?> got) =>
        {for (final g in got['groups'] as List) g['t'] as String: g as Map};

    test('groups and channels of the profile in use', () async {
      final g = byTitle(await ask('groups', _main));
      expect(g.keys, ['SPORTS', 'NEWS', 'XXX']);
      expect(g['SPORTS'], {'t': 'SPORTS', 'n': 2});
      expect(await ask('channels', _main, {'group': 'SPORTS'}), {
        'total': 2,
        'channels': [
          {'id': 'tsn1', 'n': 'TSN 1'},
          {'id': 'rds', 'n': 'RDS'},
        ],
      });
    });

    test('the profile in use: the screen follows', () async {
      expect(
          await ask('saveChannels', _main, {
            'names': {'tsn1': 'TSN One'},
            'hide': ['rds'],
            'hideGroups': ['NEWS'],
          }),
          {'ok': true});
      expect(onScreen('SPORTS'), ['TSN One']);
      expect(playlists.isGroupSavedHidden('home', 'tv', 'NEWS'), isTrue);
      final got = await ask('channels', _main, {'group': 'SPORTS'});
      expect(got['channels'], [
        {'id': 'tsn1', 'n': 'TSN One', 'was': 'TSN 1'},
        {'id': 'rds', 'n': 'RDS', 'h': true},
      ]);
      await ask('saveChannels', _main, {
        'names': {'tsn1': ''},
        'show': ['rds'],
        'showGroups': ['NEWS'],
      });
      expect(onScreen('SPORTS'), ['TSN 1', 'RDS']);
      expect(playlists.isGroupSavedHidden('home', 'tv', 'NEWS'), isFalse);
      expect(playlists.editorSession('home')!.edits.names, isEmpty);
    });

    test('another profile: saved for it, this screen stays as it is', () async {
      var told = 0;
      playlists.addListener(() => told++);
      expect(
          await ask('saveChannels', 'vpsam', {
            'names': {'tsn1': 'Sam\'s sport', 'nope': 'x'},
            'hide': ['cnn'],
            'hideGroups': ['XXX'],
            'groupNames': {'NEWS': 'Nieuws'},
          }),
          {'ok': true});
      expect(told, 0);
      expect(onScreen('SPORTS'), ['TSN 1', 'RDS']);
      expect(onScreen('NEWS'), ['CNN', 'CP24']);
      expect(playlists.editorSession('home')!.edits.isEmpty, isTrue);
      expect(viewers.active.id, _main);

      final g = byTitle(await ask('groups', 'vpsam'));
      expect(g['XXX']!['h'], isTrue);
      expect(g['Nieuws'], {'t': 'Nieuws', 'n': 2, 'was': 'NEWS'});
      expect(
          (await ask('channels', 'vpsam', {'group': 'Nieuws'}))['channels'], [
        {'id': 'cnn', 'n': 'CNN', 'h': true},
        {'id': 'cp24', 'n': 'CP24'},
      ]);
      await settle();
      expect(sync.log, contains('in vpsam'));
      expect(sync.log.sublist(sync.log.length - 3),
          ['sync', 'note bed,phone', 'sync']);

      // Sam opens the TV: it is all there.
      await open('vpsam');
      expect(onScreen('SPORTS'), ['Sam\'s sport', 'RDS']);
      expect(onScreen('Nieuws'), ['CP24']);
      expect(playlists.isGroupSavedHidden('home', 'tv', 'XXX'), isTrue);
    });

    test('favourites: the profile in use, in its own order', () async {
      expect((await ask('groups', _main))['favs'], 0);
      expect(
          await ask('saveChannels', _main, {
            'star': ['rds', 'cnn', 'nope'],
          }),
          {'ok': true});
      expect([for (final c in playlists.favoriteLiveChannels) c.name],
          ['RDS', 'CNN']);
      expect(storage.getFavorites(), {'home::rds', 'home::cnn'});
      await storage.setFavoriteLiveOrder(['home::cnn', 'home::rds']);
      expect((await ask('groups', _main))['favs'], 2);
      final got = await ask('channels', _main, {'favs': true});
      expect(got['total'], 2);
      expect(got['channels'], [
        {'id': 'cnn', 'n': 'CNN', 'f': true},
        {'id': 'rds', 'n': 'RDS', 'f': true},
      ]);
      await ask('saveChannels', _main, {
        'unstar': ['cnn', 'cp24'],
      });
      expect(storage.getFavorites(), {'home::rds'});
    });

    test('another profile\'s favourites: not a star of this one moves',
        () async {
      await ask('saveChannels', _main, {
        'star': ['rds'],
      });
      final sams = StorageService();
      await sams.init(viewerId: 'vpsam', migrate: false);
      // A movie and another playlist's channel stay in there.
      await sams.setFavorites({'home::xt_vod_9', 'cabin::x'});
      var told = 0;
      playlists.addListener(() => told++);
      await ask('saveChannels', 'vpsam', {
        'star': ['cnn'],
      });
      expect(told, 0);
      expect([for (final c in playlists.favoriteLiveChannels) c.name], ['RDS']);
      expect(sams.getFavorites(), {'home::xt_vod_9', 'cabin::x', 'home::cnn'});
      // Follows its channel when the provider numbers them anew.
      expect(storage.getSavedLiveKeys('vpsam'), contains('home::cnn'));
      expect((await ask('channels', 'vpsam', {'group': 'NEWS'}))['channels'], [
        {'id': 'cnn', 'n': 'CNN', 'f': true},
        {'id': 'cp24', 'n': 'CP24'},
      ]);
      expect((await ask('channels', 'vpsam', {'favs': true}))['total'], 1);
      await open('vpsam');
      expect([for (final c in playlists.favoriteLiveChannels) c.name], ['CNN']);
      await open(_main);
      await ask('saveChannels', 'vpsam', {
        'unstar': ['cnn'],
      });
      expect(sams.getFavorites(), {'home::xt_vod_9', 'cabin::x'});
      expect(storage.getFavorites(), {'home::rds'});
    });

    test('a renamed group takes what Sam had moved into it along', () async {
      final sams = StorageService();
      await sams.init(viewerId: 'vpsam', migrate: false);
      await sams.setMyGroups((UserGroups()
            ..groups = ['Mine']
            ..moveToProvider(
                'home::rds', const GroupRef.provider('home', 'NEWS')))
          .toJson());
      expect(
          await ask('saveChannels', 'vpsam', {
            'groupNames': {'NEWS': 'Mine', 'SPORTS': 'Sport'},
          }),
          {
            'ok': true,
            'refused': ['NEWS']
          });
      await ask('saveChannels', 'vpsam', {
        'groupNames': {'NEWS': 'Nieuws'}
      });
      final now = UserGroups()..load(sams.getMyGroups());
      expect(now.providerMoveOf('home::rds'),
          const GroupRef.provider('home', 'Nieuws'));
    });

    test('a Kids profile: no group comes in under another name', () async {
      final got = await ask('saveChannels', 'vpkid', {
        'showGroups': ['SPORTS'],
        'groupNames': {'XXX': 'SPORTS', 'NEWS': 'SPORTS'},
      });
      expect(got['refused'], ['XXX', 'NEWS']);
      final g = byTitle(await ask('groups', 'vpkid'));
      expect(g['XXX']!['h'], isTrue);
      expect(g['NEWS']!['h'], isTrue);
    });

    test('a Kids profile: everything hidden until shown, never adult groups',
        () async {
      var g = byTitle(await ask('groups', 'vpkid'));
      expect(g.values.every((x) => x['h'] == true), isTrue);
      expect(g['XXX']!['no'], isTrue);
      final got = await ask('saveChannels', 'vpkid', {
        'showGroups': ['SPORTS', 'XXX'],
        'hide': ['rds'],
      });
      expect(got['refused'], ['XXX']);
      g = byTitle(await ask('groups', 'vpkid'));
      expect(g['SPORTS']!['h'], isNull);
      expect(g['XXX']!['h'], isTrue);
      expect(g['NEWS']!['h'], isTrue);
      await open('vpkid');
      expect(onScreen('SPORTS'), ['TSN 1']);
      expect([
        for (final g in playlists.tvGroups)
          if (!g.isHidden) g.title
      ], [
        'SPORTS'
      ]);
    });

    test('hidden by a rule of the editor: Show keeps the channel', () async {
      final live = playlists.editorSession('home')!;
      await live.saveEdits(PlaylistEdits.fromJson({
        'rules': [
          {'id': 'r', 'type': 'hide', 'find': 'RDS'}
        ],
      }));
      expect(onScreen('SPORTS'), ['TSN 1']);
      var got = await ask('channels', _main, {'group': 'SPORTS'});
      expect((got['channels'] as List).last['h'], isTrue);
      await ask('saveChannels', _main, {
        'show': ['rds']
      });
      expect(onScreen('SPORTS'), ['TSN 1', 'RDS']);
      got = await ask('channels', _main, {'group': 'SPORTS'});
      expect((got['channels'] as List).last['h'], isNull);
    });

    test('a guest profile, an unknown one, a playlist that is gone', () async {
      sync.guest = 'vpsam';
      expect(await ask('groups', 'vpsam'), {'error': 'gone'});
      expect(await ask('groups', 'nobody'), {'error': 'gone'});
      expect(await api.handle('groups', {'profile': _main, 'list': 'x'}),
          {'error': 'gone'});
    });
  });

  test('a playlist loads quietly: no error of it on this screen', () async {
    playlists.real = true;
    await playlists.addPlaylist(PlaylistProfile(
        id: 'broken',
        name: 'Broken',
        mode: 'm3u',
        m3uUrl: Uri.file('${temp.path}/nothing.m3u').toString(),
        sortOrder: 3,
        createdAt: DateTime(2026)));
    await playlists.loadPlaylistQuietly('broken');
    expect(playlists.error, isNull);
    expect(playlists.isLoading, isFalse);
    await playlists.loadPlaylist('broken');
    expect(playlists.error, isNotNull);
  });
}
