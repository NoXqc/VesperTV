// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../l10n/l10n.dart';
import '../services/storage_service.dart';
import '../utils/seek_step.dart';
import 'glass_menu.dart';
import 'tv_dialog_option.dart';

/// The player's options row > Seek: both seek steps side by side, the same
/// choices as Settings > Playback > Player. A pick is saved and used at
/// once; the window stays up (two choices), Back closes it.
Future<void> showSeekStepPicker(BuildContext context) {
  final storage = context.read<StorageService>();
  return showGlassMenu<void>(
    context: context,
    builder: (context) => _SeekStepPicker(storage: storage),
  );
}

class _SeekStepPicker extends StatefulWidget {
  const _SeekStepPicker({required this.storage});

  final StorageService storage;

  @override
  State<_SeekStepPicker> createState() => _SeekStepPickerState();
}

class _SeekStepPickerState extends State<_SeekStepPicker> {
  static const _choices = [SeekStep.pictureChoices, SeekStep.barChoices];

  late final _nodes = [
    for (final column in _choices)
      [for (final sec in column) FocusNode(debugLabel: 'seek-step-$sec')],
  ];

  @override
  void dispose() {
    for (final column in _nodes) {
      for (final node in column) {
        node.dispose();
      }
    }
    super.dispose();
  }

  int _current(int column) => column == 0 ? SeekStep.picture : SeekStep.bar;

  void _pick(int column, int sec) {
    setState(() {
      if (column == 0) {
        SeekStep.pictureChoice = sec;
      } else {
        SeekStep.barChoice = sec;
      }
    });
    column == 0
        ? widget.storage.setSeekPictureSeconds(sec)
        : widget.storage.setSeekBarSeconds(sec);
  }

  /// The arrows by hand: up / down stay in their column, left / right go to
  /// the same line of the other one.
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final (dx, dy) = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowLeft => (-1, 0),
      LogicalKeyboardKey.arrowRight => (1, 0),
      LogicalKeyboardKey.arrowUp => (0, -1),
      LogicalKeyboardKey.arrowDown => (0, 1),
      _ => (0, 0),
    };
    if (dx == 0 && dy == 0) return KeyEventResult.ignored;
    for (final (c, column) in _nodes.indexed) {
      final r = column.indexWhere((n) => n.hasFocus);
      if (r < 0) continue;
      final to = _nodes[(c + dx).clamp(0, _nodes.length - 1)];
      to[(r + dy).clamp(0, to.length - 1)].requestFocus();
      break;
    }
    return KeyEventResult.handled;
  }

  Widget _column(int column, String title) {
    final current = _current(column);
    final choices = _choices[column];
    return Expanded(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 4, 12, 4),
            child: Text(title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 13,
                    fontWeight: FontWeight.w600)),
          ),
          for (final (i, sec) in choices.indexed)
            TvDialogOption(
              key: ValueKey('seek-$column-$sec'),
              focusNode: _nodes[column][i],
              // Opens on Left / Right's own step (always one of its
              // choices: Skip buttons' are all in the list).
              autofocus: column == 0 && sec == current,
              onPressed: () => _pick(column, sec),
              child: Row(children: [
                Expanded(child: Text(SeekStep.label(sec))),
                if (sec == current)
                  const Icon(Icons.check, size: 18, color: Colors.white),
              ]),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => GlassMenuDialog(
        maxWidth: 440,
        title: Text(tr('Seek')),
        content: Focus(
          canRequestFocus: false,
          skipTraversal: true,
          onKeyEvent: _onKey,
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _column(0, tr('Left / Right')),
            _column(1, tr('Seek bar')),
          ]),
        ),
      );
}
