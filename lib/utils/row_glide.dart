// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// Moves a list of equal rows to where a step of the remote needs it: a short
/// glide instead of a jump (2026-12-26: beside TiviMate on the Homatics,
/// a held Down drew one picture per row, TiviMate's about two).
///
/// Never `ScrollController.animateTo`: over a big list that builds every row
/// on the way (an ANR-length freeze, CLAUDE.md §10). Here a step further than
/// [farthest] rows jumps as before, the time is fixed, and a new step while
/// one is under way carries on from where the view is.
class RowGlide {
  RowGlide(TickerProvider vsync, this._scroll) {
    _ticker = vsync.createTicker(_tick);
  }

  final ScrollController _scroll;
  late final Ticker _ticker;

  /// A step on its own.
  static const single = Duration(milliseconds: 130);

  /// Steps that follow each other faster than [heldGap]: a held key. Android
  /// repeats one every 50 ms; a little longer than that at an even speed, and
  /// the rows run on without a stop between two steps.
  static const held = Duration(milliseconds: 60);
  static const heldGap = Duration(milliseconds: 110);

  /// Rows: further away is a jump.
  static const farthest = 3.5;

  /// Tests that look at where a step lands, not at the way there.
  static bool debugJumps = false;

  static final _running = Stopwatch()..start();
  static Duration _runningTime() => _running.elapsed;

  /// The time between two steps; a widget test sets its own clock.
  static Duration Function() clock = _runningTime;

  double _from = 0;
  double? _target;

  /// Where the last frame put the view, and how far it may be from there:
  /// further and something else moved it (a jump to a group, a finger), and
  /// the glide lets go. Rows of differing heights shift it a little.
  double _at = 0;
  double _slack = 0;
  Duration _length = single;
  Duration _last = Duration.zero;
  double _doneMs = 0;
  bool _first = false;
  Duration? _steppedAt;

  /// Where the view is going, else where it is.
  double get offset => _target ?? _scroll.offset;

  bool get moving => _target != null;

  /// Each step of the remote, whether the view has to move or not, so that a
  /// held key is known by the time it reaches the edge: true when it follows
  /// the last one within [heldGap].
  bool step() {
    final now = clock(), last = _steppedAt;
    _steppedAt = now;
    return !debugJumps && last != null && now - last < heldGap;
  }

  void to(double target, {required double rowExtent, bool heldKey = false}) {
    final at = _scroll.offset;
    if (debugJumps || (target - at).abs() > rowExtent * farthest) {
      jump(target);
      return;
    }
    if (target == _target) return;
    _from = _at = at;
    _slack = rowExtent;
    _target = target;
    _length = heldKey ? held : single;
    _doneMs = 0;
    _first = true;
    // Under way already: its clock goes on.
    if (!_ticker.isActive) {
      _last = Duration.zero;
      _ticker.start();
    }
  }

  void _tick(Duration elapsed) {
    // A ticker's first time is 0: it counts as one frame, or the view would
    // stand still for it.
    final ms = elapsed == Duration.zero && _first
        ? 16.0
        : (elapsed - _last).inMicroseconds / 1000;
    _first = false;
    _last = elapsed;
    final target = _target;
    if (target == null || _scroll.positions.length != 1) return stop();
    if ((_scroll.offset - _at).abs() > _slack) return stop();
    _doneMs += ms;
    final t = math.min(1.0, _doneMs / _length.inMilliseconds);
    if (t >= 1) return jump(target);
    final k = _length == held ? t : Curves.easeOutCubic.transform(t);
    _scroll.jumpTo(_at = _from + (target - _from) * k);
  }

  /// There at once.
  void jump(double target) {
    stop();
    if (_scroll.hasClients && _scroll.offset != target) _scroll.jumpTo(target);
  }

  /// Lands where it was going (the page is covered, a mouse takes over).
  void finish() {
    if (_target case final target?) jump(target);
  }

  void stop() {
    _target = null;
    if (_ticker.isActive) _ticker.stop();
  }

  void dispose() => _ticker.dispose();
}

/// A list whose rows bring themselves to its middle when the remote reaches
/// them, gliding there ([RowGlide]): the live groups, the Movies / TV Shows
/// groups, the plain channel list. A jump per press looked rough beside the
/// guide (owner, 2026-12-26: "the same channels scroll fixes to the groups").
class RowGlideList extends StatefulWidget {
  const RowGlideList(
      {super.key, required this.controller, required this.child});

  /// The one of the list in [child].
  final ScrollController controller;
  final Widget child;

  /// Brings the row at [context] to the middle of its list. False when it
  /// isn't in such a list, or that list isn't laid out yet.
  static bool center(BuildContext context) {
    final glide = context.getInheritedWidgetOfExactType<_GlideOf>()?.glide;
    final row = context.findRenderObject();
    final scroll = glide?._scroll;
    if (glide == null ||
        row is! RenderBox ||
        !row.hasSize ||
        scroll!.positions.length != 1 ||
        !identical(Scrollable.maybeOf(context)?.position, scroll.position) ||
        !scroll.position.hasContentDimensions) {
      return false;
    }
    final position = scroll.position;
    final target = RenderAbstractViewport.of(row)
        .getOffsetToReveal(row, 0.5)
        .offset
        .clamp(position.minScrollExtent, position.maxScrollExtent);
    final held = glide.step();
    if (target != glide.offset) {
      glide.to(target, rowExtent: row.size.height, heldKey: held);
    }
    return true;
  }

  @override
  State<RowGlideList> createState() => _RowGlideListState();
}

class _RowGlideListState extends State<RowGlideList>
    with SingleTickerProviderStateMixin {
  late RowGlide _glide = RowGlide(this, widget.controller);

  @override
  void didUpdateWidget(RowGlideList old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      _glide.dispose();
      _glide = RowGlide(this, widget.controller);
    }
  }

  @override
  void dispose() {
    _glide.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      _GlideOf(glide: _glide, child: widget.child);
}

class _GlideOf extends InheritedWidget {
  const _GlideOf({required this.glide, required super.child});

  final RowGlide glide;

  @override
  bool updateShouldNotify(_GlideOf old) => false;
}
