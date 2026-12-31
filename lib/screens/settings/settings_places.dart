// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../l10n/l10n.dart';
import '../../services/held_key_swallow.dart';
import '../../utils/reveal_on_screen.dart';
import '../../widgets/glass_menu.dart';
import '../../widgets/ink_layer.dart';
import '../../widgets/tv_menu_tile.dart';
import '../walkthrough/steps/look_steps.dart' show PictureChoice;
import 'settings_catalog.dart';
import 'settings_menu_screen.dart';

/// Where the remote is in a category of places ([SettingsPlace]): the
/// pictures ([path] empty), a place, or a page opened from one of its rows.
class SettingsPlacesNav extends ChangeNotifier {
  final List<String> _path = [];
  List<String> get path => _path;

  /// What the page now shown was left for: the remote goes back to it.
  String? _cameFrom;

  /// The page shown puts the remote on its first control.
  VoidCallback? _entry;

  /// Right / OK from the categories; false = no places on screen.
  bool enter() {
    _entry?.call();
    return _entry != null;
  }

  void open(String place) {
    swallowHeldOk();
    _path.add(place);
    _cameFrom = null;
    notifyListeners();
  }

  /// One step back; false = already at the pictures.
  bool back() {
    if (_path.isEmpty) return false;
    _cameFrom = _path.removeLast();
    notifyListeners();
    return true;
  }

  /// Another category was chosen, or this one again.
  void reset() {
    if (_path.isEmpty) return;
    _path.clear();
    _cameFrom = null;
    notifyListeners();
  }
}

/// An OK let go late repeats on some remotes (420 ms on the Homatics): the
/// rest of the press that opened a page must not press its first row too.
void swallowHeldOk() {
  for (final key in const [
    LogicalKeyboardKey.select,
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.numpadEnter,
    LogicalKeyboardKey.gameButtonA,
  ]) {
    HeldKeySwallow.restOfPress(key);
  }
}

/// A category of places shows them as pictures, unless a test wants its rows
/// in one list ([debugFoldSettingsSections]).
bool settingsShowPlaces(SettingsCategory category) =>
    // ignore: invalid_use_of_visible_for_testing_member
    category.places.isNotEmpty && debugFoldSettingsSections;

/// The folded section open in each place, kept while the app runs.
final _openMore = <String, String>{};

/// Tests: every place back to its folded sections (`resetSettingsFolds`).
void resetSettingsPlaces() => _openMore.clear();

/// The Settings menu's right side for a category of places: its pictures, or
/// the page opened from them, with the category's name before the page's.
class SettingsPlacesPane extends StatelessWidget {
  const SettingsPlacesPane({
    super.key,
    required this.category,
    required this.nav,
    required this.refresh,
    required this.help,
    required this.hasRemote,
  });

  final SettingsCategory category;
  final SettingsPlacesNav nav;
  final VoidCallback refresh;
  final ValueNotifier<String?> help;

  /// The remote (or a keyboard) is in this pane: the page that opens takes
  /// it. A touch or a click leaves nothing highlighted.
  final bool Function() hasRemote;

  @override
  Widget build(BuildContext context) {
    final place = nav.path.isEmpty
        ? null
        : category.places.where((p) => p.id == nav.path.last).firstOrNull;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (place == null) ...[
          SettingsPaneHeader(
              category: category,
              description: tr('What would you like to change?')),
          Expanded(
            child: SettingsPlaceTiles(
              key: ValueKey('${category.id}-places'),
              places: category.places,
              help: help,
              nav: nav,
              takeFocus: nav._cameFrom != null && hasRemote(),
              onOpen: nav.open,
            ),
          ),
        ] else ...[
          SettingsPlaceHeader(
              category: category, place: place, onBack: nav.back),
          Expanded(
            child: SettingsPlacePage(
              key: ValueKey('${category.id}-${nav.path.join('/')}'),
              place: place,
              refresh: refresh,
              help: help,
              nav: nav,
              takeFocus: hasRemote(),
              onOpen: nav.open,
            ),
          ),
        ],
        SettingsHelpStrip(help: help),
      ],
    );
  }
}

