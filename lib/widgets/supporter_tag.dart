import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../l10n/l10n.dart';
import '../services/supporters_lounge.dart';
import '../models/cyberpunk_palette.dart' show vesperGold;

/// "Founder" / "Supporter" in gold (owner, 2026-12-30: "a nice tag where the
/// VesperTV sits at the top left of the UI"). A founder's is filled gold, a
/// supporter's an outline, a Discord moderator's silver with a shield.
class SupporterBadge extends StatelessWidget {
  const SupporterBadge(
      {super.key,
      required this.kind,
      this.fontSize = 11,
      this.iconOnly = false});

  final SupporterKind kind;
  final double fontSize;

  /// Without the word, where there is no room for it.
  final bool iconOnly;

  static const _gold = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFFFFE8A6), Color(0xFFF0C75E), Color(0xFFC9861F)],
  );
  static const _silver = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFFFFFFFF), Color(0xFFD5DCE6), Color(0xFF93A1B3)],
  );

  @override
  Widget build(BuildContext context) {
    final (fill, color, icon) = switch (kind) {
      SupporterKind.moderator => (
          _silver,
          const Color(0xFF10151C),
          Icons.shield_rounded
        ),
      SupporterKind.founder => (
          _gold,
          const Color(0xFF1A1204),
          Icons.star_rounded
        ),
      SupporterKind.supporter => (null, vesperGold, Icons.favorite_rounded),
    };
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3,
      child: Container(
        padding: EdgeInsets.symmetric(
            horizontal: fontSize * (iconOnly ? 0.3 : 0.55),
            vertical: fontSize * (iconOnly ? 0.3 : 0.14)),
        decoration: BoxDecoration(
          gradient: fill,
          border:
              fill != null ? null : Border.all(color: vesperGold, width: 1.2),
          borderRadius: BorderRadius.circular(fontSize * 0.45),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon,
              size: fontSize * (iconOnly ? 1.25 : 1.1),
              color: color,
              semanticLabel: iconOnly ? kind.label : null),
          if (!iconOnly) ...[
            SizedBox(width: fontSize * 0.28),
            Text(kind.label,
                maxLines: 1,
                style: TextStyle(
                    color: color,
                    fontSize: fontSize,
                    height: 1.25,
                    letterSpacing: 0.2,
                    fontWeight: FontWeight.w700)),
          ],
        ]),
      ),
    );
  }
}

/// The badge beside the app's name; nothing without a code, or when the
/// supporter turned it off. Follows the lounge by itself.
class SupporterTag extends StatelessWidget {
  const SupporterTag(
      {super.key, this.margin = EdgeInsets.zero, this.iconOnly = false});

  final EdgeInsetsGeometry margin;
  final bool iconOnly;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: SupportersLounge.instance,
        builder: (context, _) {
          final lounge = SupportersLounge.instance;
          final kind = lounge.kind;
          if (kind == null || !lounge.showTag) return const SizedBox.shrink();
          return Padding(
              padding: margin,
              child: SupporterBadge(kind: kind, iconOnly: iconOnly));
        },
      );
}

/// Main tabs = Top pill has no app name: the tag stands right after the pill,
/// so beside its clock (owner, 2026-12-30, on a real TV: "I don't see the
/// Moderator tag anywhere", then "at the right of the clock ?"). The pill
/// stays centred while there is room, else it moves over as little as it has
/// to; a pill too wide for the word gets the icon alone, and gives way for
/// it (it scrolls). Never left out. Filament's and Dunes' bar, which is as
/// wide as the screen, is asked how little it needs: its words move closer.
class PillWithSupporterTag extends StatelessWidget {
  const PillWithSupporterTag({super.key, required this.pill});

  final Widget pill;

  @override
  Widget build(BuildContext context) => _Beside(children: [
        pill,
        const IgnorePointer(child: SupporterTag()),
        const IgnorePointer(child: SupporterTag(iconOnly: true)),
      ]);
}

class _Beside extends MultiChildRenderObjectWidget {
  const _Beside({required super.children});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderBeside();
}

