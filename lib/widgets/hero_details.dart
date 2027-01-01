// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../utils/hero_look.dart';

/// A hero's programme details beside the preview: the title in its type, the
/// channel, when it is on and how far, and what it is about.
class HeroDetails extends StatelessWidget {
  const HeroDetails({
    super.key,
    required this.look,
    required this.channel,
    required this.title,
    this.day,
    this.start,
    this.stop,
    this.done,
    this.about,
  });

  final HeroLook look;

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

  static const _sizes = [27.0, 23.0, 19.0];

  /// The largest size [title] fits on one line in [width]; else two lines of
  /// the smallest.
  static (double, int) fit(
      BuildContext context, HeroLook look, String title, double width) {
    for (final size in _sizes) {
      final painter = TextPainter(
          text: TextSpan(text: title, style: look.type(size)),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
          maxLines: 1)
        ..layout();
      final fits = painter.width <= width;
      painter.dispose();
      if (fits) return (size, 1);
    }
    return (17, 2);
  }

  @override
  Widget build(BuildContext context) {
    final soft = TextStyle(fontSize: 13, height: 1.25, color: look.soft);
    return HeroShade(
      look,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 8, 0),
        child: LayoutBuilder(builder: (context, box) {
          final (size, lines) = fit(context, look, title, box.maxWidth);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title,
                  maxLines: lines,
                  overflow: TextOverflow.ellipsis,
                  style: look.type(size)),
              if (channel case final channel?) ...[
                const SizedBox(height: 3),
                Text(channel,
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: soft),
              ],
              if (start != null && stop != null) ...[
                const SizedBox(height: 6),
                Row(children: [
                  Flexible(
                    flex: 3,
                    child: Text(
                        day == null ? '$start – $stop' : '$day  $start – $stop',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: look.type(13)),
                  ),
                  if (done case final done?) ...[
                    const SizedBox(width: 11),
                    Flexible(
                      flex: 2,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 150),
                        child: SizedBox(
                            height: 6,
                            width: double.infinity,
                            child: CustomPaint(
                                painter: HeroProgress(look, done))),
                      ),
                    ),
                  ],
                ]),
              ],
              if (about != null) ...[
                const SizedBox(height: 6),
                // As many whole lines as fit: never one cut in half.
                Expanded(
                  child: LayoutBuilder(builder: (context, room) {
                    const style = TextStyle(
                        fontSize: 13, height: 1.38, color: Color(0xFFDDE3EC));
                    final line =
                        MediaQuery.textScalerOf(context).scale(13) * 1.38;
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
    );
  }
}

/// Dark with soft edges behind a page's words: the grounds have their light
/// at the right, and with the groups open the words stand in the middle of
/// it. Only as wide as words need ([words]); the rest of the ground shows.
class HeroShade extends StatelessWidget {
  const HeroShade(this.look, {super.key, required this.child});

  final HeroLook look;
  final Widget child;

  static const words = 430.0;

  @override
  Widget build(BuildContext context) => CustomPaint(
        painter: _ShadePainter(look),
        child: Align(
          alignment: Alignment.topLeft,
          child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: words),
              child: child),
        ),
      );
}

class _ShadePainter extends CustomPainter {
  const _ShadePainter(this.look);
  final HeroLook look;

  /// How far it fades: at the left, over and under the words, and past their
  /// end, where it has the longest way (a bolt or a crack went dark at once).
  static const _soft = 28.0, _far = 150.0;
  static const _whole = Size(_soft + 8 + _far, _soft * 2 + 8);
  static ui.Image? _made;

  static LinearGradient _fade(double length, double before, double after,
      {bool down = false}) {
    // Ease in, ease out: no line where it starts or ends.
    const ease = [0.0, .16, .5, .84, 1.0];
    return LinearGradient(
      begin: down ? Alignment.topCenter : Alignment.centerLeft,
      end: down ? Alignment.bottomCenter : Alignment.centerRight,
      colors: [
        for (final a in ease) Color.fromRGBO(255, 255, 255, a),
        for (final a in ease.reversed) Color.fromRGBO(255, 255, 255, a),
      ],
      stops: [
        for (var i = 0; i < 5; i++) before * i / 4 / length,
        for (var i = 0; i < 5; i++) (length - after + after * i / 4) / length,
      ],
    );
  }

  /// The shade in small, painted once and stretched by its middle.
  static ui.Image get _small {
    if (_made case final made?) return made;
    final recorder = ui.PictureRecorder();
    final all = Offset.zero & _whole;
    Canvas(recorder)
      ..drawRect(all,
          Paint()..shader = _fade(_whole.width, _soft, _far).createShader(all))
      ..drawRect(
          all,
          Paint()
            ..blendMode = BlendMode.dstIn
            ..shader = _fade(_whole.height, _soft, _soft, down: true)
                .createShader(all));
    final picture = recorder.endRecording();
    final image =
        picture.toImageSync(_whole.width.toInt(), _whole.height.toInt());
    picture.dispose();
    return _made = image;
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width < 40 || size.height < 40) return;
    // Beside the preview with both columns open there is less room than its
    // longest fade: that one is drawn narrower.
    final right = math.min(size.width + 40, HeroShade.words + 90);
    final squeeze = math.min(1.0, (right + 12) / (_soft + 8 + _far + 40));
    canvas
      ..save()
      ..clipRect(Rect.fromLTRB(-12, -16, size.width, size.height + 16))
      ..scale(squeeze, 1)
      ..drawImageNine(
          _small,
          const Rect.fromLTWH(_soft, _soft, 8, 8),
          Rect.fromLTRB(-12 / squeeze, -16, right / squeeze, size.height + 16),
          Paint()
            ..filterQuality = FilterQuality.low
            ..colorFilter = ColorFilter.mode(
                look.floor
                    .withValues(alpha: look == HeroLook.ink ? 0.58 : 0.8),
                BlendMode.srcIn))
      ..restore();
  }

  @override
  bool shouldRepaint(_ShadePainter old) =>
      old.look != look || old.look.floor != look.floor;
}

/// How far a programme is: round for ink, in plates for armour, plain else.
class HeroProgress extends CustomPainter {
  const HeroProgress(this.look, this.done);
  final HeroLook look;
  final double done;

  @override
  void paint(Canvas canvas, Size size) {
    final on = Paint()..color = look.rail;
    final off = Paint()
      ..color = (look == HeroLook.armour ? look.rail : look.line)
          .withValues(alpha: look == HeroLook.armour ? .26 : .36);
    final to = size.width * done.clamp(0.0, 1.0);
    if (look == HeroLook.armour) {
      for (var x = 0.0; x + 7.5 <= size.width; x += 10) {
        canvas.drawRect(Rect.fromLTWH(x, 0, 7.5, size.height),
            x + 3.75 < to ? on : off);
      }
      return;
    }
    final r = Radius.circular(look == HeroLook.ink ? size.height / 2 : 0);
    canvas
      ..drawRRect(RRect.fromRectAndRadius(Offset.zero & size, r), off)
      ..drawRRect(
          RRect.fromRectAndRadius(Rect.fromLTWH(0, 0, to, size.height), r), on);
  }

  @override
  bool shouldRepaint(HeroProgress old) => old.look != look || old.done != done;
}
