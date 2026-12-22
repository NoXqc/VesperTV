// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/sports.dart';
import 'package:nox_iptv/models/v_pulse.dart';
import 'package:nox_iptv/services/sports_channel_matcher.dart';
import 'package:nox_iptv/screens/walkthrough/walkthrough_motion.dart';
import 'package:nox_iptv/utils/time_format.dart';
import 'package:nox_iptv/widgets/v_pulse/pulse_card.dart';
import 'package:nox_iptv/widgets/v_pulse/pulse_menu.dart';
import 'package:nox_iptv/widgets/v_pulse/pulse_screen_light.dart';
import 'package:nox_iptv/widgets/v_pulse/pulse_strip.dart';

class _FakePulseController extends ChangeNotifier implements PulseController {
  _FakePulseController({
    List<PulseGame> games = const [],
    String? playingId,
    String? targetId,
    bool stripVisible = true,
    bool hideScores = false,
  })  : _games = List.of(games),
        _playingId = playingId,
        _targetId = targetId,
        _stripVisible = stripVisible,
        _hideScores = hideScores;

  List<PulseGame> _games;
  String? _playingId;
  String? _targetId;
  bool _stripVisible;
  bool _hideScores;
  final ValueNotifier<double> _rest = ValueNotifier<double>(0);

  final List<int> steps = [];
  int goNowCalls = 0;
  int goHomeCalls = 0;
  int leaveCalls = 0;
  final List<String> pinnedIds = [];
  final List<String> hiddenIds = [];
  final List<String> statsIds = [];
  final List<List<String>> multiviewCalls = [];

  @override
  List<PulseGame> get games => _games;

  set games(List<PulseGame> value) {
    _games = List.of(value);
    notifyListeners();
  }

  @override
  String? get playingId => _playingId;

  set playingId(String? value) {
    _playingId = value;
    notifyListeners();
  }

  @override
  String? get targetId => _targetId;

  set targetId(String? value) {
    _targetId = value;
    notifyListeners();
  }

  @override
  ValueListenable<double> get rest => _rest;

  set restValue(double v) => _rest.value = v;

  @override
  bool get stripVisible => _stripVisible;

  set stripVisible(bool value) {
    _stripVisible = value;
    notifyListeners();
  }

  @override
  bool get hideScores => _hideScores;

  set hideScores(bool value) {
    _hideScores = value;
    notifyListeners();
  }

  @override
  void step(int by) => steps.add(by);

  @override
  void goNow() => goNowCalls++;

  @override
  void showStrip() {
    _stripVisible = true;
    notifyListeners();
  }

  @override
  void hideStrip() {
    _stripVisible = false;
    notifyListeners();
  }

  @override
  void goHome() => goHomeCalls++;

  @override
  void pin(String id) => pinnedIds.add(id);

  @override
  void hide(String id) => hiddenIds.add(id);

  @override
  void leave() => leaveCalls++;

  @override
  void openStats(String id) => statsIds.add(id);

  @override
  void openInMultiview(List<String> ids) => multiviewCalls.add(List.of(ids));

  final Map<String, Channel> chosen = {};

  @override
  Channel? channelOf(String id) =>
      chosen[id] ??
      games.where((g) => g.id == id).firstOrNull?.live.matches.first.channel;

  @override
  void chooseChannel(String id, Channel channel) => chosen[id] = channel;

  @override
  void dispose() {
    _rest.dispose();
    super.dispose();
  }
}

SportsLeague _league(String id) => kSportsLeagues.firstWhere((l) => l.id == id);

SportsTeam _team(
  String id,
  String shortName,
  String abbr, {
  String? score,
  String? color,
  String? altColor,
  String? logoUrl,
}) =>
    SportsTeam(
      id: id,
      name: shortName,
      shortName: shortName,
      abbreviation: abbr,
      score: score,
      color: color,
      altColor: altColor,
      logoUrl: logoUrl,
    );

PulseGame _pulseGame({
  required String id,
  String leagueId = 'eng.1',
  required SportsTeam home,
  required SportsTeam away,
  GameState state = GameState.live,
  String statusText = "73'",
  DateTime? start,
  PulseBadge? badge,
  bool pinned = false,
}) {
  final game = SportsGame(
    id: id,
    league: _league(leagueId),
    start: start ?? DateTime.utc(2026, 12, 21, 20, 0),
    state: state,
    statusText: statusText,
    home: home,
    away: away,
  );
  final channel = Channel(
    id: 'pl1:ch_$id',
    rawId: 'ch_$id',
    playlistId: 'pl1',
    name: 'Sports $id',
    url: 'https://example.invalid/$id.ts',
    group: 'Sports',
  );
  final live = (
    game: game,
    matches: [ChannelMatch(channel, MatchReason.name, 100)],
  );
  return PulseGame(live: live, badge: badge, pinned: pinned);
}

/// The menu is one row that scrolls sideways.
Future<void> _tapMenu(WidgetTester tester, Finder button) async {
  await tester.ensureVisible(button);
  await tester.pump();
  await tester.tap(button);
}

