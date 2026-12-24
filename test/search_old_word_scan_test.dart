import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/xtream_series.dart';
import 'package:nox_iptv/screens/search_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/widgets/poster_card.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A catalog whose movie search answers when the test says so.
class _Playlists extends PlaylistManager {
  _Playlists(super.storage, super.catalogDb);

  final movies = <String>[];
  final shows = <String>[];
  final _open = <String, Completer<void>>{};

  /// The movies of [word] answer now.
  void answer(String word) => _open.remove(word)!.complete();

  @override
  bool get hasCatalogDb => true;

  @override
  List<Channel> visibleChannels(
          {String? playlistId, String? groupTitle, required String category}) =>
      const [];

  @override
  Future<List<Channel>> searchVisibleVod(String query, List<String> playlistIds,
      {int limit = 200, bool? hiddenGroups}) async {
    movies.add(query);
    await (_open[query] = Completer<void>()).future;
    return [
      Channel(
          id: 'p::$query',
          rawId: query,
          playlistId: 'p',
          name: '$query film',
          group: 'g',
          url: 'https://example.test/$query')
    ];
  }

  @override
  Future<List<XtreamSeries>> searchVisibleSeries(
      String query, List<String> playlistIds,
      {int limit = 200, bool? hiddenGroups}) async {
    shows.add(query);
    return const [];
  }
}

class _Epg extends EpgService {
  _Epg(super.storage);
}

void main() {
  testWidgets('a word typed over ends its search before the shows',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService();
    await storage.init();
    final prefs = AppPreferences(storage);
    await prefs.init();
    final catalog = CatalogDatabase();
    final playlists = _Playlists(storage, catalog);
    final hub = ArchiveService(storage);
    tester.view.physicalSize = const Size(1280, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MultiProvider(
        providers: [
          Provider<StorageService>.value(value: storage),
          Provider<CatalogDatabase>.value(value: catalog),
          ChangeNotifierProvider<AppPreferences>.value(value: prefs),
          ChangeNotifierProvider<PlaylistManager>.value(value: playlists),
          ChangeNotifierProvider<ArchiveService>.value(value: hub),
          ChangeNotifierProvider<EpgService>.value(value: _Epg(storage)),
        ],
        child: MaterialApp(
            theme: ThemeData.dark(),
            home: const SearchScreen(initialScope: 'all'))));

    Future<void> type(String text) async {
      await tester.enterText(find.byType(TextField), text);
      // Results follow the text once typing has rested (1.5 s).
      await tester.pump(const Duration(milliseconds: 1600));
      await tester.pump();
    }

    await type('dunr');
    expect(playlists.movies, ['dunr']);
    // Corrected while the first word's movies are still being read.
    await type('dune');
    expect(playlists.movies, ['dunr'], reason: 'one catalog search at a time');
    playlists.answer('dunr');
    await tester.pump();
    await tester.pump();
    expect(playlists.shows, isEmpty, reason: 'the old word stops there');
    expect(playlists.movies, ['dunr', 'dune'], reason: 'the new word is next');

    playlists.answer('dune');
    await tester.pumpAndSettle();
    expect(playlists.shows, ['dune']);
    expect(
        tester
            .widgetList<PosterCard>(find.byType(PosterCard))
            .map((p) => p.title),
        ['dune film']);

    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    playlists.dispose();
    hub.dispose();
    prefs.dispose();
  });
}
