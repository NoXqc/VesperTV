import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../models/cyberpunk_palette.dart';
import '../services/app_update_service.dart';
import '../services/update_reminder.dart';

/// A small gold dot while an update waits ([WaitingUpdate]), else nothing.
class UpdateDot extends StatelessWidget {
  const UpdateDot({super.key});

  static const double size = 9;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<UpdateInfo?>(
        valueListenable: WaitingUpdate.notifier,
        builder: (context, update, _) => update == null
            ? const SizedBox.shrink()
            : Semantics(
                label: tr('1 update'),
                // Its dark edge keeps it readable on a light tile.
                child: Container(
                  key: const ValueKey('update-dot'),
                  width: size,
                  height: size,
                  decoration: BoxDecoration(
                    color: vesperGold,
                    shape: BoxShape.circle,
                    border: Border.all(color: const Color(0xFF14110A)),
                  ),
                ),
              ),
      );
}

/// [child] with the [UpdateDot] on its top right corner. The layout is
/// [child]'s own, dot or not. [on] false = [child] alone.
class WithUpdateDot extends StatelessWidget {
  const WithUpdateDot({super.key, this.on = true, required this.child});

  final bool on;
  final Widget child;

  @override
  Widget build(BuildContext context) => on
      ? Stack(clipBehavior: Clip.none, children: [
          child,
          const Positioned(right: -4, top: -4, child: UpdateDot()),
        ])
      : child;
}
