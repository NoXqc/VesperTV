// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/utils/row_glide.dart';

/// A held Down / Up in the groups: the highlight stands still in the middle
/// and the names run through it (owner, 2026-12-29: it bobbed a row down and
/// up with every step, "still skipping").
void main() {
  var now = Duration.zero;
  setUp(() {
    RowGlide.debugJumps = false;
    now = Duration.zero;
    RowGlide.clock = () => now;
  });
  tearDown(() => RowGlide.debugJumps = true);

  late ScrollController scroll;

  Future<void> list(WidgetTester tester, {int rows = 100}) async {
    scroll = ScrollController();
    addTearDown(scroll.dispose);
    await tester.pumpWidget(MaterialApp(
      home: Row(children: [
        SizedBox(
          width: 300,
          height: 400,
          child: RowGlideList(
            controller: scroll,
            ring: (_, {required front}) => front
                ? const SizedBox.expand()
                : const SizedBox.expand(key: ValueKey('ring')),
            child: ListView(controller: scroll, children: [
              for (var i = 0; i < rows; i++) _Row(i),
            ]),
          ),
        ),
        const Focus(
            debugLabel: 'beside', child: SizedBox(width: 100, height: 400)),
      ]),
    ));
    await tester.pump();
  }

  final ring = find.byKey(const ValueKey('ring'));
  List<int> litRows(WidgetTester tester) => [
        for (final s in tester.stateList<_RowState>(find.byType(_Row)))
          if (s.lit) s.widget.index
      ];
  List<int> boxes(WidgetTester tester) => [
        for (final s in tester.stateList<_RowState>(find.byType(_Row)))
          if (s.lit && !s.ringAway) s.widget.index
      ];
  double top(WidgetTester tester) =>
      tester.getTopLeft(find.byType(ListView)).dy;

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key,
      {int after = 50}) async {
    now += Duration(milliseconds: after);
    await tester.sendKeyEvent(key);
  }

  /// [steps] steps, 50 ms apart, three pictures each; [each] after every
  /// picture.
  Future<void> hold(WidgetTester tester, LogicalKeyboardKey key, int steps,
      [VoidCallback? each]) async {
    for (var i = 0; i < steps; i++) {
      await press(tester, key);
      for (final ms in [16, 17, 17]) {
        await tester.pump(Duration(milliseconds: ms));
        each?.call();
      }
    }
  }

  testWidgets('it stands still in the middle, one name lit in it',
      (tester) async {
    await list(tester);
    await hold(tester, LogicalKeyboardKey.arrowDown, 20);
    final middles = <double>{};
    final lit = <int>[];
    await hold(tester, LogicalKeyboardKey.arrowDown, 20, () {
      middles.add(tester.getCenter(ring).dy.roundToDouble());
      final rows = litRows(tester);
      expect(rows, hasLength(1));
      expect(boxes(tester), isEmpty);
      lit.add(rows.single);
      // The lit name is the one the ring's middle is on.
      final row = tester.getRect(find.byType(_Row).at([
        for (final s in tester.stateList<_RowState>(find.byType(_Row)))
          s.widget.index
      ].indexOf(rows.single)));
      expect(row.inflate(0.5).contains(tester.getCenter(ring)), isTrue);
    });
    expect(middles, {top(tester) + 200});
    // Row after row, none left out, never back.
    for (var i = 1; i < lit.length; i++) {
      expect(lit[i] - lit[i - 1], inInclusiveRange(0, 1), reason: '$lit');
    }
    await tester.pumpAndSettle();
    expect(ring, findsNothing);
    expect(boxes(tester), [40]);
    expect(tester.getCenter(find.text('row 40')).dy,
        closeTo(top(tester) + 200, 1));
  });

  testWidgets('back up as well, and at the top it runs along the rows',
      (tester) async {
    await list(tester);
    await hold(tester, LogicalKeyboardKey.arrowDown, 30);
    await tester.pumpAndSettle();
    final seen = <double>[];
    void look() {
      if (ring.evaluate().isNotEmpty) {
        seen.add(tester.getCenter(ring).dy - top(tester));
      }
    }

    await hold(tester, LogicalKeyboardKey.arrowUp, 30, look);
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      look();
    }
    expect(ring, findsNothing);
    expect(boxes(tester), [0]);
    expect(scroll.offset, 0);
    expect(seen.first, closeTo(200, 1));
    // Never down, and no more than a row and a bit at once.
    for (var i = 1; i < seen.length; i++) {
      expect(seen[i], lessThanOrEqualTo(seen[i - 1] + 0.5));
      expect(seen[i - 1] - seen[i], lessThan(25));
    }
    expect(seen.last, lessThan(30));
  });

  // The Homatics while it's busy: the repeats come late, one now and then
  // later than the whole glide takes.
  testWidgets('steps that come late: still the ring, still in the middle',
      (tester) async {
    await list(tester);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump(const Duration(milliseconds: 400));
    now += const Duration(milliseconds: 400);
    Future<void> repeat(int ms) async {
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowDown);
      for (var at = 0; at < ms; at += 25) {
        now += const Duration(milliseconds: 25);
        await tester.pump(const Duration(milliseconds: 25));
        if (scroll.offset > 0) {
          expect(ring, findsOneWidget);
          expect(boxes(tester), isEmpty);
          expect(litRows(tester), hasLength(1));
        }
        if (scroll.offset > 40) {
          expect(tester.getCenter(ring).dy, closeTo(top(tester) + 200, 0.5));
        }
      }
    }

    for (var i = 0; i < 12; i++) {
      await repeat(50);
    }
    for (final ms in [125, 50, 250, 50, 150, 400, 50]) {
      await repeat(ms);
    }
    expect(ring, findsOneWidget);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump(const Duration(milliseconds: 25));
    await tester.pumpAndSettle();
    expect(ring, findsNothing);
    expect(boxes(tester), [20]);
    expect(tester.getCenter(find.text('row 20')).dy,
        closeTo(top(tester) + 200, 1));
  });

  testWidgets('a press on its own keeps the highlight on its row',
      (tester) async {
    await list(tester);
    for (var i = 1; i <= 12; i++) {
      await press(tester, LogicalKeyboardKey.arrowDown, after: 300);
      await tester.pump(const Duration(milliseconds: 16));
      expect(ring, findsNothing);
      expect(boxes(tester), [i]);
      await tester.pump(const Duration(milliseconds: 284));
    }
  });

  testWidgets('leaving the list in the middle of it takes the ring along',
      (tester) async {
    await list(tester);
    await hold(tester, LogicalKeyboardKey.arrowDown, 12);
    expect(ring, findsOneWidget);
    await press(tester, LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'beside');
    expect(ring, findsNothing);
    expect(litRows(tester), isEmpty);
    await tester.pumpAndSettle();
    // Back in: on a row again.
    await press(tester, LogicalKeyboardKey.arrowLeft, after: 500);
    await tester.pumpAndSettle();
    expect(ring, findsNothing);
    expect(boxes(tester), hasLength(1));
  });

  testWidgets('the list goes away under it', (tester) async {
    await list(tester);
    await hold(tester, LogicalKeyboardKey.arrowDown, 12);
    expect(ring, findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 200));
    expect(tester.takeException(), isNull);
  });
}

class _Row extends StatefulWidget {
  const _Row(this.index);
  final int index;
  @override
  State<_Row> createState() => _RowState();
}

class _RowState extends State<_Row> with RingedRowState {
  @override
  Widget build(BuildContext context) => Focus(
        autofocus: widget.index == 0,
        onFocusChange: (f) {
          remoteMoved(f);
          if (f) RowGlideList.center(context, ringed: this);
        },
        // Names on two lines: rows of differing heights.
        child: SizedBox(
            width: 300,
            height: widget.index % 7 == 3 ? 56 : 40,
            child: Center(child: Text('row ${widget.index}'))),
      );
}
