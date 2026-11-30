import 'package:flutter/material.dart';
import '../utils/refined_finish.dart';

/// One slot of a [PhonePillBar].
class PhonePillItem {
  const PhonePillItem({
    required this.icon,
    required this.label,
    required this.onTap,
    this.selected = false,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;
}

/// One slot's look: an icon over a short label, lit when [selected]. The
/// tab pill ([PhonePillBar]) and the phone player's pill (`PlayerPill`)
/// draw their slots with it, so both look the same.
class PhonePillSlot extends StatelessWidget {
  const PhonePillSlot({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.selected = false,
    this.iconColor,
    this.detail,
    this.semanticLabel,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool selected;

  /// The icon's own colour when not [selected] (a gold star, the red LIVE
  /// dot); white70 when null.
  final Color? iconColor;

  /// A short value under the label in the accent colour ("+150 ms").
  final String? detail;

  /// What a screen reader says; [label] when null.
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      selected: selected,
      label: semanticLabel ?? label,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          margin: const EdgeInsets.all(5),
          padding: const EdgeInsets.symmetric(vertical: 7),
          decoration: BoxDecoration(
            color: selected
                ? Colors.white.withValues(alpha: 0.14)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(28),
            border: Border.all(
                color: selected ? Colors.white24 : Colors.transparent),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon,
                  size: 24,
                  color:
                      selected ? scheme.primary : iconColor ?? Colors.white70),
              const SizedBox(height: 3),
              // Shrinks a long label to fit its slot ("Sports Trak" was
              // cut to "Sports T…" on a narrow phone) instead of an
              // ellipsis.
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 3),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(label,
                      maxLines: 1,
                      softWrap: false,
                      style: TextStyle(
                          color: selected ? Colors.white : Colors.white70,
                          fontSize: 11.5,
                          fontWeight:
                              selected ? FontWeight.w700 : FontWeight.w500)),
                ),
              ),
              if (detail case final detail?)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 3),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(detail,
                        maxLines: 1,
                        softWrap: false,
                        style: TextStyle(color: scheme.primary, fontSize: 9.5)),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The pill's own shape: the dark rounded bar with the faint light edge.
class PhonePillShell extends StatelessWidget {
  const PhonePillShell({super.key, required this.child});

  final Widget child;

  static const radius = 34.0;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(colors: [
          Colors.white.withValues(alpha: 0.10),
          Colors.white.withValues(alpha: 0.04),
        ]),
        color: Colors.black,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: Colors.white24),
        // No blurred shadow on Apple TV (GlassBlur.shadows).
        boxShadow: GlassBlur.shadows(const [
          BoxShadow(color: Colors.black54, blurRadius: 12),
        ]),
      ),
      child: ClipRRect(
          borderRadius: BorderRadius.circular(radius - 1), child: child),
    );
  }
}

/// Portrait phone: the floating tab bar under the pages (streaming-app
/// style). The TV home's tabs (Home, TV, Movies...) and the Media Hub's
/// (Movies, TV Shows, Sources...) share it, so both look the same.
class PhonePillBar extends StatelessWidget {
  const PhonePillBar({
    super.key,
    required this.items,
    this.padding = const EdgeInsets.fromLTRB(0, 6, 0, 8),
  });

  final List<PhonePillItem> items;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Padding(
        padding: padding,
        child: PhonePillShell(
          child: Row(children: [
            for (final item in items)
              Expanded(
                child: PhonePillSlot(
                  icon: item.icon,
                  label: item.label,
                  selected: item.selected,
                  onTap: item.onTap,
                ),
              ),
          ]),
        ),
      ),
    );
  }
}
