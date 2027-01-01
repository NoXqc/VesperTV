// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/screens/settings/transfer_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/cloud_transfer.dart';
import 'package:nox_iptv/services/device_memory_service.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/transfer_parts.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Transfer > Customize (owner, 2026-12-31: "just a customize for data
/// transfer. All on by default and toggles similar to the sync/device"), for
/// a setup given to a friend: a part that is off must not be in the payload
/// in any form, and the other device keeps its own.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const kid = '${AppConstants.viewerKeySuffix}kid1';
  const pos = AppConstants.keyLastPositionPrefix;

  // Every secret says what it is, so a payload can be searched for it.
  final setup = <String, Object>{
    AppConstants.keyPlaylists: jsonEncode([
      {
        'id': 'p1',
        'name': 'Mine',
        'mode': 'xtream',
        'xtreamServer': 'http://host',
        'xtreamUsername': 'u',
        'xtreamPassword': 'PLAYLIST-SECRET',
      }
    ]),
    AppConstants.keyFavorites: <String>['p1::1'],
    '${AppConstants.keyFavorites}$kid': <String>['p1::2'],
    '${AppConstants.keyHiddenGroups}_p1': <String>['News'],
    '${pos}p1::9': 1234,
    '${pos}p1::9$kid': 99,
    '${pos}archive::arc_vod_abc_tt1': 5000,
    AppConstants.keyVesperWatchList: jsonEncode([
      {
        'name': 'Film',
        'channel': {'id': 'p1::9', 'url': 'http://host/u/PLAYLIST-SECRET/9'}
      }
    ]),
    AppConstants.keyPaletteId: 'aqua',
    AppConstants.keySkipSeconds: 15,
    AppConstants.keySportsFavoriteLeague: 'nhl',
    AppConstants.keyMusicLibrary: 'songs',
    AppConstants.keyArchiveSources: jsonEncode([
      {'url': 'https://addon/HUB-SECRET/manifest.json'},
      {
        'url': 'trakt://account',
        'tracker': {'kind': 'trakt', 'token': 'TRAKT-SECRET'}
      },
    ]),
    AppConstants.keyArchivePosterPattern: 'https://posters/POSTER-SECRET/{id}',
    AppConstants.keyViewerProfiles: jsonEncode([
      {'id': 'main', 'name': 'Main'},
      {'id': 'kid1', 'name': 'Kiddo'},
    ]),
    AppConstants.keyParentalPin: 'PIN-SECRET',
    AppConstants.keyTmdbApiKey: 'TMDB-SECRET',
    AppConstants.keyRealDebridToken: 'RD-SECRET',
    AppConstants.keyTorBoxKey: 'TB-SECRET',
    AppConstants.keyAiApiKey: 'AI-SECRET',
    AppConstants.keyDispatcharr: 'DISPATCHARR-SECRET',
    AppConstants.keyTuliprox: 'TULIPROX-SECRET',
    AppConstants.keySupporter: 'SUPPORTER-SECRET',
  };
  const accountSecrets = [
    'TRAKT-SECRET',
    'POSTER-SECRET',
    'TMDB-SECRET',
    'RD-SECRET',
    'TB-SECRET',
    'AI-SECRET',
    'DISPATCHARR-SECRET',
    'TULIPROX-SECRET',
    'SUPPORTER-SECRET',
    'SMB-SECRET',
  ];

  late Directory temp;
  File recordings() => File('${temp.path}/recordings.json');

  Future<StorageService> device(Map<String, Object> values) async {
    SharedPreferences.setMockInitialValues(values);
    final s = StorageService();
    await s.init();
    return s;
  }

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('vesper_customize');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (_) async => temp.path);
  });
  tearDown(() => temp.delete(recursive: true));

  /// What really leaves the sender, as the other device reads it.
  Future<Map<String, Object?>> send(Set<TransferPart> off) async {
    final s = await device(setup);
    await s.writeCacheFile(
        'recently_played',
        jsonEncode([
          {'id': 'p1::1', 'url': 'http://host/u/PLAYLIST-SECRET/1'},
          {'id': 'archive::arc_vod_abc_tt1', 'url': 'https://x/HUB-SECRET/1'},
        ]));
    await s.writeCacheFile('recently_played_vp_kid1', '[{"id":"KID-HISTORY"}]');
    await recordings().writeAsString(jsonEncode({
      'settings': {
        'downloadSpeed': '25',
        'folder': 'smb://nas/Media',
        'network': {'host': 'nas', 'password': 'SMB-SECRET'},
      },
    }));
    return jsonDecode(jsonEncode(await s.withProfilePhotos(
        s.exportForTransfer(leaveOut: off),
        leaveOut: off))) as Map<String, Object?>;
  }

  /// Receives [payload] the way Receive on this device does.
  Future<SharedPreferences> receive(
      Map<String, Object?> payload, Map<String, Object> mine,
      {String? history}) async {
    final r = await device(mine);
    if (history != null) await r.writeCacheFile('recently_played', history);
    await r.clearCache(keep: StorageService.transferKeeps(payload));
    await r.importForTransfer(payload);
    return SharedPreferences.getInstance();
  }

  test('everything on: the same as always, no marker', () async {
    final sent = await send({});
    final text = jsonEncode(sent);
    for (final s in [...accountSecrets, 'PLAYLIST-SECRET', 'PIN-SECRET']) {
      expect(text, contains(s));
    }
    expect(sent.keys, containsAll(setup.keys));
    expect(text, isNot(contains('left_out')));
    expect(text, isNot(contains('archive_excluded')));
    expect(StorageService.transferKeeps(sent), isNull);
  });

  test('accounts off: no key or sign-in anywhere, the rest still goes',
      () async {
    final sent = await send({TransferPart.accounts});
    final text = jsonEncode(sent);
    for (final s in accountSecrets) {
      expect(text, isNot(contains(s)), reason: s);
    }
    expect(text, contains('PLAYLIST-SECRET'));
    expect(text, contains('HUB-SECRET'));
    expect((sent['vesper_recording_settings'] as Map), {'downloadSpeed': '25'});

    // The other device keeps its own accounts, its Trakt included.
    await recordings().writeAsString(jsonEncode({
      'settings': {
        'folder': 'smb://own/Media',
        'network': {'host': 'own'},
        'downloadSpeed': '10',
      },
    }));
    final prefs = await receive(sent, {
      AppConstants.keyTmdbApiKey: 'own-tmdb',
      AppConstants.keyArchiveSources: jsonEncode([
        {'url': 'https://own-addon'},
        {
          'url': 'trakt://account',
          'tracker': {'token': 'own-trakt'}
        },
      ]),
    });
    expect(prefs.getString(AppConstants.keyTmdbApiKey), 'own-tmdb');
    expect(prefs.getString(AppConstants.keyAiApiKey), isNull);
    final sources = prefs.getString(AppConstants.keyArchiveSources)!;
    expect(sources, contains('HUB-SECRET'));
    expect(sources, contains('own-trakt'));
    expect(sources, isNot(contains('own-addon')));
    final after = jsonDecode(await recordings().readAsString()) as Map;
    expect(after['settings'], {
      'folder': 'smb://own/Media',
      'network': {'host': 'own'},
      'downloadSpeed': '25',
    });
  });

  test('playlists off: the login is in nothing else that goes', () async {
    final sent = await send({TransferPart.playlists});
    expect(jsonEncode(sent), isNot(contains('PLAYLIST-SECRET')));
    expect(sent.keys, contains(AppConstants.keyFavorites));
    final prefs = await receive(
        sent, {AppConstants.keyPlaylists: '[{"id":"own"}]'},
        history: '[{"id":"own::1"}]');
    expect(prefs.getString(AppConstants.keyPlaylists), '[{"id":"own"}]');
    final r = StorageService();
    await r.init();
    expect(await r.readCacheFile('recently_played'), '[{"id":"own::1"}]');
  });

  test('history off: none of it goes, the other device keeps its own',
      () async {
    final sent = await send({TransferPart.history});
    expect(sent.keys.where((k) => k.startsWith(pos)), isEmpty);
    expect(sent.keys, isNot(contains(AppConstants.keyVesperWatchList)));
    expect(sent['vesper_history_files'], isEmpty);
    expect(sent.keys, contains(AppConstants.keyPlaylists));
    final prefs =
        await receive(sent, {'${pos}p1::4': 77}, history: '[{"id":"p1::4"}]');
    expect(prefs.getInt('${pos}p1::4'), 77);
    final r = StorageService();
    await r.init();
    expect(await r.readCacheFile('recently_played'), '[{"id":"p1::4"}]');
  });

  test('profiles off: only the main profile, no PIN', () async {
    final sent = await send({TransferPart.profiles});
    final text = jsonEncode(sent);
    for (final s in ['Kiddo', 'KID-HISTORY', 'PIN-SECRET', kid]) {
      expect(text, isNot(contains(s)), reason: s);
    }
    expect(sent.keys, isNot(contains('vesper_profile_photos')));
    expect(sent.keys, contains(AppConstants.keyFavorites));
    final prefs = await receive(sent, {
      AppConstants.keyParentalPin: 'own-pin',
      '${AppConstants.keyFavorites}${AppConstants.viewerKeySuffix}x': <String>[
        'own'
      ],
    });
    expect(prefs.getString(AppConstants.keyParentalPin), 'own-pin');
    expect(
        prefs.getStringList(
            '${AppConstants.keyFavorites}${AppConstants.viewerKeySuffix}x'),
        ['own']);
    expect(prefs.getStringList(AppConstants.keyFavorites), ['p1::1']);
  });

  test('Media Hub off: no source, title or saved link of it', () async {
    final sent = await send({TransferPart.mediaHub});
    final text = jsonEncode(sent);
    for (final s in ['HUB-SECRET', 'TRAKT-SECRET', 'archive::']) {
      expect(text, isNot(contains(s)), reason: s);
    }
    expect(text, contains('TMDB-SECRET'));
    // Versions before Customize know this one.
    expect(sent.keys, contains('vesper_transfer_archive_excluded'));
  });

  test('each part: what it leaves out is kept, and nothing else', () async {
    for (final part in TransferPart.values) {
      final sent = await send({part});
      final prefs = await receive(sent, {
        for (final e in setup.entries)
          if (e.value is String &&
              e.key != AppConstants.keyArchiveSources &&
              e.key != AppConstants.keyViewerProfiles)
            e.key: 'own'
      });
      for (final e in setup.entries) {
        if (e.value is! String ||
            e.key == AppConstants.keyArchiveSources ||
            e.key == AppConstants.keyViewerProfiles) {
          continue;
        }
        expect(prefs.getString(e.key),
            transferLeavesOut(e.key, {part}) ? 'own' : e.value,
            reason: '${part.id} off: ${e.key}');
      }
      expect(prefs.getKeys().where((k) => k.contains('transfer_')), isEmpty,
          reason: 'the marker is never stored');
    }
  });

  test('the marker is no setting an older version would store', () async {
    final sent = await send({TransferPart.history, TransferPart.accounts});
    expect(sent['vesper_transfer_left_out'], ['history', 'accounts']);
    expect(StorageService.transferLeftOut(sent),
        {TransferPart.history, TransferPart.accounts});
  });

  test('a code remembers what it was made without', () {
    final until = DateTime.now().add(const Duration(hours: 1));
    final saved = CloudTransfer.fromJson(
        CloudTransfer('1' * 16, until, leftOut: const {TransferPart.accounts})
            .toJson())!;
    expect(saved.leftOut, {TransferPart.accounts});
    final old = CloudTransfer.fromJson(jsonEncode(
        {'code': '2' * 16, 'expires': until.millisecondsSinceEpoch}))!;
    expect(old.leftOut, isEmpty);
  });

  group('the page', () {
    Future<StorageService> open(WidgetTester tester, {String? upload}) async {
      DeviceTypeService.television = true;
      addTearDown(() => DeviceTypeService.television = false);
      tester.view.physicalSize = const Size(960, 540);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final storage = await device({
        if (upload != null) AppConstants.keyCloudTransfer: upload,
      });
      final prefs = AppPreferences(storage);
      await prefs.init();
      await tester.pumpWidget(MultiProvider(
        providers: [
          Provider.value(value: storage),
          ChangeNotifierProvider.value(value: prefs),
        ],
        child: const MaterialApp(home: TransferScreen()),
      ));
      await tester.pumpAndSettle();
      return storage;
    }

    bool isOn(WidgetTester tester, TransferPart p) => tester
        .widget<Switch>(find.descendant(
            of: find.byKey(ValueKey('transfer-part-${p.id}')),
            matching: find.byType(Switch)))
        .value;

    Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
    }

    testWidgets('all on; the remote reaches and turns off every switch',
        (tester) async {
      await open(tester);
      expect(find.text('Everything is sent. Choose parts to leave out.'),
          findsOneWidget);
      await tester.tap(find.text('Customize'));
      await tester.pumpAndSettle();
      for (final p in TransferPart.values) {
        expect(isOn(tester, p), isTrue, reason: p.id);
      }
      for (final p in TransferPart.values) {
        await press(tester, LogicalKeyboardKey.select);
        expect(isOn(tester, p), isFalse, reason: p.id);
        final box =
            tester.getRect(find.byKey(ValueKey('transfer-part-${p.id}')));
        expect(box.top >= 0 && box.bottom <= 540, isTrue,
            reason: '${p.id} on screen: $box');
        await press(tester, LogicalKeyboardKey.arrowDown);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('a choice shows on Transfer and where the code is made',
        (tester) async {
      await open(tester);
      await tester.tap(find.text('Customize'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Accounts & keys'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Accounts & keys'));
      await tester.pumpAndSettle();
      Navigator.of(tester.element(find.text('What to send'))).pop();
      await tester.pumpAndSettle();
      expect(find.text('Left out: Accounts & keys'), findsOneWidget);
      await tester.tap(find.text('Send from this device'));
      await tester.pumpAndSettle();
      expect(find.text('Left out: Accounts & keys'), findsOneWidget);
    });

    testWidgets(
        'a running code is shown only with the choices it was made with',
        (tester) async {
      final code = CloudTransfer(
          '1234567890123456', DateTime.now().add(const Duration(hours: 5)),
          leftOut: const {TransferPart.accounts});
      await open(tester, upload: code.toJson());
      expect(find.text('Left out: Accounts & keys'), findsOneWidget);
      await tester.tap(find.text('Send from this device'));
      await tester.pumpAndSettle();
      expect(find.text(formatCloudCode(code.code)), findsOneWidget);
      Navigator.of(tester.element(find.text('Delete now'))).pop();
      await tester.pumpAndSettle();
      // Something else off: that code would hand it over.
      await tester.tap(find.text('Customize'));
      await tester.pumpAndSettle();
      await press(tester, LogicalKeyboardKey.select);
      Navigator.of(tester.element(find.text('What to send'))).pop();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Send from this device'));
      await tester.pumpAndSettle();
      expect(find.text(formatCloudCode(code.code)), findsNothing);
      expect(find.text('1 hour'), findsOneWidget);
    });
  });
}