/// A place's name after its category's, what it is for, and at the right a
/// picture that follows its switches.
class SettingsPlaceHeader extends StatelessWidget {
  const SettingsPlaceHeader(
      {super.key, required this.category, required this.place, this.onBack});

  final SettingsCategory category;
  final SettingsPlace place;

  /// The arrow for a click or a tap; a remote uses Back or Left. null = the
  /// screen has one.
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final compact = CompactMenus.of(context);
    final icon = Icon(onBack == null ? place.icon : Icons.arrow_back,
        size: compact ? 24 : 28, color: scheme.primary);
    return Padding(
      padding: EdgeInsets.fromLTRB(20, compact ? 10 : 12, 20, compact ? 4 : 8),
      child: Row(
        children: [
          if (onBack == null)
            icon
          else
            ExcludeFocus(
              child: InkResponse(
                  onTap: onBack,
                  child: Tooltip(message: tr('Back'), child: icon)),
            ),
          SizedBox(width: compact ? 12 : 16),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text.rich(
                  TextSpan(children: [
                    if (onBack != null)
                      TextSpan(
                          text: '${category.title} › ',
                          style: const TextStyle(
                              color: Colors.white54,
                              fontWeight: FontWeight.w500)),
                    TextSpan(text: place.title),
                  ]),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: compact ? 18 : 21, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 2),
                Text(place.description,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        color: Colors.white70, fontSize: compact ? 12.5 : 14)),
              ],
            ),
          ),
          if (place.pictureInside && place.picture != null) ...[
            const SizedBox(width: 12),
            SizedBox(
              width: 132,
              child: AspectRatio(
                  aspectRatio: 16 / 9,
                  child: RepaintBoundary(child: place.picture!())),
            ),
          ],
        ],
      ),
    );
  }
}

/// The places as pictures: three across, two on a phone.
class SettingsPlaceTiles extends StatefulWidget {
  const SettingsPlaceTiles({
    super.key,
    required this.places,
    required this.onOpen,
    this.help,
    this.nav,
    this.takeFocus = false,
  });

  final List<SettingsPlace> places;
  final ValueChanged<String> onOpen;
  final ValueNotifier<String?>? help;
  final SettingsPlacesNav? nav;
  final bool takeFocus;

  @override
  State<SettingsPlaceTiles> createState() => _SettingsPlaceTilesState();
}

class _SettingsPlaceTilesState extends State<SettingsPlaceTiles> {
  final _grid = _GridNodes('settings-place');

  @override
  void initState() {
    super.initState();
    widget.nav?._entry = _enter;
    if (widget.takeFocus) _afterFrame(this, _enter);
  }

  @override
  void dispose() {
    if (widget.nav?._entry == _enter) widget.nav?._entry = null;
    _grid.dispose();
    super.dispose();
  }

  List<SettingsPlace> get _places => [
        for (final p in widget.places)
          if (!p.nested) p
      ];

  void _enter() {
    final from = _places.indexWhere((p) => p.id == widget.nav?._cameFrom);
    widget.nav?._cameFrom = null;
    _grid.focus(math.max(from, 0));
  }

  @override
  Widget build(BuildContext context) {
    final places = _places;
    return LayoutBuilder(builder: (context, box) {
      const gap = 10.0;
      final columns = box.maxWidth < 560 ? 2 : 3;
      final rows = (places.length / columns).ceil();
      // Every place in view on a TV without scrolling, whatever its size.
      final byHeight = box.maxHeight.isFinite
          ? ((box.maxHeight - 16 - gap * (rows - 1)) / rows - 60) * 16 / 9 + 16
          : double.infinity;
      final byWidth = (box.maxWidth - 24 - gap * (columns - 1)) / columns;
      final width =
          columns == 2 ? byWidth : math.min(byWidth, math.max(byHeight, 150.0));
      return SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
        child: _grid.keys(
          count: places.length,
          columns: columns,
          child: Wrap(
            spacing: gap,
            runSpacing: gap,
            children: [
              for (final (i, p) in places.indexed)
                SizedBox(
                  width: width,
                  child: _PlaceTile(
                    key: ValueKey('place-${p.id}'),
                    place: p,
                    focusNode: _grid[i],
                    onFocus: () => widget.help?.value = p.description,
                    onTap: () => widget.onOpen(p.id),
                  ),
                ),
            ],
          ),
        ),
      );
    });
  }
}

