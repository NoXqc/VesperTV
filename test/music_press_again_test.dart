// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/screens/music/music_now_playing.dart';
import 'package:nox_iptv/screens/music/music_page_screen.dart';
import 'package:nox_iptv/screens/music/music_search.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/music/music_library.dart';
import 'package:nox_iptv/services/music/music_models.dart';
import 'package:nox_iptv/services/music/music_player.dart';
import 'package:nox_iptv/services/music/ytm_client.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'music_player_test.dart' show FakeEngine;

/// Owner, 2026-12-31: "Pressing that song again should go to full screen.
/// Right now I have to scroll all the way to the bottom to the players
/// pill". A song pressed plays; the one that is on opens Now playing.
void main() {
  final player = MusicPlayer.instance;
  late FakeEngine engine;

  final songs = [
    for (var i = 0; i < 8; i++)
      MusicTrack(
          videoId: 's$i',
          title: 'Song $i',
          artists: const [MusicArtistRef('The Devil Makes Three')]),
  ];

  Future<void> show(WidgetTester tester, Widget page, {bool tv = true}) async {
    tester.view.physicalSize = tv ? const Size(960, 540) : const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService();
    await storage.init();
    final library = MusicLibrary(storage);
    MusicLibrary.instance = library;
    for (final song in songs.reversed) {
      library.setLiked(song, true);
    }
    MusicPlayer.storageHook = storage;
    final prefs = AppPreferences(storage);
    await prefs.init();
    prefs.isTelevision = tv;
    engine = FakeEngine();
    player.debugEngine = engine;
    await tester.pumpWidget(ChangeNotifierProvider.value(
        value: prefs, child: MaterialApp(home: page)));
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  tearDown(() {
    MusicLibrary.instance = null;
    MusicPlayer.storageHook = null;
    player.debugReset();
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  /// The end of a test: the page away, its timers and the queue's save done.
  Future<void> leave(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    player.debugReset();
    await tester.pump(const Duration(seconds: 3));
  }

  List<String> starts() => [
        for (final c in engine.calls)
          if (c.startsWith('setQueue')) c
      ];
  final page = find.byType(MusicNowPlaying);

  for (final (name, tv, build) in <(String, bool, Widget Function())>[
    (
      'Search on a TV',
      true,
      () => Scaffold(
          body: MusicSearchTab(
              tv: true, ytm: _FakeYtm(songs), initialQuery: 'song'))
    ),
    (
      'Liked songs on a TV',
      true,
      () => const MusicPageScreen(local: MusicLocalKind.liked)
    ),
    (
      'Liked songs on a phone',
      false,
      () => const MusicPageScreen(local: MusicLocalKind.liked)
    ),
  ]) {
    testWidgets('$name: a song plays, pressed again it opens full screen',
        (tester) async {
      await show(tester, build(), tv: tv);
      await tester.tap(find.text('Song 1').first);
      await settle(tester);
      expect(player.current?.videoId, 's1');
      expect(starts(), hasLength(1));
      expect(page, findsNothing, reason: 'the first press only plays it');
      engine.emit('state', position: const Duration(seconds: 40));
      await settle(tester);

      await tester.tap(find.text('Song 1').first);
      await settle(tester);
      expect(page, findsOneWidget);
      expect(starts(), hasLength(1), reason: 'it does not start over');
      expect(engine.calls.where((c) => c == 'play' || c.startsWith('seek')),
          isEmpty);

      // Back at the list: another song plays, as ever.
      Navigator.of(tester.element(page)).pop();
      await settle(tester);
      expect(page, findsNothing);
      await tester.tap(find.text('Song 2').first);
      await settle(tester);
      expect(player.current?.videoId, 's2');
      expect(page, findsNothing);
      expect(tester.takeException(), isNull);
      await leave(tester);
    });
  }

  testWidgets('a paused song goes on; one at its end starts over',
      (tester) async {
    await show(tester, const MusicPageScreen(local: MusicLocalKind.liked));
    await tester.tap(find.text('Song 1').first);
    await settle(tester);
    engine.emit('state', playing: false, position: const Duration(seconds: 40));
    await settle(tester);
    await tester.tap(find.text('Song 1').first);
    await settle(tester);
    expect(page, findsOneWidget);
    expect(engine.calls.last, 'play');
    expect(starts(), hasLength(1));

    Navigator.of(tester.element(page)).pop();
    await settle(tester);
    engine.emit('state',
        playing: false, position: const Duration(seconds: 200));
    await settle(tester);
    await tester.tap(find.text('Song 1').first);
    await settle(tester);
    expect(page, findsOneWidget);
    expect(starts(), hasLength(2));
    await leave(tester);
  });

  testWidgets('with the remote: OK, OK again, Back is on the song',
      (tester) async {
    await show(tester, const MusicPageScreen(local: MusicLocalKind.liked));
    String? focused() => FocusManager.instance.primaryFocus?.debugLabel;
    for (var i = 0; i < 6 && focused() != 'music-song-1-0'; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.pump();
    }
    expect(focused(), 'music-song-1-0');
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await settle(tester);
    expect(player.current?.videoId, 's1');
    engine.emit('state', position: const Duration(seconds: 5));
    await settle(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await settle(tester);
    expect(page, findsOneWidget);
    Navigator.of(tester.element(page)).pop();
    await settle(tester);
    expect(focused(), 'music-song-1-0');
    await leave(tester);
  });
}

class _FakeYtm extends YtmClient {
  _FakeYtm(this.songs) : super(country: () => 'US', signIn: () => null);
  final List<MusicTrack> songs;

  @override
  Future<MusicSearchResults> search(String query) async =>
      MusicSearchResults(songs: songs);

  @override
  Future<List<MusicTrack>> searchSongs(String query) async => songs;
}
