// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../services/remote_assist/assist_host.dart';

/// The gold pill at the bottom of every screen while someone helps through
/// remote assistance (dev-notes/remote-assist.md): Mom always knows. It sits
/// in the app root's Stack (main.dart), never takes focus or touches.
class RemoteAssistBanner extends StatelessWidget {
  const RemoteAssistBanner({super.key, this.host});

  /// Tests: another host.
  final AssistHost? host;

  @override
  Widget build(BuildContext context) {
    final h = host ?? AssistHost.instance;
    return ListenableBuilder(
      listenable: h,
      builder: (context, _) {
        if (!h.active) return const SizedBox.shrink();
        final name = h.helperName ?? tr('Someone');
        // A phone has no Back to hold (gesture navigation): say where Stop is.
        final tv = h.hooks?.isTelevision?.call() ?? true;
        return Positioned(
          left: 0,
          right: 0,
          bottom: 18,
          child: IgnorePointer(
            // Above the navigator: no Material here, so the app's font and
            // text style come from this one (else a fallback font).
            child: Material(
              type: MaterialType.transparency,
              child: Center(
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
                  decoration: BoxDecoration(
                    color: const Color(0xE6000000),
                    borderRadius: BorderRadius.circular(24),
                    border:
                        Border.all(color: const Color(0xFFF0C75E), width: 1.5),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.support_agent,
                          color: Color(0xFFF0C75E), size: 20),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          tv
                              ? tr('{name} is helping you · Hold Back to stop',
                                  {'name': name})
                              : tr(
                                  '{name} is helping you · Stop it in Settings > Help',
                                  {'name': name}),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context)
                              .textTheme
                              .bodyMedium
                              ?.copyWith(
                                  color: const Color(0xFFF0C75E),
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
