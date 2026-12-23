import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../services/archive_stream_session.dart';
import '../utils/focus_look.dart';
import 'glass_menu.dart';
import 'ink_layer.dart';

/// A source in [ArchiveSourcePanel]. [key] '' is All sources.
class ArchiveSourceEntry {
  const ArchiveSourceEntry(
      {required this.key,
      required this.name,
      required this.status,
      required this.count,
      required this.node,
      this.leftOut});
  final String key, name;
  final ArchiveSourceStatus status;
  final int count;
  final FocusNode node;

  /// The word for a source that sent only links this device leaves out.
  final String? leftOut;
}

/// How many of the streams listed are 4K, 1080p, 720p or something else.
class ArchiveStreamCounts {
  ArchiveStreamCounts(Iterable<String?> resolutions) {
    for (final r in resolutions) {
      total++;
      switch (r) {
        case '4K':
          uhd++;
        case '1080p':
          fhd++;
        case '720p':
          hd++;
      }
    }
  }
  int total = 0, uhd = 0, fhd = 0, hd = 0;
  int get other => total - uhd - fhd - hd;
}

/// Right of the Media Hub's stream list on a wide screen: the sources with
/// how many streams each has, and how many of each quality there are, both
/// counted as the answers come in (a user's design, owner 2026-12-23).
class ArchiveSourcePanel extends StatelessWidget {
  const ArchiveSourcePanel(
      {super.key,
      required this.entries,
      required this.selected,
      required this.counts,
      required this.onPick});
  final List<ArchiveSourceEntry> entries;
  final String selected;
  final ArchiveStreamCounts counts;
  final ValueChanged<String> onPick;

  /// Lower than this (a phone held sideways) the counts are one line, so
  /// the sources keep their room.
  static const double _lowUnder = 290;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    final lines = [
      ('4K', counts.uhd),
      ('1080p', counts.fhd),
      if (counts.hd > 0) ('720p', counts.hd),
      (tr('Other'), counts.other),
    ];
    Widget heading(String text) => Padding(
        padding: const EdgeInsets.fromLTRB(10, 0, 10, 4),
        child: Text(text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
                fontSize: 13, fontWeight: FontWeight.w700, color: accent)));
    Widget line(String label, int n, {bool strong = false}) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
        child: Row(children: [
          Expanded(
              child: Text(label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: 14,
                      color: strong ? Colors.white : Colors.white60))),
          Text('$n',
              style:
                  const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
        ]));
    return DecoratedBox(
        decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.045),
            borderRadius: BorderRadius.circular(12)),
        child: Padding(
            padding: const EdgeInsets.fromLTRB(6, 10, 6, 10),
            child: LayoutBuilder(
                builder: (context, box) => Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          heading(tr('Sources')),
                          // Not a lazy list: Left / Right / Up / Down focus
                          // a row by its node, which must be built.
                          Expanded(
                              child: SingleChildScrollView(
                                  child: Column(children: [
                            for (final e in entries)
                              _SourceRow(
                                  key: ValueKey('archive-source-${e.key}'),
                                  entry: e,
                                  selected: selected == e.key,
                                  onTap: () => onPick(e.key)),
                          ]))),
                          const Divider(height: 14, color: Colors.white12),
                          heading(tr('Stream breakdown')),
                          if (box.maxHeight < _lowUnder)
                            Padding(
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 10),
                                child: Text(
                                    [
                                      for (final (label, n) in lines)
                                        if (n > 0) '$label $n',
                                    ].join('  ·  '),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 13)))
                          else ...[
                            line(tr('Total found'), counts.total, strong: true),
                            for (final (label, n) in lines) line(label, n),
                          ],
                        ]))));
  }
}

/// A source's name and how many streams it has, "…" while it is asked, or
/// why it has none (OK asks it again).
class _SourceRow extends StatefulWidget {
  const _SourceRow(
      {super.key,
      required this.entry,
      required this.selected,
      required this.onTap});
  final ArchiveSourceEntry entry;
  final bool selected;
  final VoidCallback onTap;
  @override
  State<_SourceRow> createState() => _SourceRowState();
}

class _SourceRowState extends State<_SourceRow> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final entry = widget.entry;
    final accent = Theme.of(context).colorScheme.primary;
    final lit = widget.selected || _focused;
    final color = lit ? FocusLook.focusedText(context, accent) : null;
    final note = switch (entry.status) {
      ArchiveSourceStatus.empty => entry.leftOut ?? tr('No streams'),
      ArchiveSourceStatus.failed => tr('Retry'),
      _ => null,
    };
    return Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: InkLayer(
            child: InkWell(
                focusNode: entry.node,
                borderRadius: BorderRadius.circular(8),
                focusColor: Colors.transparent,
                onTap: widget.onTap,
                onFocusChange: (f) {
                  setState(() => _focused = f);
                  if (!f) return;
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (mounted && _focused) {
                      Scrollable.ensureVisible(context, alignment: 0.5);
                    }
                  });
                },
                child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                    decoration: GlassMenuSurface.rowDecoration(context,
                        focused: _focused,
                        selected: widget.selected,
                        radius: 8,
                        quiet: true),
                    child: Row(children: [
                      Expanded(
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                            Text(entry.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    fontSize: 14.5,
                                    fontWeight: lit ? FontWeight.w700 : null,
                                    color: color)),
                            if (note != null)
                              Text(note,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                      fontSize: 12, color: Colors.white60)),
                          ])),
                      const SizedBox(width: 8),
                      if (note != null)
                        Icon(Icons.refresh, size: 18, color: color)
                      else
                        Text(
                            entry.status == ArchiveSourceStatus.loading
                                ? '…'
                                : '${entry.count}',
                            style: TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w700,
                                color: color)),
                    ])))));
  }
}