Widget _app(Widget child, {Size size = const Size(960, 540)}) {
  return MaterialApp(
    theme: ThemeData.dark(useMaterial3: true),
    home: MediaQuery(
      data: MediaQueryData(size: size),
      child: Scaffold(backgroundColor: Colors.black, body: child),
    ),
  );
}

class _StatsOpens extends _FakePulseController {
  _StatsOpens({super.games, super.playingId});
  late BuildContext ctx;
  @override
  void openStats(String id) {
    showDialog<void>(
        context: ctx,
        builder: (_) => const Material(child: Text('STATS WINDOW')));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    TimeFormat.use24h = true;
  });

  group('PulseCard', () {
    testWidgets(
      'handles Man United, DET, 0, 124, missing logos, missing colours, and same colours',
      (tester) async {
        // Soccer: Man United (home, first) vs Liverpool (away, second), 0 - 0,
        // missing logos & missing colours (TeamCardColors.of == null -> plain).
        final soccer = _pulseGame(
          id: 'soc1',
          leagueId: 'eng.1',
          home: _team('mu', 'Man United', 'MUN', score: '0'),
          away: _team('liv', 'Liverpool', 'LIV', score: '0'),
          statusText: "90'+4'",
          badge: PulseBadge.finalMinutes,
          pinned: true,
        );
        // NBA: DET (away, first) at CHI (home, second), 124 - 119,
        // same primary red colour so TeamCardColors picks an alternate.
        final nba = _pulseGame(
          id: 'nba1',
          leagueId: 'nba',
          away: _team(
            'det',
            'DET',
            'DET',
            score: '124',
            color: 'ce1141',
            altColor: '1d42ba',
          ),
          home: _team(
            'chi',
            'CHI',
            'CHI',
            score: '119',
            color: 'ce1141',
            altColor: '000000',
          ),
          statusText: '1:12 - 4th',
          badge: PulseBadge.close,
        );

        await tester.pumpWidget(_app(Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            PulseCard(
              game: soccer,
              isPlaying: true,
              isTarget: false,
              hideScores: false,
            ),
            const SizedBox(width: 10),
            PulseCard(
              game: nba,
              isPlaying: false,
              isTarget: false,
              hideScores: false,
            ),
          ],
        )));

        expect(tester.takeException(), isNull);
        expect(find.text('Man United'), findsOneWidget);
        expect(find.text('Liverpool'), findsOneWidget);
        expect(find.text('0'), findsNWidgets(2));
        expect(find.text("90'+4'"), findsOneWidget);
        expect(find.text('FINAL MIN'), findsOneWidget);
        expect(find.byIcon(Icons.push_pin_rounded), findsOneWidget);
        // Missing logo falls back to initials.
        expect(find.text('MUN'), findsOneWidget);
        expect(find.text('LIV'), findsOneWidget);

        expect(find.text('DET'), findsNWidgets(2)); // label + fallback initials
        expect(find.text('124'), findsOneWidget);
        expect(find.text('119'), findsOneWidget);
        expect(find.text('CLOSE'), findsOneWidget);

        // Soccer reads home first (Man United above Liverpool);
        // NBA reads away first (DET above CHI).
        expect(
          tester.getTopLeft(find.text('Man United')).dy,
          lessThan(tester.getTopLeft(find.text('Liverpool')).dy),
        );
        expect(
          tester.getTopLeft(find.text('DET').first).dy,
          lessThan(tester.getTopLeft(find.text('CHI').first).dy),
        );
      },
    );

    test('pulseBadgeLabel matches section 3b per sport and respects hideScores',
        () {
      final soccer = _league('eng.1');
      final nfl = _league('nfl');
      final nhl = _league('nhl');
      final nba = _league('nba');

      expect(pulseBadgeLabel(PulseBadge.penalties, soccer, hideScores: false),
          'PENALTIES');
      expect(pulseBadgeLabel(PulseBadge.penalties, nhl, hideScores: false),
          'SHOOTOUT');
      expect(pulseBadgeLabel(PulseBadge.scored, soccer, hideScores: false),
          'GOAL');
      expect(
          pulseBadgeLabel(PulseBadge.scored, nhl, hideScores: false), 'GOAL');
      expect(
          pulseBadgeLabel(PulseBadge.scored, nfl, hideScores: false), 'SCORE');
      expect(pulseBadgeLabel(PulseBadge.overtime, soccer, hideScores: false),
          'EXTRA TIME');
      expect(
          pulseBadgeLabel(PulseBadge.overtime, nfl, hideScores: false), 'OT');
      expect(
          pulseBadgeLabel(PulseBadge.overtime, nhl, hideScores: false), 'OT');
      expect(
          pulseBadgeLabel(PulseBadge.overtime, nba, hideScores: false), 'OT');
      expect(pulseBadgeLabel(PulseBadge.redZone, nfl, hideScores: false),
          'RED ZONE');
      expect(pulseBadgeLabel(PulseBadge.redCard, soccer, hideScores: false),
          'RED CARD');
      expect(pulseBadgeLabel(PulseBadge.halftime, soccer, hideScores: false),
          'HALF-TIME');
      expect(pulseBadgeLabel(PulseBadge.halftime, nhl, hideScores: false),
          'INTERMISSION');
      expect(pulseBadgeLabel(PulseBadge.halftime, nfl, hideScores: false),
          'HALFTIME');
      expect(pulseBadgeLabel(PulseBadge.halftime, nba, hideScores: false),
          'HALFTIME');
      expect(pulseBadgeLabel(PulseBadge.ended, soccer, hideScores: false),
          'FINAL');

      // Hide scores suppresses every badge EXCEPT FINAL.
      for (final b in PulseBadge.values) {
        final label = pulseBadgeLabel(b, soccer, hideScores: true);
        if (b == PulseBadge.ended) {
          expect(label, 'FINAL');
        } else {
          expect(label, isNull, reason: 'Badge $b must hide when hideScores');
        }
      }
    });

    testWidgets('hideScores hides score, clock, and badges except FINAL',
        (tester) async {
      final liveGoal = _pulseGame(
        id: 'soc-live',
        leagueId: 'eng.1',
        home: _team('ars', 'Arsenal', 'ARS', score: '2', color: 'ef0107'),
        away: _team('che', 'Chelsea', 'CHE', score: '1', color: '034694'),
        statusText: "78'",
        badge: PulseBadge.scored,
      );
      final finished = _pulseGame(
        id: 'nhl-fin',
        leagueId: 'nhl',
        away: _team('mtl', 'Canadiens', 'MTL', score: '4', color: 'af1e2d'),
        home: _team('bos', 'Bruins', 'BOS', score: '3', color: 'ffb81c'),
        state: GameState.post,
        statusText: 'Final',
        badge: PulseBadge.ended,
      );

      await tester.pumpWidget(_app(Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          PulseCard(
            game: liveGoal,
            isPlaying: true,
            isTarget: false,
            hideScores: true,
          ),
          PulseCard(
            game: finished,
            isPlaying: false,
            isTarget: false,
            hideScores: true,
          ),
        ],
      )));

      // No scores, no clock, no GOAL badge.
      expect(find.text('2'), findsNothing);
      expect(find.text('1'), findsNothing);
      expect(find.text('4'), findsNothing);
      expect(find.text('3'), findsNothing);
      expect(find.text("78'"), findsNothing);
      expect(find.text('GOAL'), findsNothing);
      // FINAL stays visible even with Hide scores on.
      expect(find.text('FINAL'), findsOneWidget);
      // Team names stay visible.
      expect(find.text('Arsenal'), findsOneWidget);
      expect(find.text('Canadiens'), findsOneWidget);
    });

    testWidgets(
      'pulses once only on transition to PulseBadge.scored; never on first mount or basketball score change',
      (tester) async {
        // 1. Card first appearing with PulseBadge.scored must NOT pulse.
        final initialScored = _pulseGame(
          id: 'soc-first',
          leagueId: 'eng.1',
          home: _team('ars', 'Arsenal', 'ARS', score: '1', color: 'ef0107'),
          away: _team('che', 'Chelsea', 'CHE', score: '0', color: '034694'),
          badge: PulseBadge.scored,
        );
        await tester.pumpWidget(_app(PulseCard(
          game: initialScored,
          isPlaying: false,
          isTarget: false,
          hideScores: false,
        )));
        await tester.pump(const Duration(milliseconds: 200));
        expect(
          find.byKey(const ValueKey('pulse-score-flash-eng.1:soc-first')),
          findsNothing,
        );

        // 2. Basketball score change without PulseBadge.scored must NOT pulse.
        final bball1 = _pulseGame(
          id: 'nba-1',
          leagueId: 'nba',
          away: _team('bos', 'Celtics', 'BOS', score: '98', color: '007a33'),
          home: _team('lal', 'Lakers', 'LAL', score: '96', color: '552583'),
          statusText: '2:10 - 4th',
          badge: PulseBadge.close,
        );
        await tester.pumpWidget(_app(PulseCard(
          game: bball1,
          isPlaying: false,
          isTarget: false,
          hideScores: false,
        )));
        final bball2 = _pulseGame(
          id: 'nba-1',
          leagueId: 'nba',
          away: _team('bos', 'Celtics', 'BOS', score: '101', color: '007a33'),
          home: _team('lal', 'Lakers', 'LAL', score: '96', color: '552583'),
          statusText: '1:58 - 4th',
          badge: PulseBadge.close,
        );
        await tester.pumpWidget(_app(PulseCard(
          game: bball2,
          isPlaying: false,
          isTarget: false,
          hideScores: false,
        )));
        await tester.pump(const Duration(milliseconds: 200));
        expect(
          find.byKey(const ValueKey('pulse-score-flash-nba:nba-1')),
          findsNothing,
        );

        // 3. Soccer card transitioning to PulseBadge.scored DOES pulse once and stops.
        final socBefore = _pulseGame(
          id: 'soc-goal',
          leagueId: 'eng.1',
          home: _team('ars', 'Arsenal', 'ARS', score: '1', color: 'ef0107'),
          away: _team('che', 'Chelsea', 'CHE', score: '1', color: '034694'),
          badge: null,
        );
        await tester.pumpWidget(_app(PulseCard(
          game: socBefore,
          isPlaying: false,
          isTarget: false,
          hideScores: false,
        )));
        final socAfter = _pulseGame(
          id: 'soc-goal',
          leagueId: 'eng.1',
          home: _team('ars', 'Arsenal', 'ARS', score: '2', color: 'ef0107'),
          away: _team('che', 'Chelsea', 'CHE', score: '1', color: '034694'),
          badge: PulseBadge.scored,
        );
        await tester.pumpWidget(_app(PulseCard(
          game: socAfter,
          isPlaying: false,
          isTarget: false,
          hideScores: false,
        )));
        await tester.pump(const Duration(milliseconds: 250));
        expect(
          find.byKey(const ValueKey('pulse-score-flash-eng.1:soc-goal')),
          findsOneWidget,
        );
        // Settles cleanly (not repeating).
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('pulse-score-flash-eng.1:soc-goal')),
          findsNothing,
        );
      },
    );

    testWidgets('shows Starts HH:MM for upcoming games and No signal when set',
        (tester) async {
      final upcoming = _pulseGame(
        id: 'pre-1',
        leagueId: 'nhl',
        away: _team('tor', 'TOR', 'TOR', color: '00205b'),
        home: _team('mtl', 'MTL', 'MTL', color: 'af1e2d'),
        state: GameState.pre,
        statusText: '',
        start: DateTime(2026, 12, 21, 20, 0).toUtc(),
      );
      await tester.pumpWidget(_app(Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          PulseCard(
            game: upcoming,
            isPlaying: false,
            isTarget: false,
            hideScores: false,
          ),
          PulseCard(
            game: upcoming,
            isPlaying: false,
            isTarget: false,
            hideScores: false,
            noSignal: true,
          ),
        ],
      )));

      expect(find.text('Starts 20:00'), findsOneWidget);
      expect(find.text('No signal'), findsOneWidget);
    });
  });

  group('PulseStrip', () {
    List<PulseGame> eightGames() => [
          for (var i = 0; i < 8; i++)
            _pulseGame(
              id: 'g$i',
              leagueId: 'nhl',
              away:
                  _team('a$i', 'Away $i', 'A$i', score: '$i', color: '1d428a'),
              home: _team('h$i', 'Home $i', 'H$i',
                  score: '${i + 1}', color: 'c8102e'),
              statusText: '12:0$i - 2nd',
            ),
        ];

    testWidgets(
      'shows at most 5 cards in view, follows targetId with jumpTo, draws rest bar, hides with stripVisible, and catches no keys',
      (tester) async {
        final games = eightGames();
        final controller = _FakePulseController(
          games: games,
          playingId: games[0].id,
          targetId: games[1].id,
          stripVisible: true,
        );
        addTearDown(controller.dispose);

        final playerFocus = FocusNode();
        addTearDown(playerFocus.dispose);
        final receivedKeys = <LogicalKeyboardKey>[];

        await tester.pumpWidget(_app(
          Focus(
            focusNode: playerFocus,
            autofocus: true,
            onKeyEvent: (_, event) {
              if (event is KeyDownEvent) receivedKeys.add(event.logicalKey);
              return KeyEventResult.handled;
            },
            child: Stack(
              children: [
                const Positioned.fill(child: ColoredBox(color: Colors.black)),
                PulseStrip(
                  controller: controller,
                  noSignalIds: {games[2].id},
                ),
              ],
            ),
          ),
          size: const Size(1920, 1080),
        ));
        await tester.pump();

        // No live BackdropFilter over video.
        expect(find.byType(BackdropFilter), findsNothing);

        // Even on a 1920px viewport, the strip viewport shows at most 5 cards.
        final listView = find.byType(ListView);
        expect(listView, findsOneWidget);
        final listWidth = tester.getSize(listView).width;
        final cardWidth = tester.getSize(find.byType(PulseCard).first).width;
        final expectedMaxViewport = 5 * cardWidth + 4 * PulseStrip.cardGap;
        expect(listWidth, lessThanOrEqualTo(expectedMaxViewport + 0.5));

        // No signal badge appears on games[2].
        expect(find.text('No signal'), findsOneWidget);

        // Rest progress bar reflects controller.rest on the target card.
        controller.restValue = 0.6;
        await tester.pump();
        final bar = tester.widget<FractionallySizedBox>(
          find.byType(FractionallySizedBox),
        );
        expect(bar.widthFactor, closeTo(0.6, 0.001));

        // Moving targetId to card #7 jumps the horizontal scroll so card #7 is in view.
        final scrollable =
            tester.state<ScrollableState>(find.byType(Scrollable));
        expect(scrollable.position.pixels, 0.0);
        controller.targetId = games[7].id;
        await tester.pump();
        await tester.pump();
        expect(scrollable.position.pixels, greaterThan(0));
        expect(
          find.byKey(ValueKey('pulse-card-${games[7].id}')),
          findsOneWidget,
        );

        // Moving targetId back to card #0 jumps back to 0.
        controller.targetId = games[0].id;
        await tester.pump();
        await tester.pump();
        expect(scrollable.position.pixels, 0.0);

        // Strip catches NO keys: player FocusNode receives arrow + Enter keys.
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        expect(receivedKeys, [
          LogicalKeyboardKey.arrowRight,
          LogicalKeyboardKey.arrowLeft,
          LogicalKeyboardKey.enter,
        ]);

        // Hiding strip removes all cards from paint.
        controller.stripVisible = false;
        await tester.pump();
        expect(find.byType(PulseCard), findsNothing);

        // Showing strip restores it.
        controller.stripVisible = true;
        await tester.pump();
        expect(find.byType(PulseCard), findsWidgets);
      },
    );

    testWidgets('empty games with nextGameStart renders upcoming notice',
        (tester) async {
      final controller =
          _FakePulseController(games: const [], stripVisible: true);
      addTearDown(controller.dispose);

      await tester.pumpWidget(_app(PulseStrip(
        controller: controller,
        nextGameStart: DateTime(2026, 12, 21, 19, 30).toUtc(),
      )));

      expect(find.text('Next game starts at 19:30'), findsOneWidget);
    });
  });

  group('PulseMenu', () {
    PulseGame liveGame(String id, {PulseBadge? badge, bool pinned = false}) =>
        _pulseGame(
          id: id,
          leagueId: 'eng.1',
          home: _team('h_$id', 'Home $id', 'H$id', score: '2', color: 'ef0107'),
          away: _team('a_$id', 'Away $id', 'A$id', score: '1', color: '034694'),
          statusText: badge == PulseBadge.ended ? 'Final' : "75'",
          state: badge == PulseBadge.ended ? GameState.post : GameState.live,
          badge: badge,
          pinned: pinned,
        );

    testWidgets(
      'shows phase 1 choices, omits Auto Pulse, gates Highlights on ended + callback, and invokes actions',
      (tester) async {
        final g1 = liveGame('1', badge: PulseBadge.close);
        final g2 = liveGame('2', badge: PulseBadge.ended);
        final controller = _FakePulseController(
          games: [g1, g2],
          playingId: g1.id,
        );
        addTearDown(controller.dispose);

        var closed = 0;
        final highlightIds = <String>[];

        // Live game: Highlights hidden even when callback is provided.
        await tester.pumpWidget(_app(Center(
          child: PulseMenu(
            controller: controller,
            game: g1,
            onHighlights: highlightIds.add,
            onClose: () => closed++,
          ),
        )));
        await tester.pump();

        expect(find.byType(BackdropFilter), findsNothing);
        expect(find.text('Add to Multiview'), findsOneWidget);
        expect(find.text('Game stats'), findsOneWidget);
        expect(find.text('Pin as main game'), findsOneWidget);
        expect(find.text('Hide this game'), findsOneWidget);
        expect(find.text('Highlights'), findsNothing);
        expect(find.textContaining('Auto Pulse'), findsNothing);

        // Press Game stats -> calls openStats and closes.
        await _tapMenu(tester, find.byKey(const ValueKey('pulse-menu-stats')));
        await tester.pump();
        expect(controller.statsIds, [g1.id]);
        expect(closed, 1);

        // Ended game with null onHighlights (App Store build): Highlights hidden.
        await tester.pumpWidget(_app(Center(
          child: PulseMenu(
            controller: controller,
            game: g2,
            onHighlights: null,
            onClose: () => closed++,
          ),
        )));
        await tester.pump();
        expect(find.text('Highlights'), findsNothing);

        // Ended game WITH onHighlights: Highlights shown and invokes callback.
        await tester.pumpWidget(_app(Center(
          child: PulseMenu(
            controller: controller,
            game: g2,
            onHighlights: highlightIds.add,
            onClose: () => closed++,
          ),
        )));
        await tester.pump();
        expect(find.text('Highlights'), findsOneWidget);
        await _tapMenu(
            tester, find.byKey(const ValueKey('pulse-menu-highlights')));
        await tester.pump();
        expect(highlightIds, [g2.id]);
        expect(closed, 2);

        // Pin and Hide actions.
        await _tapMenu(tester, find.byKey(const ValueKey('pulse-menu-pin')));
        await tester.pump();
        expect(controller.pinnedIds, [g2.id]);

        await _tapMenu(tester, find.byKey(const ValueKey('pulse-menu-hide')));
        await tester.pump();
        expect(controller.hiddenIds, [g2.id]);
      },
    );

    testWidgets(
      'Add to Multiview ticks multiple games and calls openInMultiview; Back steps back then closes',
      (tester) async {
        final g1 = liveGame('1');
        final g2 = liveGame('2');
        final g3 = liveGame('3');
        final controller = _FakePulseController(
          games: [g1, g2, g3],
          playingId: g1.id,
        );
        addTearDown(controller.dispose);

        var closed = 0;
        await tester.pumpWidget(_app(Center(
          child: PulseMenu(
            controller: controller,
            game: g1,
            onClose: () => closed++,
          ),
        )));
        await tester.pump();

        // Enter Add to Multiview sub-view.
        await _tapMenu(
            tester, find.byKey(const ValueKey('pulse-menu-multiview')));
        await tester.pump();
        expect(find.byKey(const ValueKey('pulse-menu-mv-confirm')),
            findsOneWidget);

        // Back returns to main menu (does NOT close).
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        expect(closed, 0);
        expect(find.byKey(const ValueKey('pulse-menu-stats')), findsOneWidget);

        // Re-enter Multiview, tick g2 and g3, confirm.
        await _tapMenu(
            tester, find.byKey(const ValueKey('pulse-menu-multiview')));
        await tester.pump();
        await _tapMenu(tester, find.byKey(ValueKey('pulse-menu-mv-${g2.id}')));
        await tester.pump();
        await _tapMenu(tester, find.byKey(ValueKey('pulse-menu-mv-${g3.id}')));
        await tester.pump();
        await _tapMenu(
            tester, find.byKey(const ValueKey('pulse-menu-mv-confirm')));
        await tester.pump();

        expect(controller.multiviewCalls, [
          [g1.id, g2.id, g3.id],
        ]);
        expect(closed, 1);
      },
    );

    testWidgets(
      'Leagues uses caller filterChoices even when controller.games only has one league',
      (tester) async {
        final g1 = liveGame('1'); // only eng.1 in controller.games
        final controller = _FakePulseController(
          games: [g1],
          playingId: g1.id,
        );
        addTearDown(controller.dispose);

        const choices = [
          PulseFilterChoice(id: 'all', label: 'All leagues'),
          PulseFilterChoice(
            id: 'eng.1',
            label: 'Favourite league',
            subtitle: 'EPL',
            starred: true,
          ),
          PulseFilterChoice(id: 'nhl', label: 'NHL'),
        ];
        final picked = <String>[];
        var closed = 0;

        await tester.pumpWidget(_app(Center(
          child: PulseMenu(
            controller: controller,
            game: g1,
            filterChoices: choices,
            selectedFilterId: 'eng.1',
            onFilter: picked.add,
            onClose: () => closed++,
          ),
        )));
        await tester.pump();

        expect(find.text('Leagues'), findsOneWidget);
        expect(find.text('EPL'), findsOneWidget);

        await _tapMenu(tester, find.byKey(const ValueKey('pulse-menu-filter')));
        await tester.pump();

        // Starred favourite league uses the star icon; NHL and All leagues appear.
        expect(find.text('All leagues'), findsOneWidget);
        expect(find.text('Favourite league'), findsOneWidget);
        expect(find.byIcon(Icons.star_rounded), findsOneWidget);
        expect(find.text('NHL'), findsOneWidget);

        await _tapMenu(
            tester, find.byKey(const ValueKey('pulse-menu-filter-nhl')));
        await tester.pump();
        expect(picked, ['nhl']);
        expect(closed, 1);
      },
    );

    testWidgets(
      'filter-only PulseMenu (game == null) opens directly on Leagues picker',
      (tester) async {
        final controller = _FakePulseController(games: const []);
        addTearDown(controller.dispose);

        const choices = [
          PulseFilterChoice(id: '', label: 'All leagues'),
          PulseFilterChoice(
            id: 'nhl',
            label: 'Favourite league',
            subtitle: 'NHL',
            starred: true,
          ),
        ];
        final picked = <String>[];
        var closed = 0;

        await tester.pumpWidget(_app(Center(
          child: PulseMenu(
            controller: controller,
            game: null,
            filterChoices: choices,
            selectedFilterId: 'nhl',
            onFilter: picked.add,
            onClose: () => closed++,
          ),
        )));
        await tester.pump();

        expect(find.text('Leagues'), findsOneWidget);
        expect(find.text('All leagues'), findsOneWidget);
        expect(find.text('Favourite league'), findsOneWidget);
        expect(find.byIcon(Icons.star_rounded), findsOneWidget);

        await _tapMenu(
            tester, find.byKey(const ValueKey('pulse-menu-filter-')));
        await tester.pump();
        expect(picked, ['']);
        expect(closed, 1);
      },
    );

    testWidgets(
      'keeps menu open on last data and preserves focus when the game disappears while open',
      (tester) async {
        final g1 = liveGame('1');
        final g2 = liveGame('2');
        final controller = _FakePulseController(
          games: [g1, g2],
          playingId: g1.id,
        );
        addTearDown(controller.dispose);

        var closed = 0;
        await tester.pumpWidget(_app(Center(
          child: PulseMenu(
            controller: controller,
            game: g1,
            onClose: () => closed++,
          ),
        )));
        await tester.pump();

        // From Add to Multiview to Game stats.
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump();
        final focusedBefore = FocusManager.instance.primaryFocus;
        expect(focusedBefore, isNotNull);

        // Remove g1 from controller.games while the menu is open.
        controller.games = [g2];
        await tester.pump();

        // Menu remains open showing g1's last data, and focus stays put.
        expect(closed, 0);
        expect(find.text('Home 1 vs Away 1'), findsOneWidget);
        expect(FocusManager.instance.primaryFocus, same(focusedBefore));

        // Back from main menu closes it cleanly.
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        expect(closed, 1);
      },
    );
  });

  testWidgets('the menu is a pill over the cards, the match stays clear',
      (tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final games = [
      for (var i = 1; i <= 9; i++)
        _pulseGame(
            id: '$i',
            home: _team('h$i', 'Home $i', 'HOM', score: '0'),
            away: _team('a$i', 'Away $i', 'AWA', score: '0'))
    ];
    final c = _StatsOpens(games: games, playingId: games.first.id);
    addTearDown(c.dispose);
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) {
      c.ctx = context;
      return PulseStrip(controller: c);
    })));
    await tester.pumpAndSettle();
    showPulseMenu(c.ctx, controller: c, game: games.first);
    await tester.pumpAndSettle();
    Finder button(String key) => find.byKey(ValueKey('pulse-menu-$key'));
    bool on(String key) => tester
        .widget<InkWell>(
            find.descendant(of: button(key), matching: find.byType(InkWell)))
        .focusNode!
        .hasFocus;
    Future<void> press(LogicalKeyboardKey k) async {
      await tester.sendKeyEvent(k);
      await tester.pumpAndSettle();
    }

    final menu = tester.getRect(find.byType(PulseMenu));
    expect(menu.top, greaterThan(540 * .6));
    expect(menu.bottom,
        lessThanOrEqualTo(tester.getRect(find.byType(PulseCard).first).top));
    expect(
        tester
                .widgetList<ModalBarrier>(find.byType(ModalBarrier))
                .last
                .color
                ?.a ??
            0,
        0);

    // Left / Right along the row and round its end; Up / Down do nothing.
    expect(on('multiview'), isTrue);
    await press(LogicalKeyboardKey.arrowDown);
    expect(on('multiview'), isTrue);
    await press(LogicalKeyboardKey.arrowLeft);
    expect(on('hide'), isTrue);
    await press(LogicalKeyboardKey.arrowRight);
    expect(on('multiview'), isTrue);

    // Nine games: the confirm button is one Left from the first, in view.
    await press(LogicalKeyboardKey.select);
    expect(on('mv-${games[1].id}'), isTrue);
    await press(LogicalKeyboardKey.select);
    for (var i = 0; i < 7; i++) {
      await press(LogicalKeyboardKey.arrowRight);
    }
    final last = tester.getRect(button('mv-${games[8].id}'));
    expect(last.right, lessThanOrEqualTo(960));
    await press(LogicalKeyboardKey.arrowRight);
    expect(on('mv-confirm'), isTrue);
    expect(tester.getRect(button('mv-confirm')).right, lessThanOrEqualTo(960));
    await press(LogicalKeyboardKey.select);
    expect(c.multiviewCalls.single, [games[0].id, games[1].id]);
    expect(find.byType(PulseMenu), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Game stats: the menu closes, the stats window stays open',
      (tester) async {
    final g = _pulseGame(
        id: '1',
        home: _team('h', 'Arsenal', 'ARS', score: '1'),
        away: _team('a', 'Chelsea', 'CHE', score: '0'));
    final c = _StatsOpens(games: [g], playingId: g.id);
    addTearDown(c.dispose);
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) {
      c.ctx = context;
      return const Scaffold();
    })));
    showPulseMenu(c.ctx, controller: c, game: g);
    await tester.pumpAndSettle();
    await _tapMenu(tester, find.byKey(const ValueKey('pulse-menu-stats')));
    await tester.pumpAndSettle();
    expect(find.text('STATS WINDOW'), findsOneWidget);
    expect(find.byType(PulseMenu), findsNothing);
  });

  testWidgets('a strip that comes back because of a goal flashes that card',
      (tester) async {
    PulseGame g(String score, PulseBadge? badge) => _pulseGame(
        id: '1',
        badge: badge,
        home: _team('h', 'Arsenal', 'ARS', score: score),
        away: _team('a', 'Chelsea', 'CHE', score: '0'));
    final c = _FakePulseController(games: [g('0', null)]);
    addTearDown(c.dispose);
    await tester.pumpWidget(_app(PulseStrip(controller: c)));
    c.hideStrip();
    await tester.pump();
    expect(find.byType(PulseCard), findsNothing);
    c._games = [g('1', PulseBadge.scored)];
    c.showStrip();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(ValueKey('pulse-score-flash-${c.games.single.id}')),
        findsOneWidget);
    await tester.pumpAndSettle();
  });

  group('the entrance and the light', () {
    final lights = find.byWidgetPredicate(
        (w) => w is CustomPaint && w.foregroundPainter is WalkthroughEdgeSweep);
    List<PulseGame> three() => [
          for (final n in ['1', '2', '3'])
            _pulseGame(
                id: n,
                home: _team('h$n', 'Home $n', 'HOM', score: '0'),
                away: _team('a$n', 'Away $n', 'AWA', score: '0'))
        ];

    testWidgets(
        'turned on: title and the cards rise; never a light round a card',
        (tester) async {
      final games = three();
      final c = _FakePulseController(games: games, playingId: games.first.id);
      addTearDown(c.dispose);
      await tester.pumpWidget(_app(PulseStrip(controller: c)));
      final strip = tester.getRect(find.byType(ListView));
      double top(int i) => tester.getRect(find.byType(PulseCard).at(i)).top;
      expect(top(0), strip.bottom, reason: 'below, before its turn');
      double shown(int i) => tester
          .widget<Opacity>(find
              .ancestor(
                  of: find.byType(PulseCard).at(i),
                  matching: find.byType(Opacity))
              .first)
          .opacity;
      expect(shown(2), 0, reason: 'nothing peeks out at the edge');
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('V-PULSE'), findsOneWidget);
      expect(lights, findsNothing);
      await tester.pump(const Duration(milliseconds: 400));
      expect([for (var i = 0; i < 3; i++) top(i)], everyElement(strip.top));
      expect([for (var i = 0; i < 3; i++) shown(i)], everyElement(1));
      // Settles = nothing repeats.
      await tester.pumpAndSettle();
      await tester.pump(PulseEntrance.total);
      await tester.pumpAndSettle();
      expect(find.text('V-PULSE'), findsNothing);
      expect(lights, findsNothing);

      // A strip that comes back is simply there.
      c.hideStrip();
      await tester.pump();
      c.showStrip();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('V-PULSE'), findsNothing);
      expect(lights, findsNothing);

      // Moving along the cards, and a card that starts to play.
      c.targetId = games[1].id;
      await tester.pump(const Duration(milliseconds: 80));
      c.targetId = games[2].id;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 160));
      await tester.pump(const Duration(milliseconds: 100));
      expect(lights, findsNothing);
      await tester.pumpAndSettle();
      c._targetId = null;
      c.playingId = games[2].id;
      await tester.pump(const Duration(milliseconds: 300));
      expect(lights, findsNothing);
    });

    testWidgets('reduced motion: the cards are there at once, no light',
        (tester) async {
      final games = three();
      final c = _FakePulseController(games: games, playingId: games.first.id);
      addTearDown(c.dispose);
      await tester.pumpWidget(MaterialApp(
          home: MediaQuery(
              data: const MediaQueryData(
                  size: Size(960, 540), disableAnimations: true),
              child: PulseStrip(controller: c))));
      await tester.pump();
      final strip = tester.getRect(find.byType(ListView));
      expect(tester.getRect(find.byType(PulseCard).first).top, strip.top);
      await tester.pump(const Duration(milliseconds: 500));
      expect(lights, findsNothing);
      await tester.pump(PulseEntrance.total);
    });

    testWidgets('the screen light: once, and even on every screen shape',
        (tester) async {
      // TV, ultrawide, phone upright, 4:3: one lap along all four edges.
      for (final size in const [
        Size(1920, 1080),
        Size(960, 540),
        Size(3440, 1440),
        Size(412, 915),
        Size(1024, 768)
      ]) {
        final edges = PulseScreenLightPainter.edgesOf(size);
        final gap = size.shortestSide * .008;
        var at = Offset(size.width / 2, size.height - gap);
        var lap = 0.0;
        for (final e in edges) {
          expect((e.start - at).distance, lessThan(.01),
              reason: 'each side starts where the last one ended');
          at = e.start + Offset.fromDirection(e.angle, e.length);
          lap += e.length;
          expect((Offset.zero & size).contains(at), isTrue);
        }
        expect((at - edges.first.start).distance, lessThan(.01));
        expect(lap, closeTo(2 * (size.width + size.height - 4 * gap), .01));
      }
      final light = find.byWidgetPredicate(
          (w) => w is CustomPaint && w.painter is PulseScreenLightPainter);
      await tester.pumpWidget(_app(const PulseScreenLight()));
      await tester.pump(const Duration(milliseconds: 500));
      expect(light, findsOneWidget);
      await tester.pumpAndSettle();
      expect(light, findsNothing);

      // A slow box (200 ms a frame, 1375 on the Homatics): still a whole lap.
      // Small steps first, bigger ones past [PulseScreenLight.patience]: at
      // small steps only, 1378's lap took 8.5 s.
      await tester.pumpWidget(_app(const PulseScreenLight(key: Key('slow'))));
      var last = 0.0, frames = 0;
      while (frames++ < 200) {
        await tester.pump(const Duration(milliseconds: 200));
        if (light.evaluate().isEmpty) break;
        final v = (tester.widget<CustomPaint>(light).painter!
                as PulseScreenLightPainter)
            .progress
            .value;
        final late = frames * 200 > PulseScreenLight.patience.inMilliseconds;
        expect(v - last, lessThan(late ? .12 : .06));
        last = v;
      }
      expect(last, greaterThan(.9), reason: 'all the way round');
      expect(frames * 200, lessThan(5000), reason: 'before the cards give up');
    });
  });
}
