// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/widgets/highlight_marquee.dart';

/// Search's cut names slide past on the highlighted card only (Discord,
/// AlaskanAxeman, 2026-12-24). The test font draws every letter as wide as
/// it is tall: 10 letters at size 10 = 100 px.
void main() {
  const long = 'Leeds vs Ipswich 5th December';

  Future<void> show(WidgetTester tester, String text,
      {required bool active,
      double width = 100,
      int maxLines = 1,
      bool noAnimations = false}) async {
    await tester.pumpWidget(MaterialApp(
        home: MediaQuery(
            data: MediaQueryData(disableAnimations: noAnimations),
            child: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                    width: width,
                    child: HighlightMarquee(text,
                        active: active,
                        maxLines: maxLines,
                        style: const TextStyle(fontSize: 10, height: 1)))))));
  }

  /// The left edge of the first copy; the plain text sits at 0.
  double left(WidgetTester tester) =>
      tester.getTopLeft(find.byType(RichText).first).dx;
  int copies(WidgetTester tester) => find.byType(RichText).evaluate().length;

  testWidgets('not highlighted: an ellipsis, and nothing ever moves',
      (tester) async {
    await show(tester, long, active: false);
    await tester.pump(const Duration(seconds: 20));
    expect(copies(tester), 1);
    expect(
        tester.widget<Text>(find.text(long)).overflow, TextOverflow.ellipsis);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('highlighted and short: stays put', (tester) async {
    await show(tester, 'Leeds TV', active: true);
    await tester.pump(const Duration(seconds: 5));
    expect(copies(tester), 1);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('highlighted and cut: waits, slides the whole name past, rests',
      (tester) async {
    await show(tester, long, active: true);
    final at = tester.getSize(find.byType(HighlightMarquee));
    await tester.pump(const Duration(milliseconds: 700));
    expect(copies(tester), 1, reason: 'passing by starts nothing');
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();
    expect(copies(tester), 2);
    expect(left(tester), closeTo(0, 2));
    expect(tester.getSize(find.byType(HighlightMarquee)), at,
        reason: 'the card keeps its shape');
    // 29 letters + a gap of 3 at 4 letters' width a second: 8 s.
    await tester.pump(const Duration(seconds: 4));
    expect(left(tester), closeTo(-160, 3));
    await tester.pump(const Duration(seconds: 3));
    final end = tester.getTopRight(find.byType(RichText).first).dx;
    expect(end, inInclusiveRange(0, 100), reason: 'its last letters show');
    await tester.pump(const Duration(milliseconds: 1100));
    // The second copy is where the first one started.
    expect(tester.getTopLeft(find.byType(RichText).last).dx, closeTo(0, 0.01));
    await tester.pump();
    expect(tester.binding.hasScheduledFrame, isFalse,
        reason: 'no frames while it rests');
    await tester.pump(const Duration(milliseconds: 1500));
    await tester.pump(const Duration(seconds: 2));
    expect(left(tester), closeTo(-80, 3), reason: 'and again');
  });

  testWidgets('the highlight moving on puts the ellipsis back at once',
      (tester) async {
    await show(tester, long, active: true);
    await tester.pump(const Duration(milliseconds: 900));
    await tester.pump(const Duration(seconds: 2));
    expect(copies(tester), 2);
    await show(tester, long, active: false);
    expect(copies(tester), 1);
    expect(left(tester), 0);
    await tester.pump(const Duration(seconds: 10));
    expect(copies(tester), 1);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('left on one card, it stops after about half a minute',
      (tester) async {
    await show(tester, long, active: true);
    for (var i = 0; i < 80; i++) {
      await tester.pump(const Duration(milliseconds: 500));
    }
    expect(copies(tester), 1);
    await tester.pump(const Duration(minutes: 1));
    expect(copies(tester), 1);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets(
      'a two-line title that fits stays; a longer one slides on one '
      'line', (tester) async {
    await show(tester, 'Premier League', active: true, maxLines: 2);
    await tester.pump(const Duration(seconds: 3));
    expect(copies(tester), 1);
    await show(tester, long, active: true, maxLines: 2);
    await tester.pump(const Duration(milliseconds: 900));
    await tester.pump(const Duration(seconds: 1));
    expect(copies(tester), 2);
    expect(tester.getSize(find.byType(RichText).first).height, 10);
    expect(tester.takeException(), isNull);
  });

  testWidgets('animations turned off on the box: same reading speed',
      (tester) async {
    await show(tester, long, active: true, noAnimations: true);
    await tester.pump(const Duration(milliseconds: 900));
    await tester.pump(const Duration(seconds: 4));
    expect(left(tester), closeTo(-160, 6));
  });

  testWidgets('read out once, not twice', (tester) async {
    final handle = tester.ensureSemantics();
    await show(tester, long, active: true);
    await tester.pump(const Duration(milliseconds: 900));
    await tester.pump(const Duration(seconds: 1));
    var read = 0;
    void walk(SemanticsNode node) {
      if (node.label.contains(long)) read++;
      node.visitChildren((child) {
        walk(child);
        return true;
      });
    }

    walk(tester.binding.rootPipelineOwner.semanticsOwner?.rootSemanticsNode ??
        tester.getSemantics(find.byType(HighlightMarquee)));
    expect(read, 1);
    handle.dispose();
  });
}
