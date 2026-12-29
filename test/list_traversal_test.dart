// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/utils/list_traversal.dart';

/// The groups column's Up / Down: the row Flutter's own search would take.
void main() {
  FocusNode? focused() => FocusManager.instance.primaryFocus;

  Widget page(FocusTraversalPolicy policy, List<double> heights,
          {Widget? above, int inRow = 1, ScrollController? scroll}) =>
      MaterialApp(
        home: FocusTraversalGroup(
          policy: policy,
          child: FocusScope(
            child: Column(children: [
              if (above != null) above,
              Expanded(
                child: ListView.builder(
                  controller: scroll,
                  itemCount: heights.length,
                  itemBuilder: (_, i) => SizedBox(
                    height: heights[i],
                    child: Row(children: [
                      for (var c = 0; c < inRow; c++)
                        Expanded(
                          child: Focus(
                              debugLabel: '$i.$c',
                              autofocus: i == 0 && c == 0,
                              child: const SizedBox.expand()),
                        ),
                    ]),
                  ),
                ),
              ),
            ]),
          ),
        ),
      );

  for (final inRow in [1, 3]) {
    testWidgets('the same rows as Flutter finds, $inRow in a row',
        (tester) async {
      final r = math.Random(7);
      final heights = [for (var i = 0; i < 80; i++) 34.0 + r.nextInt(30)];
      final keys = [
        for (var i = 0; i < 120; i++)
          switch (r.nextInt(6)) {
            0 || 1 || 2 || 3 => LogicalKeyboardKey.arrowDown,
            4 => LogicalKeyboardKey.arrowUp,
            _ => i.isEven
                ? LogicalKeyboardKey.arrowRight
                : LogicalKeyboardKey.arrowLeft,
          }
      ];
      Future<List<String?>> walk(FocusTraversalPolicy policy) async {
        await tester.pumpWidget(const SizedBox());
        await tester.pumpWidget(page(policy, heights, inRow: inRow));
        await tester.pump();
        final seen = <String?>[];
        for (final key in keys) {
          await tester.sendKeyEvent(key);
          await tester.pump();
          seen.add(focused()?.debugLabel);
        }
        return seen;
      }

      final flutter = await walk(ReadingOrderTraversalPolicy());
      final ours = await walk(ListTraversalPolicy());
      expect(ours, flutter);
      expect(ours.toSet().length, greaterThan(20));
    });
  }

  testWidgets('the ends of the list: out of it at the top, still at the end',
      (tester) async {
    await tester.pumpWidget(page(
        ListTraversalPolicy(), List.filled(5, 40),
        above: const SizedBox(
            height: 40,
            child: Focus(debugLabel: 'above', child: SizedBox.expand()))));
    await tester.pump();
    for (var i = 0; i < 8; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
    }
    expect(focused()?.debugLabel, '4.0');
    for (var i = 0; i < 4; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
    }
    expect(focused()?.debugLabel, '0.0');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(focused()?.debugLabel, 'above');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(focused()?.debugLabel, '0.0');
  });
}
