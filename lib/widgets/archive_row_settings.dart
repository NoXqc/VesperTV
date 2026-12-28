import '../services/storage_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../l10n/l10n.dart';
import '../models/archive_models.dart';
import '../services/archive_service.dart';
import 'archive_playback_settings.dart';
import 'tv_text_field_gate.dart';
import 'glass_menu.dart';

Future<void> renameArchiveRow(BuildContext context, ArchiveRow row) async {
  final service = context.read<ArchiveService>();
  final storage = context.read<StorageService>();
  final viewer = storage.viewerGeneration;
  final title = await showDialog<String>(
      context: context, builder: (_) => _RenameArchiveRow(title: row.title));
  if (title != null && context.mounted && storage.viewerGeneration == viewer) {
    await service.renameRow(row.key, title);
  }
}

class _RenameArchiveRow extends StatefulWidget {
  const _RenameArchiveRow({required this.title});
  final String title;
  @override
  State<_RenameArchiveRow> createState() => _RenameArchiveRowState();
}

class _RenameArchiveRowState extends State<_RenameArchiveRow> {
  late final _controller = TextEditingController(text: widget.title);
  final _focus = FocusNode();
  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
          title: Text(tr('Rename row')),
          content: TvTextFieldGate(
              focusNode: _focus,
              builder: (_, readOnly) => TextField(
                  focusNode: _focus,
                  controller: _controller,
                  readOnly: readOnly,
                  autofocus: true,
                  maxLength: 60,
                  onSubmitted: (v) => Navigator.pop(context, v),
                  decoration:
                      InputDecoration(hintText: tr('Leave empty to reset')))),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(tr('Cancel'))),
            FilledButton(
                onPressed: () => Navigator.pop(context, _controller.text),
                child: Text(tr('Save')))
          ]);
}

Future<void> showArchiveRowSettings(BuildContext context, ArchiveType type) =>
    showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * .85, maxWidth: 800),
        builder: (_) => _ArchiveRowSettings(type: type));

class _ArchiveRowSettings extends StatefulWidget {
  const _ArchiveRowSettings({required this.type});
  final ArchiveType type;

  @override
  State<_ArchiveRowSettings> createState() => _ArchiveRowSettingsState();
}

/// Left / Right walk a row's buttons in order: hide, pin, up, down,
/// rename. Flutter's own directional search jumped from hide straight to
/// the pen and back, so pin / up / down were out of the remote's reach
/// (owner photo, 2026-11-11). Up / Down stay Flutter's (row to row).
class _ArchiveRowSettingsState extends State<_ArchiveRowSettings> {
  final Map<String, List<FocusNode>> _nodes = {};

  List<FocusNode> _rowNodes(String key) => _nodes.putIfAbsent(
      key, () => List.generate(6, (_) => FocusNode(debugLabel: 'row-tool')));

  @override
  void dispose() {
    for (final list in _nodes.values) {
      for (final n in list) {
        n.dispose();
      }
    }
    super.dispose();
  }

  KeyEventResult _onRowKey(String key, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final step = event.logicalKey == LogicalKeyboardKey.arrowRight
        ? 1
        : event.logicalKey == LogicalKeyboardKey.arrowLeft
            ? -1
            : 0;
    if (step == 0) return KeyEventResult.ignored;
    final nodes = _rowNodes(key);
    final at = nodes.indexWhere((n) => n.hasPrimaryFocus);
    if (at < 0) return KeyEventResult.ignored;
    // The next button that can take focus (a Continue watching row's pin
    // and arrows are off); at either end the selector stays.
    for (var k = at + step; k >= 0 && k < nodes.length; k += step) {
      if (nodes[k].canRequestFocus && nodes[k].context != null) {
        nodes[k].requestFocus();
        break;
      }
    }
    return KeyEventResult.handled;
  }