class _PlaceTile extends StatefulWidget {
  const _PlaceTile({
    super.key,
    required this.place,
    required this.focusNode,
    required this.onFocus,
    required this.onTap,
  });

  final SettingsPlace place;
  final FocusNode focusNode;
  final VoidCallback onFocus;
  final VoidCallback onTap;

  @override
  State<_PlaceTile> createState() => _PlaceTileState();
}

class _PlaceTileState extends State<_PlaceTile> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final p = widget.place;
    return Semantics(
      button: true,
      child: DecoratedBox(
        decoration: GlassMenuSurface.rowDecoration(context,
            focused: _focused, radius: 14),
        child: InkLayer(
          child: InkWell(
            focusNode: widget.focusNode,
            focusColor: Colors.transparent,
            hoverColor: Colors.white.withValues(alpha: 0.05),
            borderRadius: BorderRadius.circular(14),
            onTap: widget.onTap,
            onFocusChange: (f) {
              setState(() => _focused = f);
              if (!f) return;
              widget.onFocus();
              revealOnScreenSoon(context, whileFocused: widget.focusNode);
            },
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 8, 7),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  AspectRatio(
                      aspectRatio: 16 / 9,
                      child: RepaintBoundary(
                          child: p.picture?.call() ?? const SizedBox())),
                  const SizedBox(height: 6),
                  Text(p.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 14.5, fontWeight: FontWeight.w700)),
                  Text(p.summary,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style:
                          const TextStyle(fontSize: 12, color: Colors.white60)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// One place's rows; what is changed less often is folded under them.
class SettingsPlacePage extends StatefulWidget {
  const SettingsPlacePage({
    super.key,
    required this.place,
    required this.refresh,
    required this.onOpen,
    this.help,
    this.nav,
    this.takeFocus = false,
  });

  final SettingsPlace place;
  final VoidCallback refresh;
  final ValueChanged<String> onOpen;
  final ValueNotifier<String?>? help;
  final SettingsPlacesNav? nav;
  final bool takeFocus;

  @override
  State<SettingsPlacePage> createState() => _SettingsPlacePageState();
}

class _SettingsPlacePageState extends State<SettingsPlacePage> {
  final _first = FocusNode(debugLabel: 'settings-place-entry');
  final _gallery = _GridNodes('settings-gallery');

  /// The rows opening a page of their own, by that page's id.
  final _openers = <String, FocusNode>{};

  @override
  void initState() {
    super.initState();
    widget.nav?._entry = _enter;
    if (widget.takeFocus) _afterFrame(this, _enter);
  }

  @override
  void dispose() {
    if (widget.nav?._entry == _enter) widget.nav?._entry = null;
    _first.dispose();
    _gallery.dispose();
    for (final n in _openers.values) {
      n.dispose();
    }
    super.dispose();
  }

  /// Back from a row's page: that row. Else the first one, on a gallery the
  /// picture in use.
  void _enter() {
    final from = _openers[widget.nav?._cameFrom];
    widget.nav?._cameFrom = null;
    if (from != null) {
      from.requestFocus();
      return;
    }
    final first = widget.place.main.firstOrNull;
    if (first is SettingsChoice && first.picture != null) {
      _gallery.focus(math.max(
          first.options.indexWhere((o) => o.value == first.selected), 0));
    } else {
      _first.requestFocus();
    }
  }

  Widget _row(SettingsItem item, {bool first = false}) {
    if (item is SettingsChoice && item.picture != null) {
      return _Gallery(
          key: ValueKey('setting-${item.id}'),
          item: item,
          nodes: _gallery,
          help: widget.help,
          refresh: widget.refresh);
    }
    if (item is SettingsChoice && item.dots != null) {
      return SettingsDotsRow(
          key: ValueKey('setting-${item.id}'),
          item: item,
          focusNode: first ? _first : null,
          help: widget.help,
          refresh: widget.refresh);
    }
    return SettingsItemTile(
      key: ValueKey('setting-${item.id}'),
      item: item,
      refresh: widget.refresh,
      help: widget.help,
      focusNode: first
          ? _first
          : item is SettingsGoto
              ? _openers.putIfAbsent(item.place,
                  () => FocusNode(debugLabel: 'settings-goto-${item.place}'))
              : null,
      onOpen: widget.onOpen,
    );
  }

  @override
  Widget build(BuildContext context) {
    final place = widget.place;
    final open = _openMore[place.id];
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, item) in place.main.indexed) _row(item, first: i == 0),
          for (final more in place.more)
            // One row alone needs no fold.
            if (more.items.length == 1)
              _row(more.items.single)
            else if (more.items.isNotEmpty) ...[
              SettingsFoldHeader(
                key: ValueKey('fold-${place.id}-${more.title}'),
                title: more.title!,
                items: more.items,
                open: open == more.title,
                help: widget.help,
                onTap: () {
                  open == more.title
                      ? _openMore.remove(place.id)
                      : _openMore[place.id] = more.title!;
                  widget.refresh();
                },
              ),
              if (open == more.title)
                for (final item in more.items) _row(item),
            ],
        ],
      ),
    );
  }
}

