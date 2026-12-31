// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/archive_models.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/audio_track_preferences.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Media Hub playback's Preferred audio language also picks the file's
/// track: it only chose the stream, and an English + German file started in
/// English (LOG-76F38R, 2026-12-31).
void main() {
  Future<StorageService> storage(Map<String, Object> saved) async {
    SharedPreferences.setMockInitialValues(saved);
    final s = StorageService();
    await s.init();
    return s;
  }

  const german = {'vesper_archive_playback': '{"language":"de"}'};
  final iptv = Channel(
      id: 'p::xt_vod_1',
      rawId: 'xt_vod_1',
      name: 'Movie',
      group: 'Movies',
      url: 'https://media.example/1.mkv',
      playlistId: 'p');

  Channel hub(StorageService s) {
    final service = ArchiveService(s);
    addTearDown(service.dispose);
    return service.channelFor(
        const ArchiveSource(
            manifestUrl: 'https://a.example/manifest.json', name: 'A'),
        const ArchiveMeta(
            id: 'tt1', name: 'Movie', type: ArchiveType.movie, year: '1994'),
        const ArchiveStream(url: 'https://media.example/1.mkv'));
  }

  String? pick(StorageService s, Channel channel, List<String> tracks) {
    final choice = AudioTrackPreferences.choice(s, channel);
    return choice == null
        ? null
        : AudioTrackPreferences.matchWith(tracks, choice,
            language: (t) => t, label: (_) => null);
  }

  test('the Media Hub language picks the track of its titles only', () async {
    final s = await storage(german);
    final movie = hub(s);
    expect(pick(s, movie, ['en', 'ger']), 'ger');
    expect(pick(s, movie, ['en', 'fr']), isNull, reason: 'the file\'s own');
    expect(AudioTrackPreferences.choice(s, iptv), isNull);
  });

  test('a track picked by hand wins, then Media Hub\'s, then Playback\'s',
      () async {
    final s = await storage(german);
    await s.setPreferredAudioLanguage('fr');
    final movie = hub(s);
    expect(pick(s, movie, ['en', 'fr', 'de']), 'de');
    expect(pick(s, iptv, ['en', 'fr', 'de']), 'fr');
    await AudioTrackPreferences.rememberChoice(s, movie, language: 'en');
    expect(pick(s, movie, ['en', 'fr', 'de']), 'en');
  });

  test('no Media Hub language: Playback\'s, as before', () async {
    final s = await storage({});
    final movie = hub(s);
    expect(AudioTrackPreferences.choice(s, movie), isNull);
    await s.setPreferredAudioLanguage('fr');
    expect(pick(s, movie, ['en', 'fr']), 'fr');
  });
}