  /// Moves the row and keeps the pressed arrow focused and on screen.
  void _move(String key, int step, FocusNode node) {
    context.read<ArchiveService>().moveRow(widget.type, key, step);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || node.context == null) return;
      if (!node.hasPrimaryFocus) node.requestFocus();
      Scrollable.ensureVisible(node.context!,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd);
      Scrollable.ensureVisible(node.context!,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart);
    });
  }

  /// A phone's width: a row's name and its five buttons don't fit on one
  /// line (the name got ~80 px and broke every few letters; owner photo,
  /// 2026-12-26), so the buttons go under the name.
  static const _narrowBelow = 600.0;

  Widget _hideButton(ArchiveService service, ArchiveRow row, FocusNode node,
          {required bool autofocus}) =>
      IconButton(
          focusNode: node,
          autofocus: autofocus,
          tooltip: service.rowHidden(row.key) ? tr('Show row') : tr('Hide row'),
          icon: Icon(service.rowHidden(row.key)
              ? Icons.visibility_off
              : Icons.visibility),
          onPressed: () => service.setRowFlag(
              row.key, 'hidden', !service.rowHidden(row.key)));

  /// Pin, up, down, rename, Home: [nodes] 1 to 5.
  List<Widget> _tools(
          ArchiveService service, ArchiveRow row, List<FocusNode> nodes) =>
      [
        IconButton(
            focusNode: nodes[1],
            tooltip: tr('Pin row'),
            icon: Icon(service.rowPinned(row.key)
                ? Icons.push_pin
                : Icons.push_pin_outlined),
            onPressed: row.continuations != null
                ? null
                : () => service.setRowFlag(
                    row.key, 'pinned', !service.rowPinned(row.key))),
        IconButton(
            focusNode: nodes[2],
            tooltip: tr('Move up'),
            icon: const Icon(Icons.arrow_upward),
            onPressed: row.continuations != null
                ? null
                : () => _move(row.key, -1, nodes[2])),
        IconButton(
            focusNode: nodes[3],
            tooltip: tr('Move down'),
            icon: const Icon(Icons.arrow_downward),
            onPressed: row.continuations != null
                ? null
                : () => _move(row.key, 1, nodes[3])),
        IconButton(
            focusNode: nodes[4],
            tooltip: tr('Rename row'),
            icon: const Icon(Icons.edit_outlined),
            onPressed: () => renameArchiveRow(context, row)),
        // On Home too (owner, 2026-11-30).
        IconButton(
            focusNode: nodes[5],
            tooltip: service.rowOnHome(row.key)
                ? tr('Remove from Home')
                : tr('Show on Home'),
            icon: Icon(service.rowOnHome(row.key)
                ? Icons.home
                : Icons.add_to_home_screen_outlined),
            onPressed: ArchiveService.canShowOnHome(row)
                ? () =>
                    service.setRowOnHome(row.key, !service.rowOnHome(row.key))
                : null),
      ];

  /// A phone's row: the eye beside the name, the other buttons spread out
  /// under it.
  Widget _narrowRow(ArchiveRow row, Widget hide, List<Widget> tools) => Padding(
      padding: const EdgeInsets.fromLTRB(4, 6, 8, 2),
      child: Column(children: [
        Row(children: [
          hide,
          const SizedBox(width: 4),
          Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                Text(row.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodyLarge),
                Text(row.sourceLabel ?? row.source.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant)),
              ])),
        ]),
        // Under the name, clear of the eye.
        Padding(
            padding: const EdgeInsets.only(left: 40),
            child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: tools)),
      ]));

  @override
  Widget build(BuildContext context) {
    final type = widget.type;
    final service = context.watch<ArchiveService>();
    final rows = service
        .rows(type, includeHidden: true)
        .where((r) => !r.isSearch)
        .toList();
    final narrow = MediaQuery.sizeOf(context).width < _narrowBelow;
    // Fingers have no selector: no outline waiting on the first row.
    final selector = !narrow ||
        FocusManager.instance.highlightMode == FocusHighlightMode.traditional;
    return SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
      ListTile(
          title: Text(tr('Customize Media Hub')),
          subtitle:
              Text(tr('Hide a row without disabling its playback source.')),
          trailing: IconButton(
              tooltip: tr('Playback preferences'),
              icon: const Icon(Icons.tune),
              onPressed: () => showArchivePlaybackSettings(context))),
      Flexible(
          child: ListView.builder(
              shrinkWrap: true,
              itemCount: rows.length,
              // A moved row keeps its element (and the arrow's focus):
              // without it the row was rebuilt at its new index and the
              // focus highlight vanished until the next arrow key (owner,
              // 2026-11-12).
              findChildIndexCallback: (key) {
                final i = rows.indexWhere((r) => ValueKey(r.key) == key);
                return i < 0 ? null : i;
              },
              itemBuilder: (_, i) {
                final row = rows[i];
                final nodes = _rowNodes(row.key);
                final hide = _hideButton(service, row, nodes[0],
                    autofocus: i == 0 && selector);
                final tools = _tools(service, row, nodes);
                return GlassFocusFrame(
                    key: ValueKey(row.key),
                    child: Focus(
                        canRequestFocus: false,
                        skipTraversal: true,
                        onKeyEvent: (_, e) => _onRowKey(row.key, e),
                        child: narrow
                            ? _narrowRow(row, hide, tools)
                            : ListTile(
                                title: Text(row.title),
                                subtitle:
                                    Text(row.sourceLabel ?? row.source.name),
                                leading: hide,
                                trailing: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: tools))));
              })),
    ]));
  }
}
