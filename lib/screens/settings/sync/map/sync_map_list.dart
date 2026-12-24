// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/material.dart';

import '../../../../l10n/l10n.dart';
import '../../../../models/viewer_profile.dart';
import '../../../../services/sync_map.dart';
import 'constellation_view.dart';
import 'sync_map_view.dart';

/// The sync map where there is no room for a map (a phone, a small window):
/// a card per device, its profiles inside it, a profile's playlists under
/// it, joined by one line of light.
class SyncMapCards extends StatefulWidget {
  const SyncMapCards({super.key, required this.draft, required this.onRefused});

  final SyncMapDraft draft;
  final void Function(SyncMapRefusal why, SyncMapDevice device,
      {ViewerProfile? profile, SyncMapList? list}) onRefused;

  @override
  State<SyncMapCards> createState() => _SyncMapCardsState();
}

class _SyncMapCardsState extends State<SyncMapCards> {
  /// The open device's slot; '' = none.
  late String _open = widget.draft.data.devices.firstOrNull?.slot ?? '';
  String? _profile;

  @override
  Widget build(BuildContext context) {
    final data = widget.draft.data;
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
      children: [
        for (final d in data.devices)
          Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: _card(context, d)),
      ],
    );
  }

  Widget _card(BuildContext context, SyncMapDevice d) {
    final accent = Theme.of(context).colorScheme.primary;
    final draft = widget.draft, data = draft.data;
    final open = d.slot == _open;
    final shown = draft.profilesOn(d.slot);
    final name = syncMapDeviceName(d);
    return Material(
      color: open
          ? Color.alphaBlend(
              accent.withValues(alpha: 0.07), const Color(0xF0101012))
          : const Color(0xF0131316),
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(
              color: open ? accent : Colors.white12, width: open ? 1.5 : 1)),
      clipBehavior: Clip.antiAlias,
      child: Column(children: [
        Semantics(
          expanded: open,
          child: ListTile(
            key: ValueKey('map-device-${d.slot}'),
            leading: Icon(syncMapDeviceIcon(d), color: open ? accent : null),
            title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(
                [
                  if (d.you) tr('This device'),
                  if (!d.known)
                    tr('Not known yet')
                  else if (shown.length == data.profiles.length &&
                      shown.length > 1)
                    tr('All profiles')
                  else
                    shown.map((p) => p.displayName).join(', '),
                ].join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis),
            trailing: d.mother
                ? Tooltip(
                    message: tr('Mother ship'),
                    child: Icon(Icons.auto_awesome, size: 18, color: accent))
                : null,
            onTap: () => setState(() {
              _open = open ? '' : d.slot;
              _profile = null;
            }),
          ),
        ),
        if (open)
          for (final (i, p) in data.profiles.indexed)
            _profileRow(context, d, p,
                // The line goes on down while a connected profile follows.
                more: data.profiles
                    .skip(i + 1)
                    .any((q) => draft.isOn(d.slot, q.id))),
        if (open && d.ownLists && !d.you)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Text(
                tr('{device} keeps its own playlists.', {'device': name}),
                style: const TextStyle(fontSize: 12.5, color: Colors.white70)),
          ),
        if (open) const SizedBox(height: 6),
      ]),
    );
  }

  Widget _profileRow(BuildContext context, SyncMapDevice d, ViewerProfile p,
      {required bool more}) {
    final accent = Theme.of(context).colorScheme.primary;
    final draft = widget.draft;
    final on = draft.isOn(d.slot, p.id);
    final open = _profile == p.id;
    final n = draft.listsOf(p.id).length;
    void toggle() {
      final why = draft.toggleProfile(d.slot, p.id);
      if (why != null) widget.onRefused(why, d, profile: p);
    }

    return CustomPaint(
      painter: _Branch(accent, on: on, more: more),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(
          height: _Branch.row,
          child: Row(children: [
            const SizedBox(width: _Branch.width),
            Expanded(
              child: InkWell(
                key: ValueKey('map-profile-${d.slot}-${p.id}'),
                borderRadius: BorderRadius.circular(10),
                onTap: () => setState(() => _profile = open ? null : p.id),
                child: Row(children: [
                  SyncMapFace(profile: p, size: 30, dim: !on),
                  const SizedBox(width: 10),
                  Expanded(
                      child: Text(p.displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontWeight: FontWeight.w600,
                              color: on ? null : Colors.white60))),
                  Text(
                      n == 0
                          ? tr('No playlist')
                          : n == 1
                              ? tr('1 playlist')
                              : tr('{n} playlists', {'n': n}),
                      style:
                          const TextStyle(fontSize: 12, color: Colors.white70)),
                  Icon(open ? Icons.expand_less : Icons.expand_more,
                      size: 20, color: Colors.white54),
                ]),
              ),
            ),
            Checkbox(
                key: ValueKey('map-on-${d.slot}-${p.id}'),
                value: on,
                semanticLabel: p.displayName,
                onChanged: (_) => toggle()),
            const SizedBox(width: 4),
          ]),
        ),
        if (open)
          Padding(
            padding: const EdgeInsets.fromLTRB(_Branch.width + 40, 0, 12, 8),
            child: Wrap(spacing: 8, runSpacing: 8, children: [
              if (draft.data.lists.isEmpty) Text(tr('No playlist')),
              for (final l in draft.data.lists)
                _ListChip(
                    key: ValueKey('map-list-${p.id}-${l.id}'),
                    name: l.name,
                    on: draft.isUsed(p.id, l.id) &&
                        draft.data.listsKnown(d, p.id),
                    onTap: () {
                      final why = draft.toggleList(p.id, l.id, on: d.slot);
                      if (why != null) {
                        widget.onRefused(why, d, profile: p, list: l);
                      }
                    }),
            ]),
          ),
      ]),
    );
  }
}

/// A playlist of the profile above it; gold when the profile uses it.
class _ListChip extends StatelessWidget {
  const _ListChip(
      {super.key, required this.name, required this.on, required this.onTap});
  final String name;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return Semantics(
      checked: on,
      child: Material(
        color: on ? accent.withValues(alpha: 0.18) : Colors.transparent,
        shape: StadiumBorder(
            side: BorderSide(
                color: on ? accent : Colors.white30, width: on ? 1.4 : 1)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 14, 10),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(on ? Icons.check : Icons.add,
                  size: 17, color: on ? accent : Colors.white54),
              const SizedBox(width: 7),
              Flexible(
                child: Text(name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: 14,
                        color: on ? Colors.white : Colors.white60)),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// The line down the left of an open device, with a branch to each profile
/// that is on it.
class _Branch extends CustomPainter {
  const _Branch(this.color, {required this.on, required this.more});
  final Color color;
  final bool on, more;

  static const width = 44.0;
  static const row = 48.0;
  static const _x = 27.0;

  @override
  void paint(Canvas canvas, Size size) {
    if (!on && !more) return;
    final path = Path()
      ..moveTo(_x, 0)
      ..lineTo(_x, more ? size.height : row / 2 - 9);
    if (on) {
      path
        ..moveTo(_x, row / 2 - 9)
        ..quadraticBezierTo(_x, row / 2, _x + 9, row / 2)
        ..lineTo(width - 3, row / 2);
    }
    canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.8
          ..color = color);
  }

  @override
  bool shouldRepaint(_Branch old) =>
      old.color != color || old.on != on || old.more != more;
}
