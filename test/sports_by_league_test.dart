import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nox_iptv/l10n/l10n.dart';
import 'package:nox_iptv/models/epg_program.dart';
import 'package:nox_iptv/models/sports.dart';
import 'package:nox_iptv/screens/sports_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/game_reminders.dart';
import 'package:nox_iptv/services/goals_alerts.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/sports_service.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/viewer_profile_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:nox_iptv/utils/route_observer.dart';

class _Storage extends StorageService {
  @override
  Future<void> writeCacheFile(String name, String content) async {}
}

class _Epg extends EpgService {
  _Epg(super.storage);
  @override
  Future<double?> guideCoverageAt(DateTime at) async => null;
  @override
  Future<List<EpgProgram>> findProgrammesByTitle(
          DateTime from, DateTime to, List<String> terms) async =>
      [];
}

class _Feed extends SportsService {
  _Feed(this.games)
      : super.forTesting(MockClient((_) async => http.Response('{}', 200)));
  final List<SportsGame> games;
  @override
  bool hasReliableSchedule(SportsLeague league, DateTime day) => true;
  @override
  Future<List<SportsGame>> gamesForDay(List<SportsLeague> leagues, DateTime day,
      {Duration? slowWait}) async {
    final ids = {for (final l in leagues) l.id};
    return day.day == DateTime.now().day
        ? games.where((g) => ids.contains(g.league.id)).toList()
        : [];
  }

  @override
  Future<SportsGameSummary?> gameSummary(SportsGame game,
          {bool fresh = false}) async =>
      null;
  @override
  Future<DateTime?> nextGameStart(SportsLeague league, DateTime day) async =>
      null;
}

SportsLeague _l(String id, String name) => SportsLeague(
    id: id,
    espnPath: 'x/$id',
    name: name,
    shortName: id.toUpperCase(),
    logoUrl: '');
final _nhl = _l('nhl', 'Hockey League');
final _nfl = _l('nfl', 'Football League');
final _nba = _l('nba', 'Basketball League');

SportsGame _game(SportsLeague league, int i) => SportsGame(
      id: 'g$i',
      league: league,
      start: DateTime.now().add(Duration(minutes: 30 + i)),
      state: GameState.pre,
      statusText: 'Scheduled',
      home: SportsTeam(
          id: 'h$i',
          name: 'Home $i',
          shortName: 'Home $i',
          abbreviation: 'H$i'),
      away: SportsTeam(
          id: 'a$i',
          name: 'Away $i',
          shortName: 'Away $i',
          abbreviation: 'A$i'),
    );

