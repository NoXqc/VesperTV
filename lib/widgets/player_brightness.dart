// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../services/screen_brightness.dart';

/// The brightness slider of a phone's full-screen player (owner,
/// 2026-12-31), with the bars: under the top bar when the phone lies on its
/// side, above the round buttons when it stands (where the owner drew it).
/// In the page for as long as the player shows, also while hidden: it holds
/// the viewer's level ([ScreenBrightness.open] / close).
///
/// Its drag is its own: the picture's left / right swipe (volume,
/// PlayerSwipes) starts anywhere else.
class PlayerBrightness extends StatefulWidget {
  const PlayerBrightness({
    super.key,
    required this.visible,
    this.onActivity,
    this.brightness,
  });

  final bool visible;

  /// A touch on it: keeps the bars up.
  final VoidCallback? onActivity;

  /// Tests.
  final ScreenBrightness? brightness;

  static const height = 40.0;

  /// The touch top bar's buttons end here (both phones' players).
  static const _topBar = 52.0;

  /// From the middle of the screen: half a play button, a gap, the slider.
  static const _aboveButtons = 38.0 + 28.0 + height;

  static double top(Size size, double safeTop) {
    final under = safeTop + _topBar;
    return size.width > size.height
        ? under
        : math.max(under, size.height / 2 - _aboveButtons);
  }

  static double width(Size size) => (size.width - 144).clamp(160.0, 280.0);

  /// Where a note at the top (picture mode, volume, a file's size) goes
  /// while the slider is there: under it on a phone on its side.
  static double noteTop(BuildContext context,
      {required double usual, required bool visible}) {
    final size = MediaQuery.sizeOf(context);
    if (!visible || size.width <= size.height) return usual;
    return top(size, MediaQuery.paddingOf(context).top) + height + 6;
  }

  @override
  State<PlayerBrightness> createState() => _PlayerBrightnessState();
}

class _PlayerBrightnessState extends State<PlayerBrightness> {
  late final _brightness = widget.brightness ?? ScreenBrightness.instance;
  bool _dragging = false;

  @override
  void initState() {
    super.initState();
    _brightness.open();
  }

  @override
  void didUpdateWidget(PlayerBrightness old) {
    super.didUpdateWidget(old);
    // The phone's own may have moved since (automatic brightness).
    if (widget.visible && !old.visible) _brightness.refresh();
  }

  @override
  void dispose() {
    _brightness.close();
    super.dispose();
  }

  void _drag(bool on) {
    widget.onActivity?.call();
    if (_dragging != on) setState(() => _dragging = on);
  }

  @override
  Widget build(BuildContext context) {
    final visible = widget.visible || _dragging;
    final size = MediaQuery.sizeOf(context);
    return Positioned.fill(
      child: ListenableBuilder(
        listenable: _brightness,
        builder: (context, _) {
          final level = _brightness.shown;
          if (level == null) return const SizedBox.shrink();
          return IgnorePointer(
            ignoring: !visible,
            child: ExcludeFocus(
              child: ExcludeSemantics(
                excluding: !visible,
                child: AnimatedOpacity(
                  opacity: visible ? 1 : 0,
                  duration: const Duration(milliseconds: 200),
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: Padding(
                      padding: EdgeInsets.only(
                          top: PlayerBrightness.top(
                              size, MediaQuery.paddingOf(context).top)),
                      child: SizedBox(
                        width: PlayerBrightness.width(size),
                        height: PlayerBrightness.height,
                        child: _bar(level),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _bar(double level) {
    final own = _brightness.level == null;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      // A tap beside the thumb's track isn't the picture's (it hides the
      // bars).
      onTap: widget.onActivity ?? () {},
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.35),
          borderRadius: BorderRadius.circular(PlayerBrightness.height / 2),
        ),
        child: Row(children: [
          // The sun; once the viewer moved the slider, the way back to the
          // phone's own brightness.
          if (own)
            const SizedBox(
              width: 44,
              child: Icon(Icons.brightness_6, color: Colors.white, size: 20),
            )
          else
            SizedBox(
              width: 44,
              child: IconButton(
                padding: EdgeInsets.zero,
                iconSize: 20,
                color: Colors.white,
                tooltip: tr('Back to normal brightness'),
                icon: const Icon(Icons.brightness_auto),
                onPressed: () {
                  widget.onActivity?.call();
                  _brightness.reset();
                },
              ),
            ),
          Expanded(
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 3,
                activeTrackColor: Colors.white,
                inactiveTrackColor: Colors.white30,
                thumbColor: Colors.white,
                overlayColor: Colors.white24,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8),
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 16),
              ),
              child: Semantics(
                label: tr('Brightness'),
                child: Slider(
                  value: level.clamp(0.0, 1.0),
                  onChangeStart: (_) => _drag(true),
                  onChanged: (v) {
                    widget.onActivity?.call();
                    _brightness.set(v);
                  },
                  onChangeEnd: (_) => _drag(false),
                ),
              ),
            ),
          ),
          const SizedBox(width: 4),
        ]),
      ),
    );
  }
}