class _BesideData extends ContainerBoxParentData<RenderBox> {}

/// As tall as the pill. Its children: the pill, the tag, the tag's icon.
class _RenderBeside extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _BesideData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _BesideData> {
  static const _gap = 10.0;

  /// The one of the two tags that is drawn; null without a tag.
  RenderBox? _shown;

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _BesideData) child.parentData = _BesideData();
  }

  @override
  void performLayout() {
    final pill = firstChild!, icon = lastChild!;
    final tag = childAfter(pill)!;
    final loose = constraints.loosen();
    tag.layout(loose, parentUsesSize: true);
    icon.layout(loose, parentUsesSize: true);
    _shown = null;
    var room = constraints.maxWidth;
    if (constraints.hasBoundedWidth && tag.size.width > 0) {
      final needs = pill.getMaxIntrinsicWidth(double.infinity);
      final fits = needs + _gap + tag.size.width <= room;
      final shown = _shown = fits ? tag : icon;
      room = math.max(0.0, room - _gap - shown.size.width);
    }
    // Once, never first with the whole width: the pill's scroll jumped back
    // to its start each time, and cut off the tab the remote was on.
    pill.layout(loose.copyWith(maxWidth: room), parentUsesSize: true);
    final width =
        constraints.hasBoundedWidth ? constraints.maxWidth : pill.size.width;
    size = constraints.constrain(Size(width, pill.size.height));
    Offset at(RenderBox child, double x) =>
        Offset(x, (size.height - child.size.height) / 2);
    final shown = _shown;
    var left = (width - pill.size.width) / 2;
    if (shown != null) {
      left = math.min(left, width - shown.size.width - _gap - pill.size.width);
      (shown.parentData! as _BesideData).offset =
          at(shown, left + pill.size.width + _gap);
    }
    (pill.parentData! as _BesideData).offset = at(pill, left);
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    final pill = firstChild!.getDryLayout(constraints.loosen());
    return constraints.constrain(Size(
        constraints.hasBoundedWidth ? constraints.maxWidth : pill.width,
        pill.height));
  }

  @override
  double computeMinIntrinsicHeight(double width) =>
      firstChild!.getMinIntrinsicHeight(width);
  @override
  double computeMaxIntrinsicHeight(double width) =>
      firstChild!.getMaxIntrinsicHeight(width);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    final pill = firstChild!;
    return result.addWithPaintOffset(
        offset: (pill.parentData! as _BesideData).offset,
        position: position,
        hitTest: (result, at) => pill.hitTest(result, position: at));
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    for (final child in [firstChild!, if (_shown != null) _shown!]) {
      context.paintChild(
          child, (child.parentData! as _BesideData).offset + offset);
    }
  }

  @override
  void visitChildrenForSemantics(RenderObjectVisitor visitor) {
    visitor(firstChild!);
    if (_shown case final shown?) visitor(shown);
  }
}

/// The splash's thank-you under its kind word (owner, 2026-12-30), from what
/// this device knows: no network at a launch.
class SplashThanks extends StatelessWidget {
  const SplashThanks({super.key});

  static String text(SupporterKind kind, String name) => switch (kind) {
        SupporterKind.moderator => tr(
            'Thank you, {name}, for everything you do for VesperTV.',
            {'name': name}),
        SupporterKind.founder => tr(
            'Thank you, {name}. VesperTV is here because of founders like you.',
            {'name': name}),
        SupporterKind.supporter =>
          tr('Thank you for supporting VesperTV, {name}.', {'name': name}),
      };

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: SupportersLounge.instance,
        builder: (context, _) {
          final lounge = SupportersLounge.instance;
          final kind = lounge.kind;
          if (kind == null) return const SizedBox.shrink();
          return Padding(
            padding: const EdgeInsets.only(top: 14, left: 24, right: 24),
            child: Wrap(
              alignment: WrapAlignment.center,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 10,
              runSpacing: 6,
              children: [
                SupporterBadge(kind: kind, fontSize: 12),
                Text(text(kind, lounge.name),
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white, fontSize: 14)),
              ],
            ),
          );
        },
      );
}
