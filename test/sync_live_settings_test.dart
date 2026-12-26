// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

// Owner, 2026-12-26 (Sync page, "Restart VesperTV to load them"): "It feels
// like I get that a lot now as if it doesn't sync or update properly unless
// I restart each time". A recent search, a look or the Tuliprox sign-in's
// new token waited for a restart like a playlist.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/sports_follows.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/sync_applied.dart';
import 'package:nox_iptv/services/sync_merge.dart';
import 'package:nox_iptv/services/tuliprox.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:shared_preferences/shared_preferences.dart';

String kid(String key) => '$key${AppConstants.viewerKeySuffix}kid';
Object s(String v) => {'t': 's', 'v': v};
Object playlists(List<Map<String, Object?>> list) => s(jsonEncode(list));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<StorageService> storageWith(Map<String, Object> values) async {
    SharedPreferences.setMockInitialValues(values);
    final storage = StorageService();
    await storage.init();
    return storage;
  }

  group('what applies while VesperTV runs', () {
    test('everyday settings do, for every profile', () {
      for (final key in [
        AppConstants.keyRecentSearches,
        AppConstants.keyArchiveRecentSearches,
        AppConstants.keyArchiveSources,
        AppConstants.keyArchiveSourcePrefs,
        'vesper_archive_identities',
        'vesper_archive_resume_source_x',
        AppConstants.keyAudioTrackChoices,
        AppConstants.keyTuliprox,
        AppConstants.keyMusicLook,
        AppConstants.keyMusicLibrary,
        AppConstants.keyGuideFont,
        AppConstants.keyFilament,
        '${AppConstants.keyPlaylistEdits}_p1',
        '${AppConstants.keyGroupOrder}_p1_tv',
        AppConstants.keySportsFollowedTeams,
      ]) {
        expect(StorageService.isLiveSyncKey(key), isTrue, reason: key);
        expect(StorageService.isLiveSyncKey(kid(key)), isTrue, reason: key);
      }
    });

    test('what a service keeps and saves back waits', () {
      for (final key in [
        AppConstants.keyPlaylists,
        AppConstants.keyViewerProfiles,
        // Where this device's own next start resumes.
        AppConstants.keyLastChannelId,
        // The whole page changes under the viewer.
        AppConstants.keySportsMode,
        AppConstants.keySportsOff,
        AppConstants.keyLanguage,
        // Rewritten whole from memory.
        AppConstants.keySportsLeagues,
        AppConstants.keyMyVodGroups,
        AppConstants.keyMusicSettings,
        AppConstants.keyTuliproxFound,
        AppConstants.keyMyLiveStyles,
        '${AppConstants.keyEpgIdOverrides}_p1',
        '${AppConstants.keyChannelLinks}_p1',
      ]) {
        expect(StorageService.isLiveSyncKey(key), isFalse, reason: key);
      }
    });

    test('every setting AppPreferences keeps is read again after a sync', () {
      // A new `x = _storage.getX()` in its load, for a key that applies
      // live, must be in reloadAfterSync / reloadPaletteForViewer too.
      final prefs = File('lib/services/app_preferences.dart')
          .readAsStringSync()
          .replaceAll('\r\n', '\n');
      final storage =
          File('lib/services/storage_service.dart').readAsStringSync();
      final constants = {
        for (final m in RegExp(r"static const String (key\w+)\s*=\s*'([^']+)'")
            .allMatches(File('lib/utils/constants.dart').readAsStringSync()))
          m[1]!: m[2]!,
      };
      final load = prefs.substring(
          0, prefs.indexOf('  void reloadPaletteForViewer() {'));
      var again = prefs.substring(
          prefs.indexOf('  void reloadPaletteForViewer() {'),
          prefs.indexOf('  void setPalette(CyberpunkPalette'));
      // Its helpers (_readPosterLook()...).
      for (final m in RegExp(r'(_read\w+)\(\)').allMatches(again).toList()) {
        final at = prefs.indexOf('  void ${m[1]}() {');
        again += prefs.substring(at, prefs.indexOf('\n  }\n', at));
      }
      final getters = {
        for (final m in RegExp(r'^    [\w.]+ =\s+[^;]*?_storage\.(get\w+)\(',
                multiLine: true)
            .allMatches(load))
          m[1]!,
      };
      expect(getters.length, greaterThan(50));
      final missed = <String>[];
      for (final getter in getters) {
        if (again.contains('_storage.$getter(')) continue;
        final at = RegExp('\\b$getter\\(').firstMatch(storage)!.start;
        final body = storage.substring(at, storage.indexOf(';', at));
        for (final m in RegExp(r'AppConstants\.(key\w+)').allMatches(body)) {
          if (StorageService.isLiveSyncKey(constants[m[1]!]!)) {
            missed.add('$getter (${m[1]})');
          }
        }
      }
      expect(missed, isEmpty);
    });
  });

  group('what is read again', () {
    SyncApplied of(Iterable<String> keys, [String viewer = 'main']) =>
        SyncApplied(keys.toSet(), viewerId: viewer);

    test('everything PlaylistManager.applyActiveViewer reads is covered', () {
      for (final key in [
        AppConstants.keyViewerProfiles,
        AppConstants.keyPlaylistsOff,
        AppConstants.keyFavorites,
        AppConstants.keyFavoriteSeries,
        AppConstants.keyFavoriteLiveOrder,
        AppConstants.keyFavoriteLiveSort,
        AppConstants.keyMyGroups,
        AppConstants.keyMyVodGroups,
        AppConstants.keyMixedGroupOrder,
        AppConstants.keyMixGroupPlaylists,
        AppConstants.keySavedLiveKeys,
        AppConstants.keySavedLineKeys,
        for (final family in [
          AppConstants.keyFavoritedGroups,
          AppConstants.keyGroupColors,
          AppConstants.keyGroupOrder,
          AppConstants.keyChannelOrder,
          AppConstants.keyHiddenChannels,
          AppConstants.keyHiddenGroups,
          AppConstants.keyShownGroups,
          AppConstants.keyHiddenPlaylistGroups,
          AppConstants.keyGroupLocks,
          AppConstants.keyPlaylistEdits,
        ])
          '${family}_p1',
      ]) {
        expect(of([key]).playlists, isTrue, reason: key);
      }
      expect(of([kid(AppConstants.keyFavorites)], 'kid').playlists, isTrue);
    });

    test('a look, a search or a token leaves the playlists alone', () {
      for (final key in [
        AppConstants.keyGuideFont,
        AppConstants.keyRecentSearches,
        AppConstants.keyTuliprox,
        AppConstants.keyMusicLibrary,
        '${AppConstants.keyLastPositionPrefix}p1::xt_vod_1',
      ]) {
        expect(of([key]).playlists, isFalse, reason: key);
      }
      expect(of([AppConstants.keyGuideFont]).settings, isTrue);
      expect(of([AppConstants.keyShowClock]).settings, isTrue);
      expect(of([AppConstants.keyMixFavoritePlaylists]).settings, isTrue);
      expect(of([AppConstants.keyArchiveSources]).mediaHub, isTrue);
      expect(of([AppConstants.keyArchiveHistory]).mediaHub, isTrue);
      expect(of(['file:recently_played']).recents, isTrue);
      expect(of([AppConstants.keySportsFollowedTeams]).sports, isTrue);
      expect(of([AppConstants.keyMusicLook]).music, isTrue);
    });

    test("another profile's settings reload nothing", () {
      final now = of([
        kid(AppConstants.keyFavorites),
        kid(AppConstants.keyGuideFont),
      ]);
      expect([now.playlists, now.recents, now.settings, now.mediaHub],
          everyElement(isFalse));
    });
  });

  group('worth a restart', () {
    final home = {'id': 'p1', 'name': 'Home', 'expiresAt': '2027-01-01'};

    test('a playlist added, renamed or removed', () {
      final here = playlists([home]);
      expect(
          syncWorthRestart(
              AppConstants.keyPlaylists,
              here,
              playlists([
                home,
                {'id': 'p2', 'name': 'New'}
              ])),
          isTrue);
      expect(
          syncWorthRestart(
              AppConstants.keyPlaylists,
              here,
              playlists([
                {...home, 'name': 'Renamed'}
              ])),
          isTrue);
      expect(syncWorthRestart(AppConstants.keyPlaylists, here, null), isTrue);
    });

    test('not what each device reads from the provider by itself', () {
      expect(
          syncWorthRestart(
              AppConstants.keyPlaylists,
              playlists([home]),
              playlists([
                {
                  ...home,
                  'expiresAt': '2028-01-01',
                  'maxConnections': 2,
                  'serverTimeOffsetMinutes': -300,
                }
              ])),
          isFalse);
    });

    test('not the last channel, and nothing that is already the same', () {
      expect(syncWorthRestart(AppConstants.keyLastChannelId, s('a'), s('b')),
          isFalse);
      expect(
          syncWorthRestart(kid(AppConstants.keyLastChannelId), s('a'), s('b')),
          isFalse);
      expect(syncWorthRestart(AppConstants.keyLanguage, s('fr'), s('fr')),
          isFalse);
      expect(
          syncWorthRestart(AppConstants.keyLanguage, s('en'), s('fr')), isTrue);
    });
  });

  test("a page open for hours keeps another device's followed team", () async {
    final storage = await storageWith({
      AppConstants.keySportsFollowedTeams: ['hockey.nhl|10'],
    });
    final page = SportsFollows.load(storage);
    // A sync brings a team followed on the phone.
    await storage
        .setSportsFollowedTeams(['hockey.nhl|10', 'basketball.nba|28']);
    await page.follow('football.nfl', '2');
    expect(storage.getSportsFollowedTeams(), hasLength(3));
    await page.unfollow('hockey.nhl', '10');
    expect(storage.getSportsFollowedTeams(), hasLength(2));
    expect(storage.getSportsFollowedTeams().join(), contains('28'));
  });

  test("another device's newer Tuliprox token is used at once", () async {
    TuliproxLogin login(String token, [String user = 'me']) => TuliproxLogin(
        base: 'https://tv.example.com/ui',
        username: user,
        token: token,
        issuedAt: DateTime.now());
    final storage = await storageWith({
      AppConstants.keyTuliprox: jsonEncode(login('old').toJson()),
    });
    final tuliprox = Tuliprox.instance..attach(storage);
    addTearDown(() => tuliprox.save(null));
    expect(tuliprox.login.value?.token, 'old');
    await storage.setTuliprox(jsonEncode(login('new').toJson()));
    await tuliprox.reloadSaved();
    expect(tuliprox.login.value?.token, 'new');
    await storage.setTuliprox('');
    await tuliprox.reloadSaved();
    expect(tuliprox.login.value, isNull);
  });
}
