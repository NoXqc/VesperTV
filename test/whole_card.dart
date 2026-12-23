import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/widgets/poster_card.dart';

/// The focused [PosterCard]'s picture as drawn (with its zoom), after
/// checking that no clip above it cuts its top, or its sides with [sides]
/// (owner, 2026-12-23: poster rows cut the focused card's top).
Rect expectFocusedCardWhole(WidgetTester tester, {bool sides = true}) {
  final card = FocusManager.instance.primaryFocus!.context!
      .findAncestorWidgetOfExactType<PosterCard>()!;
  final box = tester.renderObject<RenderBox>(find
      .descendant(of: find.byWidget(card), matching: find.byType(Container))
      .first);
  final drawn = MatrixUtils.transformRect(
      box.getTransformTo(null), Offset.zero & box.size);
  expect(drawn.height, greaterThan(box.size.height * 1.09), reason: 'zoomed');
  RenderObject child = box;
  for (var up = box.parent; up != null; up = up.parent) {
    // A custom clip only says its own box there: ask it.
    final clip = up is RenderClipRect && up.clipper != null
        ? up.clipper!.getClip(up.size)
        : up.describeApproximatePaintClip(child);
    if (clip != null) {
      final seen = MatrixUtils.transformRect(up.getTransformTo(null), clip);
      final cut = '$up cuts ${card.title}: $drawn in $seen';
      expect(seen.top, lessThanOrEqualTo(drawn.top), reason: cut);
      if (sides) {
        expect(seen.left, lessThanOrEqualTo(drawn.left), reason: cut);
        expect(seen.right, greaterThanOrEqualTo(drawn.right), reason: cut);
      }
    }
    child = up;
  }
  return drawn;
}
