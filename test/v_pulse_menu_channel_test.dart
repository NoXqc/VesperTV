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
import 'package:nox_iptv/widgets/v_pulse/pulse_menu.dart';

class _FakePulseController extends ChangeNotifier implements PulseController {
  _FakePulseController({
    List<PulseGame> games = const [],
    String? playingId,
    Map<String, Channel>? initialChannels,
    this.onChooseChannel,
  })  : _games = List.of(games),
        _playingId = playingId {
    if (initialChannels != null) chosen.addAll(initialChannels);
  }

  List<PulseGame> _games;
  final String? _playingId;
  final ValueNotifier<double> _rest = ValueNotifier<double>(0);
  final Map<String, Channel> chosen = {};
  final List<(String, Channel)> chooseCalls = [];
  final void Function(String id, Channel channel)? onChooseChannel;

  @override
  List<PulseGame> get games => _games;

  set games(List<PulseGame> value) {
    _games = List.of(value);
    notifyListeners();
  }

  @override
  String? get playingId => _playingId;

  @override
  String? get targetId => null;

  @override
  ValueListenable<double> get rest => _rest;

  @override
  bool get stripVisible => true;

  @override
  bool get hideScores => false;

  @override
  void step(int by) {}

  @override
  void goNow() {}

  @override
  void showStrip() {}

  @override
  void hideStrip() {}

  @override
  void goHome() {}

  @override
  void pin(String id) {}

  @override
  void hide(String id) {}

  @override
  void leave() {}

  @override
  void openStats(String id) {}

  @override
  void openInMultiview(List<String> ids) {}

  @override
  Channel? channelOf(String id) =>
      chosen[id] ??
      _games
          .where((g) => g.id == id)
          .firstOrNull
          ?.live
          .matches
          .firstOrNull
          ?.channel;

  @override
  void chooseChannel(String id, Channel channel) {
    chosen[id] = channel;
    chooseCalls.add((id, channel));
    onChooseChannel?.call(id, channel);
  }

  @override
  void dispose() {
    _rest.dispose();
    super.dispose();
  }
}

Channel _ch(String id, String name) => Channel(
      id: 'pl1:$id',
      rawId: id,
      playlistId: 'pl1',
      name: name,
      url: 'https://example.invalid/$id.ts',
      group: 'Sports',
    );

PulseGame _gameWithChannels(String id, List<Channel> channels) {
  final league = kSportsLeagues.firstWhere((l) => l.id == 'eng.1');
  final game = SportsGame(
    id: id,
    league: league,
    start: DateTime.utc(2026, 12, 21, 20, 0),
    state: GameState.live,
    statusText: "73'",
    home: SportsTeam(
      id: 'h_$id',
      name: 'Arsenal',
      shortName: 'Arsenal',
      abbreviation: 'ARS',
      score: '2',
      color: 'ef0107',
    ),
    away: SportsTeam(
      id: 'a_$id',
      name: 'Chelsea',
      shortName: 'Chelsea',
      abbreviation: 'CHE',
      score: '1',
      color: '034694',
    ),
  );
  return PulseGame(
    live: (
      game: game,
      matches: [
        for (var i = 0; i < channels.length; i++)
          ChannelMatch(channels[i], MatchReason.name, 100 - i),
      ],
    ),
  );
}

Widget _app(Widget child) => MaterialApp(
      theme: ThemeData.dark(useMaterial3: true),
      home: MediaQuery(
        data: const MediaQueryData(size: Size(1280, 720)),
        child: Scaffold(backgroundColor: Colors.black, body: child),
      ),
    );

Future<void> _tapMenu(WidgetTester tester, Finder button) async {
  await tester.ensureVisible(button);
  await tester.pump();
  await tester.tap(button);
}

