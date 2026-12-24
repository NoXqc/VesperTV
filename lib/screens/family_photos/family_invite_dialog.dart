// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../../services/family_photos/family_post.dart';
import '../../widgets/glass_menu.dart';
import '../../widgets/tv_dialog_option.dart';

/// Let someone send photos: a six-digit code for family anywhere, then "Let
/// {name} send photos to this TV?" with the same four digits on both
/// screens. Closing it ends the code.
Future<void> showFamilyInvite(
    BuildContext context, FamilyPhotoDoor door) async {
  unawaited(door.openInvite());
  try {
    await showGlassMenu<void>(
        context: context, builder: (_) => _InviteDialog(door));
  } finally {
    door.closeInvite();
  }
}

class _InviteDialog extends StatefulWidget {
  const _InviteDialog(this.door);
  final FamilyPhotoDoor door;

  @override
  State<_InviteDialog> createState() => _InviteDialogState();
}

class _InviteDialogState extends State<_InviteDialog> {
  FamilyInviteStage? _stage;

  /// The question has just come up: an OK already on its way is not an
  /// answer.
  bool _early = false;
  Timer? _hears;

  @override
  void dispose() {
    _hears?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<FamilyInvite?>(
        valueListenable: widget.door.invite,
        builder: (context, invite, _) {
          final stage = invite?.stage;
          if (stage != _stage) {
            _stage = stage;
            _early = true;
            _hears?.cancel();
            _hears =
                Timer(const Duration(milliseconds: 1200), () => _early = false);
          }
          return switch (stage) {
            FamilyInviteStage.asking => _asking(context, invite!),
            FamilyInviteStage.done => _note(
                context,
                tr('{name} can send photos now', {'name': invite!.name}),
                tr('In the album you see who sent each photo.')),
            FamilyInviteStage.over => _note(context, tr('This code has ended'),
                tr('Get a new one and try again.'),
                again: true),
            FamilyInviteStage.unavailable => _note(
                context,
                tr('No code right now'),
                tr("VesperTV's server can't be reached. A phone on this Wi-Fi can still send: this TV asks you the first time."),
                again: true),
            _ => _code(context, invite),
          };
        },
      );

  Widget _text(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: Text(text,
          style: const TextStyle(color: Colors.white70, height: 1.35)));

  Widget _digits(BuildContext context, String digits, double size) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
        child: Center(
          child: FittedBox(
            child: Text(digits,
                style: TextStyle(
                    fontSize: size,
                    letterSpacing: 6,
                    fontWeight: FontWeight.w800,
                    fontFeatures: const [FontFeature.tabularFigures()],
                    color: Theme.of(context).colorScheme.primary)),
          ),
        ),
      );

  Widget _code(BuildContext context, FamilyInvite? invite) {
    final code = invite?.code ?? '';
    return GlassMenuDialog(
      key: const ValueKey('code'),
      maxWidth: 440,
      title: Text(tr('Let someone send photos')),
      children: [
        _text(tr(
            'On their phone: VesperTV > Family photos > Send to someone else\'s TV. Then they type this code. It works for 10 minutes.')),
        code.length == 6
            ? _digits(
                context, '${code.substring(0, 3)} ${code.substring(3)}', 46)
            : const Padding(
                padding: EdgeInsets.all(18),
                child: Center(child: CircularProgressIndicator())),
        TvDialogOption(
            autofocus: true,
            onPressed: () => Navigator.of(context).pop(),
            child: Text(tr('Close'))),
      ],
    );
  }

  Widget _asking(BuildContext context, FamilyInvite invite) => GlassMenuDialog(
        key: const ValueKey('asking'),
        maxWidth: 440,
        title: Text(
            tr('Let {name} send photos to this TV?', {'name': invite.name})),
        children: [
          _text(tr('Their phone must show the same number:')),
          _digits(context, invite.check, 40),
          TvDialogOption(
              autofocus: true,
              onPressed: () {
                if (_early) return;
                unawaited(widget.door.answerInvite(true));
              },
              child: Text(tr('Yes, let them in'))),
          TvDialogOption(
              onPressed: () {
                if (_early) return;
                unawaited(widget.door.answerInvite(false));
              },
              child: Text(tr('No'))),
        ],
      );

  Widget _note(BuildContext context, String title, String body,
          {bool again = false}) =>
      GlassMenuDialog(
        key: ValueKey('note-$title'),
        maxWidth: 440,
        title: Text(title),
        children: [
          _text(body),
          if (again)
            TvDialogOption(
                autofocus: true,
                onPressed: () => unawaited(widget.door.openInvite()),
                child: Text(tr('New code'))),
          TvDialogOption(
              autofocus: !again,
              onPressed: () => Navigator.of(context).pop(),
              child: Text(tr('Close'))),
        ],
      );
}
