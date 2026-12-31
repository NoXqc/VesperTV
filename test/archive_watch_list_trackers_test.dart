import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nox_iptv/models/archive_models.dart';
import 'package:nox_iptv/screens/archive_detail_screen.dart';
import 'package:nox_iptv/screens/archive_watch_list_screen.dart';
import 'package:nox_iptv/services/archive_cache.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/tracker_api.dart';
import 'package:nox_iptv/services/vesper_ai/watch_list.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:nox_iptv/widgets/poster_card.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'whole_card.dart';

/// Media Hub > Watch List also shows the lists a Trakt / Simkl account keeps,
/// each its own row (cillfog, Discord, 2026-12-30: "having that also display
/// on 'Watch list' tab so you could see all the watchlists in one place").
const _addon = ArchiveSource(
    manifestUrl: 'https://source.example/manifest.json',
    name: 'Source',
    catalogs: [
      ArchiveCatalog(type: ArchiveType.movie, id: 'all', name: 'All')
    ]);

/// What the accounts keep: titles by list, and how the servers answer.
class _Accounts {
  final traktMovies = <String>['Heat', 'Ronin'];
  final traktShows = <String>['Dark'];
  final simklMovies = <String>['Alien'];

  /// Titles of [traktMovies] Trakt sends without an IMDb id.
  final withoutId = <String>{};
  int status = 200;
  final asked = <String>[];

  Map<String, Object?> _title(String name) => {
        'title': name,
        'year': 1999,
        'ids': {
          if (!withoutId.contains(name))
            'imdb': 'tt${name.hashCode.abs() % 100000000}',
          'trakt': name.hashCode.abs() % 100000,
        },
      };