/// Owner, 2026-12-10: "By league" beside See all: the section's games one
/// row per league, under each other, instead of one row to scroll.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Storage storage;
  late AppPreferences prefs;
  late PlaylistManager playlist;
  late PlaybackService playback;

  setUp(() async {
    L10n.code = 'en';
    SharedPreferences.setMockInitialValues({
      AppConstants.keySportsLeagues: ['nhl', 'nfl', 'nba'],
    });
    storage = _Storage();
    await storage.init();
    prefs = AppPreferences(storage);
    await prefs.init();
    prefs.isTelevision = true;
    playlist = PlaylistManager(storage, CatalogDatabase());
    playback = PlaybackService(storage, playlist);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMessageHandler(
        'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
        (_) async => const StandardMessageCodec().encodeMessage([null]));
    messenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (_) async => Directory.systemTemp.path);
  });

  tearDown(() {
    playback.dispose();
    playlist.dispose();
    prefs.dispose();
  });

  Future<void> open(WidgetTester tester, List<SportsGame> games) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MultiProvider(
        providers: [
          Provider<StorageService>.value(value: storage),
          ChangeNotifierProvider<AppPreferences>.value(value: prefs),
          ChangeNotifierProvider<PlaylistManager>.value(value: playlist),
          ChangeNotifierProvider<EpgService>(create: (_) => _Epg(storage)),
          ChangeNotifierProvider<PlaybackService>.value(value: playback),
          ChangeNotifierProvider<GoalsAlerts>(
              create: (_) => GoalsAlerts(storage)),
          ChangeNotifierProvider<GameReminders>(
              create: (_) => GameReminders(storage)),
          ChangeNotifierProvider<ViewerProfileService>(
              create: (_) => ViewerProfileService(storage, playlist, playback)),
        ],
        child: MaterialApp(
          navigatorObservers: [appRouteObserver],
          home: SportsScreen(home: true, service: _Feed(games)),
        )));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    await tester.runAsync(
        () async => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump(const Duration(seconds: 31));
  }

  String? focused() => FocusManager.instance.primaryFocus?.debugLabel;
  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
  }

  FocusNode node(WidgetTester tester, String label) => tester
      .widgetList<Focus>(find.byType(Focus))
      .map((f) => f.focusNode)
      .whereType<FocusNode>()
      .firstWhere((n) => n.debugLabel == label);

  final mixed = [
    _game(_nba, 1),
    _game(_nhl, 2),
    _game(_nfl, 3),
    _game(_nhl, 4),
    _game(_nfl, 5),
    _game(_nba, 6),
  ];

  testWidgets('one league: no By league chip', (tester) async {
    await open(tester, [for (var i = 0; i < 6; i++) _game(_nhl, i)]);
    expect(find.text('See all'), findsOneWidget);
    expect(find.text('By league'), findsNothing);
    await close(tester);
  });

  testWidgets('By league: one row per league, kept for the viewer',
      (tester) async {
    await open(tester, mixed);
    expect(find.text('By league'), findsOneWidget);
    expect(find.text('Hockey League'), findsNothing);
    await tester.tap(find.text('By league'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    // The viewer's league order: NHL, NFL, NBA, each under the other.
    final y = [
      for (final name in [
        'Hockey League',
        'Football League',
        'Basketball League'
      ])
        tester.getTopLeft(find.text(name)).dy
    ];
    expect(y[0] < y[1] && y[1] < y[2], isTrue);
    expect(storage.getSportsByLeague(), {'pre'});
    // The section still says all its games; See all is still there.
    expect(find.text('See all'), findsOneWidget);
    await close(tester);

    // Opened again: still by league.
    await open(tester, mixed);
    expect(find.text('Football League'), findsOneWidget);
    await tester.tap(find.text('By league'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Football League'), findsNothing);
    expect(storage.getSportsByLeague(), isEmpty);
    await close(tester);
  });

  testWidgets('remote: chips, then down and up the league rows',
      (tester) async {
    await storage.setSportsByLeague({'pre'});
    await open(tester, mixed);
    node(tester, 'sports-chip-seeall-pre').requestFocus();
    await tester.pump();
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(focused(), 'sports-chip-byleague-pre');
    await press(tester, LogicalKeyboardKey.arrowLeft);
    expect(focused(), 'sports-chip-seeall-pre');
    // Down: the first league's row (NHL, its first game), then NFL, NBA.
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(focused(), 'sports-card-nhl:g2');
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(focused(), 'sports-card-nhl:g4');
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(focused(), 'sports-card-nfl:g3');
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(focused(), 'sports-card-nba:g1');
    // Up walks back; the NHL row comes back on the game it was left on.
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(focused(), 'sports-card-nfl:g3');
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(focused(), 'sports-card-nhl:g4');
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(focused(), 'sports-chip-seeall-pre');
    // OK on By league: one row again, the chip keeps the focus.
    await press(tester, LogicalKeyboardKey.arrowRight);
    await press(tester, LogicalKeyboardKey.select);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Football League'), findsNothing);
    expect(focused(), 'sports-chip-byleague-pre');
    expect(tester.takeException(), isNull);
    await close(tester);
  });

  testWidgets('one league picked: no chip, one row', (tester) async {
    await storage.setSportsByLeague({'pre'});
    await open(tester, mixed);
    expect(find.text('Football League'), findsOneWidget);
    node(tester, 'sports-chip-league:nfl').requestFocus();
    await tester.pump();
    await press(tester, LogicalKeyboardKey.select);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('By league'), findsNothing);
    expect(find.text('Football League'), findsNothing);
    await close(tester);
  });

  testWidgets('Sports Mode: the same chip and league rows', (tester) async {
    await prefs.setSportsMode(true);
    await storage.setSportsByLeague({'pre'});
    await open(tester, mixed);
    expect(find.text('By league'), findsOneWidget);
    expect(find.text('Basketball League'), findsOneWidget);
    node(tester, 'sports-chip-byleague-pre').requestFocus();
    await tester.pump();
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(focused(), 'sports-card-nhl:g2');
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(focused(), 'sports-card-nfl:g3');
    expect(tester.takeException(), isNull);
    await close(tester);
  });
}
