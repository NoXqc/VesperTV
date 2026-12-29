import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/utils/row_glide.dart';

/// The groups column (live, Movies, TV Shows) and the plain channel list
/// bring the row the remote is on to their middle in a glide, as the guide
/// does, not in a jump per press.
void main() {
  var now = Duration.zero;
  setUp(() {
    RowGlide.debugJumps = false;
    now = Duration.zero;
    RowGlide.clock = () => now;
  });
  tearDown(() => RowGlide.debugJumps = true);

  late ScrollController scroll;

  Future<void> list(WidgetTester tester) async {
    scroll = ScrollController();
    addTearDown(scroll.dispose);
    await tester.pumpWidget(MaterialApp(
      home: Center(
        child: SizedBox(
          height: 400,
          child: RowGlideList(
            controller: scroll,
            child: ListView(controller: scroll, children: [
              for (var i = 0; i < 100; i++)
                Builder(
                  builder: (context) => Focus(
                    autofocus: i == 0,
                    onFocusChange: (f) {
                      if (f) expect(RowGlideList.center(context), isTrue);
                    },
                    // Names on two lines: rows of differing heights.
                    child: SizedBox(
                        height: i % 7 == 3 ? 56 : 40, child: Text('row $i')),
                  ),
                ),
            ]),
          ),
        ),
      ),
    ));
    await tester.pump();
  }

  double middleOf(WidgetTester tester) =>
      tester.getCenter(find.byElementPredicate((e) =>
          e.widget is Focus &&
          (e.widget as Focus).onFocusChange != null &&
          Focus.of(e.findChildText()).hasPrimaryFocus)).dy;

  Future<void> down(WidgetTester tester, Duration after) async {
    now += after;
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
  }

  testWidgets('a press glides the row to the middle in several pictures',
      (tester) async {
    await list(tester);
    for (var i = 0; i < 8; i++) {
      await down(tester, const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
    }
    final from = scroll.offset;
    await down(tester, const Duration(milliseconds: 400));
    final seen = <double>[];
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      seen.add(scroll.offset);
    }
    final way = seen.where((o) => o > from && o < seen.last).toSet();
    expect(way.length, greaterThanOrEqualTo(4), reason: '$from: $seen');
    expect(middleOf(tester), closeTo(300, 1));
  });

  testWidgets('a held key runs on evenly and ends on its row', (tester) async {
    await list(tester);
    for (var i = 0; i < 40; i++) {
      await down(tester, const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 17));
      await tester.pump(const Duration(milliseconds: 17));
    }
    await tester.pumpAndSettle();
    expect(find.text('row 40'), findsOneWidget);
    expect(middleOf(tester), closeTo(300, 1));
  });

  /// How far each picture moved the list while Down is held (a step every
  /// 50 ms), a picture every [frame] ms and every 12th one after [late].
  Future<List<double>> heldAt(WidgetTester tester,
      {required int frame, required int late}) async {
    await list(tester);
    final moved = <double>[];
    var at = 0, key = 50, picture = frame, took = frame, n = 0;
    while (at < 4000) {
      if (key <= picture) {
        at = key;
        now = Duration(milliseconds: at);
        key += 50;
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        continue;
      }
      at = picture;
      now = Duration(milliseconds: at);
      final before = scroll.offset;
      await tester.pump(Duration(milliseconds: took));
      // From where the first row reached the middle.
      if (at > 1000) moved.add(scroll.offset - before);
      took = ++n % 12 == 0 ? late : frame;
      picture += took;
    }
    return moved;
  }

  // Owner's Homatics, 2026-12-29: "still feels like it will jump at times".
  // Every step started its own glide: 10, 36, 28, 10, 36, 28 px.
  testWidgets('a held key is as even at 30 pictures a second as at 60',
      (tester) async {
    // Rows of 40 and 56 (one in seven): 42 px each 50 ms on average.
    for (final (frame, least, most) in [(16, 12, 19), (34, 26, 39)]) {
      final moved = await heldAt(tester, frame: frame, late: frame);
      expect(moved.length, greaterThan(50));
      expect(moved.reduce(math.min), greaterThan(least), reason: '$moved');
      expect(moved.reduce(math.max), lessThan(most), reason: '$moved');
      await tester.pumpWidget(const SizedBox());
      now = Duration.zero;
    }
  });

  testWidgets('a late picture: the rows it missed come over the next ones',
      (tester) async {
    final moved = await heldAt(tester, frame: 34, late: 124);
    // It was about 100 at once, a row and a half now.
    expect(moved.reduce(math.max), lessThan(66), reason: '$moved');
    expect(moved.reduce(math.min), greaterThan(20), reason: '$moved');
    await tester.pumpAndSettle();
    expect(middleOf(tester), closeTo(300, 1));
  });

  testWidgets('a jump to somewhere else on the way there wins',
      (tester) async {
    await list(tester);
    for (var i = 0; i < 8; i++) {
      await down(tester, const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
    }
    await down(tester, const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 16));
    scroll.jumpTo(2000);
    await tester.pumpAndSettle();
    expect(scroll.offset, 2000);
  });

  testWidgets('a row outside such a list is left to the caller',
      (tester) async {
    late BuildContext row;
    await tester.pumpWidget(MaterialApp(
        home: ListView(children: [
      Builder(builder: (context) {
        row = context;
        return const SizedBox(height: 40);
      })
    ])));
    expect(RowGlideList.center(row), isFalse);
  });
}

extension on Element {
  Element findChildText() {
    Element? found;
    void visit(Element e) {
      if (found != null) return;
      if (e.widget is Text) {
        found = e;
        return;
      }
      e.visitChildren(visit);
    }

    visitChildren(visit);
    return found!;
  }
}
