// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/material.dart';

/// Says how much of the screen's bottom something takes while it is built
/// (the player's bar, V-Pulse's cards, the resume pill): the goals alert's
/// players stand above the tallest one instead of on it. Draws nothing.
class BottomTaken extends StatefulWidget {
  const BottomTaken(this.height, {super.key});

  /// From the screen's bottom edge; 0 = nothing there now.
  final double height;

  static final ValueNotifier<double> tallest = ValueNotifier(0);
  static final Map<State, double> _taken = {};

  static void _tell() {
    final now = _taken.values.fold(0.0, (a, b) => a > b ? a : b);
    if (now == tallest.value) return;
    // Called while the screen builds: whoever listens is told after it.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      tallest.value = _taken.values.fold(0.0, (a, b) => a > b ? a : b);
    });
  }

  @override
  State<BottomTaken> createState() => _BottomTakenState();
}

class _BottomTakenState extends State<BottomTaken> {
  @override
  void initState() {
    super.initState();
    _set();
  }

  @override
  void didUpdateWidget(BottomTaken old) {
    super.didUpdateWidget(old);
    if (old.height != widget.height) _set();
  }

  void _set() {
    BottomTaken._taken[this] = widget.height;
    BottomTaken._tell();
  }

  @override
  void dispose() {
    BottomTaken._taken.remove(this);
    BottomTaken._tell();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
