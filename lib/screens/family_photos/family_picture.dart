// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

/// A picture of the screen saver (a family photo, a film's wide picture) or
/// of the photo page, read for a full screen: decoded at the screen's size and
/// never larger, outside Flutter's image cache, so whoever shows it knows
/// what is in memory and lets it go ([dispose]).
///
/// [ground]: under a photo that doesn't fill the screen, the same photo very
/// small, blurred and darkened ONCE in plain Dart: no blur on the graphics
/// card at all (CLAUDE.md §10 (21); Apple TV draws none), only a small
/// picture drawn large.
class FamilyPicture {
  FamilyPicture._(this.image, this.ground);

  final ui.Image image;
  final ui.Image? ground;

  /// Pictures in memory now (tests: never more than two).
  static int alive = 0;

  bool _gone = false;
  void dispose() {
    if (_gone) return;
    _gone = true;
    alive--;
    image.dispose();
    ground?.dispose();
  }

  /// How much of a photo may be cut off to fill the screen: all of a wide
  /// one is shown unless that would cut more than [crop] of it.
  static bool fills(double w, double h, ui.Size box, double crop) {
    if (w <= 0 || h <= 0 || box.isEmpty) return false;
    final photo = w / h, screen = box.width / box.height;
    return 1 - math.min(photo / screen, screen / photo) <= crop;
  }

  /// Null: the file is gone, not a picture, or narrower than [least] (a
  /// small one drawn over a whole TV is a blur). [box] in real pixels.
  static Future<FamilyPicture?> load(
    File file, {
    required ui.Size box,
    required double crop,
    int least = 0,
  }) async {
    ui.ImmutableBuffer? buffer;
    ui.ImageDescriptor? photo;
    try {
      buffer = await ui.ImmutableBuffer.fromFilePath(file.path);
      photo = await ui.ImageDescriptor.encoded(buffer);
      if (photo.width < least) return null;
      final w = photo.width.toDouble(), h = photo.height.toDouble();
      final full = fills(w, h, box, crop);
      final scale = full
          ? math.max(box.width / w, box.height / h)
          : math.min(box.width / w, box.height / h);
      final image = await _decode(photo, math.min(1, scale));
      final ground = full ? null : await _soft(photo);
      alive++;
      return FamilyPicture._(image, ground);
    } catch (e) {
      debugPrint('FamilyPhotos: a photo could not be read (${e.runtimeType})');
      return null;
    } finally {
      photo?.dispose();
      buffer?.dispose();
    }
  }

  /// A title's logo, [width] x [height] at most; null = no picture.
  static Future<ui.Image?> logo(File file, double width, double height) async {
    ui.ImmutableBuffer? buffer;
    ui.ImageDescriptor? logo;
    try {
      buffer = await ui.ImmutableBuffer.fromFilePath(file.path);
      logo = await ui.ImageDescriptor.encoded(buffer);
      return await _decode(logo,
          math.min(1, math.min(width / logo.width, height / logo.height)));
    } catch (_) {
      return null;
    } finally {
      logo?.dispose();
      buffer?.dispose();
    }
  }

  static Future<ui.Image> _decode(ui.ImageDescriptor d, double scale) async {
    final codec = await d.instantiateCodec(
      targetWidth: math.max(1, (d.width * scale).round()),
      targetHeight: math.max(1, (d.height * scale).round()),
    );
    try {
      return (await codec.getNextFrame()).image;
    } finally {
      codec.dispose();
    }
  }

  static const _softSide = 48;

  static Future<ui.Image?> _soft(ui.ImageDescriptor d) async {
    final small =
        await _decode(d, math.min(1, _softSide / math.max(d.width, d.height)));
    try {
      final data = await small.toByteData();
      if (data == null) return null;
      final out =
          soften(data.buffer.asUint8List(), small.width, small.height, 3, 0.5);
      final done = Completer<ui.Image>();
      ui.decodeImageFromPixels(out, small.width, small.height,
          ui.PixelFormat.rgba8888, done.complete);
      return await done.future;
    } finally {
      small.dispose();
    }
  }

  /// [rgba] averaged over [radius] pixels each way, twice (close to a soft
  /// blur), and darkened to [light] of its brightness. A few thousand pixels:
  /// under a millisecond.
  @visibleForTesting
  static Uint8List soften(
      Uint8List rgba, int w, int h, int radius, double light) {
    var from = Uint8List.fromList(rgba), to = Uint8List(rgba.length);
    void pass(int count, int length, int step, int stride) {
      for (var line = 0; line < count; line++) {
        for (var c = 0; c < 3; c++) {
          for (var i = 0; i < length; i++) {
            var sum = 0;
            for (var k = -radius; k <= radius; k++) {
              final j = (i + k).clamp(0, length - 1);
              sum += from[line * stride + j * step + c];
            }
            to[line * stride + i * step + c] = sum ~/ (2 * radius + 1);
          }
        }
        for (var i = 0; i < length; i++) {
          to[line * stride + i * step + 3] = 255;
        }
      }
      final t = from;
      from = to;
      to = t;
    }

    for (var twice = 0; twice < 2; twice++) {
      pass(h, w, 4, w * 4);
      pass(w, h, w * 4, 4);
    }
    for (var i = 0; i < from.length; i++) {
      if (i % 4 != 3) from[i] = (from[i] * light).round();
    }
    return from;
  }

  /// Draws it over [size]: [zoom] and [shift] (-1..1 of the room a zoom or a
  /// crop leaves) for a slow drift, [alpha] for a crossfade. No layer of its
  /// own: a picture's own alpha is free.
  void paint(
    ui.Canvas canvas,
    ui.Size size, {
    double alpha = 1,
    double zoom = 1,
    ui.Offset shift = ui.Offset.zero,
  }) {
    final paint = ui.Paint()
      ..filterQuality = ui.FilterQuality.low
      ..color = ui.Color.fromRGBO(255, 255, 255, alpha.clamp(0, 1));
    ui.Rect whole(ui.Image i) =>
        ui.Rect.fromLTWH(0, 0, i.width.toDouble(), i.height.toDouble());
    ui.Rect cover(ui.Image i, double zoom, ui.Offset shift) {
      final s = math.max(size.width / i.width, size.height / i.height) * zoom;
      final w = i.width * s, h = i.height * s;
      return ui.Rect.fromLTWH((size.width - w) / 2 * (1 - shift.dx),
          (size.height - h) / 2 * (1 - shift.dy), w, h);
    }

    canvas.save();
    canvas.clipRect(ui.Offset.zero & size);
    final under = ground;
    if (under == null) {
      canvas.drawImageRect(
          image, whole(image), cover(image, zoom, shift), paint);
    } else {
      canvas.drawImageRect(
          under,
          whole(under),
          // Its own edges are where the blur ends: out of sight.
          cover(under, 1.12, ui.Offset.zero),
          ui.Paint()
            ..filterQuality = ui.FilterQuality.medium
            ..color = paint.color);
      final s =
          math.min(size.width / image.width, size.height / image.height) * zoom;
      final w = image.width * s, h = image.height * s;
      canvas.drawImageRect(
          image,
          whole(image),
          ui.Rect.fromLTWH(
              (size.width - w) / 2 +
                  shift.dx * math.max(0, size.width - w) * 0.06,
              (size.height - h) / 2 * (1 - shift.dy),
              w,
              h),
          paint);
    }
    canvas.restore();
  }
}
