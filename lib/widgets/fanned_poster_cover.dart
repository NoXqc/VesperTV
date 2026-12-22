import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../utils/image_urls.dart';
import '../utils/refined_finish.dart';
import 'hd_network_image.dart';

/// Native "fanned-poster" artwork cover for collection tiles that have no
/// custom cover image (or whose cover image fails to load).
///
/// Renders 1–4 mini posters fanned in a layered arc over a subtle dark
/// deterministic gradient backdrop, with a clean bottom scrim and title
/// overlay when [showTitleOverlay] is true. Uses zero [BackdropFilter] layers
/// and zero repeating animations so scrolling collection rows stays lightweight
/// on TV boxes.
class FannedPosterCover extends StatelessWidget {
  const FannedPosterCover({
    super.key,
    required this.title,
    this.emoji,
    this.posters = const [],
    this.showTitleOverlay = true,
    this.imageBuilder,
  });

  final String title;
  final String? emoji;
  final List<String> posters;

  /// Draw the folder title inside the card over a bottom scrim. Set false when
  /// the parent tile already shows the title underneath and posters are drawn.
  final bool showTitleOverlay;

  /// Optional override for rendering each poster image (used by tests/previews).
  final Widget Function(String url, int decodeWidth)? imageBuilder;

  static const _palettes = <(Color, Color, Color)>[
    (Color(0xFF1F2A44), Color(0xFF111622), Color(0xFF3E63A8)), // Indigo
    (Color(0xFF193238), Color(0xFF0E191D), Color(0xFF2D7D8C)), // Teal
    (Color(0xFF381E2B), Color(0xFF190F15), Color(0xFFA24468)), // Burgundy
    (Color(0xFF362819), Color(0xFF19130D), Color(0xFFAE7632)), // Amber
    (Color(0xFF1C3226), Color(0xFF0E1A13), Color(0xFF37885C)), // Emerald
    (Color(0xFF2B213D), Color(0xFF15101F), Color(0xFF7252B0)), // Plum
    (Color(0xFF1E2D3B), Color(0xFF10171F), Color(0xFF4577A8)), // Steel
    (Color(0xFF312420), Color(0xFF17110F), Color(0xFF98604B)), // Bronze
  ];

  static (Color, Color, Color) _paletteFor(String key) {
    var hash = 0x811c9dc5;
    for (final unit in key.toLowerCase().codeUnits) {
      hash = ((hash ^ unit) * 0x01000193) & 0xffffffff;
    }
    return _palettes[hash % _palettes.length];
  }

