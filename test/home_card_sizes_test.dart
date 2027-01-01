// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/sports.dart';
import 'package:nox_iptv/screens/home_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/home_rows.dart';
import 'package:nox_iptv/services/multiview_sports.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/sports_channel_matcher.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/viewer_profile_service.dart';
import 'package:nox_iptv/utils/home_page_look.dart';
import 'package:nox_iptv/utils/poster_look.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'native_live_zap_test.dart' show ZapStorage;
import 'wide_guide_back_test.dart' show GuidePlaylist;

/// Home > Row size, a size down since 2026-12-29 ("I would make the Small as
/// standard ... And small one size smaller"): a game's card, the fullest one,
/// at every size, also with the posters' own size at its smallest.
SportsTeam _team(String code, [String? color, String? other]) => SportsTeam(
    id: code,
    name: code,
    shortName: code,
    abbreviation: code,
    color: color,
    altColor: other);

SportsGame _game(String id, SportsTeam home, SportsTeam away) => SportsGame(
      id: id,
      league: sportsLeagueById('nhl')!,
      start: DateTime.now().subtract(const Duration(minutes: 30)),
      state: GameState.live,
      statusText: '2nd',
      home: home,
      away: away,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final size in HomeRowSizes.steps.keys) {
    for (final posters in [
      PosterLook.standard,
      const PosterLook(sizeStep: 0),
    ]) {
      testWidgets(
          "a game's card: $size rows, posters at ${posters.sizePercent} %",
          (tester) async {
        tester.view.physicalSize = const Size(960, 540);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        SharedPreferences.setMockInitialValues({});
        final storage = ZapStorage();
        await storage.init();
        await storage.setHomeRows([
          for (final kind in HomeRowKind.values)
            kind == HomeRowKind.games ? kind.id : '-${kind.id}',
        ]);
        final playlist = GuidePlaylist(storage);
        final playback = PlaybackService(storage, playlist);
        final prefs = AppPreferences(storage);
        await prefs.init();
        prefs.isTelevision = true;
        prefs.setHomeRowSizes(HomeRowSizes(all: size));
        PosterLook.current = posters;
        addTearDown(() => PosterLook.current = PosterLook.standard);
        final viewers = ViewerProfileService(storage, playlist, playback);
        final epg = EpgService(storage);
        final archive = ArchiveService(storage);
        MultiviewSports.debugGames = (_) async => [
              for (final game in [
                // Both teams' colours, and a feed without any.
                _game('1', _team('MTL', 'c41230', '013a81'),
                    _team('TOR', '003e7e', 'ffffff')),
                _game('2', _team('AAA'), _team('BBB')),
              ])
                (game: game, matches: const <ChannelMatch>[])
            ];
        addTearDown(() => MultiviewSports.debugGames = null);
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMessageHandler(
                'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
                (_) async =>
                    const StandardMessageCodec().encodeMessage([null]));
        await tester.pumpWidget(MultiProvider(providers: [
          Provider<StorageService>.value(value: storage),
          ChangeNotifierProvider<PlaylistManager>.value(value: playlist),
          ChangeNotifierProvider<PlaybackService>.value(value: playback),
          ChangeNotifierProvider<AppPreferences>.value(value: prefs),
          ChangeNotifierProvider<ViewerProfileService>.value(value: viewers),
          ChangeNotifierProvider<EpgService>.value(value: epg),
          ChangeNotifierProvider<ArchiveService>.value(value: archive),
        ], child: const MaterialApp(home: HomeScreen())));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        final card = find
            .ancestor(of: find.text('MTL').first, matching: find.byType(InkWell))
            .first;
        final scale = HomeRowSizes.steps[size]! * posters.scale;
        expect(tester.getSize(card).width, closeTo(176 * scale, 1));
        // LIVE stands clear of the middle of the card.
        final live = tester.getRect(
            find.descendant(of: card, matching: find.text('LIVE')).first);
        final middle = tester.getRect(
            find.descendant(of: card, matching: find.text('2nd')).first);
        expect(live.overlaps(middle), isFalse, reason: '$live $middle');

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 11));
        viewers.dispose();
        playback.dispose();
        playlist.dispose();
        epg.dispose();
        archive.dispose();
        prefs.dispose();
      });
    }
  }
}
