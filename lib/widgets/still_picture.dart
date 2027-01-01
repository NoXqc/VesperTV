// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// A part of the page that stands [still] while something beside it moves:
/// kept as one ready picture instead of being drawn again with every frame.
///
/// Flutter draws the whole page for each picture on the screen. The Homatics
/// spent more time on the guide, where nothing moved, than on the groups
/// gliding beside it (2026-12-29: 15 ms a picture, 9 without the guide).
///
/// The renderer (Skia) keeps what is under a colour-filter layer as one
/// image, and makes it again by itself when anything in it changes, so
/// nothing here can go stale. The filter changes no colour. While the part
/// itself moves that image would be made again each time: [still] is off
/// then. Impeller (Apple) has no such cache: Android only.
class StillPicture extends SingleChildRenderObjectWidget {
  StillPicture({super.key, required this.still, required Widget child})
      : super(child: RepaintBoundary(child: child));

  final bool still;

  static bool get supported => defaultTargetPlatform == TargetPlatform.android;

  @override
  RenderStillPicture createRenderObject(BuildContext context) =>
      RenderStillPicture(still && supported);

  @override
  void updateRenderObject(
          BuildContext context, RenderStillPicture renderObject) =>
      renderObject.still = still && supported;
}

class RenderStillPicture extends RenderProxyBox {
  RenderStillPicture(this._still);

  static const _asIs = ColorFilter.matrix(<double>[
    1, 0, 0, 0, 0, //
    0, 1, 0, 0, 0, //
    0, 0, 1, 0, 0, //
    0, 0, 0, 1, 0, //
  ]);

  bool _still;
  bool get still => _still;
  set still(bool value) {
    if (value == _still) return;
    _still = value;
    markNeedsCompositingBitsUpdate();
    markNeedsPaint();
  }

  @override
  bool get alwaysNeedsCompositing => _still && child != null;

  @override
  void paint(PaintingContext context, Offset offset) {
    if (!_still || child == null) {
      layer = null;
      super.paint(context, offset);
      return;
    }
    layer = context.pushColorFilter(offset, _asIs, super.paint,
        oldLayer: layer as ColorFilterLayer?);
  }
}
