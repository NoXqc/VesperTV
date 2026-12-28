// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Tests and debug builds only: was it right to keep the last picture?
///
/// The TV home keeps what it drew when a service it watches tells its
/// listeners something the home doesn't draw (dev-notes/tv-home-redraws.md).
/// A value left out of that rule is a stale screen, so with [on] every kept
/// picture is drawn again right after the frame, and the two are compared
/// ([compare]): any difference is reported as an error (a test fails).
class RedrawCheck {
  RedrawCheck._();

  /// `flutter test --dart-define=HOME_REDRAW_CHECK=false` runs the tests
  /// without the second drawing, as the app is on a box.
  static bool on = false;

  /// Pictures compared since the start (tests: that the check really ran).
  static int compared = 0;

  /// Draws [root] again through [redraw] (which must mark it dirty) and
  /// reports what changed. [what]: named in the report.
  static void compare(Element root,
      {required VoidCallback redraw, required String what}) {
    if (!kDebugMode) return;
    // What was already waiting for the next frame isn't a stale picture.
    _flush();
    if (!root.mounted) return;
    final minute = _minute();
    final kept = picture(root);
    redraw();
    _flush();
    if (!root.mounted) return;
    final drawn = picture(root);
    compared++;
    final changes = differences(kept, drawn);
    if (changes.isEmpty) return;
    // The wall clock went to the next minute between the two drawings: a
    // clock's text is another one, and may be wider.
    if (_minute() != minute) return;
    FlutterError.reportError(FlutterErrorDetails(
      library: 'redraw check',
      exception: FlutterError(
          '$what kept its last picture, but drawing it again changed it '
          '(dev-notes/tv-home-redraws.md):\n${changes.join('\n')}'),
    ));
  }

  static int _minute() => DateTime.now().millisecondsSinceEpoch ~/ 60000;

  /// The whole app's waiting widgets: Flutter builds them from its root only.
  static void _flush() {
    final binding = WidgetsBinding.instance;
    binding.buildOwner!.buildScope(binding.rootElement!);
    RendererBinding.instance.rootPipelineOwner.flushLayout();
  }

  /// Every widget under [root] with what it draws (texts, colours, sizes,
  /// places), one line each. Not in it: what a painter paints, and how far a
  /// progress bar is (it moves with the clock).
  static List<String> picture(Element root) {
    final lines = <String>[];
    void visit(Element e, int depth) {
      final widget = e.widget;
      // A lazy list's bookkeeping (a focused row kept alive), a frame late.
      if (widget is KeepAlive) {
        e.visitChildren((c) => visit(c, depth + 1));
        return;
      }
      final props = DiagnosticPropertiesBuilder();
      widget.debugFillProperties(props);
      final line = StringBuffer('${' ' * depth}${widget.runtimeType}');
      if (widget.key is ValueKey) line.write(' ${widget.key}');
      // A scroll sets it on the render object itself, never the widget. How
      // far a progress bar is moves with the clock.
      if (widget is! IgnorePointer &&
          !(widget is Semantics &&
              widget.properties.role == SemanticsRole.progressBar)) {
        for (final p in props.properties) {
          if (p is PercentProperty || p.isFiltered(DiagnosticLevel.fine)) {
            continue;
          }
          line.write(' $p');
        }
      }
      final render = e is RenderObjectElement ? e.renderObject : null;
      if (render is RenderBox && render.hasSize) {
        line.write(' ${render.size} ${render.parentData}');
      }
      lines.add(line
          .toString()
          .replaceAll(_hash, '')
          .replaceAll('\n', ' ')
          .replaceAll(_spaces, ' '));
      e.visitChildren((c) => visit(c, depth + 1));
    }

    visit(root, 0);
    return lines;
  }

  static final _hash = RegExp(r'#[0-9a-f]{5}');
  static final _spaces = RegExp(r'(?<=\S)\s{2,}');

  /// The first few lines that aren't the same.
  @visibleForTesting
  static List<String> differences(List<String> a, List<String> b,
      {int most = 6}) {
    if (listEquals(a, b)) return const [];
    var from = 0;
    while (from < a.length && from < b.length && a[from] == b[from]) {
      from++;
    }
    var endA = a.length, endB = b.length;
    while (endA > from && endB > from && a[endA - 1] == b[endB - 1]) {
      endA--;
      endB--;
    }
    return [
      for (final l in a.sublist(from, endA).take(most)) '- ${l.trim()}',
      for (final l in b.sublist(from, endB).take(most)) '+ ${l.trim()}',
    ];
  }
}
