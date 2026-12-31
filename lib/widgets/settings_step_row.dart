// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../utils/focus_look.dart';

/// Rows for a Settings page that shows what it changes beside them (Posters >
/// Make it your own, Guide font). The focus look: the gold outline of
/// Settings' rows.
BoxDecoration _rowDecoration(BuildContext context, bool focused) =>
    BoxDecoration(
      color: focused
          ? Colors.white.withValues(alpha: 0.08)
          : Colors.white.withValues(alpha: 0.03),
      borderRadius: BorderRadius.circular(12),
      border: Border.all(
          color:
              focused ? Theme.of(context).colorScheme.primary : Colors.white12,
          width: focused ? 2 : 1),
    );

/// A stepped control: title + value, a row of segments (filled up to the
/// step). Left / Right move one step (held: repeats); Up / Down are never
/// taken, so the remote always leaves it. Touch / mouse: tap or drag along
/// the segments.
class SettingsStepRow extends StatefulWidget {
  const SettingsStepRow({
    super.key,
    required this.id,
    required this.keyPrefix,
    required this.title,
    required this.value,
    required this.step,
    required this.count,
    required this.onStep,
    this.focusedControl,
    this.autofocus = false,
    this.colors,
  });

  /// The row's key is `<keyPrefix>-<id>`.
  final String id;
  final String keyPrefix;
  final String title;
  final String value;
  final int step;
  final int count;
  final ValueChanged<int> onStep;

  /// Told [id] while the remote is here.
  final ValueNotifier<String?>? focusedControl;
  final bool autofocus;

  /// A row of colours, one per step: each segment is drawn in its own, the
  /// picked one taller and outlined, instead of filling up to it.
  final List<Color>? colors;

  @override
  State<SettingsStepRow> createState() => _SettingsStepRowState();
}

class _SettingsStepRowState extends State<SettingsStepRow> {
  bool _focused = false;

  void _go(int step) {
    final s = step.clamp(0, widget.count - 1);
    if (s != widget.step) widget.onStep(s);
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowLeft) {
      _go(widget.step - 1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      _go(widget.step + 1);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _fromX(double x, double width) {
    if (width <= 0) return;
    _go(((x / width) * widget.count).floor());
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Focus(
        key: ValueKey('${widget.keyPrefix}-${widget.id}'),
        autofocus: widget.autofocus,
        onKeyEvent: _onKey,
        onFocusChange: (f) {
          setState(() => _focused = f);
          final told = widget.focusedControl;
          if (f) {
            told?.value = widget.id;
          } else if (told?.value == widget.id) {
            told?.value = null;
          }
        },
        child: Container(
          padding: FocusLook.inside(_rowDecoration(context, _focused),
              const EdgeInsets.fromLTRB(14, 10, 14, 12)),
          decoration: _rowDecoration(context, _focused),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(widget.title,
                        style: const TextStyle(
                            fontSize: 15, fontWeight: FontWeight.w600)),
                  ),
                  if (_focused && widget.step > 0)
                    Icon(Icons.chevron_left, size: 18, color: scheme.primary),
                  Text(widget.value,
                      style: TextStyle(
                          fontSize: 14,
                          color: _focused ? scheme.primary : Colors.white70)),
                  if (_focused && widget.step < widget.count - 1)
                    Icon(Icons.chevron_right, size: 18, color: scheme.primary),
                ],
              ),
              const SizedBox(height: 8),
              LayoutBuilder(
                builder: (context, box) => GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapDown: (e) => _fromX(e.localPosition.dx, box.maxWidth),
                  onHorizontalDragUpdate: (e) =>
                      _fromX(e.localPosition.dx, box.maxWidth),
                  child: SizedBox(
                    height: 14,
                    child: Row(
                      children: [
                        for (var i = 0; i < widget.count; i++)
                          Expanded(
                            child: Container(
                              height: widget.colors != null && i == widget.step
                                  ? 14
                                  : 6,
                              margin: const EdgeInsets.symmetric(horizontal: 2),
                              decoration: BoxDecoration(
                                color: switch (widget.colors) {
                                  final c? => c[i],
                                  _ when i > widget.step => Colors.white24,
                                  _ when _focused => scheme.primary,
                                  _ => scheme.primary.withValues(alpha: 0.6),
                                },
                                border: widget.colors != null &&
                                        i == widget.step
                                    ? Border.all(color: Colors.white, width: 2)
                                    : null,
                                borderRadius: BorderRadius.circular(3),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// An on / off row: OK (or a tap) flips it; Left / Right too.
class SettingsSwitchRow extends StatefulWidget {
  const SettingsSwitchRow({
    super.key,
    required this.id,
    required this.keyPrefix,
    required this.title,
    required this.value,
    required this.onChanged,
    this.focusedControl,
  });

  /// As [SettingsStepRow]'s.
  final String id;
  final String keyPrefix;
  final String title;
  final bool value;
  final ValueChanged<bool> onChanged;
  final ValueNotifier<String?>? focusedControl;

  @override
  State<SettingsSwitchRow> createState() => _SettingsSwitchRowState();
}

class _SettingsSwitchRowState extends State<SettingsSwitchRow> {
  bool _focused = false;

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.gameButtonA ||
        key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowRight) {
      widget.onChanged(!widget.value);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Focus(
        key: ValueKey('${widget.keyPrefix}-${widget.id}'),
        onKeyEvent: _onKey,
        onFocusChange: (f) {
          setState(() => _focused = f);
          final told = widget.focusedControl;
          if (f) {
            told?.value = widget.id;
          } else if (told?.value == widget.id) {
            told?.value = null;
          }
        },
        child: GestureDetector(
          onTap: () => widget.onChanged(!widget.value),
          child: Container(
            padding: FocusLook.inside(_rowDecoration(context, _focused),
                const EdgeInsets.fromLTRB(14, 6, 6, 6)),
            decoration: _rowDecoration(context, _focused),
            child: Row(
              children: [
                Expanded(
                  child: Text(widget.title,
                      style: const TextStyle(
                          fontSize: 15, fontWeight: FontWeight.w600)),
                ),
                ExcludeFocus(
                  child: Switch(
                    value: widget.value,
                    onChanged: widget.onChanged,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
