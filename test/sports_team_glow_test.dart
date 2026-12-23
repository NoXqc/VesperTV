import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/sports.dart';
import 'package:nox_iptv/widgets/sports_team_glow.dart';

/// Sports Trak's glow behind the page: one step fades, a run of steps
/// switches straight to each game's colours (owner's Homatics, 2026-12-23).
void main() {
  SportsGame game(String id, String home, String away, {String score = '0'}) =>
      SportsGame(
        id: id,
        league: sportsLeagueById('nhl')!,
        start: DateTime(2026, 12, 23, 19),
        state: GameState.live,
        statusText: '1st',
        home: SportsTeam(
            id: '$id-h',
            name: 'Home',
            shortName: 'Home',
            abbreviation: 'HOM',
            score: score,
            color: home),
        away: SportsTeam(
            id: '$id-a',
            name: 'Away',
            shortName: 'Away',
            abbreviation: 'AWA',
            score: '0',
            color: away),
      );
  final a = game('1', 'ff0000', '0000ff');
  final b = game('2', '00ff00', 'ffff00');
  final c = game('3', 'ff00ff', '00ffff');

  Future<void> show(WidgetTester tester, SportsGame? g) =>
      tester.pumpWidget(Directionality(
          textDirection: TextDirection.ltr, child: SportsTeamGlow(game: g)));

  List<RawImage> pictures(WidgetTester tester) =>
      tester.widgetList<RawImage>(find.byType(RawImage)).toList();

  /// The picture a game's glow is when it stands still.
  Future<void> expectSettledOn(WidgetTester tester, SportsGame g) async {
    final shown = pictures(tester);
    expect(shown, hasLength(1), reason: 'one picture, nothing blending');
    expect(shown.single.opacity, isNull);
    final image = shown.single.image!.clone();
    addTearDown(image.dispose);
    await tester.pumpWidget(const SizedBox());
    await show(tester, g);
    expect(pictures(tester).single.image!.isCloneOf(image), isTrue,
        reason: 'the colours of game ${g.id}');
  }

  testWidgets('one step fades at once, then one picture is left',
      (tester) async {
    await show(tester, a);
    expect(pictures(tester), hasLength(1), reason: 'no fade on opening');
    await tester.pump(const Duration(seconds: 2));

    await show(tester, b);
    await tester.pump(const Duration(milliseconds: 200));
    final fading = pictures(tester);
    expect(fading, hasLength(2));
    expect(fading.first.opacity!.value, closeTo(0.5, 0.05));
    expect(fading.last.opacity!.value, closeTo(0.5, 0.05));

    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump();
    await expectSettledOn(tester, b);
  });

  testWidgets('a step during a fade shows its own colours at once',
      (tester) async {
    await show(tester, a);
    await show(tester, b);
    await tester.pump(const Duration(milliseconds: 100));
    expect(pictures(tester), hasLength(2));
    await show(tester, c);
    await expectSettledOn(tester, c);
  });

  testWidgets('a run of steps never blends and never lags', (tester) async {
    await show(tester, a);
    await show(tester, b);
    await tester.pump(const Duration(milliseconds: 450));
    await tester.pump();
    // 450 ms apart: the fade before it is over, the remote still moves.
    for (final g in [c, a, b, c]) {
      await show(tester, g);
      expect(pictures(tester), hasLength(1), reason: 'game ${g.id}');
      await tester.pump(const Duration(milliseconds: 450));
    }
    await expectSettledOn(tester, c);
  });

  testWidgets('after a rest the next step fades again', (tester) async {
    await show(tester, a);
    await show(tester, b);
    await show(tester, c);
    expect(pictures(tester), hasLength(1));
    await tester.pump(const Duration(milliseconds: 700));
    await show(tester, a);
    await tester.pump(const Duration(milliseconds: 100));
    expect(pictures(tester), hasLength(2));
    await tester.pumpAndSettle();
    await expectSettledOn(tester, a);
  });

  testWidgets('a new score in the same game changes nothing', (tester) async {
    await show(tester, a);
    await tester.pump(const Duration(seconds: 2));
    await show(tester, game('1', 'ff0000', '0000ff', score: '1'));
    expect(pictures(tester), hasLength(1));
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('leaving in the middle of a fade is clean', (tester) async {
    await show(tester, a);
    await show(tester, b);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
  });
}
