// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../l10n/l10n.dart';
import '../services/app_preferences.dart';
import '../services/on_demand_rows.dart';
import 'glass_menu.dart';

/// Customize rows, of Movies or TV Shows ([kind] 'vod' / 'series') in the
/// Full picture and Slices looks: hide, to the top, up, down, like the Media
/// Hub's own (`archive_row_settings.dart`). Saved at every press, for the
/// profile in use. [first]: the row the remote starts on.
Future<void> showOnDemandRowSettings(BuildContext context,
        {required String kind,
        required List<String> usual,
        required String Function(String id) nameOf,
        String? first}) =>
    showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * .85, maxWidth: 800),
        builder: (_) => _OnDemandRowSettings(
            kind: kind, usual: usual, nameOf: nameOf, first: first));

class _OnDemandRowSettings extends StatefulWidget {
  const _OnDemandRowSettings(
      {required this.kind,
      required this.usual,
      required this.nameOf,
      this.first});

  final String kind;
  final List<String> usual;
  final String Function(String id) nameOf;
  final String? first;

  @override
  State<_OnDemandRowSettings> createState() => _OnDemandRowSettingsState();
}

class _OnDemandRowSettingsState extends State<_OnDemandRowSettings> {
  late final _prefs = context.read<AppPreferences>();
  late final _rows =
      OnDemandRows(_prefs.onDemandRows(widget.kind), widget.usual);

  /// A row's four buttons: hide, to the top, up, down.
  final _nodes = <String, List<FocusNode>>{};

  @override
  void initState() {
    super.initState();
    final first = widget.first;
    if (first == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _show(_nodesOf(first).first);
    });
  }

  @override
  void dispose() {
    for (final node in _nodes.values.expand((row) => row)) {
      node.dispose();
    }
    super.dispose();
  }

  List<FocusNode> _nodesOf(String id) => _nodes.putIfAbsent(
      id, () => List.generate(4, (_) => FocusNode(debugLabel: 'row-tool')));

  void _change(void Function() change, [FocusNode? pressed]) {
    setState(change);
    _prefs.setOnDemandRows(widget.kind, _rows.encoded);
    if (pressed == null) return;
    // The row moved: its button stays under the remote, on screen.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _show(pressed);
    });
  }

  void _show(FocusNode node) {
    final at = node.context;
    if (at == null || !at.mounted) return;
    if (!node.hasPrimaryFocus) node.requestFocus();
    for (final policy in [
      ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      ScrollPositionAlignmentPolicy.keepVisibleAtStart
    ]) {
      Scrollable.ensureVisible(at, alignmentPolicy: policy);
    }
  }

  /// Left / Right walk a row's buttons in their order; Flutter's own search
  /// goes to whatever is nearest (the Media Hub's page, 2026-11-11).
  KeyEventResult _onKey(String id, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final step = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowRight => 1,
      LogicalKeyboardKey.arrowLeft => -1,
      _ => 0,
    };
    final nodes = _nodesOf(id);
    final at = nodes.indexWhere((n) => n.hasPrimaryFocus);
    if (step == 0 || at < 0) return KeyEventResult.ignored;
    nodes[(at + step).clamp(0, nodes.length - 1)].requestFocus();
    return KeyEventResult.handled;
  }

  Widget _row(String id, {required bool narrow, required bool autofocus}) {
    final nodes = _nodesOf(id);
    final hidden = _rows.hidden.contains(id);
    Widget tool(int n, String label, IconData icon, void Function() change,
            {bool moves = true}) =>
        IconButton(
            focusNode: nodes[n],
            autofocus: n == 0 && autofocus,
            tooltip: label,
            icon: Icon(icon),
            onPressed: () => _change(change, moves ? nodes[n] : null));
    final hide = tool(
        0,
        hidden ? tr('Show row') : tr('Hide row'),
        hidden ? Icons.visibility_off : Icons.visibility,
        () => _rows.setHidden(id, !hidden),
        moves: false);
    final tools = [
      tool(1, tr('Move to Top'), Icons.vertical_align_top,
          () => _rows.toTop(id)),
      tool(2, tr('Move up'), Icons.arrow_upward, () => _rows.move(id, -1)),
      tool(3, tr('Move down'), Icons.arrow_downward, () => _rows.move(id, 1)),
    ];
    final name = Text(widget.nameOf(id),
        maxLines: narrow ? 2 : 1,
        overflow: TextOverflow.ellipsis,
        style: hidden
            ? TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)
            : null);
    return GlassFocusFrame(
        key: ValueKey(id),
        child: Focus(
            canRequestFocus: false,
            skipTraversal: true,
            onKeyEvent: (_, e) => _onKey(id, e),
            child: ListTile(
                contentPadding:
                    narrow ? const EdgeInsets.symmetric(horizontal: 4) : null,
                horizontalTitleGap: narrow ? 4 : null,
                title: name,
                leading: hide,
                trailing:
                    Row(mainAxisSize: MainAxisSize.min, children: tools))));
  }

  @override
  Widget build(BuildContext context) {
    final narrow = MediaQuery.sizeOf(context).width < 600;
    // Fingers have no selector: no outline waiting on the first row.
    final selector = !narrow ||
        FocusManager.instance.highlightMode == FocusHighlightMode.traditional;
    return SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
      ListTile(
          title: Text(tr('Customize rows')),
          subtitle: Text(widget.kind == 'vod' ? tr('Movies') : tr('TV Shows')),
          trailing: TextButton(
              onPressed: _rows.encoded.isEmpty
                  ? null
                  : () => _change(_rows.reset, _nodesOf(widget.usual[0])[0]),
              child: Text(tr('Reset')))),
      Flexible(
          // Every row is built: one sent to the top from far down would
          // lose the remote in a list that builds what is on screen.
          child: SingleChildScrollView(
              child: Column(children: [
        for (final (i, id) in _rows.order.indexed)
          _row(id,
              narrow: narrow,
              autofocus: widget.first == null && i == 0 && selector),
      ]))),
    ]));
  }
}