/// A choice shown as pictures ([SettingsChoice.picture]): the themes. OK
/// picks one, and the whole app wears it at once.
class _Gallery extends StatelessWidget {
  const _Gallery({
    super.key,
    required this.item,
    required this.nodes,
    required this.refresh,
    this.help,
  });

  final SettingsChoice item;
  final _GridNodes nodes;
  final VoidCallback refresh;
  final ValueNotifier<String?>? help;

  @override
  Widget build(BuildContext context) {
    final selected =
        item.options.where((o) => o.value == item.selected).firstOrNull;
    return LayoutBuilder(builder: (context, box) {
      const gap = 8.0;
      // Two lines of them, not a third for the last one.
      final columns = box.maxWidth < 560
          ? 2
          : item.options.length > 6
              ? 4
              : 3;
      final width = math.min(
          (box.maxWidth - 8 - gap * (columns - 1)) / columns,
          // A big window: the rows under it stay in view.
          300.0);
      return Padding(
        padding: const EdgeInsets.fromLTRB(4, 2, 4, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            nodes.keys(
              count: item.options.length,
              columns: columns,
              child: Wrap(
                spacing: gap,
                runSpacing: gap,
                children: [
                  for (final (i, o) in item.options.indexed)
                    SizedBox(
                      width: width,
                      child: Builder(
                        builder: (tile) => PictureChoice(
                          key: ValueKey('look-${o.value}'),
                          steady: true,
                          autofocus: false,
                          focusNode: nodes[i],
                          label: o.label,
                          selected: o.value == item.selected,
                          picture:
                              RepaintBoundary(child: item.picture!(o.value)),
                          onFocusChange: (f) {
                            if (!f) return;
                            help?.value = o.subtitle ?? item.help;
                            revealOnScreenSoon(tile, whileFocused: nodes[i]);
                          },
                          onTap: () {
                            if (o.value != item.selected) item.onPick(o.value);
                            refresh();
                          },
                        ),
                      ),
                    ),
                ],
              ),
            ),
            // A touch screen has no help line under the page.
            if (help == null && selected?.subtitle != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
                child: Text(selected!.subtitle!,
                    style:
                        const TextStyle(color: Colors.white70, fontSize: 13)),
              ),
          ],
        ),
      );
    });
  }
}

