// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../models/sports.dart';
import '../utils/phone_layout.dart';
import '../utils/refined_finish.dart';
import 'bottom_taken.dart';
import 'popup_surface.dart';
import 'team_match_card.dart' show TeamCardColors;
import 'v_pulse/pulse_card.dart';
import 'v_pulse/pulse_strip.dart' show PulseEntrance;

/// The goals alert's players (Settings > Sports Trak > Player photos): who
/// scored, then who assisted, on see-through cards in the bottom middle of
/// the screen, in V-Pulse's look (owner, 2026-12-25). They rise and fade in
/// one after the other; the score card stays in its top-left corner.
class GoalPlayers extends StatelessWidget {
  const GoalPlayers({super.key, required this.players, this.color});

  /// The scorer and two assists: hockey never has more.
  static const most = 3;

  static const gap = 10.0;
  static const _cardWidth = 132.0;
  static const _cardHeight = 138.0;
  static const _shadow = [
    Shadow(color: Color(0xD9000000), blurRadius: 5, offset: Offset(0, 1)),
    Shadow(color: Color(0xB3000000), blurRadius: 2),
  ];

  final List<SportsGoalPlayer> players;

  /// The scoring team's colour, behind the pictures.
  final Color? color;

  /// The pictures, small: [warm] and the cards must ask for the same one.
  static ImageProvider _picture(String url) =>
      ResizeImage(NetworkImage(url), width: 280);

  /// Loads the pictures before the players show, so none pops in later.
  /// Never longer than [atMost]; a picture that fails or is late leaves its
  /// player with the plain figure.
  static Future<void> warm(BuildContext context, List<SportsGoalPlayer> players,
          {Duration atMost = const Duration(seconds: 4)}) =>
      Future.wait([
        for (final p in players.take(most))
          if (p.pictureUrl case final url?)
            precacheImage(_picture(url), context, onError: (_, __) {}),
      ]).then<void>((_) {}).timeout(atMost, onTimeout: () {});

  static String label(GoalRole role) => switch (role) {
        GoalRole.goal => tr('Goal'),
        GoalRole.ownGoal => tr('Own goal'),
        GoalRole.assist => tr('Assist'),
        GoalRole.touchdown => 'TD',
        GoalRole.fieldGoal => 'FG',
        GoalRole.pass => tr('Pass'),
      };

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context);
    final shown = players.take(most).toList();
    final width =
        math.min(_cardWidth, (screen.width - 32 - gap * (most - 1)) / most);
    // A phone held sideways is low (never more than a third of it), one held
    // upright is narrow.
    final height =
        math.min(_cardHeight, math.min(screen.height * 0.32, width * 1.15));
    return SafeArea(
      top: false,
      child: Align(
        alignment: Alignment.bottomCenter,
        child: ValueListenableBuilder<double>(
          valueListenable: BottomTaken.tallest,
          builder: (context, taken, child) => Padding(
            padding: EdgeInsets.only(
                bottom: math.max(
                    // An upright phone has its tab bar there.
                    PhoneLayout.portrait(screen) ? 104 : 18,
                    // Never pushed out at the top by a tall bar.
                    math.min(taken + 10, screen.height - height - 24))),
            child: child,
          ),
          child: RepaintBoundary(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final (i, player) in shown.indexed) ...[
                  if (i > 0) const SizedBox(width: gap),
                  PulseEntrance(
                    key: ValueKey('goal-player-${player.name}'),
                    turn: PulseEntrance.stagger * i,
                    fade: true,
                    child: SizedBox(
                        width: width,
                        height: height,
                        child: _card(context, player)),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _card(BuildContext context, SportsGoalPlayer player) {
    final accent = Theme.of(context).colorScheme.primary;
    final scored =
        player.role != GoalRole.assist && player.role != GoalRole.pass;
    // Transparent popups: the cut-out pictures and the names by themselves.
    final bare = transparentPopups(context);
    final radius = BorderRadius.circular(PulseCard.cornerRadius);
    final tone = TeamCardColors.tone(color ?? const Color(0xFF34373D));
    final figure = Center(
        child: Icon(Icons.person,
            size: 56, color: Colors.white.withValues(alpha: 0.45)));
    // A photo goes on under the words, where the ground is dark enough to
    // hide its straight lower edge. A shirt, and the words without a ground,
    // stand clear of each other.
    final under = !bare && player.photoUrl != null;
    return Stack(
      children: [
        // The picture behind shows through, the team's colour fades in from
        // the top corner, as on V-Pulse's cards.
        if (!bare)
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                  borderRadius: radius, color: const Color(0x66070A10)),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: radius,
                  gradient: RadialGradient(
                      center: const Alignment(-0.6, -0.7),
                      radius: 1.25,
                      colors: [
                        tone.withValues(alpha: 0.78),
                        tone.withValues(alpha: 0.42),
                        tone.withValues(alpha: 0),
                      ],
                      stops: const [
                        0,
                        0.5,
                        1
                      ]),
                ),
              ),
            ),
          ),
        Positioned(
          left: under ? 1 : 4,
          right: under ? 1 : 4,
          top: 8,
          bottom: under ? 28 : 42,
          child: switch (player.pictureUrl) {
            null => figure,
            final url => Image(
                image: _picture(url),
                fit: BoxFit.contain,
                alignment: Alignment.bottomCenter,
                errorBuilder: (_, __, ___) => figure,
              ),
          },
        ),
        // The shirt fades into the ground of the words.
        if (!bare)
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: radius,
                gradient: const LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Color(0x00070A10),
                      Color(0xB3070A10),
                      Color(0xE6070A10),
                    ],
                    stops: [
                      0.5,
                      0.72,
                      0.84
                    ]),
                border: Border.all(
                    color: scored ? accent : const Color(0x4DFFFFFF),
                    width: scored ? 2 : 1),
              ),
            ),
          ),
        Positioned(
          left: 8,
          right: 8,
          bottom: 9,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(label(player.role).toUpperCase(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      color: scored ? accent : const Color(0xD9FFFFFF),
                      fontSize: 10.5,
                      height: 1.2,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.7,
                      shadows: GlassBlur.shadows(_shadow))),
              // A long name gets smaller, never cut.
              SizedBox(
                height: 17,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(player.name,
                      maxLines: 1,
                      softWrap: false,
                      style: TextStyle(
                          color: Colors.white,
                          fontSize: 13.5,
                          height: 1.2,
                          fontWeight: FontWeight.w700,
                          shadows: GlassBlur.shadows(_shadow))),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