  @override
  Widget build(BuildContext context) {
    final (top, bottom, glow) = _paletteFor(title);
    final validPosters = posters
        .map((u) => u.trim())
        .where((u) => u.isNotEmpty)
        .take(4)
        .toList();

    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth.isFinite ? constraints.maxWidth : 280.0;
        final h =
            constraints.maxHeight.isFinite ? constraints.maxHeight : 180.0;
        final isWide = w / math.max(1.0, h) >= 1.2;

        return Stack(
          fit: StackFit.expand,
          children: [
            // Base cinematic dark gradient.
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [top, bottom],
                ),
              ),
            ),
            // Soft radial sheen behind the poster fan.
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: const Alignment(0, -0.35),
                  radius: 0.95,
                  colors: [
                    glow.withValues(alpha: 0.28),
                    Colors.transparent,
                  ],
                ),
              ),
            ),
            if (validPosters.isNotEmpty)
              _buildFan(context, validPosters, w, h, isWide)
            else
              _buildTextOnly(),
            if (validPosters.isNotEmpty && showTitleOverlay) ...[
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment(0, 0.05),
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.transparent,
                      Color(0x99080A0E),
                      Color(0xE006080C),
                    ],
                  ),
                ),
              ),
              Align(
                alignment: Alignment.bottomLeft,
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    math.max(10, w * 0.045),
                    0,
                    math.max(10, w * 0.045),
                    math.max(8, h * 0.055),
                  ),
                  child: Text(
                    [if (emoji != null) emoji!, title].join(' '),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: (h * 0.088).clamp(12.0, 17.0),
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.2,
                      color: Colors.white,
                      height: 1.15,
                      shadows: GlassBlur.shadows(const [
                        Shadow(
                          color: Color(0xCC000000),
                          blurRadius: 8,
                          offset: Offset(0, 1),
                        ),
                      ]),
                    ),
                  ),
                ),
              ),
            ],
            // Subtle top specular hairline for crisp card definition.
            IgnorePointer(
              child: Align(
                alignment: Alignment.topCenter,
                child: Container(
                  height: 1,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [
                        Colors.transparent,
                        Colors.white.withValues(alpha: 0.18),
                        Colors.transparent,
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildTextOnly() => Center(
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Text(
            [if (emoji != null) emoji!, title].join('\n'),
            textAlign: TextAlign.center,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: Colors.white,
            ),
          ),
        ),
      );

  Widget _buildFan(
    BuildContext context,
    List<String> urls,
    double tileW,
    double tileH,
    bool isWide,
  ) {
    // Cap to 3 posters on tall/square tiles so they stay clearly readable.
    final visible = (!isWide && urls.length > 3) ? urls.sublist(0, 3) : urls;
    final posterH = tileH * (showTitleOverlay ? 0.72 : 0.80);
    final posterW = (posterH * 0.67).clamp(44.0, tileW * 0.58);
    final baseY = showTitleOverlay ? -tileH * 0.05 : tileH * 0.02;
    final decodeWidth = HdNetworkImage.cardDecodeWidth(context, posterW);

    // Back-to-front slots: (urlIndex, dxFactor, dyOffset, angleDeg, scale, dim).
    final slots = _slotsFor(visible.length, isWide, tileW, posterW, tileH);

    return Stack(
      clipBehavior: Clip.none,
      children: [
        for (final s in slots)
          Align(
            alignment: Alignment.center,
            child: Transform.translate(
              offset: Offset(s.dx, baseY + s.dy),
              child: Transform.rotate(
                angle: s.angleDeg * math.pi / 180,
                child: Transform.scale(
                  scale: s.scale,
                  child: _MiniPoster(
                    url: visible[s.index],
                    width: posterW,
                    height: posterH,
                    decodeWidth: decodeWidth,
                    isFront: s.isFront,
                    dimAlpha: s.dimAlpha,
                    imageBuilder: imageBuilder,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  static List<_FanSlot> _slotsFor(
    int count,
    bool isWide,
    double tileW,
    double posterW,
    double tileH,
  ) {
    switch (count) {
      case 1:
        return const [
          _FanSlot(
              index: 0, dx: 0, dy: 0, angleDeg: 0, scale: 1.0, isFront: true),
        ];
      case 2:
        final spread = isWide ? posterW * 0.42 : posterW * 0.24;
        return [
          _FanSlot(
            index: 1,
            dx: -spread,
            dy: tileH * 0.03,
            angleDeg: -9,
            scale: 0.92,
            dimAlpha: 0.16,
          ),
          _FanSlot(
            index: 0,
            dx: spread * 0.75,
            dy: -tileH * 0.01,
            angleDeg: 5,
            scale: 1.0,
            isFront: true,
          ),
        ];
      case 3:
        final spread = isWide
            ? math.min(posterW * 0.68, tileW * 0.25)
            : math.min(posterW * 0.36, tileW * 0.20);
        return [
          _FanSlot(
            index: 1,
            dx: -spread,
            dy: tileH * 0.05,
            angleDeg: isWide ? -13 : -10,
            scale: 0.88,
            dimAlpha: 0.22,
          ),
          _FanSlot(
            index: 2,
            dx: spread,
            dy: tileH * 0.05,
            angleDeg: isWide ? 13 : 10,
            scale: 0.88,
            dimAlpha: 0.22,
          ),
          const _FanSlot(
            index: 0,
            dx: 0,
            dy: 0,
            angleDeg: 0,
            scale: 1.0,
            isFront: true,
          ),
        ];
      default:
        // 4 posters on wide tiles: balanced 4-card arc.
        final outer = math.min(posterW * 0.94, tileW * 0.31);
        final inner = math.min(posterW * 0.36, tileW * 0.12);
        return [
          _FanSlot(
            index: 3,
            dx: -outer,
            dy: tileH * 0.09,
            angleDeg: -16,
            scale: 0.82,
            dimAlpha: 0.30,
          ),
          _FanSlot(
            index: 2,
            dx: outer,
            dy: tileH * 0.09,
            angleDeg: 16,
            scale: 0.82,
            dimAlpha: 0.30,
          ),
          _FanSlot(
            index: 1,
            dx: -inner,
            dy: tileH * 0.02,
            angleDeg: -6,
            scale: 0.94,
            dimAlpha: 0.10,
          ),
          _FanSlot(
            index: 0,
            dx: inner * 0.85,
            dy: -tileH * 0.01,
            angleDeg: 4,
            scale: 1.0,
            isFront: true,
          ),
        ];
    }
  }
}

class _FanSlot {
  const _FanSlot({
    required this.index,
    required this.dx,
    required this.dy,
    required this.angleDeg,
    required this.scale,
    this.isFront = false,
    this.dimAlpha = 0.0,
  });

  final int index;
  final double dx;
  final double dy;
  final double angleDeg;
  final double scale;
  final bool isFront;
  final double dimAlpha;
}

class _MiniPoster extends StatelessWidget {
  const _MiniPoster({
    required this.url,
    required this.width,
    required this.height,
    required this.decodeWidth,
    required this.isFront,
    required this.dimAlpha,
    this.imageBuilder,
  });

  final String url;
  final double width;
  final double height;
  final int decodeWidth;
  final bool isFront;
  final double dimAlpha;
  final Widget Function(String url, int decodeWidth)? imageBuilder;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(6);
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: const Color(0xFF181A20),
        borderRadius: radius,
        boxShadow: GlassBlur.shadows([
          BoxShadow(
            color: Colors.black.withValues(alpha: isFront ? 0.65 : 0.45),
            blurRadius: isFront ? 12 : 8,
            offset: const Offset(0, 4),
          ),
        ]),
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (imageBuilder != null)
              imageBuilder!(url, decodeWidth)
            else
              HdNetworkImage(
                url: url,
                kind: ImageKind.poster,
                fit: BoxFit.cover,
                decodeWidth: decodeWidth,
                errorWidget: (_) => const DecoratedBox(
                  decoration: BoxDecoration(color: Color(0xFF23262F)),
                ),
              ),
            if (dimAlpha > 0)
              DecoratedBox(
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: dimAlpha),
                ),
              ),
            DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: radius,
                border: Border.all(
                  color: Colors.white.withValues(alpha: isFront ? 0.24 : 0.14),
                  width: 1,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
