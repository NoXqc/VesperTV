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
import 'package:nox_iptv/widgets/sports_widgets.dart';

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

/// Owner, 2026-12-23: "when scrolling to the top row (date my teams
/// highlights etc) the screen jiggle". Nothing on the page may move or change
/// size because the remote is on it.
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
              service: _Feed([for (var i = 0; i < 6; i++) _game(i)])),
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

  for (final (look, set) in <(String, void Function())>[
    ('Standard', () {}),
    (
      'Eclipse',
      () => prefs.setPalette(
          AppConstants.cyberpunkPalettes.firstWhere((p) => p.id == 'eclipse'))
    ),
    ('Quiet', () => prefs.setQuietFocus(true)),
    ('Filament', () => prefs.setFilament('black')),
  ]) {
    testWidgets('$look: the page stands still wherever the remote is',
        (tester) async {
      set();
      await open(tester);

      // Every chip's place and size, the section's title and the row's cards.
      Map<String, Rect> places() => {
            for (final e in find.byType(SportsChip).evaluate())
              'chip ${(e.widget as SportsChip).label}': tester.getRect(find
                  .descendant(
                      of: find.byWidget(e.widget),
                      matching: find.byType(AnimatedContainer))
                  .first),
            for (final e in find.text('NHL').evaluate().take(1))
              'league': tester.getRect(find.byWidget(e.widget)),
            for (final e in find.byType(ListView).evaluate())
              if ((e.widget as ListView).scrollDirection == Axis.horizontal)
                'row ${e.widget.key} ${tester.getSize(find.byWidget(e.widget)).height}':
                    tester.getRect(find.byWidget(e.widget)),
          };

      final chips = [
        for (final c in tester.widgetList<SportsChip>(find.byType(SportsChip)))
          c.focusNode,
      ].whereType<FocusNode>().toList();
      expect(chips.length, greaterThan(3));
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump(const Duration(milliseconds: 300));
      final still = places();
      expect(still.keys.where((k) => k.startsWith('row')), isNotEmpty);
      for (final node in chips) {
        node.requestFocus();
        await tester.pump();
        // Half way through the change too, not only when it is over.
        for (final ms in const [60, 200]) {
          await tester.pump(Duration(milliseconds: ms));
          expect(node.hasFocus, isTrue);
          final now = places();
          for (final MapEntry(:key, :value) in still.entries) {
            final at = now[key];
            expect(at, isNotNull, reason: '$key with ${node.debugLabel}');
            expect(at!.size.width, moreOrLessEquals(value.width, epsilon: 0.01),
                reason: '$key with the remote on ${node.debugLabel}');
            expect(at.height, moreOrLessEquals(value.height, epsilon: 0.01),
                reason: '$key with the remote on ${node.debugLabel}');
            expect(at.top, moreOrLessEquals(value.top, epsilon: 0.01),
                reason: '$key with the remote on ${node.debugLabel}');
          }
        }
      }
      await close(tester);
    });
  }
}
