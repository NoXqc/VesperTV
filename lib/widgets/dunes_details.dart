// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/material.dart';

import '../utils/dunes.dart';

/// The place beside the preview, clear of the moons ([clear], at its right).
/// With both side columns open there is hardly any left (50 px on a TV: one
/// word a line), so [child] then takes the whole of it, on a dark box over
/// the moons.
class DunesRoom extends StatelessWidget {
  const DunesRoom(
      {super.key,
      required this.look,
      required this.clear,
      required this.child});

  final DunesLook look;
  final double clear;
  final Widget child;

  /// Less than this beside the moons and the words go over them.
  static const least = 150.0;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final over = clear > 0 && box.maxWidth - 28 - clear < least;
        // One shape both ways: only the numbers change while a column slides.
        return Container(
          margin: EdgeInsets.only(left: over ? 12 : 0, right: over ? 8 : 0),
          padding: over
              ? const EdgeInsets.fromLTRB(10, 6, 8, 6)
              : EdgeInsets.fromLTRB(20, 2, 8 + clear, 0),
          color: over ? look.dark.withValues(alpha: .82) : Colors.transparent,
          child: child,
        );
      });
}

/// Dunes' programme details beside the preview: the title in wide capitals,
/// its channel, when it is on and how far, and what it is about.
class DunesDetails extends StatelessWidget {
  const DunesDetails({
    super.key,
    required this.look,
    required this.channel,
    required this.title,
    this.day,
    this.start,
    this.stop,
    this.done,
    this.about,
    this.clear = 0,
  });

  final DunesLook look;

  /// Null when [title] already is the channel (no programme known).
  final String? channel;
  final String title;

  /// The day it is on ("Fri, Dec 25"), before [start]; null = today.
  final String? day;

  /// As shown ("14:00", "2:00 PM").
  final String? start, stop;

  /// How much of it has been on, 0 to 1; null = not on now.
  final double? done;
  final String? about;

  /// Room kept at the right for the moons.
  final double clear;

  /// The largest size whose two lines hold [words] in [width].
  static double fit(BuildContext context, String words, double width) {
    for (final size in const [20.0, 17.0]) {
      final painter = TextPainter(
          text: TextSpan(text: words, style: _title(size, Colors.white)),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
          maxLines: 2)
        ..layout(maxWidth: width);
      final fits = !painter.didExceedMaxLines;
      painter.dispose();
      if (fits) return size;
    }
    return 15;
  }

  static TextStyle _title(double size, Color color) =>
      Dunes.text(size, color: color, spacing: size * .1).copyWith(height: 1.18);

  @override
  Widget build(BuildContext context) {
    final words = title.toUpperCase();
    return DunesRoom(
      look: look,
      clear: clear,
      child: LayoutBuilder(
        builder: (context, box) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(words,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: _title(fit(context, words, box.maxWidth), look.ink)),
            if (channel case final channel?) ...[
              const SizedBox(height: 3),
              Text(channel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Dunes.text(13, color: look.soft)
                      .copyWith(height: 1.2)),
            ],
            if (start != null && stop != null) ...[
              const SizedBox(height: 7),
              Row(children: [
                Text(
                    day == null
                        ? '$start – $stop'
                        : '$day  $start – $stop',
                    style: Dunes.text(13, weight: 500, color: look.ink)
                        .copyWith(height: 1.2)),
                if (done case final done?) ...[
                  const SizedBox(width: 11),
                  Expanded(
                    child: SizedBox(
                      height: 2,
                      child: Stack(fit: StackFit.expand, children: [
                        ColoredBox(color: look.line),
                        FractionallySizedBox(
                          alignment: Alignment.centerLeft,
                          widthFactor: done.clamp(0.0, 1.0),
                          child: ColoredBox(color: look.now),
                        ),
                      ]),
                    ),
                  ),
                ],
              ]),
            ],
            if (about != null) ...[
              const SizedBox(height: 7),
              // As many whole lines as fit: never one cut in half.
              Expanded(
                child: LayoutBuilder(builder: (context, room) {
                  final line =
                      MediaQuery.textScalerOf(context).scale(13) * 1.35;
                  final lines = (room.maxHeight / line + 0.05).floor();
                  return lines < 1
                      ? const SizedBox.shrink()
                      : Text(about!,
                          maxLines: lines,
                          overflow: TextOverflow.ellipsis,
                          style: Dunes.text(13, color: look.soft)
                              .copyWith(height: 1.35));
                }),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
