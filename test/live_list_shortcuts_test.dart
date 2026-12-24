// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/playlist_profile.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/playlist_edits.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/playlist_session.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Two answers the TV screen used to get by going through every channel.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory temp;
  late StorageService storage;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    storage = StorageService();
    await storage.init();
    temp = await Directory.systemTemp.createTemp('vesper_short_');
    addTearDown(() => temp.delete(recursive: true));
  });

  PlaylistProfile playlist(String mode) => PlaylistProfile(
      id: 'p', name: 'p', mode: mode, sortOrder: 0, createdAt: DateTime(2026));

  Channel channel(int i) => Channel(
      id: 'p::$i',
      rawId: '$i',
      playlistId: 'p',
      name: 'Channel $i',
      group: ['NEWS', 'SPORTS', 'KIDS'][i % 3],
      url: 'http://x/$i.ts');

  for (final mode in ['xtream', 'm3u']) {
    test('Move Up / Down keeps the whole group in order ($mode)', () async {
      final s = PlaylistSession(
          profile: playlist(mode),
          storage: storage,
          catalogDb: CatalogDatabase(databasePath: '${temp.path}/c.db'),
          favoriteIds: () => {},
          favoriteSeriesIds: () => {},
          isRestrictedViewer: () => false,
          onNotify: () {});
      final all = [for (var i = 0; i < 60; i++) channel(i)];
      if (mode == 'xtream') {
        s.liveChannels = all;
      } else {
        s.channels = all;
      }
      // Two provider groups shown as one, and a few hidden channels.
      s.edits = PlaylistEdits(groupNames: {'KIDS': 'SPORTS'});
      s.hiddenChannels = {'4', '10', '11'};

      // What the group should hold, kept beside it in a plain list.
      final expected = [
        for (final c in all)
          if (c.group != 'NEWS') c.rawId
      ];
      final r = Random(3);
      for (var step = 0; step < 80; step++) {
        final shown = [
          for (final id in expected)
            if (!s.hiddenChannels.contains(id)) id
        ];
        final id = shown[r.nextInt(shown.length)];
        final delta = [-3, -1, 1, 2][r.nextInt(4)];
        final from = shown.indexOf(id);
        final to = (from + delta).clamp(0, shown.length - 1);
        if (to != from) {
          expected.remove(id);
          final at = expected.indexOf(shown[to]);
          expected.insert(delta < 0 ? at : at + 1, id);
        }
        expect(await s.moveChannel('SPORTS', id, delta), to);
        if (s.channelOrder['SPORTS'] case final order?) {
          expect(order, expected, reason: 'step $step');
        }
      }
      expect(await s.moveChannel('SPORTS', '4', 1), isNull, reason: 'hidden');
      expect(await s.moveChannel('SPORTS', '0', 1), isNull, reason: 'in NEWS');
      expect(await s.moveChannel('KIDS', '2', 1), isNull,
          reason: 'shown as SPORTS');
    });
  }

  test('noLiveChannels says what an empty channels list says', () async {
    final catalog = CatalogDatabase(databasePath: '${temp.path}/catalog.db');
    final manager = PlaylistManager(storage, catalog);
    addTearDown(manager.dispose);
    void same(bool empty) {
      expect(manager.channels.isEmpty, empty);
      expect(manager.noLiveChannels, empty);
    }

    same(true);
    await manager.addPlaylist(playlist('xtream'));
    same(true);
    manager.editorSession('p')!.liveChannels = [channel(1)];
    same(false);
    await manager.setPlaylistEnabled('p', false);
    same(true);
  });
}
