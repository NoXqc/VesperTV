// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../../models/cyberpunk_palette.dart';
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

/// One floating see-through pill game card in the V-Pulse strip.
///
/// Performance (CLAUDE.md §10): no `BackdropFilter`, no `ImageFiltered`, no
/// repeating animation. Only the soft layers (translucent opposite-corner team
/// colour blooms and the localized dark scrim behind the text) are painted once
/// into a quarter-scale cached [ui.Image] ([_BakedPulseSoftBg]), while the
/// rounded clip ([cornerRadius]), outer borders, and top specular shine line
/// are drawn at full resolution so every edge stays crisp on a TV.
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

  /// Shared corner radius for every corner in the card (clip, borders, goal
  /// flash, and strip light).
  static const double cornerRadius = 20;

  /// VesperTV brand gold for the card currently on screen.
  static const Color goldEdge = vesperGold;

  /// Tests and render scripts: supplies an offline [ImageProvider] for a logo.
  @visibleForTesting
  static ImageProvider Function(String url)? debugImage;

  /// Tests: keys currently held in the baked soft-background image cache.
  @visibleForTesting
  static Iterable<String> get debugBakedKeys =>
      _BakedPulseSoftBgState._cache.keys;

  /// Tests: lookup of a cached baked soft-background image by key.
  @visibleForTesting
  static ui.Image? debugBakedImage(String key) =>
      _BakedPulseSoftBgState._cache[key];

  /// Tests: clears and disposes all cached baked soft-background images.
  @visibleForTesting
  static void debugClearBakedCache() {
    for (final img in _BakedPulseSoftBgState._cache.values) {
      img.dispose();
    }
    _BakedPulseSoftBgState._cache.clear();
  }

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
  static const _crispShadow = [
    Shadow(color: Color(0xCC000000), blurRadius: 5, offset: Offset(0, 1)),
    Shadow(color: Color(0x99000000), blurRadius: 2),
  ];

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

    final Color borderColor = widget.isPlaying
        ? PulseCard.goldEdge
        : widget.isTarget
            ? const Color(0xE6F7ECCB)
            : const Color(0x4DFFFFFF);
    final double borderWidth = widget.isPlaying
        ? 2.2
        : widget.isTarget
            ? 1.7
            : 1.0;

    final radius = BorderRadius.circular(PulseCard.cornerRadius);
    final emphasis = widget.isPlaying
        ? _CardEmphasis.playing
        : widget.isTarget
            ? _CardEmphasis.target
            : _CardEmphasis.plain;

    return SizedBox(
      width: widget.width,
      height: widget.height,
      child: Stack(
        children: [
          // Full-resolution rounded clip wrapping the quarter-scale baked soft
          // background, full-res specular top shine, content, and rest bar.
          Positioned.fill(
            child: ClipRRect(
              borderRadius: radius,
              child: Stack(
                children: [
                  Positioned.fill(
                    child: _BakedPulseSoftBg(
                      colors: colors,
                      emphasis: emphasis,
                    ),
                  ),
                  // Full-resolution crisp specular top shine + subtle team rail.
                  Positioned.fill(
                    child: IgnorePointer(
                      child: CustomPaint(
                        painter: _PulseShinePainter(
                          radius: PulseCard.cornerRadius,
                          firstTone: firstTone,
                          secondTone: secondTone,
                          emphasis: emphasis,
                        ),
                      ),
                    ),
                  ),
                  // Card body: top status/badge bar + two team rows.
                  Positioned.fill(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 6, 11, 7),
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
                                          : FontWeight.w600,
                                      letterSpacing: 0.2,
                                      color: widget.noSignal
                                          ? const Color(0xFFFF8A80)
                                          : const Color(0xE0FFFFFF),
                                      fontFeatures: _tabular,
                                      shadows: GlassBlur.shadows(_crispShadow),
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
                              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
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
                      height: 3.5,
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
          // Crisp full-resolution outer border (gold playing, pale target).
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
                      color: _pulseColor.withValues(alpha: 0.28 * strength),
                      border: Border.all(
                        color: _pulseColor.withValues(alpha: 0.95 * strength),
                        width: 2.5,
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

enum _CardEmphasis { plain, target, playing }

/// Quarter-scale cached picture of ONLY the soft parts of a [PulseCard]:
/// the translucent opposite-corner team-colour blooms and the localized soft
/// dark scrim behind the text/score region. Rounded clips, borders, and crisp
/// specular lines are drawn at full resolution above it.
class _BakedPulseSoftBg extends StatefulWidget {
  const _BakedPulseSoftBg({
    required this.colors,
    required this.emphasis,
  });

  final TeamCardColors colors;
  final _CardEmphasis emphasis;

  static const double _scale = 0.25;

  @override
  State<_BakedPulseSoftBg> createState() => _BakedPulseSoftBgState();
}

class _BakedPulseSoftBgState extends State<_BakedPulseSoftBg> {
  static final Map<String, ui.Image> _cache = {};
  static const _maxCache = 64;

  ui.Image? _image;
  String? _key;

  @override
  void dispose() {
    _image?.dispose();
    super.dispose();
  }

  ui.Image _bake(Size size, String key) {
    final hit = _cache.remove(key);
    if (hit != null) return _cache[key] = hit;
    final w = (size.width * _BakedPulseSoftBg._scale).ceil().clamp(16, 256);
    final h = (size.height * _BakedPulseSoftBg._scale).ceil().clamp(12, 128);
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..scale(w / size.width, h / size.height);
    _paintCornerAuraPill(canvas, size, widget.colors, widget.emphasis);
    final picture = recorder.endRecording();
    final image = picture.toImageSync(w, h);
    picture.dispose();
    while (_cache.length >= _maxCache) {
      _cache.remove(_cache.keys.first)?.dispose();
    }
    return _cache[key] = image;
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, constraints) {
      final size = constraints.biggest;
      if (!size.isFinite || size.isEmpty) return const SizedBox.shrink();
      final key = '${widget.emphasis.name}|'
          '${widget.colors.key}|${size.width.round()}x${size.height.round()}';
      if (key != _key) {
        _key = key;
        _image?.dispose();
        _image = _bake(size, key).clone();
      }
      return RawImage(
        image: _image,
        width: size.width,
        height: size.height,
        fit: BoxFit.fill,
        filterQuality: FilterQuality.low,
      );
    });
  }
}

/// Paints ONLY the soft layers (translucent opposite-corner team colour blooms
/// + localized soft dark scrim behind the text/score rows) into the
/// quarter-scale cached picture.
void _paintCornerAuraPill(
  Canvas canvas,
  Size size,
  TeamCardColors colors,
  _CardEmphasis emphasis,
) {
  final w = size.width;
  final h = size.height;
  final rect = Offset.zero & size;
  final first = TeamCardColors.tone(colors.away);
  final second = TeamCardColors.tone(colors.home);

  // Subtle boost when playing / target while keeping the whole pill genuinely
  // see-through so the live match shows through underneath.
  final boost = switch (emphasis) {
    _CardEmphasis.playing => 0.10,
    _CardEmphasis.target => 0.05,
    _CardEmphasis.plain => 0.0,
  };

  // Light smoky base tint so video stays visible through the pill.
  canvas.drawRect(
    rect,
    Paint()..color = Color.fromRGBO(7, 10, 16, 0.28 + boost * 0.4),
  );

  // Opposite-corner team-colour blooms (top-left = first, bottom-right = second).
  canvas.save();
  canvas.clipRect(rect);
  canvas.drawOval(
    Rect.fromCenter(
      center: Offset(w * 0.20, h * 0.22),
      width: w * 1.02,
      height: h * 0.98,
    ),
    Paint()
      ..color = first.withValues(alpha: (0.60 + boost).clamp(0.0, 0.84))
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, w * 0.16),
  );
  canvas.drawOval(
    Rect.fromCenter(
      center: Offset(w * 0.80, h * 0.80),
      width: w * 1.02,
      height: h * 0.98,
    ),
    Paint()
      ..color = second.withValues(alpha: (0.60 + boost).clamp(0.0, 0.84))
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, w * 0.16),
  );
  canvas.restore();

  // Localized soft dark scrim strictly behind the team rows + clock strip so
  // bright grass, white ice, and TV scoreboards never wash out the text.
  canvas.drawRRect(
    RRect.fromRectAndRadius(
      Rect.fromLTWH(w * 0.06, h * 0.27, w * 0.88, h * 0.64),
      Radius.circular(h * 0.25),
    ),
    Paint()
      ..color = const Color(0x6E04060B)
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, h * 0.13),
  );
  canvas.drawRRect(
    RRect.fromRectAndRadius(
      Rect.fromLTWH(w * 0.05, h * 0.06, w * 0.48, h * 0.19),
      Radius.circular(h * 0.09),
    ),
    Paint()
      ..color = const Color(0x5504060B)
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, h * 0.08),
  );
}

/// Full-resolution crisp specular top shine and subtle team-colour inner rail.
class _PulseShinePainter extends CustomPainter {
  const _PulseShinePainter({
    required this.radius,
    required this.firstTone,
    required this.secondTone,
    required this.emphasis,
  });

  final double radius;
  final Color firstTone;
  final Color secondTone;
  final _CardEmphasis emphasis;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    // Crisp 1 px top glass shine line between the rounded top corners.
    final inset = math.max(radius * 0.75, 10.0);
    if (w > inset * 2 + 4) {
      final topAlpha = emphasis == _CardEmphasis.playing ? 0.55 : 0.40;
      canvas.drawLine(
        Offset(inset, 1.0),
        Offset(w - inset, 1.0),
        Paint()
          ..strokeWidth = 1.0
          ..shader = ui.Gradient.linear(
            Offset(inset, 0),
            Offset(w - inset, 0),
            [
              Colors.white.withValues(alpha: 0.0),
              Colors.white.withValues(alpha: topAlpha),
              Colors.white.withValues(alpha: 0.0),
            ],
            const [0.0, 0.5, 1.0],
          ),
      );
    }

    // Subtle team-coloured inner left rail inset cleanly inside the pill curve
    // so both teams' colours stay legible even when one side is dark charcoal.
    final railY0 = math.max(radius * 0.65, 14.0);
    final railY1 = h - railY0;
    if (railY1 - railY0 > 12) {
      final mid = (railY0 + railY1) / 2;
      final railX = emphasis == _CardEmphasis.playing ? 4.5 : 3.5;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTRB(railX, railY0, railX + 2.5, mid - 1.5),
          const Radius.circular(2),
        ),
        Paint()..color = firstTone.withValues(alpha: 0.92),
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTRB(railX, mid + 1.5, railX + 2.5, railY1),
          const Radius.circular(2),
        ),
        Paint()..color = secondTone.withValues(alpha: 0.92),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _PulseShinePainter oldDelegate) =>
      oldDelegate.radius != radius ||
      oldDelegate.firstTone != firstTone ||
      oldDelegate.secondTone != secondTone ||
      oldDelegate.emphasis != emphasis;
}

class _BadgePill extends StatelessWidget {
  const _BadgePill({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5.5, vertical: 1.5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(5),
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
  static const _crispShadow = [
    Shadow(color: Color(0xD9000000), blurRadius: 5, offset: Offset(0, 1)),
    Shadow(color: Color(0xB3000000), blurRadius: 2),
  ];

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
                  : const Color(0xEBFFFFFF),
              shadows: GlassBlur.shadows(_crispShadow),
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
              color: leadingScore ? Colors.white : const Color(0xD9FFFFFF),
              fontFeatures: _tabular,
              shadows: GlassBlur.shadows(_crispShadow),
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
        color: tone.withValues(alpha: 0.92),
        border: Border.all(
          color: const Color(0x4DFFFFFF),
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
