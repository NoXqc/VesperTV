// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../../widgets/tv_dialog_option.dart';

/// "Allow <phone> to play on this TV?": true = Allow, false = Don't allow,
/// null = no answer (Back, [timeout], the app leaving the screen, or the page
/// taken away, as Who's watching? does with the whole app). Nothing is
/// remembered for null. It always completes: a page disposed without being
/// popped never completes `showDialog`'s own future.
///
/// [remote]: a Vesper Remote asks ("Allow <phone> to control VesperTV on
/// this TV?"); the answer is the same permission (one allowed list).
/// [photos]: Family photos asks ("Let <phone> send photos to this TV?"), a
/// permission of its own.
Future<bool?> showPlayOnTvAllow(BuildContext context, String phone,
    {Duration timeout = const Duration(minutes: 1),
    bool remote = false,
    bool photos = false}) {
  final answer = Completer<bool?>();
  void done(bool? value) {
    if (!answer.isCompleted) answer.complete(value);
  }

  unawaited(showDialog<bool>(
    context: context,
    builder: (_) => _AllowDialog(
        phone: phone,
        timeout: timeout,
        remote: remote,
        photos: photos,
        onAnswer: done),
  ).then(done));
  return answer.future;
}

class _AllowDialog extends StatefulWidget {
  const _AllowDialog(
      {required this.phone,
      required this.timeout,
      required this.onAnswer,
      this.remote = false,
      this.photos = false});

  final String phone;
  final bool remote, photos;
  final Duration timeout;
  final void Function(bool? answer) onAnswer;

  @override
  State<_AllowDialog> createState() => _AllowDialogState();
}

class _AllowDialogState extends State<_AllowDialog>
    with WidgetsBindingObserver {
  Timer? _timer;
  ModalRoute<Object?>? _route;

  /// Photos: the question comes over whatever plays, so an OK already on its
  /// way is not an answer.
  late bool _deaf = widget.photos;
  Timer? _hears;

  void _pick(bool answer) {
    if (!_deaf) Navigator.of(context).pop(answer);
  }

  @override
  void initState() {
    super.initState();
    if (_deaf) {
      _hears = Timer(const Duration(milliseconds: 1200), () => _deaf = false);
    }
    WidgetsBinding.instance.addObserver(this);
    _timer = Timer(widget.timeout, _close);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      _close();
    }
  }

  /// Takes this question down without an answer: its own page only, never
  /// whatever happens to be on top.
  void _close() {
    widget.onAnswer(null);
    final route = _route;
    if (mounted && route != null && route.isActive) {
      route.navigator?.removeRoute(route);
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _hears?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    widget.onAnswer(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return AlertDialog(
      backgroundColor: Colors.black.withValues(alpha: 0.92),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: accent.withValues(alpha: 0.6)),
      ),
      title: Row(children: [
        Icon(
            widget.photos
                ? Icons.photo_library_outlined
                : widget.remote
                    ? Icons.settings_remote_outlined
                    : Icons.cast,
            color: accent),
        const SizedBox(width: 10),
        Flexible(
            child: Text(widget.photos
                ? tr('Family photos')
                : widget.remote
                    ? 'Vesper Remote'
                    : tr('Play on TV'))),
      ]),
      content: Text(widget.photos
          ? tr('Let {name} send photos to this TV?', {'name': widget.phone})
          : widget.remote
              ? tr('Allow {phone} to control VesperTV on this TV?',
                  {'phone': widget.phone})
              : tr('Allow {phone} to play on this TV?',
                  {'phone': widget.phone})),
      actions: [
        TvDialogOption(
          onPressed: () => _pick(false),
          child: Text(tr("Don't allow")),
        ),
        TvDialogOption(
          autofocus: true,
          onPressed: () => _pick(true),
          child: Text(tr('Allow')),
        ),
      ],
    );
  }
}
