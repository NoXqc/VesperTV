// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

/// The other device's screen as something to click, on the helper's side of
/// remote assistance (dev-notes/remote-assist.md; owner, 2026-12-11:
/// "Windows can't use the mouse on the box").
library;

import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

/// A left click or finger tap = [onTap] (held for [holdAfter] = with its
/// length, a long press), the mouse wheel or a trackpad = [onScroll] in
/// notches (up negative), a right-click = [onBack]. Places are fractions of
/// the picture, which [child] draws fitted (contain) in this box: nothing
/// happens on the black bars around it.
class AssistPointerArea extends StatefulWidget {
  const AssistPointerArea({
    super.key,
    required this.frame,
    required this.onTap,
    required this.onScroll,
    required this.onBack,
    required this.child,
  });

  /// The picture's own size (only its shape matters).
  final Size frame;
  final void Function(Offset at, int holdMs) onTap;
  final void Function(Offset at, int notches) onScroll;
  final VoidCallback onBack;
  final Widget child;

  /// A press at least this long goes over as a long press.
  static const holdAfter = Duration(milliseconds: 550);

  /// A long press is sent at least this long (the other side's long press
  /// fires at 500 ms).
  static const minHoldMs = 700;

  /// Moving further than this is a drag, not a click.
  static const slop = 14.0;

  /// At most one scroll message in this time: a fast wheel adds up.
  static const scrollEvery = Duration(milliseconds: 120);

  /// Tests: the clock that measures a press.
  @visibleForTesting
  static DateTime Function() debugNow = DateTime.now;

  /// Where a [frame] fitted (contain) in a [box] is drawn.
  static Rect pictureRect(Size box, Size frame) {
    if (box.isEmpty || frame.isEmpty) return Rect.zero;
    final size = applyBoxFit(BoxFit.contain, frame, box).destination;
    return Alignment.center.inscribe(size, Offset.zero & box);
  }

  /// [local] as fractions of the picture, or null on a black bar.
  static Offset? fractionAt(Offset local, Size box, Size frame) {
    final rect = pictureRect(box, frame);
    if (rect.isEmpty || !rect.contains(local)) return null;
    return Offset((local.dx - rect.left) / rect.width,
        (local.dy - rect.top) / rect.height);
  }

  @override
  State<AssistPointerArea> createState() => _AssistPointerAreaState();
}

class _AssistPointerAreaState extends State<AssistPointerArea> {
  Size _box = Size.zero;

  /// The press going on: its pointer, where and when it started.
  int? _pointer;
  Offset? _downAt;
  Offset? _spot;
  DateTime? _downTime;

  /// Where the last click landed, shown for a moment.
  Offset? _ring;
  Timer? _ringTimer;

  /// Wheel movement not sent yet.
  double _smooth = 0;
  int _notches = 0;
  Offset? _wheelSpot;
  Timer? _wheelTimer;

  @override
  void dispose() {
    _ringTimer?.cancel();
    _wheelTimer?.cancel();
    super.dispose();
  }

  Offset? _at(Offset local) =>
      AssistPointerArea.fractionAt(local, _box, widget.frame);

  void _showRing(Offset local) {
    _ringTimer?.cancel();
    setState(() => _ring = local);
    _ringTimer = Timer(const Duration(milliseconds: 450), () {
      if (mounted) setState(() => _ring = null);
    });
  }

  void _down(PointerDownEvent e) {
    final at = _at(e.localPosition);
    // A second finger: neither is a click.
    if (_pointer != null) return _forget();
    if (at == null) return;
    if (e.buttons & kSecondaryButton != 0) {
      _showRing(e.localPosition);
      widget.onBack();
      return;
    }
    if (e.buttons & kPrimaryButton == 0) return;
    _pointer = e.pointer;
    _downAt = e.localPosition;
    _spot = at;
    _downTime = AssistPointerArea.debugNow();
  }

  void _move(PointerMoveEvent e) {
    final start = _downAt;
    if (e.pointer != _pointer || start == null) return;
    if ((e.localPosition - start).distance > AssistPointerArea.slop) _forget();
  }

  void _up(PointerUpEvent e) {
    final spot = _spot, start = _downTime;
    if (e.pointer != _pointer || spot == null || start == null) return;
    _forget();
    final held = AssistPointerArea.debugNow().difference(start);
    final hold = held >= AssistPointerArea.holdAfter
        ? held.inMilliseconds.clamp(AssistPointerArea.minHoldMs, 5000)
        : 0;
    _showRing(e.localPosition);
    widget.onTap(spot, hold);
  }

  void _forget() {
    _pointer = null;
    _downAt = null;
    _spot = null;
    _downTime = null;
  }

  void _signal(PointerSignalEvent e) {
    if (e is! PointerScrollEvent) return;
    final dy = e.scrollDelta.dy;
    if (dy == 0) return;
    // A wheel's notch comes as one big step (about 40 to 100 px, by system);
    // a trackpad as many small ones.
    if (dy.abs() >= 20) {
      final notches = (dy.abs() / 100).round().clamp(1, 10);
      _wheel(e.localPosition, dy > 0 ? notches : -notches);
    } else {
      _slide(e.localPosition, dy);
    }
  }

  void _slide(Offset local, double dy) {
    _smooth += dy;
    final notches = (_smooth / 40).truncate();
    if (notches == 0) return;
    _smooth -= notches * 40;
    _wheel(local, notches);
  }

  void _wheel(Offset local, int notches) {
    final at = _at(local);
    if (at == null) return;
    _wheelSpot = at;
    _notches += notches;
    if (_wheelTimer == null) _sendWheel();
  }

  void _sendWheel() {
    final at = _wheelSpot;
    final notches = _notches.clamp(-10, 10);
    _notches = 0;
    if (at == null || notches == 0) {
      _wheelTimer = null;
      return;
    }
    widget.onScroll(at, notches);
    _wheelTimer = Timer(AssistPointerArea.scrollEvery, _sendWheel);
  }

  @override
  Widget build(BuildContext context) {
    final ring = _ring;
    return LayoutBuilder(builder: (context, constraints) {
      _box = constraints.biggest;
      return Listener(
        key: const ValueKey('assistPointer'),
        behavior: HitTestBehavior.opaque,
        onPointerDown: _down,
        onPointerMove: _move,
        onPointerUp: _up,
        onPointerCancel: (_) => _forget(),
        onPointerSignal: _signal,
        // A Mac's trackpad scrolls this way: fingers down = scroll up.
        onPointerPanZoomUpdate: (e) =>
            _slide(e.localPosition, -e.localPanDelta.dy),
        child: Stack(fit: StackFit.expand, children: [
          widget.child,
          if (ring != null)
            Positioned(
              left: ring.dx - 18,
              top: ring.dy - 18,
              child: IgnorePointer(
                child: Container(
                  key: const ValueKey('assistRing'),
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                        color: Theme.of(context).colorScheme.primary, width: 3),
                  ),
                ),
              ),
            ),
        ]),
      );
    });
  }
}
