// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/widgets.dart';

/// A list row's name while the remote is on it: bold ([style]), on as many
/// lines and as high as it is without ([plain]).
///
/// Bold letters are wider: a name that just fitted went to a second line when
/// the remote reached it, its row grew, and everything below moved down and
/// back up (2026-12-29, the groups column at Compact: about one name in a
/// hundred). Such a name is drawn a few percent smaller instead.
class SteadyText extends StatelessWidget {
  const SteadyText(this.text,
      {super.key,
      required this.plain,
      required this.style,
      this.maxLines = 2});

  final String text;
  final TextStyle plain;
  final TextStyle style;
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    final direction = Directionality.of(context);
    final base = DefaultTextStyle.of(context).style;
    TextPainter measure(TextStyle style, int lines, double width) =>
        TextPainter(
          text: TextSpan(text: text, style: base.merge(style)),
          textDirection: direction,
          textScaler: scaler,
          maxLines: lines,
          ellipsis: '…',
        )..layout(maxWidth: width);
    return LayoutBuilder(builder: (context, box) {
      final bold = Text(text,
          maxLines: maxLines, overflow: TextOverflow.ellipsis, style: style);
      if (!box.maxWidth.isFinite || MediaQuery.boldTextOf(context)) return bold;
      final before = measure(plain, maxLines, box.maxWidth);
      final height = before.height;
      final oneLine = before.computeLineMetrics().length == 1;
      before.dispose();
      if (!oneLine) return bold;
      final now = measure(style, 1, double.infinity);
      final width = now.width;
      now.dispose();
      if (width <= box.maxWidth) return bold;
      final size = base.merge(style).fontSize ?? 14;
      return SizedBox(
        height: height,
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          child: Text(text,
              maxLines: 1,
              softWrap: false,
              // A pixel to spare: rounding.
              style: style.copyWith(
                  fontSize: size * (box.maxWidth - 1) / width * 0.995)),
        ),
      );
    });
  }
}
