import 'package:flutter/material.dart';

import '../models/cyberpunk_palette.dart';

/// Shared gold outline used by channel quality and playlist labels.
class GoldTag extends StatelessWidget {
  const GoldTag(
      {super.key,
      required this.label,
      this.compact = false,
      this.margin,
      this.fontSize,
      this.lineHeight = 1.1});

  final String label;
  final bool compact;
  final EdgeInsetsGeometry? margin;

  /// Bigger text (the live player's info bar); null = compact / normal.
  final double? fontSize;

  /// 1.0: a flatter tag, for a label without descenders.
  final double lineHeight;

  @override
  Widget build(BuildContext context) => Container(
        margin: margin,
        padding: EdgeInsets.symmetric(
            horizontal: fontSize != null
                ? fontSize! * 0.5
                : compact
                    ? 4
                    : 5,
            vertical: compact ? 0 : 1),
        decoration: BoxDecoration(
          border: Border.all(color: vesperGold, width: 1.2),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Text(label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
                color: vesperGold,
                fontSize: fontSize ?? (compact ? 9 : 11),
                fontWeight: FontWeight.bold,
                height: lineHeight)),
      );
}
