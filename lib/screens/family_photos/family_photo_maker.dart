// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

/// Makes the photo that travels: a JPEG of [side] px on its long side, upright
/// and with nothing in it but the picture. The camera's file never leaves the
/// phone, so neither does the place it was taken, and the TV never has to
/// decode 12-50 megapixels.
///
/// Read by the engine at the size it is needed (so an iPhone's HEIC works,
/// and a 50 MP photo doesn't fill the memory), written as JPEG on another
/// isolate.
class FamilyPhotoMaker {
  FamilyPhotoMaker._();

  static const side = 1920;
  static const quality = 85;

  /// `FamilyAlbum.maxBytes` is a little more.
  static const maxBytes = 1400 * 1024;

  /// Null: not a picture this device can read.
  static Future<Uint8List?> fromFile(String path) async {
    try {
      return await _make(await ui.ImmutableBuffer.fromFilePath(path));
    } catch (e) {
      debugPrint('FamilyPhotos: a picked file could not be read '
          '(${e.runtimeType})');
      return null;
    }
  }

  static Future<Uint8List?> _make(ui.ImmutableBuffer buffer) async {
    ui.ImageDescriptor? source;
    ui.Codec? codec;
    ui.Image? image;
    try {
      // The engine gives the picture as it is meant to be seen: turned by
      // the camera's note of how it was held.
      source = await ui.ImageDescriptor.encoded(buffer);
      final scale = math.min(1.0, side / math.max(source.width, source.height));
      codec = await source.instantiateCodec(
        targetWidth: math.max(1, (source.width * scale).round()),
        targetHeight: math.max(1, (source.height * scale).round()),
      );
      image = (await codec.getNextFrame()).image;
      final data = await image.toByteData();
      if (data == null) return null;
      return await compute(
          _encode, (data.buffer.asUint8List(), image.width, image.height));
    } finally {
      image?.dispose();
      codec?.dispose();
      source?.dispose();
      buffer.dispose();
    }
  }

  static Uint8List _encode((Uint8List, int, int) photo) {
    final (rgba, w, h) = photo;
    final rgb = Uint8List(w * h * 3);
    for (var i = 0, o = 0; i < rgba.length; i += 4) {
      // See-through parts (a cut-out, a sticker) become white paper. The
      // colours come multiplied by the alpha already.
      final paper = 255 - rgba[i + 3];
      rgb[o++] = math.min(255, rgba[i] + paper);
      rgb[o++] = math.min(255, rgba[i + 1] + paper);
      rgb[o++] = math.min(255, rgba[i + 2] + paper);
    }
    var picture = img.Image.fromBytes(
        width: w, height: h, bytes: rgb.buffer, numChannels: 3);
    var q = quality;
    while (true) {
      final jpeg =
          img.encodeJpg(picture, quality: q, chroma: img.JpegChroma.yuv420);
      if (jpeg.length <= maxBytes || q <= 25) return jpeg;
      if (q > 60) {
        q -= 10;
      } else {
        // Grain all over: fewer pixels do more than a worse picture.
        picture = img.copyResize(picture,
            width: math.max(1, (picture.width * 0.8).round()),
            interpolation: img.Interpolation.average);
        q -= 5;
      }
    }
  }
}
