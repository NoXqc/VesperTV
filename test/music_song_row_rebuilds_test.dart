import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/screens/music/music_widgets.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/music/music_engine.dart';
import 'package:nox_iptv/services/music/music_models.dart';
import 'package:nox_iptv/services/music/music_player.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Song rows show one thing of the player: which of them is playing.
void main() {
  const songs = [
    MusicTrack(videoId: 'a', title: 'Song A'),
    MusicTrack(videoId: 'b', title: 'Song B'),
    MusicTrack(videoId: 'c', title: 'Song C'),
  ];

  testWidgets('a row is built again only when it starts or stops playing',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService();
    await storage.init();
    final prefs = AppPreferences(storage);
    await prefs.init();
    MusicPlayer.storageHook = storage;
    final player = MusicPlayer.instance;
    addTearDown(() {
      debugOnRebuildDirtyWidget = null;
      MusicPlayer.storageHook = null;
      player.debugReset();
    });

    /// [index] of [songs] is the song now (paused, no player engine).
    Future<void> current(int index) async {
      await player.switchViewer();
      await storage.setMusicQueue(jsonEncode({
        'songs': [for (final s in songs) s.toJson()],
        'index': index
      }));
      player.restore();
    }

    Widget page(List<MusicTrack> rows) => ChangeNotifierProvider.value(
          value: prefs,
          child: MaterialApp(
            home: Scaffold(
              body: Column(children: [
                for (final (i, s) in rows.indexed)
                  SongRow(key: ValueKey(i), song: s, onTap: () {}),
              ]),
            ),
          ),
        );

    List<bool> marked() => [
          for (var i = 0; i < 3; i++)
            find
                .descendant(
                    of: find.byKey(ValueKey(i)),
                    matching: find.byIcon(Icons.graphic_eq))
                .evaluate()
                .isNotEmpty
        ];

    await current(0);
    await tester.pumpWidget(page(songs));
    await tester.pump();
    expect(marked(), [true, false, false]);

    var rebuilt = 0;
    debugOnRebuildDirtyWidget = (element, _) {
      if (element.widget is MusicTile) rebuilt++;
    };

    // Repeat, sleep timer...: nothing a row shows.
    await player.setRepeat(MusicRepeat.all);
    await tester.pump();
    await player.setSleep(const Duration(minutes: 5));
    await tester.pump();
    await player.setSleep(null);
    await tester.pump();
    expect(rebuilt, 0);
    expect(marked(), [true, false, false]);

    // Another song: the two rows it concerns.
    await current(2);
    await tester.pump();
    expect(marked(), [false, false, true]);
    expect(rebuilt, 2);

    // No song at all.
    await player.switchViewer();
    await tester.pump();
    expect(marked(), [false, false, false]);

    // Rows that get other songs (the queue moved): still right.
    await current(0);
    await tester.pumpWidget(page([songs[1], songs[0], songs[2]]));
    await tester.pump();
    expect(marked(), [false, true, false]);
    await current(1);
    await tester.pump();
    expect(marked(), [true, false, false]);

    debugOnRebuildDirtyWidget = null;
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 3));
  });
}
