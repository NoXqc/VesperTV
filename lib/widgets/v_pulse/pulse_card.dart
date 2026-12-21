// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:math' as math;
import 'dart:ui' as ui show FontFeature;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../../models/sports.dart';
import '../../models/v_pulse.dart';
import '../../utils/refined_finish.dart' show GlassBlur;
import '../../utils/time_format.dart';
import '../team_match_card.dart' show TeamCardColors;

/// Text label shown on a V-Pulse card for [badge] in [league] (section 3b of
/// `dev-notes/v-pulse-plan.md`).
///
/// When [hideScores] is true, every spoiler badge is hidden except
/// [PulseBadge.ended] (`FINAL`).
String? pulseBadgeLabel(
  PulseBadge? badge,
  SportsLeague league, {
  required bool hideScores,
}) {
  if (badge == null) return null;
  if (hideScores && badge != PulseBadge.ended) return null;
  final sport = league.sport;
  return switch (badge) {
    PulseBadge.penalties =>
      sport == 'hockey' ? tr('SHOOTOUT') : tr('PENALTIES'),
    PulseBadge.scored =>
      (league.soccer || sport == 'hockey') ? tr('GOAL') : tr('SCORE'),
    PulseBadge.overtime =>
      league.soccer ? tr('EXTRA TIME') : trSports('OT').toUpperCase(),
    PulseBadge.finalMinutes => tr('FINAL MIN'),
    PulseBadge.redZone => tr('RED ZONE'),
    PulseBadge.redCard => tr('RED CARD'),
    PulseBadge.close => tr('CLOSE'),
    PulseBadge.halftime => league.soccer
        ? tr('HALF-TIME')
        : sport == 'hockey'
            ? trSports('Intermission').toUpperCase()
            : trSports('Halftime').toUpperCase(),
    PulseBadge.ended => trSports('Final').toUpperCase(),
  };
}

/// Accent colour of a [PulseBadge] pill on a V-Pulse card.
Color pulseBadgeColor(PulseBadge badge) => switch (badge) {
      PulseBadge.penalties => const Color(0xFFF5A623),
      PulseBadge.scored => const Color(0xFF2ECC71),
      PulseBadge.overtime => const Color(0xFF38BDF8),
      PulseBadge.finalMinutes => const Color(0xFFFF7A30),
      PulseBadge.redZone => const Color(0xFFE53935),
      PulseBadge.redCard => const Color(0xFFDC2626),
      PulseBadge.close => const Color(0xFFD4AF37),
      PulseBadge.halftime => const Color(0xFF64748B),
      PulseBadge.ended => const Color(0xFF475569),
    };

/// Compact display name for a team on a V-Pulse card: works for both multi-word
/// soccer short names ("Man United") and 3-letter codes ("DET").
String pulseTeamLabel(SportsTeam team) {
  if (team.shortName.isNotEmpty) return team.shortName;
  if (team.abbreviation.isNotEmpty) return team.abbreviation;
  return team.name;
}

/// One floating see-through game card in the V-Pulse strip.
///
/// Performance (CLAUDE.md §10): no live blur, no repeating animation. Each card
/// sits inside its own [RepaintBoundary] (provided by the strip or caller), and
/// the target rest progress bar sits in its own nested [RepaintBoundary] driven
/// by [rest] so ticking the bar never repaints the card's text or logos.
class PulseCard extends StatefulWidget {
  const PulseCard({
    super.key,
    required this.game,
    required this.isPlaying,
    required this.isTarget,
    required this.hideScores,
    this.rest,
    this.noSignal = false,
    this.width = defaultWidth,
    this.height = defaultHeight,
  });

  static const double defaultWidth = 176;
  static const double defaultHeight = 92;

  /// VesperTV brand gold for the card currently on screen.
  static const Color goldEdge = Color(0xFFE0B84C);

  /// Tests and render scripts: supplies an offline [ImageProvider] for a logo.
  @visibleForTesting
  static ImageProvider Function(String url)? debugImage;

  final PulseGame game;
  final bool isPlaying;
  final bool isTarget;
  final bool hideScores;

  /// Progress (0..1) of the rest timer before the channel switches to this card.
  /// Drawn only when [isTarget] is true and [isPlaying] is false.
  final ValueListenable<double>? rest;