void main() {
  testWidgets('hides Change channel with one channel or duplicate matches',
      (tester) async {
    final c1 = _ch('c1', 'TSN 1');
    final gSingle = _gameWithChannels('1', [c1]);
    final gDup = _gameWithChannels('2', [c1, c1]);
    final controller =
        _FakePulseController(games: [gSingle, gDup], playingId: gSingle.id);
    addTearDown(controller.dispose);

    await tester.pumpWidget(_app(Center(
      child: PulseMenu(
        controller: controller,
        game: gSingle,
        onClose: () {},
      ),
    )));
    await tester.pump();
    expect(find.byKey(const ValueKey('pulse-menu-channel')), findsNothing);
    expect(find.text('Change channel'), findsNothing);

    await tester.pumpWidget(_app(Center(
      child: PulseMenu(
        controller: controller,
        game: gDup,
        onClose: () {},
      ),
    )));
    await tester.pump();
    expect(find.byKey(const ValueKey('pulse-menu-channel')), findsNothing);
  });

  testWidgets(
      'main button has no channel detail; page lists channels best-first with current marked and focused',
      (tester) async {
    final c1 = _ch('c1', 'UK: Sky Sports Main Event UHD');
    final c2 = _ch('c2', 'CA: TSN 1 FHD');
    final c3 = _ch('c3', 'US: NBC HD');
    final game = _gameWithChannels('1', [c1, c2, c1, c3]);
    final controller = _FakePulseController(
      games: [game],
      playingId: game.id,
      initialChannels: {game.id: c2},
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(_app(Center(
      child: PulseMenu(
        controller: controller,
        game: game,
        onClose: () {},
      ),
    )));
    await tester.pump();

    // Button appears after Game stats and carries no channel name detail.
    final statsRect =
        tester.getRect(find.byKey(const ValueKey('pulse-menu-stats')));
    final channelRect =
        tester.getRect(find.byKey(const ValueKey('pulse-menu-channel')));
    final pinRect =
        tester.getRect(find.byKey(const ValueKey('pulse-menu-pin')));
    expect(channelRect.left, greaterThan(statsRect.left));
    expect(channelRect.left, lessThan(pinRect.left));
    expect(find.text(c2.name), findsNothing);

    // Open Change channel page.
    await _tapMenu(tester, find.byKey(const ValueKey('pulse-menu-channel')));
    await tester.pump();
    await tester.pump();

    // Deduplicated, best-first order: c1, c2, c3.
    expect(find.text(c1.name), findsOneWidget);
    final r1 =
        tester.getRect(find.byKey(ValueKey('pulse-menu-channel-${c1.id}')));
    final r2 =
        tester.getRect(find.byKey(ValueKey('pulse-menu-channel-${c2.id}')));
    final r3 =
        tester.getRect(find.byKey(ValueKey('pulse-menu-channel-${c3.id}')));
    expect(r1.left, lessThan(r2.left));
    expect(r2.left, lessThan(r3.left));

    // Only c2 is marked checked, and remote focus starts on c2.
    expect(
      find.descendant(
        of: find.byKey(ValueKey('pulse-menu-channel-${c2.id}')),
        matching: find.byIcon(Icons.radio_button_checked_rounded),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(ValueKey('pulse-menu-channel-${c1.id}')),
        matching: find.byIcon(Icons.radio_button_unchecked_rounded),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(ValueKey('pulse-menu-channel-${c3.id}')),
        matching: find.byIcon(Icons.radio_button_unchecked_rounded),
      ),
      findsOneWidget,
    );

    final c2Ink = tester.widget<InkWell>(find.descendant(
      of: find.byKey(ValueKey('pulse-menu-channel-${c2.id}')),
      matching: find.byType(InkWell),
    ));
    expect(c2Ink.focusNode?.hasFocus, isTrue);
  });

  testWidgets(
      'channel picked elsewhere (not in matches) appears first, marked and focused',
      (tester) async {
    final c1 = _ch('c1', 'TSN 1');
    final c2 = _ch('c2', 'Sportsnet');
    final external = _ch('ext', 'Manual Pick HD');
    final game = _gameWithChannels('1', [c1, c2]);
    final controller = _FakePulseController(
      games: [game],
      playingId: game.id,
      initialChannels: {game.id: external},
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(_app(Center(
      child: PulseMenu(
        controller: controller,
        game: game,
        onClose: () {},
      ),
    )));
    await tester.pump();

    await _tapMenu(tester, find.byKey(const ValueKey('pulse-menu-channel')));
    await tester.pump();
    await tester.pump();

    final rExt = tester
        .getRect(find.byKey(ValueKey('pulse-menu-channel-${external.id}')));
    final r1 =
        tester.getRect(find.byKey(ValueKey('pulse-menu-channel-${c1.id}')));
    final r2 =
        tester.getRect(find.byKey(ValueKey('pulse-menu-channel-${c2.id}')));
    expect(rExt.left, lessThan(r1.left));
    expect(r1.left, lessThan(r2.left));

    expect(
      find.descendant(
        of: find.byKey(ValueKey('pulse-menu-channel-${external.id}')),
        matching: find.byIcon(Icons.radio_button_checked_rounded),
      ),
      findsOneWidget,
    );
    final extInk = tester.widget<InkWell>(find.descendant(
      of: find.byKey(ValueKey('pulse-menu-channel-${external.id}')),
      matching: find.byType(InkWell),
    ));
    expect(extInk.focusNode?.hasFocus, isTrue);
  });

  testWidgets(
      'picking another channel closes first then calls chooseChannel once; picking current only closes',
      (tester) async {
    final c1 = _ch('c1', 'TSN 1');
    final c2 = _ch('c2', 'Sportsnet');
    final game = _gameWithChannels('1', [c1, c2]);
    final events = <String>[];
    final controller = _FakePulseController(
      games: [game],
      playingId: game.id,
      onChooseChannel: (id, ch) => events.add('choose:$id:${ch.id}'),
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(_app(Center(
      child: PulseMenu(
        controller: controller,
        game: game,
        onClose: () => events.add('close'),
      ),
    )));
    await tester.pump();

    await _tapMenu(tester, find.byKey(const ValueKey('pulse-menu-channel')));
    await tester.pump();
    await _tapMenu(tester, find.byKey(ValueKey('pulse-menu-channel-${c2.id}')));
    await tester.pump();

    expect(events, ['close', 'choose:${game.id}:${c2.id}']);
    expect(controller.chooseCalls, hasLength(1));

    // Re-open with c2 now current; picking c2 only closes without chooseChannel.
    events.clear();
    await tester.pumpWidget(_app(Center(
      child: PulseMenu(
        key: const ValueKey('second-open'),
        controller: controller,
        game: game,
        onClose: () => events.add('close'),
      ),
    )));
    await tester.pump();

    await _tapMenu(tester, find.byKey(const ValueKey('pulse-menu-channel')));
    await tester.pump();
    await _tapMenu(tester, find.byKey(ValueKey('pulse-menu-channel-${c2.id}')));
    await tester.pump();

    expect(events, ['close']);
    expect(controller.chooseCalls, hasLength(1));
  });

  testWidgets('Back returns to Change channel button on main pill, then closes',
      (tester) async {
    final c1 = _ch('c1', 'TSN 1');
    final c2 = _ch('c2', 'Sportsnet');
    final game = _gameWithChannels('1', [c1, c2]);
    final controller = _FakePulseController(games: [game], playingId: game.id);
    addTearDown(controller.dispose);

    var closed = 0;
    await tester.pumpWidget(_app(Center(
      child: PulseMenu(
        controller: controller,
        game: game,
        onClose: () => closed++,
      ),
    )));
    await tester.pump();

    await _tapMenu(tester, find.byKey(const ValueKey('pulse-menu-channel')));
    await tester.pump();
    expect(find.byKey(ValueKey('pulse-menu-channel-${c1.id}')), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.pump();
    expect(closed, 0);
    expect(find.byKey(const ValueKey('pulse-menu-channel')), findsOneWidget);

    final channelInk = tester.widget<InkWell>(find.descendant(
      of: find.byKey(const ValueKey('pulse-menu-channel')),
      matching: find.byType(InkWell),
    ));
    expect(channelInk.focusNode?.hasFocus, isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(closed, 1);
  });

  testWidgets(
      'moves focus to a remaining channel when the focused channel disappears',
      (tester) async {
    final c1 = _ch('c1', 'TSN 1');
    final c2 = _ch('c2', 'Sportsnet');
    final c3 = _ch('c3', 'RDS');
    final game = _gameWithChannels('1', [c1, c2, c3]);
    final controller = _FakePulseController(games: [game], playingId: game.id);
    addTearDown(controller.dispose);

    await tester.pumpWidget(_app(Center(
      child: PulseMenu(
        controller: controller,
        game: game,
        onClose: () {},
      ),
    )));
    await tester.pump();

    await _tapMenu(tester, find.byKey(const ValueKey('pulse-menu-channel')));
    await tester.pump();
    await tester.pump();

    // Move focus from c1 to c2.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    final c2Ink = tester.widget<InkWell>(find.descendant(
      of: find.byKey(ValueKey('pulse-menu-channel-${c2.id}')),
      matching: find.byType(InkWell),
    ));
    expect(c2Ink.focusNode?.hasFocus, isTrue);

    // Feed drops c2 while focused.
    controller.games = [
      _gameWithChannels('1', [c1, c3])
    ];
    await tester.pump();
    await tester.pump();

    expect(find.byKey(ValueKey('pulse-menu-channel-${c2.id}')), findsNothing);
    final c1Ink = tester.widget<InkWell>(find.descendant(
      of: find.byKey(ValueKey('pulse-menu-channel-${c1.id}')),
      matching: find.byType(InkWell),
    ));
    expect(c1Ink.focusNode?.hasFocus, isTrue);

    // Back to main pill (focus lands on Change channel), then feed drops to
    // 1 channel: Change channel disappears and focus moves to Game stats.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.pump();
    controller.games = [
      _gameWithChannels('1', [c1])
    ];
    await tester.pump();
    await tester.pump();

    expect(find.byKey(const ValueKey('pulse-menu-channel')), findsNothing);
    final statsInk = tester.widget<InkWell>(find.descendant(
      of: find.byKey(const ValueKey('pulse-menu-stats')),
      matching: find.byType(InkWell),
    ));
    expect(statsInk.focusNode?.hasFocus, isTrue);
  });

  testWidgets('the picked channel is dropped: the remote is not left nowhere',
      (tester) async {
    final c1 = _ch('c1', 'TSN 1');
    final game = _gameWithChannels('1', [c1]);
    final controller = _FakePulseController(
        games: [game],
        playingId: game.id,
        initialChannels: {game.id: _ch('ext', 'Manual Pick HD')});
    addTearDown(controller.dispose);
    await tester.pumpWidget(_app(Center(
        child: PulseMenu(controller: controller, game: game, onClose: () {}))));
    await tester.pump();
    bool on(String key) => tester
        .widget<InkWell>(find.descendant(
            of: find.byKey(ValueKey(key)), matching: find.byType(InkWell)))
        .focusNode!
        .hasFocus;
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(on('pulse-menu-channel'), isTrue);

    // It failed: the session forgets it, one channel is left.
    controller.chosen.clear();
    controller.games = [game];
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const ValueKey('pulse-menu-channel')), findsNothing);
    expect(on('pulse-menu-stats'), isTrue);
  });

  testWidgets('channel page uses idlePicking (15 s) instead of main idle (6 s)',
      (tester) async {
    final c1 = _ch('c1', 'TSN 1');
    final c2 = _ch('c2', 'Sportsnet');
    final game = _gameWithChannels('1', [c1, c2]);
    final controller = _FakePulseController(games: [game], playingId: game.id);
    addTearDown(controller.dispose);

    var closed = 0;
    await tester.pumpWidget(_app(Center(
      child: PulseMenu(
        controller: controller,
        game: game,
        onClose: () => closed++,
      ),
    )));
    await tester.pump();

    await _tapMenu(tester, find.byKey(const ValueKey('pulse-menu-channel')));
    await tester.pump();

    await tester.pump(PulseMenu.idle + const Duration(seconds: 1));
    expect(closed, 0);

    await tester.pump(PulseMenu.idlePicking);
    expect(closed, 1);
  });
}
