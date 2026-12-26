// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/widgets.dart';

/// Keeps the remote on this page while it is the one on top.
///
/// A profile switch builds the TV home again behind the page that asked for
/// it, and the new home takes the focus as it mounts: every key then went to
/// the covered home and the page looked frozen (Manage, 2026-12-25). When the
/// focus leaves for something outside, it goes back to where it was here.
class KeepFocusHere extends StatefulWidget {
  const KeepFocusHere({super.key, required this.first, required this.child});

  /// Focused when nothing here had it yet.
  final FocusNode first;
  final Widget child;

  @override
  State<KeepFocusHere> createState() => _KeepFocusHereState();
}

class _KeepFocusHereState extends State<KeepFocusHere> {
  final _here = FocusNode(canRequestFocus: false, skipTraversal: true);
  FocusNode? _last;
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_moved);
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_moved);
    _here.dispose();
    super.dispose();
  }

  void _moved() {
    if (_here.hasFocus) {
      _last = FocusManager.instance.primaryFocus;
      return;
    }
    if (_checking) return;
    _checking = true;
    // After the frame: a page or dialog opening over this one is the one on
    // top by then.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checking = false;
      if (!mounted || _here.hasFocus) return;
      if (ModalRoute.of(context)?.isCurrent != true) return;
      final last = _last;
      final node = last != null && (last.context?.mounted ?? false)
          ? last
          : widget.first;
      if (node.context?.mounted ?? false) {
        debugPrint('KeepFocus: the page behind took the remote, back here');
        node.requestFocus();
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  Widget build(BuildContext context) =>
      Focus(focusNode: _here, child: widget.child);
}
