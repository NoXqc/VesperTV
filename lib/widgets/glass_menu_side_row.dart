// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'tv_text_field_gate.dart';
import 'glass_menu.dart';
import 'tv_canvas.dart';
import 'tv_dialog_option.dart';

/// A row of a hold menu that keeps its own options beside it: "Record ›".
/// Right, OK or a tap opens them, Left or Back closes them, and the menu
/// stays where it is (owner, 2026-12-29, the channel's menu had up to 25
/// rows: "Similar to the playlist group when multiple playlists are active.
/// Scroll into it, RIGHT opens the option for that setting").
///
/// [options] pop the menu with their value like any [TvDialogOption] in it:
/// use the menu's own context.
class GlassMenuSideRow extends StatefulWidget {
  const GlassMenuSideRow({
    super.key,
    required this.label,
    required this.options,
  });

  final String label;
  final List<Widget> options;

  /// Beside the menu when there is room, else over it.
  static const width = 280.0;

  @override
  State<GlassMenuSideRow> createState() => _GlassMenuSideRowState();
}

class _GlassMenuSideRowState extends State<GlassMenuSideRow> {
  final _portal = OverlayPortalController();
  final _row = FocusNode(debugLabel: 'menu-side-row');
  final _side = FocusScopeNode(debugLabel: 'menu-side');
  Rect _at = Rect.zero;

  /// The one with its options open: a tap on another row closes them.
  static _GlassMenuSideRowState? _shown;

  @override
  void dispose() {
    if (_shown == this) _shown = null;
    _row.dispose();
    _side.dispose();
    super.dispose();
  }

  void _open() {
    final box = context.findRenderObject();
    if (_portal.isShowing || box is! RenderBox || !box.hasSize) return;
    final other = _shown;
    if (other != null) other.setState(other._portal.hide);
    _shown = this;
    setState(() {
      _at = overlayRectOf(context, box);
      _portal.show();
    });
  }

  void _close() {
    if (!_portal.isShowing) return;
    _shown = null;
    setState(_portal.hide);
    _row.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final open = _portal.isShowing;
    return PopScope(
      canPop: !open,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _close();
      },
      child: OverlayPortal.overlayChildLayoutBuilder(
        controller: _portal,
        overlayChildBuilder: _options,
        child: CallbackShortcuts(
          bindings: {
            const TvNavigationActivator(LogicalKeyboardKey.arrowRight): _open,
          },
          child: TvDialogOption(
            focusNode: _row,
            selected: open,
            onPressed: open ? _close : _open,
            child: Row(children: [
              Expanded(child: Text(widget.label)),
              const Icon(Icons.chevron_right, size: 20, color: Colors.white60),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _options(BuildContext context, OverlayChildLayoutInfo info) =>
      CustomSingleChildLayout(
        delegate: _Beside(_at),
        child: CallbackShortcuts(
          bindings: {
            const TvNavigationActivator(LogicalKeyboardKey.arrowLeft): _close,
          },
          child: FocusScope(
            node: _side,
            autofocus: true,
            child: GlassMenuSurface(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final (i, o) in widget.options.indexed)
                      if (i == 0 && o is TvDialogOption)
                        TvDialogOption(
                            autofocus: true,
                            onPressed: o.onPressed,
                            child: o.child)
                      else
                        o,
                  ],
                ),
              ),
            ),
          ),
        ),
      );
}

/// Right of the menu, level with [row]; over the menu where the screen is
/// too narrow (a phone).
class _Beside extends SingleChildLayoutDelegate {
  const _Beside(this.row);
  final Rect row;

  static const _edge = 12.0;

  /// The row ends this far inside the menu's panel.
  static const _inset = 8.0;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints(
        minWidth:
            math.min(GlassMenuSideRow.width, constraints.maxWidth - 2 * _edge),
        maxWidth:
            math.min(GlassMenuSideRow.width, constraints.maxWidth - 2 * _edge),
        maxHeight: math.max(0, constraints.maxHeight - 2 * _edge),
      );

  @override
  Offset getPositionForChild(Size size, Size child) {
    double within(double v, double max) =>
        v.clamp(_edge, math.max(_edge, max - _edge)).toDouble();
    final beside = row.right + _inset + 6;
    final left = beside + child.width <= size.width - _edge
        ? beside
        : row.right - child.width;
    return Offset(within(left, size.width - child.width),
        within(row.top - _inset, size.height - child.height));
  }

  @override
  bool shouldRelayout(_Beside old) => old.row != row;
}
