// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../l10n/l10n.dart';
import '../../services/family_photos/family_photo.dart';
import '../../utils/eclipse_glow.dart';
import '../../utils/focus_look.dart';
import '../../utils/refined_finish.dart';
import '../../utils/time_format.dart';

/// What the pages of Family photos share: their colours, their buttons and
/// how they say when a photo was sent. dev-notes/family-photos.md.

const familyText = Color(0xFFF5F1E8);
const familySoft = Color(0xFFE2DCCF);
const familyMuted = Color(0xFFB9B3A7);
const familyButton = Color(0xFF26262C);
const familyBox = Color(0xFF16161A);
const familyLine = Color(0xFF2C2C33);

/// The page of Add pictures from phone.
const familyAddRoute = 'family-add';

/// When the photo was sent. A phone (or this TV) with a wrong clock: when it
/// arrived.
DateTime familyWhen(FamilyPhoto p) => p.sentAt.year < 2020 ||
        p.sentAt.isAfter(p.receivedAt.add(const Duration(days: 1)))
    ? p.receivedAt
    : p.sentAt;

/// "today", "yesterday", "Sunday" (this week), "Aug 12" (this year), "Aug
/// 2025". In the middle of a line, so small letters.
String familyDay(DateTime t, {DateTime? now}) {
  final today = now ?? DateTime.now();
  final days = DateTime.utc(today.year, today.month, today.day)
      .difference(DateTime.utc(t.year, t.month, t.day))
      .inDays;
  if (days == 0) return tr('today');
  if (days == 1) return tr('yesterday');
  if (days > 1 && days < 7) return DateFormat.EEEE().format(t);
  return t.year == today.year
      ? DateFormat.MMMd().format(t)
      : DateFormat.yMMM().format(t);
}

/// "today, 19:42"; an old photo has no time ("Aug 2025").
String familyDayTime(DateTime t, {DateTime? now}) {
  final day = familyDay(t, now: now);
  return t.year == (now ?? DateTime.now()).year
      ? '$day, ${TimeFormat.hm.format(t)}'
      : day;
}

/// The remote's highlight shows (never on a touch screen, where nothing is
/// "chosen" before it is tapped).
bool familyLit(FocusNode node) =>
    node.hasFocus &&
    FocusManager.instance.highlightMode == FocusHighlightMode.traditional;

/// A pill of the TV pages: "Start the show", "Send a heart", a filter. Holds
/// no focus of its own: the page has one node and says which one is [lit].
/// The same size lit or not.
class FamilyPill extends StatelessWidget {
  const FamilyPill({
    super.key,
    required this.label,
    required this.lit,
    required this.onTap,
    this.icon,
    this.height = 38,
    this.iconOnly = false,
    this.filter = false,
    this.selected = false,
  });

  final String label;
  final IconData? icon;
  final bool lit;
  final VoidCallback onTap;
  final double height;

  /// A narrow phone: the icon, its name for a screen reader.
  final bool iconOnly;

  /// A filter: quieter, and lit by a thin line while it is the [selected] one.
  final bool filter;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final quiet = FocusLook.of(context);
    final rim = FocusLook.rimOf(context);
    final radius = BorderRadius.circular(height * 0.58);
    final idle = BoxDecoration(
      color: !filter
          ? familyButton
          : selected
              ? Color.alphaBlend(
                  scheme.primary.withValues(alpha: 0.16), familyBox)
              : familyBox,
      borderRadius: radius,
      border: Border.all(
        width: 2,
        color: !filter
            ? Colors.transparent
            : selected
                ? scheme.primary
                : familyLine,
      ),
    );
    final box = !lit
        ? idle
        : quiet
            ? BoxDecoration(
                color: Color.alphaBlend(FocusLook.tint, familyButton),
                borderRadius: radius,
                border: Border.all(
                    color: FocusLook.outline, width: FocusLook.outlineWidth),
              )
            : EclipseGlow.over(
                context,
                BoxDecoration(
                  color: scheme.primary,
                  borderRadius: radius,
                  border: Border.all(
                    width: 2,
                    color: Color.lerp(scheme.primary, Colors.white, 0.6)!,
                  ),
                ),
              );
    final color = lit
        ? (quiet
            ? FocusLook.text
            : rim
                ? FocusLook.focusedText(context, scheme.primary)
                : scheme.onPrimary)
        : filter && !selected
            ? familyMuted
            : familyText;
    final size = filter || height < 44 ? 14.0 : 15.0;
    return Semantics(
      button: true,
      selected: filter ? selected : null,
      focusable: true,
      focused: lit,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Container(
            constraints: BoxConstraints(minHeight: height),
            padding: EdgeInsets.symmetric(
                horizontal: iconOnly ? (height - 24) / 2 : height * 0.37,
                vertical: 4),
            decoration: RefinedFinish.of(context) && !rim
                ? RefinedFinish.decorate(context, box, focused: lit)
                : box,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (icon != null) Icon(icon, size: 19, color: color),
                if (icon != null && !iconOnly) const SizedBox(width: 8),
                if (!iconOnly)
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: size,
                        height: 1.2,
                        fontWeight: FontWeight.w600,
                        color: color,
                      ),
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