/// A choice shown as colours ([SettingsChoice.dots]) in its own row: one
/// stop for the remote, Left / Right go along the colours and OK picks the
/// one that is ringed. Left on the first goes back, as on any row.
class SettingsDotsRow extends StatefulWidget {
  const SettingsDotsRow({
    super.key,
    required this.item,
    required this.refresh,
    this.focusNode,
    this.help,
  });

  final SettingsChoice item;
  final VoidCallback refresh;
  final FocusNode? focusNode;
  final ValueNotifier<String?>? help;

  @override
  State<SettingsDotsRow> createState() => _SettingsDotsRowState();
}

class _SettingsDotsRowState extends State<SettingsDotsRow> {
  bool _focused = false;
  late int _at = _selected;

  int get _selected => math.max(
      widget.item.options.indexWhere((o) => o.value == widget.item.selected),
      0);

  @override
  void didUpdateWidget(SettingsDotsRow old) {
    super.didUpdateWidget(old);
    if (old.item.selected != widget.item.selected ||
        _at >= widget.item.options.length) {
      _at = _selected;
    }
  }

  void _pick(int i) {
    final option = widget.item.options[i];
    setState(() => _at = i);
    if (option.value != widget.item.selected) widget.item.onPick(option.value);
    widget.refresh();
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final by = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowLeft => -1,
      LogicalKeyboardKey.arrowRight => 1,
      _ => 0,
    };
    if (by == 0 || _at + by < 0) return KeyEventResult.ignored;
    if (_at + by < widget.item.options.length) setState(() => _at += by);
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final scheme = Theme.of(context).colorScheme;
    final compact = CompactMenus.of(context);
    Widget dots(double size) => Wrap(children: [
          for (final (i, o) in item.options.indexed)
            _Dot(
              key: ValueKey('dot-${item.id}-${o.value}'),
              label: o.label,
              colors: item.dots![o.value] ?? const [Colors.grey],
              size: size,
              selected: o.value == item.selected,
              ringed: _focused && i == _at,
              onTap: () => _pick(i),
            ),
        ]);
    final words = Row(children: [
      Icon(item.icon,
          size: compact ? 20 : 24,
          color: _focused ? scheme.tertiary : Colors.white70),
      // The other rows' titles start here too.
      SizedBox(width: compact ? 20 : 24),
      Flexible(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(item.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: compact ? 15 : 16,
                    color: _focused ? scheme.primary : Colors.white)),
            Text(item.options[_focused ? _at : _selected].label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 12.5,
                    color: Colors.white.withValues(alpha: 0.6))),
          ],
        ),
      ),
    ]);
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: _onKey,
      child: Padding(
        padding: EdgeInsets.symmetric(vertical: compact ? 1 : 2),
        child: DecoratedBox(
          decoration: GlassMenuSurface.rowDecoration(context,
              focused: _focused, radius: 10, quiet: true),
          child: InkLayer(
            child: InkWell(
              focusNode: widget.focusNode,
              focusColor: Colors.transparent,
              hoverColor: Colors.transparent,
              borderRadius: BorderRadius.circular(10),
              // The remote's OK; a tap on a colour is the colour's own.
              onTap: () => _pick(_at),
              onFocusChange: (f) {
                setState(() {
                  _focused = f;
                  if (f) _at = _selected;
                });
                if (!f) return;
                widget.help?.value = item.help;
                revealOnScreenSoon(context);
              },
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                    compact ? 12 : 16, 8, compact ? 12 : 16, 8),
                child: LayoutBuilder(builder: (context, box) {
                  final count = item.options.length;
                  final size = compact ? 24.0 : 30.0;
                  if (box.maxWidth - count * (size + _Dot.gap) > 170) {
                    return Row(children: [Expanded(child: words), dots(size)]);
                  }
                  // A phone: under the name, all on one line when they can.
                  final fit = box.maxWidth / count - _Dot.gap;
                  return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        words,
                        const SizedBox(height: 4),
                        dots(fit < 24 ? size : math.min(fit, size)),
                      ]);
                }),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Dot extends StatelessWidget {
  const _Dot({
    super.key,
    required this.label,
    required this.colors,
    required this.size,
    required this.selected,
    required this.ringed,
    required this.onTap,
  });

  /// Between two colours; half of it on each side takes the tap too.
  static const gap = 7.0;

  final String label;
  final List<Color> colors;
  final double size;
  final bool selected, ringed;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        label: label,
        button: true,
        selected: selected,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Container(
            width: size,
            height: size,
            margin:
                const EdgeInsets.symmetric(horizontal: gap / 2, vertical: 4),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: colors.length == 1 ? colors.single : null,
              gradient: colors.length == 1
                  ? null
                  : LinearGradient(
                      colors: colors,
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight),
              border: Border.all(
                  color: ringed
                      ? Colors.white
                      : selected
                          ? Colors.white70
                          : Colors.white24,
                  width: ringed ? 3 : 1),
            ),
            child: selected
                ? Icon(Icons.check,
                    size: size * 0.6,
                    color: Color.lerp(colors.first, colors.last, 0.5)!
                                .computeLuminance() >
                            0.35
                        ? Colors.black87
                        : Colors.white)
                : null,
          ),
        ),
      );
}

