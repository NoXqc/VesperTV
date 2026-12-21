// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/foundation.dart';

import '../services/multiview_sports.dart';
import '../services/sports_channel_matcher.dart';
import 'channel.dart';
import 'sports.dart';

/// V-Pulse (dev-notes/v-pulse-plan.md): what one game's card can say, most
/// urgent first. A card shows only its first one.
enum PulseBadge {
  /// Soccer: a shootout is on.
  penalties,

  /// A score in the last minutes (soccer: GOAL).
  scored,

  /// Overtime / extra time.
  overtime,

  /// The last minutes of a tight game.
  finalMinutes,

  /// Football: a team is in the red zone.
  redZone,

  /// Soccer: a player was sent off a few minutes ago.
  redCard,

  /// A tight game in its second half.
  close,
  halftime,

  /// Over; the card goes a few minutes later.
  ended,
}

/// One card of the strip.
@immutable
class PulseGame {
  const PulseGame({required this.live, this.badge, this.pinned = false});

  /// The game and its channels, best first (never empty).
  final LiveGameChannel live;
  final PulseBadge? badge;

  /// The viewer's home game (hold OK goes back to it).
  final bool pinned;

  SportsGame get game => live.game;
  String get id => SportsChannelPicks.eventKey(live.game);
}

/// What the strip and its menu talk to. The player implements it; the strip's
/// tests use a fake.
abstract class PulseController implements Listenable {
  /// In card order. It never changes order while the viewer moves.
  List<PulseGame> get games;

  /// The game on screen, and the card the viewer is moving to (null = none).
  String? get playingId;
  String? get targetId;

  /// How far the rest before the channel changes got (0-1), for the card's
  /// thin line.
  ValueListenable<double> get rest;

  /// The strip is on screen.
  bool get stripVisible;

  /// Settings > Sports Trak > Hide scores.
  bool get hideScores;

  /// Left (-1) / Right (1).
  void step(int by);

  /// OK on the card being moved to.
  void goNow();
  void showStrip();
  void hideStrip();

  void goHome();
  void pin(String id);
  void hide(String id);
  void leave();

  /// The hold-Down menu's actions.
  void openStats(String id);
  void openInMultiview(List<String> ids);

  /// The channel [id]'s game plays on (one of its [LiveGameChannel.matches],
  /// or one the viewer chose), and the viewer's choice of another one: the
  /// game plays there now, and next time too.
  Channel? channelOf(String id);
  void chooseChannel(String id, Channel channel);
}
