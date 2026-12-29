// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/widgets/steady_text.dart';
import 'package:nox_iptv/widgets/whole_words_text.dart';

/// A row's name turns bold when the remote reaches it. The test font has no
/// wider bold: letter spacing stands in for it.
void main() {
  const plain = TextStyle(fontSize: 10);
  const bold = TextStyle(fontSize: 10, letterSpacing: 1);

  Future<Size> sizeOf(WidgetTester tester, Widget text, double width) async {
    await tester.pumpWidget(MaterialApp(
        home: Center(
            child: SizedBox(
                width: width,
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  KeyedSubtree(key: const ValueKey('row'), child: text)
                ])))));
    return tester.getSize(find.byKey(const ValueKey('row')));
  }

  Widget row(String name, {required bool lit}) => lit
      ? SteadyText(name, plain: plain, style: bold)
      : Text(name,
          maxLines: 2, overflow: TextOverflow.ellipsis, style: plain);

  // 10 px a letter: 'US SPORTS' = 90 px, 99 when bold.
  for (final (width, what) in [
    (150.0, 'room to spare'),
    (92.0, 'only just on one line'),
    (70.0, 'two lines'),
  ]) {
    testWidgets('bold is as high as plain: $what', (tester) async {
      final before = await sizeOf(tester, row('US SPORTS', lit: false), width);
      final after = await sizeOf(tester, row('US SPORTS', lit: true), width);
      expect(after.height, before.height);
      expect(tester.takeException(), isNull);
      final shown = tester.widget<Text>(find.text('US SPORTS'));
      // Smaller only where it would have wrapped.
      expect(shown.style!.fontSize! < 10, width == 92);
      expect(shown.maxLines, width == 92 ? 1 : 2);
    });
  }

  testWidgets('without it the row grew', (tester) async {
    final before = await sizeOf(tester, row('US SPORTS', lit: false), 92);
    final after = await sizeOf(tester,
        const Text('US SPORTS', maxLines: 2, style: bold), 92);
    expect(after.height, greaterThan(before.height));
  });

  testWidgets('the channel list\'s names too', (tester) async {
    WholeWordsText name({required bool lit}) => WholeWordsText('US SPORTS',
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: lit ? bold : plain,
        plain: lit ? plain : null);
    final before = await sizeOf(tester, name(lit: false), 92);
    final after = await sizeOf(tester, name(lit: true), 92);
    expect(after.height, before.height);
  });
}
