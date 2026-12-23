// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/material.dart';

import '../utils/filament.dart';
import 'filament_light.dart';

/// Filament's programme details beside the preview: the channel in small
/// type, the title as a poster, how far it is, over its start time in big
/// outlined digits ([FilamentTime]).
class FilamentDetails extends StatelessWidget {
  const FilamentDetails({
    super.key,
    required this.channel,
    required this.title,
    this.day,
    this.start,
    this.stop,
    this.done,
    this.about,
  });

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

  static const _sizes = [46.0, 38.0, 31.0];

  /// The largest size [words] fit on one line in [width]; else two lines of
  /// the smallest.
  static (double, int) fit(BuildContext context, String words, double width) {
    for (final size in _sizes) {
      final painter = TextPainter(
          text: TextSpan(text: words, style: Filament.poster(size)),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
          maxLines: 1)
        ..layout();
      final fits = painter.width <= width;
      painter.dispose();
      if (fits) return (size, 1);
    }
    return (24, 2);
  }

  @override
  Widget build(BuildContext context) {
    final light = Theme.of(context).colorScheme.primary;
    final (big, line) = Filament.split(title);
    final words = big.toUpperCase();
    return Stack(fit: StackFit.expand, children: [
      if (start case final start?)
        Padding(
          padding: const EdgeInsets.only(left: 16),
          child: FilamentTime(start, light: light),
        ),
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 2, 8, 0),
        child: LayoutBuilder(builder: (context, box) {
          final (size, lines) = fit(context, words, box.maxWidth);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (channel case final channel?)
                Text(channel.toUpperCase(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Filament.mono(9, color: Filament.dim(0.82))),
              const SizedBox(height: 2),
              Text(words,
                  maxLines: lines,
                  overflow: TextOverflow.ellipsis,
                  style: Filament.poster(size)),
              if (line != null)
                Text(line,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Filament.text(15, weight: 600)),
              if (start != null && stop != null) ...[
                const SizedBox(height: 7),
                Row(children: [
                  Text(day == null ? start! : '$day  $start',
                      style: Filament.mono(9.5)),
                  const SizedBox(width: 9),
                  Expanded(
                      child: SizedBox(
                          height: 12,
                          child:
                              CustomPaint(painter: _DonePainter(done, light)))),
                  const SizedBox(width: 9),
                  Text(stop!, style: Filament.mono(9.5)),
                ]),
              ],
              if (about != null) ...[
                const SizedBox(height: 5),
                // As many whole lines as fit: never one cut in half.
                Expanded(
                  child: LayoutBuilder(builder: (context, room) {
                    final style = Filament.text(12, color: Filament.dim(0.86))
                        .copyWith(height: 1.35);
                    final line =
                        MediaQuery.textScalerOf(context).scale(12) * 1.35;
                    final lines = (room.maxHeight / line + 0.05).floor();
                    return lines < 1
                        ? const SizedBox.shrink()
                        : Text(about!,
                            maxLines: lines,
                            overflow: TextOverflow.ellipsis,
                            style: style);
                  }),
                ),
              ],
            ],
          );
        }),
      ),
    ]);
  }
}

/// How far a programme is: a line, lit up to now, a bead of light there.
class _DonePainter extends CustomPainter {
  const _DonePainter(this.done, this.light);
  final double? done;
  final Color light;

  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height / 2;
    final p = Paint()
      ..strokeWidth = 1
      ..color = Filament.dim(0.26);
    canvas.drawLine(Offset(0, y), Offset(size.width, y), p);
    final done = this.done;
    if (done == null) return;
    final at = Offset(size.width * done.clamp(0.0, 1.0), y);
    canvas.drawLine(Offset(0, y), at, p..color = light);
    canvas.drawCircle(at, 5, Paint()..color = light.withValues(alpha: 0.26));
    canvas.drawCircle(at, 2.4, Paint()..color = Colors.white);
  }

  @override
  bool shouldRepaint(_DonePainter old) =>
      old.done != done || old.light != light;
}
