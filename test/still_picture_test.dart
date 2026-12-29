// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/rendering.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/widgets/still_picture.dart';

void main() {
  var painted = 0;

  Widget page(bool still, {Color color = Colors.red}) => Directionality(
        textDirection: TextDirection.ltr,
        child: StillPicture(
          still: still,
          child: CustomPaint(painter: _Counts(color, () => painted++)),
        ),
      );

  bool kept(WidgetTester tester) =>
      tester.renderObject(find.byType(StillPicture)).debugLayer
          is ColorFilterLayer;

  setUp(() => painted = 0);

  testWidgets('a layer of its own while it stands still, what is in it as is',
      (tester) async {
    await tester.pumpWidget(page(false));
    expect(kept(tester), isFalse);
    expect(painted, 1);
    await tester.pumpWidget(page(true));
    expect(kept(tester), isTrue);
    // Switching draws nothing again.
    expect(painted, 1);
    // A change inside shows.
    await tester.pumpWidget(page(true, color: Colors.blue));
    expect(painted, 2);
    await tester.pumpWidget(page(false, color: Colors.blue));
    expect(kept(tester), isFalse);
    expect(painted, 2);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('never on Apple: its renderer keeps no pictures',
      (tester) async {
    await tester.pumpWidget(page(true));
    expect(kept(tester), isFalse);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
}

class _Counts extends CustomPainter {
  _Counts(this.color, this.onPaint);
  final Color color;
  final VoidCallback onPaint;
  @override
  void paint(Canvas canvas, Size size) {
    onPaint();
    canvas.drawRect(Offset.zero & size, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_Counts old) => old.color != color;
}
