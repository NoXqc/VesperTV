// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/widgets.dart';

/// Up / Down in a long list: the nearest row above or below in the same
/// list, as Flutter's own search finds it, without its cost.
///
/// Flutter sorts everything that can have the focus and asks each item's
/// place on the screen again for every comparison, through the whole page.
/// For the groups column on the Homatics that was most of a step's time
/// (2026-12-29, a held Down: 25 pictures a second whatever was drawn). Here
/// every item is measured once, within the column.
///
/// Anything else (sideways, the list's ends, something beside the list) is
/// left to Flutter's search.
class ListTraversalPolicy extends ReadingOrderTraversalPolicy {
  @override
  bool inDirection(FocusNode currentNode, TraversalDirection direction) {
    final next = switch (direction) {
      TraversalDirection.up => _nearest(currentNode, -1),
      TraversalDirection.down => _nearest(currentNode, 1),
      _ => null,
    };
    if (next == null) {
      final scope = currentNode.nearestScope;
      // What it remembers of the way here is not the way taken.
      if (scope != null) invalidateScopeData(scope);
      return super.inDirection(currentNode, direction);
    }
    requestFocusCallback(next,
        alignmentPolicy: direction == TraversalDirection.up
            ? ScrollPositionAlignmentPolicy.keepVisibleAtStart
            : ScrollPositionAlignmentPolicy.keepVisibleAtEnd);
    return true;
  }

  FocusNode? _nearest(FocusNode currentNode, int way) {
    final scope = currentNode.nearestScope;
    final from = scope?.focusedChild;
    final fromContext = from?.context;
    final column = scope?.context?.findRenderObject();
    if (from is FocusScopeNode ||
        fromContext == null ||
        !fromContext.mounted ||
        column == null) {
      return null;
    }
    final list = Scrollable.maybeOf(fromContext, axis: Axis.vertical);
    final here = _placeOf(from!, column);
    if (list == null || here == null) return null;
    FocusNode? best;
    var bestAway = double.infinity, bestAside = double.infinity;
    for (final node in scope!.traversalDescendants) {
      if (identical(node, from) || node is FocusScopeNode) continue;
      final place = _placeOf(node, column);
      if (place == null) continue;
      final middle = place.center;
      // Flutter's rules: its middle past this row's edge, and somewhere over
      // or under the row.
      if (way > 0 ? middle.dy < here.bottom : middle.dy > here.top) continue;
      if (place.right <= here.left || place.left >= here.right) continue;
      final away = (middle.dy - here.center.dy).abs();
      final aside = (middle.dx - here.center.dx).abs();
      if (away > bestAway || away == bestAway && aside >= bestAside) continue;
      if (Scrollable.maybeOf(node.context!, axis: Axis.vertical) != list) {
        continue;
      }
      best = node;
      bestAway = away;
      bestAside = aside;
    }
    return best;
  }

  static Rect? _placeOf(FocusNode node, RenderObject column) {
    final box = node.context?.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    return MatrixUtils.transformRect(
        box.getTransformTo(column), Offset.zero & box.size);
  }
}
