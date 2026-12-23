import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../models/sports.dart';
import 'baked_backdrop.dart';
import 'sports_widgets.dart';

/// The big glow behind Sports Trak in the colours of the game the remote is
/// on (the cards draw their own colours).
///
/// One step to another game fades to its colours at once. A step that comes
/// while the remote is still moving ([moving] since the last one) switches
/// straight to them: the fades of a run of steps used to pile up, each one
/// more full-screen picture for the box to blend on every frame (owner's
/// Homatics, 2026-12-23: 124 of 134 frames slow, 74 ms each). The colours
/// are never late and never missing ("It would look bad ...").
class SportsTeamGlow extends StatefulWidget {
  const SportsTeamGlow({super.key, required this.game});

  final SportsGame? game;

  /// How long one step's fade takes.
  static const Duration fade = Duration(milliseconds: 400);

  /// A step this soon after the one before it: the remote is moving.
  static const Duration moving = Duration(milliseconds: 600);

  static List<Decoration> layersFor(SportsGame? game) {
    final a = sportsTeamColor(game?.first.color) ?? Colors.transparent;
    final b = sportsTeamColor(game?.second.color) ?? Colors.transparent;
    return [
      BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.topRight,
          colors: [
            a.withValues(alpha: 0.32),
            Colors.transparent,
            b.withValues(alpha: 0.32),
          ],
          stops: const [0, 0.5, 1],
        ),
      ),
      const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.transparent, Colors.black],
          stops: [0.3, 0.85],
        ),
      ),
    ];
  }

  @override
  State<SportsTeamGlow> createState() => _SportsTeamGlowState();
}

class _SportsTeamGlowState extends State<SportsTeamGlow>
    with SingleTickerProviderStateMixin {
  late final AnimationController _in =
      AnimationController(vsync: this, duration: SportsTeamGlow.fade, value: 1)
        ..addStatusListener((status) {
          // The fade is over: one picture again.
          if (status == AnimationStatus.completed && _before != null) {
            setState(() => _before = null);
          }
        });
  late final Animation<double> _out = ReverseAnimation(_in);

  late List<Decoration> _now = SportsTeamGlow.layersFor(widget.game);

  /// The colours fading out; null = nothing fades.
  List<Decoration>? _before;

  /// Runs for [SportsTeamGlow.moving] after each step.
  Timer? _step;

  @override
  void didUpdateWidget(SportsTeamGlow old) {
    super.didUpdateWidget(old);
    final layers = SportsTeamGlow.layersFor(widget.game);
    if (widget.game?.id == old.game?.id) {
      // The same game read again (a score): never a fade.
      _now = layers;
      return;
    }
    final moving = _step?.isActive ?? false;
    _step?.cancel();
    _step = Timer(SportsTeamGlow.moving, () {});
    if (listEquals(layers, _now)) return;
    if (moving) {
      _before = null;
      _now = layers;
      _in.value = 1;
    } else {
      _before = _now;
      _now = layers;
      _in.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _step?.cancel();
    _in.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final before = _before;
    return IgnorePointer(
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Baked once into small images: the two full-screen gradients cost
          // 20 ms of every frame on the Homatics (BakedBackdrop). Faded by
          // the picture's own alpha, not a FadeTransition: that one draws
          // the whole screen offscreen first.
          if (before != null)
            BakedBackdrop(
                key: const ValueKey('before'), layers: before, opacity: _out),
          BakedBackdrop(
              key: const ValueKey('now'),
              layers: _now,
              opacity: before == null ? null : _in),
        ],
      ),
    );
  }
}
