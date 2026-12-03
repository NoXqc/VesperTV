// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../services/connection_check.dart';

/// A playlist's connections in use, as a small coloured count (owner,
/// 2026-12-02: "a green number when there is free connections and a red
/// number when it's maxed out", in the groups column's playlist selector):
/// "2/5" green with room, "5/5" red when full, "3/∞" green with no limit.
/// The provider's own count (every device on the account), asked when the
/// badge shows ([ConnectionCheck.inUse], answers kept 15 s); nothing until it
/// answers, and nothing for an M3U playlist or a provider that doesn't.
class ConnectionBadge extends StatefulWidget {
  const ConnectionBadge({super.key, required this.playlistId});

  final String playlistId;

  /// The colours, for tests.
  static const free = Color(0xFF4CD964);
  static const full = Color(0xFFFF5A5F);

  @override
  State<ConnectionBadge> createState() => _ConnectionBadgeState();
}

class _ConnectionBadgeState extends State<ConnectionBadge> {
  ({int active, int? max})? _inUse;

  @override
  void initState() {
    super.initState();
    ConnectionCheck.instance.inUse(widget.playlistId).then((n) {
      if (mounted && n != null) setState(() => _inUse = n);
    });
  }

  @override
  Widget build(BuildContext context) {
    final n = _inUse;
    if (n == null) return const SizedBox.shrink();
    final max = n.max;
    final limited = max != null && max > 0;
    final isFull = limited && n.active >= max;
    final colour = isFull ? ConnectionBadge.full : ConnectionBadge.free;
    return Semantics(
      label: limited
          ? tr('{active} of {max} connections in use',
              {'active': n.active, 'max': max})
          : tr('{active} connections in use (no limit)', {'active': n.active}),
      child: ExcludeSemantics(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
          decoration: BoxDecoration(
            color: colour.withValues(alpha: 0.16),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: colour.withValues(alpha: 0.7)),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.lan_outlined, size: 12, color: colour),
            const SizedBox(width: 4),
            Text(limited ? '${n.active}/$max' : '${n.active}/∞',
                style: TextStyle(
                    color: colour,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    fontFeatures: const [FontFeature.tabularFigures()])),
          ]),
        ),
      ),
    );
  }
}