/// A phone's page of the pictures, or of one place ([place]), each opened
/// over the last.
class SettingsPlacesBody extends StatelessWidget {
  const SettingsPlacesBody({
    super.key,
    required this.category,
    required this.refresh,
    this.place,
  });

  final SettingsCategory category;
  final VoidCallback refresh;
  final SettingsPlace? place;

  Future<void> _open(BuildContext context, String id) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) =>
            SettingsCategoryScreen(categoryId: category.id, placeId: id)));
    refresh();
  }

  @override
  Widget build(BuildContext context) {
    final place = this.place;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (place == null) ...[
          // The title is in the bar above.
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
            child: Text(tr('What would you like to change?'),
                style: const TextStyle(color: Colors.white70, fontSize: 15)),
          ),
          Expanded(
            child: SettingsPlaceTiles(
                places: category.places, onOpen: (id) => _open(context, id)),
          ),
        ] else ...[
          SettingsPlaceHeader(category: category, place: place),
          Expanded(
            child: SettingsPlacePage(
                place: place,
                refresh: refresh,
                onOpen: (id) => _open(context, id)),
          ),
        ],
      ],
    );
  }
}

/// The focus nodes of tiles in rows, and the arrows between them. Default
/// traversal is unreliable across tiles (CLAUDE.md §10); at the grid's edges
/// Left, Up and Down go on to the page (back, and the rows around it).
class _GridNodes {
  _GridNodes(this._label);

  final String _label;
  final List<FocusNode> _nodes = [];

  FocusNode operator [](int i) {
    while (_nodes.length <= i) {
      _nodes.add(FocusNode(debugLabel: '$_label-${_nodes.length}'));
    }
    return _nodes[i];
  }

  void focus(int i) => this[i].requestFocus();

  Widget keys(
          {required int count, required int columns, required Widget child}) =>
      Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: (_, event) => _onKey(event, count, columns),
        child: child,
      );

  KeyEventResult _onKey(KeyEvent event, int count, int columns) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final at = _nodes.indexWhere((n) => n.hasPrimaryFocus);
    if (at < 0) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowLeft && at % columns > 0) {
      focus(at - 1);
    } else if (key == LogicalKeyboardKey.arrowRight) {
      // The end of a row stays.
      if (at % columns < columns - 1 && at + 1 < count) focus(at + 1);
    } else if (key == LogicalKeyboardKey.arrowUp && at >= columns) {
      focus(at - columns);
    } else if (key == LogicalKeyboardKey.arrowDown &&
        at ~/ columns < (count - 1) ~/ columns) {
      focus(math.min(at + columns, count - 1));
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  void dispose() {
    for (final n in _nodes) {
      n.dispose();
    }
  }
}

void _afterFrame(State state, VoidCallback run) =>
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (state.mounted) run();
    });