  /// True when the player failed to open any channel for this game.
  final bool noSignal;
  final double width;
  final double height;

  @override
  State<PulseCard> createState() => _PulseCardState();
}

class _PulseCardState extends State<PulseCard>
    with SingleTickerProviderStateMixin {
  static const _tabular = [ui.FontFeature.tabularFigures()];
  static const _softShadow = [Shadow(color: Color(0x99000000), blurRadius: 4)];

  late final AnimationController _pulse;
  Color _pulseColor = PulseCard.goldEdge;

  @override
  void initState() {
    super.initState();
    _pulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 700),
    );
  }

  @override
  void didUpdateWidget(covariant PulseCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Pulse once ONLY when the same game's badge transitions to
    // PulseBadge.scored (and Hide scores is off). Never on first mount, never
    // for sports/updates that do not receive PulseBadge.scored (e.g.
    // basketball), and never on a disallowed goal.
    final sameGame = oldWidget.game.id == widget.game.id;
    final becameScored = sameGame &&
        oldWidget.game.badge != PulseBadge.scored &&
        widget.game.badge == PulseBadge.scored;
    if (becameScored && !widget.hideScores) {
      _pulseColor = _scoringTeamColor(oldWidget.game.game, widget.game.game);
      _pulse.forward(from: 0);
    } else if (widget.hideScores && _pulse.isAnimating) {
      _pulse.stop();
      _pulse.value = 0;
    }
  }

  Color _scoringTeamColor(SportsGame before, SportsGame after) {
    final colors = TeamCardColors.of(after) ?? TeamCardColors.plain;
    final firstOld = int.tryParse(before.first.score ?? '');
    final firstNew = int.tryParse(after.first.score ?? '');
    final secondOld = int.tryParse(before.second.score ?? '');
    final secondNew = int.tryParse(after.second.score ?? '');
    final firstUp = firstOld != null && firstNew != null && firstNew > firstOld;
    final secondUp =
        secondOld != null && secondNew != null && secondNew > secondOld;
    if (secondUp && !firstUp) return TeamCardColors.tone(colors.home);
    return TeamCardColors.tone(colors.away);
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  String _statusLine(SportsGame g) {
    if (widget.noSignal) return tr('No signal');
    if (g.state == GameState.pre) {
      return tr(
          'Starts {time}', {'time': TimeFormat.hm.format(g.start.toLocal())});
    }
    if (widget.hideScores) return '';
    return trSports(g.statusText);
  }

  @override
  Widget build(BuildContext context) {
    final pulseGame = widget.game;
    final g = pulseGame.game;
    final colors = TeamCardColors.of(g) ?? TeamCardColors.plain;
    // TeamCardColors.away holds game.first; TeamCardColors.home holds game.second.
    final firstTone = TeamCardColors.tone(colors.away);
    final secondTone = TeamCardColors.tone(colors.home);

    final badge = pulseGame.badge;
    final badgeLabel =
        pulseBadgeLabel(badge, g.league, hideScores: widget.hideScores);
    final badgeBg = badge != null ? pulseBadgeColor(badge) : null;
    final status = _statusLine(g);

    final showScores = !widget.hideScores && g.state != GameState.pre;
    final firstNum = showScores ? int.tryParse(g.first.score ?? '') : null;
    final secondNum = showScores ? int.tryParse(g.second.score ?? '') : null;
    final firstLeads =
        firstNum != null && secondNum != null && firstNum > secondNum;
    final secondLeads =
        firstNum != null && secondNum != null && secondNum > firstNum;

    final Color fillColor = widget.isPlaying
        ? const Color(0xE3171B26)
        : widget.isTarget
            ? const Color(0xD6131720)
            : const Color(0xBD0B0E14);

    final Color borderColor = widget.isPlaying
        ? PulseCard.goldEdge
        : widget.isTarget
            ? const Color(0xD9F5E9C8)
            : const Color(0x2EFFFFFF);
    final double borderWidth = widget.isPlaying
        ? 2.0
        : widget.isTarget
            ? 1.6
            : 1.0;

    final radius = BorderRadius.circular(11);

    return SizedBox(
      width: widget.width,
      height: widget.height,
      child: Stack(
        children: [
          // Base dark see-through card + team colour edges + content.
          Positioned.fill(
            child: ClipRRect(
              borderRadius: radius,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: fillColor,
                  borderRadius: radius,
                ),
                child: Stack(
                  children: [
                    // Subtle tinted left-side wash from each team's colour.
                    Positioned.fill(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.centerLeft,
                                  end: Alignment.centerRight,
                                  colors: [
                                    firstTone.withValues(
                                        alpha: widget.isPlaying ? 0.26 : 0.18),
                                    firstTone.withValues(alpha: 0.0),
                                  ],
                                  stops: const [0.0, 0.56],
                                ),
                              ),
                            ),
                          ),
                          Expanded(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.centerLeft,
                                  end: Alignment.centerRight,
                                  colors: [
                                    secondTone.withValues(
                                        alpha: widget.isPlaying ? 0.26 : 0.18),
                                    secondTone.withValues(alpha: 0.0),
                                  ],
                                  stops: const [0.0, 0.56],
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    // Thin team-colour edge inset inside the outer border so
                    // playing/target borders never cover it (top = first,
                    // bottom = second).
                    Positioned(
                      left: borderWidth + 1,
                      top: 6,
                      bottom: 6,
                      width: 3,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(2),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(child: ColoredBox(color: firstTone)),
                            const SizedBox(height: 2),
                            Expanded(child: ColoredBox(color: secondTone)),
                          ],
                        ),
                      ),
                    ),
                    // Card body: top status/badge bar + two team rows.
                    Positioned.fill(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(11, 6, 8, 6),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            SizedBox(
                              height: 17,
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      status,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 10,
                                        fontWeight: widget.noSignal
                                            ? FontWeight.w700
                                            : FontWeight.w500,
                                        letterSpacing: 0.2,
                                        color: widget.noSignal
                                            ? const Color(0xFFFF8A80)
                                            : const Color(0xB8FFFFFF),
                                        fontFeatures: _tabular,
                                        shadows: GlassBlur.shadows(_softShadow),
                                      ),
                                    ),
                                  ),
                                  if (pulseGame.pinned)
                                    const Padding(
                                      padding: EdgeInsets.only(left: 4),
                                      child: Icon(
                                        Icons.push_pin_rounded,
                                        size: 11,
                                        color: PulseCard.goldEdge,
                                      ),
                                    ),
                                  if (badgeLabel != null && badgeBg != null)
                                    Padding(
                                      padding: const EdgeInsets.only(left: 4),
                                      child: _BadgePill(
                                        label: badgeLabel,
                                        color: badgeBg,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 5),
                            Expanded(
                              child: Column(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceEvenly,
                                children: [
                                  _TeamLine(
                                    team: g.first,
                                    tone: firstTone,
                                    showScore: showScores,
                                    leadingScore: firstLeads,
                                    bright: widget.isPlaying,
                                  ),
                                  _TeamLine(
                                    team: g.second,
                                    tone: secondTone,
                                    showScore: showScores,
                                    leadingScore: secondLeads,
                                    bright: widget.isPlaying,
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    // Rest progress line at the bottom edge of the target card.
                    if (widget.isTarget &&
                        !widget.isPlaying &&
                        widget.rest != null)
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        height: 3,
                        child: RepaintBoundary(
                          child: ValueListenableBuilder<double>(
                            valueListenable: widget.rest!,
                            builder: (context, value, _) {
                              final clamped = value.clamp(0.0, 1.0);
                              return Align(
                                alignment: Alignment.centerLeft,
                                child: FractionallySizedBox(
                                  widthFactor: clamped,
                                  heightFactor: 1.0,
                                  child: const ColoredBox(
                                    color: PulseCard.goldEdge,
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          // Crisp outer border (gold when playing, light outline when target).
          Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: radius,
                  border: Border.all(color: borderColor, width: borderWidth),
                ),
              ),
            ),
          ),
          // One-shot score pulse overlay (active only during a PulseBadge.scored
          // transition, never repeating).
          Positioned.fill(
            child: IgnorePointer(
              child: AnimatedBuilder(
                animation: _pulse,
                builder: (context, _) {
                  final t = _pulse.value;
                  if (t <= 0 || t >= 1) return const SizedBox.shrink();
                  final strength = math.sin(t * math.pi);
                  return DecoratedBox(
                    key: ValueKey('pulse-score-flash-${pulseGame.id}'),
                    decoration: BoxDecoration(
                      borderRadius: radius,
                      color: _pulseColor.withValues(alpha: 0.22 * strength),
                      border: Border.all(
                        color: _pulseColor.withValues(alpha: 0.95 * strength),
                        width: 2.4,
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _BadgePill extends StatelessWidget {
  const _BadgePill({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.88),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        label,
        maxLines: 1,
        softWrap: false,
        style: const TextStyle(
          fontSize: 8.5,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.45,
          height: 1.15,
          color: Colors.white,
        ),
      ),
    );
  }
}

class _TeamLine extends StatelessWidget {
  const _TeamLine({
    required this.team,
    required this.tone,
    required this.showScore,
    required this.leadingScore,
    required this.bright,
  });

  static const _tabular = [ui.FontFeature.tabularFigures()];
  static const _softShadow = [Shadow(color: Color(0x99000000), blurRadius: 4)];

  final SportsTeam team;
  final Color tone;
  final bool showScore;
  final bool leadingScore;
  final bool bright;

  @override
  Widget build(BuildContext context) {
    final label = pulseTeamLabel(team);
    final score = team.score ?? '';
    return Row(
      children: [
        _PulseTeamLogo(team: team, tone: tone, size: 20),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            softWrap: false,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight:
                  leadingScore || bright ? FontWeight.w700 : FontWeight.w600,
              height: 1.15,
              color: bright || leadingScore
                  ? Colors.white
                  : const Color(0xE0FFFFFF),
              shadows: GlassBlur.shadows(_softShadow),
            ),
          ),
        ),
        if (showScore && score.isNotEmpty) ...[
          const SizedBox(width: 6),
          Text(
            score,
            maxLines: 1,
            softWrap: false,
            textAlign: TextAlign.right,
            style: TextStyle(
              fontSize: 14,
              fontWeight: leadingScore ? FontWeight.w800 : FontWeight.w600,
              height: 1.1,
              color: leadingScore ? Colors.white : const Color(0xC8FFFFFF),
              fontFeatures: _tabular,
              shadows: GlassBlur.shadows(_softShadow),
            ),
          ),
        ],
      ],
    );
  }
}

class _PulseTeamLogo extends StatelessWidget {
  const _PulseTeamLogo({
    required this.team,
    required this.tone,
    required this.size,
  });

  final SportsTeam team;
  final Color tone;
  final double size;

  String _initials() {
    final raw = team.abbreviation.isNotEmpty
        ? team.abbreviation
        : team.shortName.isNotEmpty
            ? team.shortName
            : team.name;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '?';
    return (trimmed.length > 3 ? trimmed.substring(0, 3) : trimmed)
        .toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final px = (size * dpr).round().clamp(48, 128);
    final src = sportsLogoUrl(team.logoUrl, size: px);
    final darkSrc = sportsLogoUrl(sportsDarkLogoUrl(team.logoUrl), size: px);

    final fallback = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: tone.withValues(alpha: 0.88),
        border: Border.all(
          color: const Color(0x3DFFFFFF),
          width: 0.8,
        ),
      ),
      alignment: Alignment.center,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2),
          child: Text(
            _initials(),
            maxLines: 1,
            style: TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w800,
              fontSize: size * 0.42,
              height: 1.0,
            ),
          ),
        ),
      ),
    );

    if (src == null) return fallback;

    Widget image(String url, Widget Function() onError) {
      final debug = PulseCard.debugImage;
      if (debug != null) {
        return Image(
          image: debug(url),
          width: size,
          height: size,
          fit: BoxFit.contain,
          filterQuality: FilterQuality.medium,
          errorBuilder: (_, __, ___) => onError(),
        );
      }
      return CachedNetworkImage(
        imageUrl: url,
        width: size,
        height: size,
        fit: BoxFit.contain,
        memCacheWidth: px,
        filterQuality: FilterQuality.medium,
        fadeInDuration: Duration.zero,
        placeholder: (_, __) => fallback,
        errorWidget: (_, __, ___) => onError(),
      );
    }

    return SizedBox(
      width: size,
      height: size,
      child: darkSrc != null
          ? image(darkSrc, () => image(src, () => fallback))
          : image(src, () => fallback),
    );
  }
}
