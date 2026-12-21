// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/sports.dart';
import 'package:nox_iptv/models/v_pulse.dart';
import 'package:nox_iptv/services/sports_channel_matcher.dart';
import 'package:nox_iptv/widgets/team_match_card.dart' show TeamCardColors;
import 'package:nox_iptv/widgets/v_pulse/pulse_card.dart';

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
  String leagueId = 'nba',
  required SportsTeam home,
  required SportsTeam away,
  GameState state = GameState.live,
  String statusText = '0:54 - 2nd',
  PulseBadge? badge,
  bool pinned = false,
}) {
  final g = SportsGame(
    id: id,
    league: _league(leagueId),
    start: DateTime.utc(2026, 12, 21, 20, 0),
    state: state,
    statusText: statusText,
    home: home,
    away: away,
  );
  final ch = Channel(
    id: 'pl1:ch_$id',
    rawId: 'ch_$id',
    playlistId: 'pl1',
    name: 'Sports $id',
    url: 'https://example.invalid/$id.ts',
    group: 'Sports',
  );
  return PulseGame(
    live: (game: g, matches: [ChannelMatch(ch, MatchReason.name, 100)]),
    badge: badge,
    pinned: pinned,
  );
}

Widget _app(Widget child) => MaterialApp(
      theme: ThemeData.dark(useMaterial3: true),
      home: Scaffold(backgroundColor: Colors.black, body: Center(child: child)),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(PulseCard.debugClearBakedCache);
  tearDown(PulseCard.debugClearBakedCache);

  group('PulseCard translucent team-colour pill look', () {
    testWidgets(
      'uses no BackdropFilter, no ImageFiltered, no repeating animation, and applies PulseCard.cornerRadius everywhere',
      (tester) async {
        final appMtsu = _pulseGame(
          id: 'app-mtsu',
          away: _team('2026', 'App State', 'APP',
              score: '74', color: '000000', altColor: 'ffcd00'),
          home: _team('2393', 'MTSU', 'MTSU',
              score: '71', color: '036eb7', altColor: 'ffffff'),
          badge: PulseBadge.finalMinutes,
          pinned: true,
        );
        final rest = ValueNotifier<double>(0.5);
        addTearDown(rest.dispose);

        await tester.pumpWidget(_app(Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            PulseCard(
              game: appMtsu,
              isPlaying: true,
              isTarget: false,
              hideScores: false,
            ),
            const SizedBox(width: 10),
            PulseCard(
              game: appMtsu,
              isPlaying: false,
              isTarget: true,
              hideScores: false,
              rest: rest,
            ),
          ],
        )));
        // No repeating animation: pumpAndSettle completes immediately.
        await tester.pumpAndSettle();

        expect(find.byType(BackdropFilter), findsNothing);
        expect(find.byType(ImageFiltered), findsNothing);
        expect(find.byType(RawImage), findsNWidgets(2));

        // Rounded clip and outer borders use PulseCard.cornerRadius.
        final expectedRadius = BorderRadius.circular(PulseCard.cornerRadius);
        final clips = tester.widgetList<ClipRRect>(find.byType(ClipRRect));
        expect(clips, isNotEmpty);
        for (final clip in clips) {
          expect(clip.borderRadius, expectedRadius);
        }

        // Playing card has gold edge; target card has pale edge + rest bar.
        final bordered = tester
            .widgetList<DecoratedBox>(find.byType(DecoratedBox))
            .map((b) => b.decoration)
            .whereType<BoxDecoration>()
            .where((d) => d.border is Border)
            .toList();
        expect(
          bordered.any((d) =>
              d.borderRadius == expectedRadius &&
              (d.border! as Border).top.color == PulseCard.goldEdge),
          isTrue,
        );
        expect(
          bordered.any((d) =>
              d.borderRadius == expectedRadius &&
              (d.border! as Border).top.color == const Color(0xE6F7ECCB)),
          isTrue,
        );
        expect(find.byType(FractionallySizedBox), findsOneWidget);
      },
    );

    testWidgets(
      'bakes soft background once at quarter scale, reuses cache, and stays genuinely see-through with team colour',
      (tester) async {
        final appMtsu = _pulseGame(
          id: 'app-mtsu',
          away: _team('2026', 'App State', 'APP',
              score: '74', color: '000000', altColor: 'ffcd00'),
          home: _team('2393', 'MTSU', 'MTSU',
              score: '71', color: '036eb7', altColor: 'ffffff'),
        );

        // Two identical plain cards share a single baked cache entry.
        await tester.pumpWidget(_app(Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            PulseCard(
              game: appMtsu,
              isPlaying: false,
              isTarget: false,
              hideScores: false,
            ),
            PulseCard(
              game: appMtsu,
              isPlaying: false,
              isTarget: false,
              hideScores: false,
            ),
          ],
        )));
        await tester.pump();

        expect(PulseCard.debugBakedKeys, hasLength(1));
        final key = PulseCard.debugBakedKeys.single;
        final img = PulseCard.debugBakedImage(key)!;

        // Baked at quarter scale (176x92 -> 44x23), never full resolution.
        expect(img.width, lessThanOrEqualTo(64));
        expect(img.height, lessThanOrEqualTo(32));

        // Inspect real baked pixels: genuinely translucent (not opaque 0xBD/0xE3)
        // and MTSU's blue channel is clearly stronger than red in the bottom-right.
        final bytes = await tester.runAsync(
          () => img.toByteData(format: ui.ImageByteFormat.rawRgba),
        );
        expect(bytes, isNotNull);
        final rgba = bytes!.buffer.asUint8List();

        // Check corner pixels (outside the localized text scrim) stay airy.
        int pixelAt(int x, int y, int ch) => rgba[(y * img.width + x) * 4 + ch];
        final topRightAlpha = pixelAt(img.width - 2, 1, 3);
        expect(topRightAlpha, lessThan(180),
            reason: 'corners must remain genuinely see-through');

        // Bottom-right corner carries MTSU blue (b > r + 40).
        final brR = pixelAt(img.width - 3, img.height - 2, 0);
        final brB = pixelAt(img.width - 3, img.height - 2, 2);
        expect(brB, greaterThan(brR + 40),
            reason: 'MTSU blue must show clearly in the bottom-right bloom');

        // Switching to playing creates a second distinct cache entry.
        await tester.pumpWidget(_app(PulseCard(
          game: appMtsu,
          isPlaying: true,
          isTarget: false,
          hideScores: false,
        )));
        await tester.pump();
        expect(PulseCard.debugBakedKeys, hasLength(2));
      },
    );

    testWidgets(
      'handles same-colour pairs, missing colours (TeamCardColors.plain), and missing logos cleanly',
      (tester) async {
        final sameBlue = _pulseGame(
          id: 'tor-tb',
          leagueId: 'nhl',
          away: _team('tor', 'TOR', 'TOR',
              score: '3', color: '003e7e', altColor: 'ffffff'),
          home: _team('tb', 'TB', 'TB',
              score: '3', color: '003e7e', altColor: 'ffffff'),
          statusText: '1:45 - OT',
          badge: PulseBadge.overtime,
        );
        final noColoursNoLogos = _pulseGame(
          id: 'plain-1',
          leagueId: 'eng.1',
          home: _team('a', 'Alpha FC', 'ALP', score: '1'),
          away: _team('b', 'Beta FC', 'BET', score: '0'),
          statusText: "62'",
          badge: PulseBadge.close,
        );

        expect(TeamCardColors.of(noColoursNoLogos.game), isNull);

        await tester.pumpWidget(_app(Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            PulseCard(
              game: sameBlue,
              isPlaying: false,
              isTarget: false,
              hideScores: false,
            ),
            const SizedBox(width: 10),
            PulseCard(
              game: noColoursNoLogos,
              isPlaying: false,
              isTarget: false,
              hideScores: false,
            ),
          ],
        )));
        await tester.pump();

        expect(tester.takeException(), isNull);
        expect(PulseCard.debugBakedKeys, hasLength(2));
        expect(
          PulseCard.debugBakedKeys
              .any((k) => k.contains(TeamCardColors.plain.key)),
          isTrue,
        );
        expect(find.text('ALP'), findsOneWidget);
        expect(find.text('BET'), findsOneWidget);
        expect(find.text('OT'), findsOneWidget);
        expect(find.text('CLOSE'), findsOneWidget);
      },
    );

    testWidgets(
        'goal flash uses PulseCard.cornerRadius and stops after one pulse',
        (tester) async {
      final before = _pulseGame(
        id: 'soc-1',
        leagueId: 'eng.1',
        home: _team('mu', 'Man United', 'MUN',
            score: '1', color: 'da291c', altColor: '000000'),
        away: _team('liv', 'Liverpool', 'LIV',
            score: '1', color: 'c8102e', altColor: '00b2a9'),
        statusText: "72'",
        badge: null,
      );
      final after = _pulseGame(
        id: 'soc-1',
        leagueId: 'eng.1',
        home: _team('mu', 'Man United', 'MUN',
            score: '2', color: 'da291c', altColor: '000000'),
        away: _team('liv', 'Liverpool', 'LIV',
            score: '1', color: 'c8102e', altColor: '00b2a9'),
        statusText: "73'",
        badge: PulseBadge.scored,
      );

      await tester.pumpWidget(_app(PulseCard(
        game: before,
        isPlaying: false,
        isTarget: false,
        hideScores: false,
      )));
      await tester.pumpWidget(_app(PulseCard(
        game: after,
        isPlaying: false,
        isTarget: false,
        hideScores: false,
      )));
      await tester.pump(const Duration(milliseconds: 250));

      final flashFinder =
          find.byKey(const ValueKey('pulse-score-flash-eng.1:soc-1'));
      expect(flashFinder, findsOneWidget);
      final flashBox = tester.widget<DecoratedBox>(flashFinder);
      final dec = flashBox.decoration as BoxDecoration;
      expect(dec.borderRadius, BorderRadius.circular(PulseCard.cornerRadius));

      await tester.pumpAndSettle();
      expect(flashFinder, findsNothing);
    });
  });
}
