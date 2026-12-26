// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/l10n/l10n.dart';
import 'package:nox_iptv/screens/music/music_search.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/music/music_library.dart';
import 'package:nox_iptv/services/music/music_models.dart';
import 'package:nox_iptv/services/music/music_player.dart';
import 'package:nox_iptv/services/music/ytm_client.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/sync_parts.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// V-Musik's recent searches (owner, 2026-12-25: "VMusik on my phone doesn't
/// seem to remember my searches").
class _Ytm extends YtmClient {
  _Ytm() : super(country: () => 'US');

  final asked = <String>[];

  /// Set: the words' answer waits for it.
  Completer<void>? slowWords;

  static const song = MusicTrack(
      videoId: 'v1',
      title: 'Harvest Moon',
      artists: [MusicArtistRef('Neil Young')]);

  @override
  Future<MusicSearchResults> search(String query) async {
    asked.add(query);
    return const MusicSearchResults(songs: [song]);
  }

  @override
  Future<List<MusicTrack>> searchSongs(String query) async => const [song];

  @override
  Future<({List<String> words, List<Object> items})> suggestions(
      String input) async {
    await slowWords?.future;
    return (words: ['$input live'], items: const <Object>[song]);
  }
}

void main() {
  late StorageService storage;
  late AppPreferences prefs;

  setUp(() async {
    L10n.code = 'en';
    SharedPreferences.setMockInitialValues({});
    storage = StorageService();
    await storage.init();
    MusicLibrary.instance = MusicLibrary(storage);
    MusicPlayer.storageHook = storage;
    prefs = AppPreferences(storage);
    await prefs.init();
  });

  tearDown(() {
    MusicLibrary.instance = null;
    MusicPlayer.storageHook = null;
    MusicPlayer.instance.debugReset();
  });

  Future<_Ytm> open(WidgetTester tester, {bool tv = false}) async {
    tester.view.physicalSize = tv ? const Size(960, 540) : const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    prefs.isTelevision = tv;
    final ytm = _Ytm();
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: prefs,
      child:
          MaterialApp(home: Scaffold(body: MusicSearchTab(tv: tv, ytm: ytm))),
    ));
    await tester.pump();
    return ytm;
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  test('latest first, once each, ten at most', () async {
    final library = MusicLibrary.instance!;
    for (var i = 1; i <= 12; i++) {
      await library.rememberSearch(' song $i ');
    }
    await library.rememberSearch('SONG 5');
    await library.rememberSearch('   ');
    expect(
        library.searches,
        [
          'SONG 5',
          for (var i = 12; i >= 3; i--)
            if (i != 5) 'song $i'
        ].take(10).toList());
    expect(library.searches.where((s) => s.toLowerCase() == 'song 5'),
        hasLength(1));
    await library.forgetSearch('song 5');
    expect(library.searches.first, 'song 12');
    await library.clearSearches();
    expect(library.searches, isEmpty);
    // They go with V-Musik's part of the sync.
    expect(syncPartOf(AppConstants.keyMusicSearches), SyncPart.music);
  });

  testWidgets('a phone: a search is there the next time, tapped = again',
      (tester) async {
    var ytm = await open(tester);
    expect(find.text('Recent searches'), findsNothing);
    await tester.enterText(find.byType(TextField), 'neil young');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await settle(tester);
    expect(find.text('Harvest Moon'), findsWidgets);

    ytm = await open(tester);
    expect(find.text('Recent searches'), findsOneWidget);
    await tester.tap(find.text('neil young'));
    await settle(tester);
    expect(ytm.asked, ['neil young']);
    expect(find.text('Harvest Moon'), findsWidgets);
    expect(find.text('Recent searches'), findsNothing);

    // The cross empties the field: they are back.
    await tester.tap(find.byTooltip('Clear'));
    await tester.pump();
    expect(find.text('Harvest Moon'), findsNothing);
    expect(find.text('Recent searches'), findsOneWidget);
    // Typing: the words completing it, as before.
    await tester.enterText(find.byType(TextField), 'nor');
    await settle(tester);
    await settle(tester);
    expect(find.text('nor live'), findsOneWidget);
    expect(find.text('Recent searches'), findsNothing);
  });

  testWidgets('something opened from the first answers is kept by its name',
      (tester) async {
    await open(tester);
    await tester.enterText(find.byType(TextField), 'harv');
    await settle(tester);
    await settle(tester);
    await tester.tap(find.text('Harvest Moon').first);
    await tester.pump();
    expect(MusicLibrary.instance!.searches, ['Harvest Moon']);
    await tester.pumpWidget(const SizedBox());
    // The player saves its queue 2 s after a song starts.
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('a late answer for words that are gone changes nothing',
      (tester) async {
    await MusicLibrary.instance!.rememberSearch('neil young');
    final ytm = await open(tester);
    ytm.slowWords = Completer();
    await tester.enterText(find.byType(TextField), 'nor');
    await settle(tester);
    await settle(tester);
    await tester.enterText(find.byType(TextField), '');
    await tester.pump();
    ytm.slowWords!.complete();
    await settle(tester);
    expect(find.text('nor live'), findsNothing);
    expect(find.text('neil young'), findsOneWidget);
  });

  testWidgets('one is removed, then all', (tester) async {
    await MusicLibrary.instance!.rememberSearch('neil young');
    await MusicLibrary.instance!.rememberSearch('norah jones');
    await open(tester);
    await tester.tap(find.byTooltip('Remove').first);
    await tester.pump();
    expect(find.text('norah jones'), findsNothing);
    expect(MusicLibrary.instance!.searches, ['neil young']);
    await tester.tap(find.text('Clear recent searches'));
    await tester.pump();
    expect(find.text('Recent searches'), findsNothing);
    expect(MusicLibrary.instance!.searches, isEmpty);
  });

  testWidgets('a remote: Down from the field, OK searches, Clear goes back',
      (tester) async {
    await MusicLibrary.instance!.rememberSearch('neil young');
    await MusicLibrary.instance!.rememberSearch('norah jones');
    Future<void> key(LogicalKeyboardKey k) async {
      await tester.sendKeyEvent(k);
      await tester.pump();
    }

    String? focused() => FocusManager.instance.primaryFocus?.debugLabel;
    var ytm = await open(tester, tv: true);
    tester.widget<TextField>(find.byType(TextField)).focusNode!.requestFocus();
    await tester.pump();
    expect(focused(), 'music-search-field');
    await key(LogicalKeyboardKey.arrowDown);
    expect(focused(), 'music-recent-0-0');
    await key(LogicalKeyboardKey.arrowUp);
    expect(focused(), 'music-search-field');
    await key(LogicalKeyboardKey.arrowDown);
    await key(LogicalKeyboardKey.arrowDown);
    expect(focused(), 'music-recent-1-0');
    expect(find.byTooltip('Remove'), findsNothing);
    await key(LogicalKeyboardKey.select);
    await settle(tester);
    expect(ytm.asked, ['neil young']);
    expect(focused(), startsWith('music-'), reason: 'on the results');
    expect(MusicLibrary.instance!.searches, ['neil young', 'norah jones']);

    ytm = await open(tester, tv: true);
    tester.widget<TextField>(find.byType(TextField)).focusNode!.requestFocus();
    await tester.pump();
    for (var i = 0; i < 3; i++) {
      await key(LogicalKeyboardKey.arrowDown);
    }
    expect(focused(), 'music-recent-clear-0');
    await key(LogicalKeyboardKey.select);
    await settle(tester);
    expect(find.text('Recent searches'), findsNothing);
    expect(focused(), 'music-search-field');
  });
}
