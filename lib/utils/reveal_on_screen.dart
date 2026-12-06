import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// Scrolls [context]'s whole box into view once this frame is laid out,
/// [margin] clear of the scrolling area's top and bottom edges, as little as
/// needed (nothing when it shows already), with a jump. Only while
/// [whileFocused] (when given) still has focus.
///
/// Flutter's D-pad traversal reveals only the focused node's own box. For a
/// text field that is its line of text, not the label and border around it,
/// and a plain `requestFocus` reveals nothing: in Settings > Debrid accounts
/// the token field stayed cut at the floating panel's lower edge and the
/// TorBox field and Save were focused out of sight below it (owner,
/// 2026-12-05).
void revealOnScreenSoon(BuildContext context,
    {FocusNode? whileFocused, double margin = 12}) {
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!context.mounted) return;
    if (whileFocused != null && !whileFocused.hasFocus) return;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return;
    box.showOnScreen(
      rect: Rect.fromLTRB(0, -margin, box.size.width, box.size.height + margin),
    );
  });
  SchedulerBinding.instance.ensureVisualUpdate();
}
