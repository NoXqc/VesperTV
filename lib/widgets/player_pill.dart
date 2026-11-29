// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import 'phone_pill_bar.dart';

/// Phones / tablets, full-screen player (owner, 2026-11-29: "a menu option
/// bar ... keeping the pill" of the main tabs and Media Hub): the bottom
/// buttons in the same floating pill ([PhonePillShell], [PhonePillSlot]).
///
/// [slots] are the first pill. A [PlayerPillPage] among them is a slot that
/// swaps the pill for its own (owner: "the more just swaps the first pill
/// with a new one"): Back first, then the page's slots, sliding sideways
/// when they don't fit. Android's player buttons ([LabeledIconButton]) and
/// the iPhone's track buttons draw as pill slots inside it ([inPill]).
class PlayerPill extends StatefulWidget {
  const PlayerPill({super.key, required this.slots, this.visible = true});

  final List<Widget> slots;

  /// False while the player's controls are hidden: the first pill is back
  /// the next time they show.
  final bool visible;

  /// Slot width: five slots and the pill's edge fit a 390-pt phone.
  static const slotWidth = 70.0;

  /// True under a [PlayerPill]: a player button draws as a pill slot.
  static bool inPill(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_PillScope>() != null;

  /// A slot of the pill: [PhonePillSlot] at [slotWidth].
  static Widget slot({
    Key? key,
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    String? semanticLabel,
    String? detail,
    Color? iconColor,
    bool selected = false,
  }) =>
      SizedBox(
        key: key,
        width: slotWidth,
        child: PhonePillSlot(
          icon: icon,
          label: label,
          semanticLabel: semanticLabel,
          detail: detail,
          iconColor: iconColor,
          selected: selected,
          onTap: onTap,
        ),
      );

  @override
  State<PlayerPill> createState() => _PlayerPillState();
}

/// A slot of the first pill that opens a second one ([slots]). Nothing
/// when [slots] is empty.
class PlayerPillPage extends StatelessWidget {
  const PlayerPillPage({
    super.key,
    required this.id,
    required this.icon,
    required this.label,
    required this.slots,
  });

  final String id;
  final IconData icon;
  final String label;
  final List<Widget> slots;

  @override
  Widget build(BuildContext context) {
    if (slots.isEmpty) return const SizedBox.shrink();
    final scope = context.dependOnInheritedWidgetOfExactType<_PillScope>();
    return PlayerPill.slot(
        icon: icon, label: label, onTap: () => scope?.open(id));
  }
}

class _PlayerPillState extends State<PlayerPill> {
  String? _page;

  @override
  void didUpdateWidget(PlayerPill oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.visible) _page = null;
  }

  void _open(String? id) => setState(() => _page = id);

  @override
  Widget build(BuildContext context) {
    final page = _page == null
        ? null
        : widget.slots
            .whereType<PlayerPillPage>()
            .where((p) => p.id == _page)
            .firstOrNull;
    final slots = page == null
        ? widget.slots
        : [
            PlayerPill.slot(
                key: const ValueKey('pill-back'),
                icon: Icons.chevron_left,
                label: tr('Back'),
                onTap: () => _open(null)),
            ...page.slots,
          ];
    return _PillScope(
      open: _open,
      child: PhonePillShell(
        child: AnimatedSize(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          alignment: Alignment.centerLeft,
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 180),
            transitionBuilder: (child, animation) => FadeTransition(
              opacity: animation,
              child: SlideTransition(
                position: Tween(
                        begin: Offset(page == null ? -0.08 : 0.08, 0),
                        end: Offset.zero)
                    .animate(animation),
                child: child,
              ),
            ),
            child: SingleChildScrollView(
              key: ValueKey(page?.id ?? 'main'),
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Row(mainAxisSize: MainAxisSize.min, children: slots),
            ),
          ),
        ),
      ),
    );
  }
}

class _PillScope extends InheritedWidget {
  const _PillScope({required this.open, required super.child});

  final void Function(String? id) open;

  @override
  bool updateShouldNotify(_PillScope oldWidget) => false;
}