  http.Client get client => MockClient((req) async {
        final path = req.url.path;
        final page = int.tryParse(req.url.queryParameters['page'] ?? '') ?? 1;
        asked.add('$path${page > 1 ? '#$page' : ''}');
        List<String> pageOf(List<String> all) =>
            all.skip((page - 1) * 100).take(100).toList();
        if (status != 200) return http.Response('', status);
        Object? body;
        switch (path) {
          case '/sync/watchlist/movies':
            body = [
              for (final n in pageOf(traktMovies)) {'movie': _title(n)}
            ];
          case '/sync/watchlist/shows':
            body = [
              for (final n in pageOf(traktShows)) {'show': _title(n)}
            ];
          case '/sync/all-items/movies/plantowatch':
            body = {
              'movies': [
                for (final n in simklMovies) {'movie': _title(n)}
              ]
            };
          default:
            body = const [];
        }
        return http.Response(jsonEncode(body), 200);
      });
}

/// Saved lists in memory, all of one [age].
class _Cache extends ArchiveCache {
  Duration age = Duration.zero;
  final _saved = <String, List<ArchiveMeta>>{};
  String _key(String s, ArchiveCatalog c) => '$s|${c.type.name}|${c.id}';
  @override
  Future<List<ArchiveMeta>> read(String s, ArchiveCatalog c) async =>
      _saved[_key(s, c)] ?? const [];
  @override
  Future<DateTime?> fetchedAt(String s, ArchiveCatalog c) async =>
      _saved.containsKey(_key(s, c)) ? DateTime.now().subtract(age) : null;
  @override
  Future<void> write(String s, ArchiveCatalog c, List<ArchiveMeta> i) async =>
      _saved[_key(s, c)] = i;
  @override
  Future<void> deleteSource(String s) async {}
}

void main() {
  late StorageService storage;
  late _Accounts accounts;
  late _Cache cache;
  late ArchiveService hub;

  /// The Media Hub with [kinds] connected and their rows loaded.
  Future<void> connect(WidgetTester tester, List<TrackerKind> kinds) async {
    SharedPreferences.setMockInitialValues({
      AppConstants.keyArchiveSources: jsonEncode([_addon.toJson()]),
      AppConstants.keyArchiveCinemetaCatalog: false,
    });
    storage = StorageService();
    accounts = _Accounts();
    cache = _Cache();
    await tester.runAsync(() async {
      await storage.init();
      hub = ArchiveService(storage,
          cache: cache, trackers: TrackerApi(client: accounts.client));
      for (final kind in kinds) {
        await hub.addTracker(
            TrackerLogin(kind: kind, accessToken: 'T', userName: 'ann'));
      }
      for (var i = 0; i < 200; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
        if (!hub.refreshing) break;
      }
    });
    addTearDown(hub.dispose);
    accounts.asked.clear();
  }

  Future<void> own(String id, ArchiveType type, String name) =>
      WatchList.instance.add(
          storage,
          WatchListItem(
              hub: HubTitle(_addon.manifestUrl,
                  ArchiveMeta(id: id, type: type, name: name))));

  Future<void> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(960, 540);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MultiProvider(
      providers: [
        Provider.value(value: storage),
        ChangeNotifierProvider.value(value: hub),
      ],
      child: const MaterialApp(home: ArchiveWatchListScreen()),
    ));
    await tester.pumpAndSettle();
  }

  /// The title the remote is on.
  String focused() => FocusManager.instance.primaryFocus!.context!
      .findAncestorWidgetOfExactType<PosterCard>()!
      .title;

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pumpAndSettle();
  }

  testWidgets('own rows first, then each account list in its own row',
      (tester) async {
    await connect(tester, [TrackerKind.trakt, TrackerKind.simkl]);
    await own('tt1', ArchiveType.movie, 'Dune');
    await own('tt2', ArchiveType.series, 'Severance');
    await open(tester);

    expect(find.text('Watch List'), findsOneWidget);
    double top(String text) =>
        tester.getTopLeft(find.text(text, skipOffstage: false)).dy;
    expect(top('Movies (1)'), lessThan(top('TV Shows (1)')));
    expect(top('TV Shows (1)'), lessThan(top('Trakt watchlist · Movies')));

    // The remote: every row in turn, the card whole and its row's title on
    // screen, down and back up.
    final rows = [
      ('Dune', 'Movies (1)'),
      ('Severance', 'TV Shows (1)'),
      ('Heat', 'Trakt watchlist · Movies'),
      ('Dark', 'Trakt watchlist · TV Shows'),
      ('Alien', 'Simkl plan to watch · Movies'),
    ];
    void on((String, String) row) {
      expect(focused(), row.$1);
      final drawn = expectFocusedCardWhole(tester);
      expect(drawn.bottom, lessThanOrEqualTo(540));
      expect(tester.getTopLeft(find.text(row.$2)).dy, greaterThanOrEqualTo(56),
          reason: '${row.$2} is under the bar at the top');
    }

    on(rows.first);
    for (final row in rows.skip(1)) {
      await press(tester, LogicalKeyboardKey.arrowDown);
      on(row);
    }
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(focused(), 'Alien', reason: 'the last row');
    for (final row in rows.reversed.skip(1)) {
      await press(tester, LogicalKeyboardKey.arrowUp);
      on(row);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('OK opens the title, hold OK = the Media Hub menu, not Done',
      (tester) async {
    await connect(tester, [TrackerKind.trakt]);
    await open(tester);
    // Nothing of one's own: the Trakt rows alone, with the remote.
    expect(focused(), 'Heat');
    expect(find.textContaining('Nothing on your watch list'), findsNothing);
    expect(find.textContaining('Hold OK on a title'), findsNothing);
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(focused(), 'Ronin');

    await tester.longPress(find.text('Ronin'));
    await tester.pumpAndSettle();
    expect(find.text('Mark as watched'), findsOneWidget);
    expect(find.text('Mark as done'), findsNothing);
    expect(find.text('Remove from watch list'), findsNothing);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Mark as watched'), findsNothing);

    await press(tester, LogicalKeyboardKey.arrowLeft);
    expect(focused(), 'Heat');
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(ArchiveDetailScreen), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('no account: the page as before', (tester) async {
    await connect(tester, const []);
    await open(tester);
    expect(find.textContaining('Nothing on your watch list'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(accounts.asked, isEmpty);
  });

  testWidgets('a title added on Trakt since is there, 5 minutes on',
      (tester) async {
    await connect(tester, [TrackerKind.trakt]);
    accounts.traktMovies.insert(0, 'Casino');
    // Just read: not asked again (only for a next page, as in the tab).
    await open(tester);
    expect(accounts.asked, isNot(contains('/sync/watchlist/movies')));
    expect(find.text('Casino'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    accounts.asked.clear();

    cache.age = const Duration(minutes: 6);
    await open(tester);
    expect(
        accounts.asked,
        containsAllInOrder(
            ['/sync/watchlist/movies', '/sync/watchlist/shows']));
    expect(find.text('Casino'), findsOneWidget);
  });

  testWidgets('Trakt not answering: the lists stay', (tester) async {
    await connect(tester, [TrackerKind.trakt]);
    accounts.status = 503;
    cache.age = const Duration(hours: 1);
    await open(tester);
    expect(accounts.asked, isNotEmpty);
    expect(find.text('Heat'), findsOneWidget);
    expect(find.text('Dark'), findsOneWidget);
  });

  testWidgets('hidden in Movies or renamed there: still here, by that name',
      (tester) async {
    await connect(tester, [TrackerKind.trakt]);
    final row = hub.trackerWatchListRows().first;
    await hub.setRowFlag(row.key, 'hidden', true);
    await hub.renameRow(row.key, 'My Trakt');
    expect(hub.rows(ArchiveType.movie).map((r) => r.key),
        isNot(contains(row.key)));
    await open(tester);
    expect(find.text('My Trakt · Movies'), findsOneWidget);
    expect(find.text('Trakt watchlist · TV Shows'), findsOneWidget);
  });

  testWidgets('an account off for this profile has no row', (tester) async {
    await connect(tester, [TrackerKind.trakt]);
    await hub.setEnabled(
        hub.sources.singleWhere((s) => s.tracker != null), false);
    await open(tester);
    expect(find.text('Trakt watchlist · Movies'), findsNothing);
  });

  testWidgets('a list over 100 titles goes on past one without an IMDb id',
      (tester) async {
    await connect(tester, [TrackerKind.trakt]);
    accounts.traktMovies
      ..clear()
      ..addAll([for (var i = 0; i < 250; i++) 'Film $i']);
    accounts.withoutId.add('Film 5');
    cache.age = const Duration(minutes: 6);
    await open(tester);
    expect(accounts.asked, contains('/sync/watchlist/movies#2'));
    ArchiveRow movies() => hub.trackerWatchListRows().first;
    expect(movies().items, hasLength(199));
    await hub.loadMore(movies());
    expect(movies().items, hasLength(249));
    expect(movies().items.last.name, 'Film 249');
  });
}
