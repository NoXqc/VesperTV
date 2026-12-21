// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../services/streaming_logos.dart';
import '../services/watch_providers.dart' show ServiceLogo;
import '../utils/focus_look.dart';
import '../utils/group_icon.dart';
import 'glass_menu.dart';
import 'group_icon_view.dart';
import 'hold_to_activate.dart';
import 'ink_layer.dart';
import 'move_to_group_dialog.dart';
import 'tv_dialog_option.dart';

/// Hold OK on an own Movies / TV Shows group > Icon…: Automatic, a symbol, a
/// streaming service's logo or a picture link. Returns (icon: null) for
/// Automatic, (icon: value) for the rest, null when closed.
Future<({String? icon})?> pickGroupIcon(
    BuildContext context, String title, String? current) async {
  final logos = StreamingLogos.instance;
  if (logos != null) unawaited(logos.ensure());
  final picked = await showGlassMenu<String>(
    context: context,
    builder: (_) => _GroupIconPicker(title: title, current: current),
  );
  if (picked == null || !context.mounted) return null;
  if (picked == _automatic) return (icon: null);
  if (picked != _link) return (icon: picked);
  final link = await askGroupIconLink(
      context, current != null && current.startsWith('http') ? current : '');
  if (link == null || link.isEmpty || !context.mounted) return null;
  final icon = link.startsWith('http') ? GroupIcon.clean(link) : null;
  if (icon == null) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
        content: Text(tr("That isn't a picture link (https://…).")),
        duration: const Duration(seconds: 3)));
    return null;
  }
  return (icon: icon);
}

const _automatic = '__auto__';
const _link = '__link__';

class _GroupIconPicker extends StatefulWidget {
  const _GroupIconPicker({required this.title, required this.current});
  final String title;
  final String? current;

  @override
  State<_GroupIconPicker> createState() => _GroupIconPickerState();
}

class _GroupIconPickerState extends State<_GroupIconPicker> {
  /// The service whose logo has the focus (a logo alone can be a guess).
  final _name = ValueNotifier<String>('');

  /// The most used services: a country's whole list is over a hundred.
  static const _maxLogos = 60;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _pick(String icon) => Navigator.of(context).pop(icon);

  Widget _tile(String icon, Widget child, {String name = ''}) => _IconTile(
        selected: icon == widget.current,
        label: name,
        onTap: () => _pick(icon),
        onFocus: () => _name.value = name,
        child: child,
      );

  Widget _grid(List<Widget> tiles) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        child: Wrap(spacing: 6, runSpacing: 6, children: tiles),
      );

  @override
  Widget build(BuildContext context) {
    final logos = StreamingLogos.instance;
    return ListenableBuilder(
      listenable: logos ?? const AlwaysStoppedAnimation(0),
      builder: (context, _) {
        final services = logos?.all ?? const <ServiceLogo>[];
        return GlassMenuDialog(
          maxWidth: 520,
          title: Text(tr('Group icon'),
              maxLines: 1, overflow: TextOverflow.ellipsis),
          children: [
            TvDialogOption(
              autofocus: true,
              onPressed: () => _pick(_automatic),
              child: Row(children: [
                Expanded(child: Text(tr('Automatic'))),
                if (widget.current == null) const Icon(Icons.check, size: 18),
              ]),
            ),
            _grid([
              for (final e in GroupIcon.symbols.entries)
                _tile(GroupIcon.ofSymbol(e.key),
                    Icon(e.value, size: 26, color: Colors.white)),
            ]),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
              child: services.isEmpty
                  ? Text(
                      logos == null || !logos.hasKey
                          ? tr("Add your TMDB key in Settings to see the streaming services' logos.")
                          : logos.loading
                              ? tr('Loading…')
                              : tr("Couldn't load the streaming services' logos. Try again later."),
                      style:
                          const TextStyle(color: Colors.white70, fontSize: 13))
                  : ValueListenableBuilder(
                      valueListenable: _name,
                      builder: (_, name, __) => Text(
                          name.isEmpty ? tr('Streaming services') : name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              color: Colors.white70, fontSize: 13))),
            ),
            if (services.isNotEmpty)
              _grid([
                for (final l in services.take(_maxLogos))
                  _tile(
                      GroupIcon.ofLogo(l.path),
                      GroupPicture(
                          url: GroupIcon.logoUrl(l.path),
                          size: 36,
                          fallback: Text(l.name.characters.first)),
                      name: l.name),
              ]),
            TvDialogOption(
              onPressed: () => _pick(_link),
              child: Row(children: [
                Expanded(child: Text(tr('Picture link…'))),
                if (widget.current?.startsWith('http') ?? false)
                  const Icon(Icons.check, size: 18),
              ]),
            ),
            TvDialogOption(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(tr('Cancel')),
            ),
          ],
        );
      },
    );
  }
}

class _IconTile extends StatefulWidget {
  const _IconTile(
      {required this.selected,
      required this.label,
      required this.onTap,
      required this.onFocus,
      required this.child});
  final bool selected;
  final String label;
  final VoidCallback onTap;
  final VoidCallback onFocus;
  final Widget child;

  @override
  State<_IconTile> createState() => _IconTileState();
}

class _IconTileState extends State<_IconTile> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final outline =
        FocusLook.of(context) ? FocusLook.outline : scheme.primary;
    return SwallowHeldActivate(
      child: InkLayer(
        child: Semantics(
          button: true,
          selected: widget.selected,
          label: widget.label.isEmpty ? null : widget.label,
          child: InkWell(
            onTap: widget.onTap,
            borderRadius: BorderRadius.circular(10),
            focusColor: Colors.transparent,
            onFocusChange: (f) {
              setState(() => _focused = f);
              if (!f) return;
              widget.onFocus();
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted && _focused) {
                  Scrollable.ensureVisible(this.context, alignment: 0.5);
                }
              });
            },
            child: Container(
              width: 52,
              height: 52,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: _focused ? outline.withValues(alpha: 0.18) : null,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                    color: _focused
                        ? outline
                        : widget.selected
                            ? Colors.white54
                            : Colors.transparent,
                    width: 2),
              ),
              child: widget.child,
            ),
          ),
        ),
      ),
    );
  }
}
