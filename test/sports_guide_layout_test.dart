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
          {Duration? slowWait}) async =>
      day.day == DateTime.now().day ? games : [];
  @override
  Future<SportsGameSummary?> gameSummary(SportsGame game,
          {bool fresh = false}) async =>
      null;
  @override
  Future<DateTime?> nextGameStart(SportsLeague league, DateTime day) async =>
      null;
}

const _nhl = SportsLeague(
    id: 'nhl',
    espnPath: 'x/nhl',
    name: 'Hockey League',
    shortName: 'NHL',
    logoUrl: '');

SportsGame _game(int i) => SportsGame(
      id: 'g$i',
      league: _nhl,
      start: DateTime.now().add(Duration(minutes: 30 + i)),
      state: GameState.pre,
      statusText: 'Scheduled',
      home: SportsTeam(
          id: 'h$i',
          name: 'Home $i',
          shortName: 'Home $i',
          abbreviation: 'H$i',
          color: '98002e'),
      away: SportsTeam(
          id: 'a$i',
          name: 'Away $i',
          shortName: 'Away $i',
          abbreviation: 'A$i',
          color: '003e7e'),
    );

/// Settings > Sports Trak > Games layout = Guide, driven with the remote: one
/// row per press, a page with CH+ / CH-, never past an end.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Storage storage;
  late AppPreferences prefs;
  late PlaylistManager playlist;
  late PlaybackService playback;

  setUp(() async {
    L10n.code = 'en';
    SharedPreferences.setMockInitialValues({
      AppConstants.keySportsLeagues: ['nhl'],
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

  Future<void> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(960, 540);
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
          home: SportsScreen(
              home: true,
              service: _Feed([for (var i = 0; i < 20; i++) _game(i)])),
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

  /// The number of the row the remote is on.
  int selected(WidgetTester tester) {
    final on = [
      for (final w in tester.widgetList(find
          .byWidgetPredicate((w) => w.runtimeType.toString() == '_GuideRow')))
        if ((w as dynamic).selected as bool)
          int.parse(((w as dynamic).game as SportsGame).id.substring(1)),
    ];
    expect(on, hasLength(1), reason: 'one row is lit');
    return on.single;
  }

  testWidgets('Guide layout: Up, Down and a page at a time', (tester) async {
    await storage.setSportsLayout('guide');
    await open(tester);
    await tester.pump(const Duration(seconds: 1));

    Future<int> press(LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      return selected(tester);
    }

    // The leagues on the left, the top row, then the rows.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump(const Duration(milliseconds: 100));
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'sports-guide');
    expect(selected(tester), 0);

    for (var row = 1; row <= 12; row++) {
      expect(await press(LogicalKeyboardKey.arrowDown), row);
    }
    expect(await press(LogicalKeyboardKey.arrowUp), 11);
    expect(await press(LogicalKeyboardKey.channelDown), 17);
    expect(await press(LogicalKeyboardKey.channelDown), 19);
    expect(await press(LogicalKeyboardKey.arrowDown), 19, reason: 'the last');
    expect(await press(LogicalKeyboardKey.channelUp), 13);
    expect(await press(LogicalKeyboardKey.pageUp), 7);
    expect(await press(LogicalKeyboardKey.pageUp), 1);
    expect(await press(LogicalKeyboardKey.pageUp), 0);

    await close(tester);
  });
}
