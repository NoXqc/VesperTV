// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../l10n/l10n.dart';
import '../../models/cyberpunk_palette.dart' show vesperGold;
import '../../services/family_photos/family_album.dart';
import '../../services/family_photos/family_photo.dart';
import '../../utils/refined_finish.dart';
import '../../utils/desktop_platform.dart';
import '../../utils/eclipse_glow.dart';
import '../../utils/focus_look.dart';
import '../../utils/phone_layout.dart';
import '../../utils/tv_theme.dart';
import '../../widgets/hold_to_activate.dart';
import '../../widgets/settings_scaffold.dart';
import 'family_photo_view.dart';
import 'family_show.dart';
import 'family_ui.dart';

/// The album on this TV (Album.html): who sent what, newest first.
///
/// One focus node for the page and a cursor for what the remote is on
/// ([_At]): a lazy grid's tiles come and go, so none of them holds the focus
/// (CLAUDE.md §10), and a step redraws two tiles, not the page.
class FamilyAlbumScreen extends StatefulWidget {
  const FamilyAlbumScreen({
    super.key,
    this.album,
    this.onAdd,
    this.onSettings,
    this.kids = false,
  });

  /// The app's own when null.
  final FamilyAlbum? album;

  /// Opens Add pictures from phone. Null: no button.
  final VoidCallback? onAdd;

  /// Opens Settings > Family photos. Null: no button.
  final VoidCallback? onSettings;

  /// A Kids profile: look and send hearts, nothing else.
  final bool kids;

  @override
  State<FamilyAlbumScreen> createState() => _FamilyAlbumScreenState();
}

enum _Zone { top, filters, photos }

typedef _At = (_Zone zone, int index);

/// A filter: everyone's (null), the ones with a heart, or a person's.
class _Filter {
  const _Filter(this.id, this.label);
  final String? id;
  final String label;
  static const hearts = '\u0000hearts';
}

class _FamilyAlbumScreenState extends State<FamilyAlbumScreen> {
  late final FamilyAlbum _album = widget.album ?? FamilyAlbum.instance;
  final _node = FocusNode(debugLabel: 'family-album');
  final _scroll = ScrollController();
  final _filterScroll = ScrollController();
  final _filterKeys = <String?, GlobalKey>{};

  final _at = ValueNotifier<_At>((_Zone.photos, 0));

  String? _filter;
  List<_Filter> _filters = const [];
  List<FamilyPhoto> _photos = const [];

  /// The photo the remote is on, by id: a new one arriving on top of the
  /// album must not move it to another photo.
  String? _onPhoto;

  int _columns = 4;
  double _row = 1;

  bool get _settings => widget.onSettings != null && !widget.kids;
  bool get _add => widget.onAdd != null && !widget.kids;

  /// The buttons at the top, left to right.
  List<({String label, IconData? icon, VoidCallback press})> get _buttons => [
        if (_photos.isNotEmpty)
          (
            label: tr('Start the show'),
            icon: Icons.play_arrow_outlined,
            press: _startShow,
          ),
        if (_add)
          (
            label: tr('Add pictures from phone'),
            icon: Icons.add_photo_alternate_outlined,
            press: widget.onAdd!,
          ),
        if (_settings)
          (
            label: tr('Settings'),
            icon: null,
            press: widget.onSettings!,
          ),
      ];

  @override
  void initState() {
    super.initState();
    _read();
    _album.addListener(_changed);
    unawaited(_album.load());
    FocusManager.instance.addHighlightModeListener(_highlight);
  }

  @override
  void dispose() {
    FocusManager.instance.removeHighlightModeListener(_highlight);
    _album.removeListener(_changed);
    _node.dispose();
    _scroll.dispose();
    _filterScroll.dispose();
    _at.dispose();
    super.dispose();
  }

  void _highlight(FocusHighlightMode _) {
    if (mounted) setState(() {});
  }

  void _changed() {
    if (mounted) setState(_read);
  }

  /// A person by the newest name their phone gave: two phones of Anna's are
  /// one Anna, and a photo sent under an older name stays theirs.
  static String _person(String name) => name.trim().toLowerCase();

  void _read() {
    final all = _album.photos;
    final names = {for (final s in _album.senders) s.key: s.name};
    String personOf(FamilyPhoto p) =>
        _person(names[p.senderKey] ?? p.senderName);
    final people = <String, String>{};
    for (final p in all) {
      people.putIfAbsent(personOf(p), () => names[p.senderKey] ?? p.senderName);
    }
    _filters = [
      _Filter(null, tr('Everyone')),
      if (people.length > 1)
        for (final e in people.entries) _Filter(e.key, e.value),
      if (all.any((p) => p.heart)) _Filter(_Filter.hearts, tr('Hearts')),
    ];
    // The last heart taken back, or a person's last photo deleted.
    if (!_filters.any((f) => f.id == _filter)) _filter = null;
    _photos = [
      for (final p in all)
        if (_filter == null ||
            (_filter == _Filter.hearts ? p.heart : personOf(p) == _filter))
          p,
    ];
    _settle();
  }

  /// The cursor on something there is.
  void _settle() {
    var (zone, index) = _at.value;
    if (zone == _Zone.photos) {
      final same = _photos.indexWhere((p) => p.id == _onPhoto);
      if (same >= 0) index = same;
      if (_photos.isEmpty) {
        zone = _buttons.isNotEmpty ? _Zone.top : _Zone.photos;
        index = 0;
      }
    }
    if (zone == _Zone.filters && !_showFilters) zone = _Zone.photos;
    final last = switch (zone) {
          _Zone.top => _buttons.length,
          _Zone.filters => _filters.length,
          _Zone.photos => _photos.length,
        } -
        1;
    _go(zone, index.clamp(0, math.max(0, last)));
  }

  bool get _showFilters => _filters.length > 1;

  void _go(_Zone zone, int index) {
    if (zone == _Zone.photos) {
      _onPhoto = index < _photos.length ? _photos[index].id : null;
      _revealSoon();
    }
    _at.value = (zone, index);
    if (zone == _Zone.filters) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _revealFilter());
    }
  }

  /// Whole rows only: the list stands at a row, never between two. Nothing
  /// on a touch screen: the finger says where the list is.
  void _revealSoon({bool always = false}) =>
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && (always || familyLit(_node))) _reveal();
      });

  void _reveal() {
    final (zone, index) = _at.value;
    if (!_scroll.hasClients || zone != _Zone.photos) return;
    final position = _scroll.position;
    final row = index ~/ _columns;
    final shown = math.max(1, (position.viewportDimension / _row).floor());
    final first = (position.pixels / _row).round();
    final to = row < first
        ? row
        : row >= first + shown
            ? row - shown + 1
            : first;
    final pixels = (to * _row).clamp(0.0, position.maxScrollExtent);
    if ((pixels - position.pixels).abs() > 0.5) _scroll.jumpTo(pixels);
  }

  void _revealFilter() {
    final (zone, index) = _at.value;
    if (!mounted || zone != _Zone.filters || index >= _filters.length) return;
    final context = _filterKeys[_filters[index].id]?.currentContext;
    if (context == null || !context.mounted) return;
    unawaited(Scrollable.ensureVisible(context, alignment: 0.5));
  }

  // -------------------------------------------------------------- the remote

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final (zone, index) = _at.value;
    final key = event.logicalKey;
    if (isActivateKey(key)) {
      // Held: one press.
      if (event is KeyDownEvent) _press(zone, index);
      return KeyEventResult.handled;
    }
    final step = key == LogicalKeyboardKey.arrowLeft
        ? -1
        : key == LogicalKeyboardKey.arrowRight
            ? 1
            : 0;
    if (step != 0) {
      final count = switch (zone) {
        _Zone.top => _buttons.length,
        _Zone.filters => _filters.length,
        _Zone.photos => _photos.length,
      };
      final to = index + step;
      // A row of photos ends where it ends: never on to the next one.
      if (to >= 0 &&
          to < count &&
          (zone != _Zone.photos || to ~/ _columns == index ~/ _columns)) {
        _go(zone, to);
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      if (zone == _Zone.photos && index >= _columns) {
        _go(zone, index - _columns);
      } else if (zone == _Zone.photos && _showFilters) {
        _go(_Zone.filters, _filters.indexWhere((f) => f.id == _filter));
      } else if (zone != _Zone.top && _buttons.isNotEmpty) {
        _go(_Zone.top, 0);
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      switch (zone) {
        case _Zone.top when _showFilters:
          _go(_Zone.filters, _filters.indexWhere((f) => f.id == _filter));
        case _Zone.top || _Zone.filters:
          if (_photos.isNotEmpty) _go(_Zone.photos, _firstOnScreen());
        case _Zone.photos:
          // The last row may be shorter: its last photo then.
          final lastRow = (_photos.length - 1) ~/ _columns;
          if (index ~/ _columns < lastRow) {
            _go(zone, math.min(index + _columns, _photos.length - 1));
          }
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// Back in the grid: the photo it was left on when it is still on screen.
  int _firstOnScreen() {
    if (!_scroll.hasClients) return 0;
    final first = (_scroll.position.pixels / _row).round();
    final shown =
        math.max(1, (_scroll.position.viewportDimension / _row).floor());
    final was = _photos.indexWhere((p) => p.id == _onPhoto);
    if (was >= 0 &&
        was ~/ _columns >= first &&
        was ~/ _columns < first + shown) {
      return was;
    }
    return math.min(first * _columns, _photos.length - 1);
  }

  void _press(_Zone zone, int index) {
    switch (zone) {
      case _Zone.top:
        final buttons = _buttons;
        if (index < buttons.length) buttons[index].press();
      case _Zone.filters:
        _pick(index);
      case _Zone.photos:
        if (index < _photos.length) unawaited(_open(index));
    }
  }

  void _pick(int index) {
    setState(() {
      _filter = _filters[index].id;
      _onPhoto = null;
      _at.value = (_Zone.filters, index);
      _read();
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  void _startShow() => unawaited(FamilyShow.start(
        Navigator.of(context, rootNavigator: true),
        album: _album,
        photos: [for (final p in _photos) p.id],
      ));

  Future<void> _open(int index) async {
    _go(_Zone.photos, index);
    final last = await Navigator.of(context).push<String>(
      FamilyPhotoView.route(
        album: _album,
        ids: [for (final p in _photos) p.id],
        at: _photos[index].id,
        kids: widget.kids,
      ),
    );
    if (!mounted) return;
    _node.requestFocus();
    // The photo looked at last, not the one it began with.
    final i = _photos.indexWhere((p) => p.id == last);
    if (i >= 0) {
      _go(_Zone.photos, i);
      _revealSoon(always: true);
    }
  }

  // ------------------------------------------------------------------ drawing

  @override
  Widget build(BuildContext context) => withTvThemeIfNeeded(context, _page);

  Widget _page(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final narrow = PhoneLayout.narrow(size) || size.width < 680;
    final side = narrow ? 16.0 : 40.0;
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.6,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(fit: StackFit.expand, children: [
          const RepaintBoundary(child: SettingsBackdrop()),
          SafeArea(
            minimum: EdgeInsets.only(top: narrow ? 8 : 26),
            child: Focus(
              focusNode: _node,
              autofocus: true,
              // What the remote is on says so itself.
              includeSemantics: false,
              onKeyEvent: _onKey,
              onFocusChange: (_) => setState(() {}),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: EdgeInsets.symmetric(horizontal: side),
                    child: _top(context, narrow),
                  ),
                  if (_showFilters) ...[
                    SizedBox(height: narrow ? 12 : 18),
                    _filterRow(side),
                  ],
                  Expanded(
                    child: !_album.loaded
                        ? const SizedBox()
                        : _photos.isEmpty
                            ? _empty(context, side)
                            : _grid(side, narrow),
                  ),
                ],
              ),
            ),
          ),
        ]),
      ),
    );
  }

  Widget _top(BuildContext context, bool narrow) {
    final count = _photos.length;
    final title = Wrap(
      spacing: 14,
      crossAxisAlignment: WrapCrossAlignment.end,
      children: [
        Text(
          tr('Family photos'),
          style: TextStyle(
            fontSize: narrow ? 23 : 28,
            height: 1.25,
            fontWeight: FontWeight.w700,
            color: familyText,
          ),
        ),
        if (count > 0)
          Padding(
            padding: const EdgeInsets.only(bottom: 3),
            child: Text(
              trPlural(count, '{n} photo on this TV', '{n} photos on this TV'),
              style: const TextStyle(fontSize: 15, color: familyMuted),
            ),
          ),
      ],
    );
    final buttons = [
      for (final (i, b) in _buttons.indexed)
        _lit(
          (_Zone.top, i),
          (lit) => FamilyPill(
            label: b.label,
            icon: b.icon ?? (narrow ? Icons.settings_outlined : null),
            iconOnly: narrow && b.icon == null,
            lit: lit,
            onTap: b.press,
          ),
        ),
    ];
    final back = needsBackArrow || narrow
        ? Padding(
            padding: const EdgeInsets.only(right: 6),
            child: ExcludeFocus(
              child: IconButton(
                tooltip: tr('Back'),
                onPressed: () => Navigator.of(context).maybePop(),
                icon: const Icon(Icons.arrow_back, color: familyText),
              ),
            ),
          )
        : null;
    if (narrow || _squeezed(context, back != null)) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [if (back != null) back, Expanded(child: title)]),
        if (buttons.isNotEmpty) ...[
          const SizedBox(height: 10),
          Wrap(spacing: 10, runSpacing: 10, children: buttons),
        ],
      ]);
    }
    return Row(children: [
      if (back != null) back,
      Expanded(child: title),
      for (final b in buttons) ...[const SizedBox(width: 10), b],
    ]);
  }

  /// The title would have no line of its own beside the buttons (a long
  /// language, large text): they go under it.
  bool _squeezed(BuildContext context, bool back) {
    final scaler = MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.6);
    // What the page's texts are drawn in (here, above the Scaffold, the
    // default style is another one).
    final style = Theme.of(context).textTheme.bodyMedium!;
    double wide(String text, double size, FontWeight weight) {
      final painter = TextPainter(
        text: TextSpan(
            text: text,
            style: style.copyWith(fontSize: size, fontWeight: weight)),
        textDirection: Directionality.of(context),
        textScaler: scaler,
      )..layout();
      final width = painter.width;
      painter.dispose();
      return width;
    }

    var need = wide(tr('Family photos'), 28, FontWeight.w700) + (back ? 54 : 0);
    for (final b in _buttons) {
      // A FamilyPill: its ends, its rim, its icon, and the space before it.
      need += wide(b.label, 14, FontWeight.w600) +
          2 * 38 * 0.37 +
          4 +
          (b.icon == null ? 0 : 27) +
          10;
    }
    return need > MediaQuery.sizeOf(context).width - 2 * 40;
  }

  /// [build] again only when the remote comes to [at] or leaves it.
  Widget _lit(_At at, Widget Function(bool lit) build) =>
      _Lit(cursor: _at, at: at, on: familyLit(_node), builder: build);

  Widget _filterRow(double side) => SingleChildScrollView(
        controller: _filterScroll,
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.symmetric(horizontal: side),
        child: Row(children: [
          for (final (i, f) in _filters.indexed)
            Padding(
              key: _filterKeys.putIfAbsent(f.id, GlobalKey.new),
              padding:
                  EdgeInsets.only(right: i == _filters.length - 1 ? 0 : 10),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 260),
                child: _lit(
                  (_Zone.filters, i),
                  (lit) => FamilyPill(
                    label: f.label,
                    height: 36,
                    filter: true,
                    selected: f.id == _filter,
                    lit: lit,
                    onTap: () => _pick(i),
                  ),
                ),
              ),
            ),
        ]),
      );

  static const _gap = 18.0;

  /// The ring around a tile, and what a rim light throws past it.
  static const _around = 17.0;

  Widget _grid(double side, bool narrow) => LayoutBuilder(
        builder: (context, box) {
          final screen = MediaQuery.sizeOf(context);
          final width = box.maxWidth - 2 * side;
          // 206 px a photo as drawn; a computer's big window draws them larger.
          final want =
              (206 + _gap) * (screen.shortestSide / 540).clamp(1.0, 1.5);
          final columns = math.max(2, ((width + _gap + 1) / want).floor());
          final tile = (width - (columns - 1) * _gap) / columns;
          final label =
              8 + (MediaQuery.textScalerOf(context).scale(14) * 1.3).ceil();
          final room = box.maxHeight - 2 * _around;
          // As many whole rows as there is room for, then the photos as tall
          // as those rows let them be (a phone's photo is 4:3): no half row,
          // and no empty band where one would have been. A phone held upright
          // scrolls like any list.
          final free = narrow && screen.height > screen.width;
          final rows =
              math.max(1, (room / (tile * 0.62 + label + _gap)).floor());
          final picture = free
              ? tile * 0.75
              : math.max(
                  60.0, math.min(room / rows - label - _gap, tile * 0.75));
          final row = picture + label + _gap;
          if (columns != _columns || row != _row) {
            _columns = columns;
            _row = row;
            _revealSoon();
          }
          final count = (_photos.length / columns).ceil();
          final shown = free
              ? box.maxHeight
              : math.min(box.maxHeight, rows * row + _around);
          // The top of a row is always [_around] under the edge, so the row
          // above it ends out of sight, and the edge below is where the next
          // one would begin.
          const top = _around - _TileFrame.out;
          return Align(
            alignment: Alignment.topCenter,
            child: SizedBox(
              height: shown,
              child: ScrollConfiguration(
                behavior:
                    ScrollConfiguration.of(context).copyWith(scrollbars: false),
                child: ListView.builder(
                  controller: _scroll,
                  physics: free
                      ? null
                      : _WholeRows(_row, parent: const ClampingScrollPhysics()),
                  padding: EdgeInsets.fromLTRB(side - _TileFrame.out, top,
                      side - _TileFrame.out, (free ? 2 : 1) * _around - top),
                  itemExtent: _row,
                  itemCount: count,
                  itemBuilder: (context, r) => Align(
                    alignment: Alignment.topLeft,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (var i = r * columns;
                            i < math.min(_photos.length, (r + 1) * columns);
                            i++)
                          Padding(
                            padding: EdgeInsets.only(
                                right: i % columns == columns - 1
                                    ? 0
                                    : _gap - 2 * _TileFrame.out),
                            child: _lit(
                              (_Zone.photos, i),
                              (lit) => _Tile(
                                key: ValueKey(_photos[i].id),
                                album: _album,
                                photo: _photos[i],
                                width: tile,
                                height: picture,
                                lit: lit,
                                onTap: () => unawaited(_open(i)),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      );

  Widget _empty(BuildContext context, double side) {
    final accent = Theme.of(context).colorScheme.primary;
    const line = TextStyle(fontSize: 16, height: 1.4, color: familySoft);
    final steps = [
      tr('Open VesperTV on a phone and choose Family photos.'),
      tr('Pick a photo and this TV. It lands here and is saved nowhere else.'),
    ];
    return Center(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(side, 12, side, 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.photo_library_outlined, size: 44, color: accent),
              const SizedBox(height: 14),
              Text(tr('No photos yet'),
                  style: const TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.w700,
                      color: familyText)),
              const SizedBox(height: 14),
              for (final (i, s) in steps.indexed)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 28,
                        child: Text('${i + 1}',
                            style: line.copyWith(
                                fontWeight: FontWeight.w700, color: accent)),
                      ),
                      Expanded(child: Text(s, style: line)),
                    ],
                  ),
                ),
              if (_settings)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    tr('Family in another home? Settings here lets their phone in with a code.'),
                    style: line.copyWith(fontSize: 14.5, color: familyMuted),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Rebuilds [builder] only when the cursor comes to [at] or leaves it.
class _Lit extends StatefulWidget {
  const _Lit(
      {required this.cursor,
      required this.at,
      required this.on,
      required this.builder});
  final ValueNotifier<_At> cursor;
  final _At at;

  /// The page has the focus and shows it.
  final bool on;
  final Widget Function(bool lit) builder;

  @override
  State<_Lit> createState() => _LitState();
}

class _LitState extends State<_Lit> {
  late bool _here = widget.cursor.value == widget.at;

  @override
  void initState() {
    super.initState();
    widget.cursor.addListener(_moved);
  }

  @override
  void didUpdateWidget(_Lit old) {
    super.didUpdateWidget(old);
    _here = widget.cursor.value == widget.at;
  }

  @override
  void dispose() {
    widget.cursor.removeListener(_moved);
    super.dispose();
  }

  void _moved() {
    final here = widget.cursor.value == widget.at;
    if (here != _here && mounted) setState(() => _here = here);
  }

  @override
  Widget build(BuildContext context) => widget.builder(widget.on && _here);
}

/// A photo's ring: [out] px past the photo on every side, whether it is lit
/// or not, so nothing moves with the remote.
class _TileFrame {
  static const out = 6.0;
}

class _Tile extends StatelessWidget {
  const _Tile({
    super.key,
    required this.album,
    required this.photo,
    required this.width,
    required this.height,
    required this.lit,
    required this.onTap,
  });

  final FamilyAlbum album;
  final FamilyPhoto photo;
  final double width, height;
  final bool lit;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final quiet = FocusLook.of(context);
    const out = _TileFrame.out;
    final frame = BorderRadius.circular(12 + out);
    final box = BoxDecoration(
      borderRadius: frame,
      border: Border.all(
        width: quiet ? FocusLook.outlineWidth : 3,
        color: !lit
            ? Colors.transparent
            : quiet
                ? FocusLook.outline
                : scheme.primary,
      ),
    );
    final day = familyDay(familyWhen(photo));
    final px = (width * MediaQuery.devicePixelRatioOf(context)).round();
    return Semantics(
      button: true,
      image: true,
      focusable: true,
      focused: lit,
      label: [
        '${photo.senderName} · $day',
        if (photo.words.isNotEmpty) photo.words,
        if (photo.fresh) tr('NEW'),
      ].join(', '),
      excludeSemantics: true,
      onTap: onTap,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: SizedBox(
            width: width + 2 * out,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: width + 2 * out,
                  height: height + 2 * out,
                  decoration: quiet
                      ? box
                      : EclipseGlow.over(context, box,
                          focused: lit, artwork: true, ringWidth: 3),
                  child: Padding(
                    // The border is part of [out].
                    padding: EdgeInsets.all(
                        out - box.border!.dimensions.horizontal / 2),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: Stack(fit: StackFit.expand, children: [
                        const ColoredBox(color: familyBox),
                        Image(
                          image: ResizeImage(
                            FileImage(album.file(photo)),
                            width: px,
                            policy: ResizeImagePolicy.fit,
                            height: px * 2,
                          ),
                          fit: BoxFit.cover,
                          // Faces are above the middle of a tall photo.
                          alignment: photo.height > photo.width
                              ? const Alignment(0, -0.4)
                              : Alignment.center,
                          gaplessPlayback: true,
                          excludeFromSemantics: true,
                          errorBuilder: (_, __, ___) => const Icon(
                              Icons.image_not_supported_outlined,
                              color: familyMuted),
                        ),
                        if (photo.fresh)
                          Positioned(left: 8, top: 8, child: _tag(tr('NEW'))),
                        if (photo.heart)
                          Positioned(
                            right: 8,
                            top: 8,
                            child: Icon(Icons.favorite,
                                size: 18,
                                color: vesperGold,
                                shadows: GlassBlur.shadows(const [
                                  Shadow(color: Colors.black, blurRadius: 3)
                                ])),
                          ),
                      ]),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(out, 8 - out, out, 0),
                  // A long name gives way to the day.
                  child: DefaultTextStyle.merge(
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 14, height: 1.3, color: familyMuted),
                    child: Row(children: [
                      Flexible(
                        child: Text(photo.senderName,
                            style: const TextStyle(
                                color: familyText,
                                fontWeight: FontWeight.w500)),
                      ),
                      ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: width * 0.8),
                        child: Text(' · $day'),
                      ),
                    ]),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _tag(String text) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
        decoration: BoxDecoration(
            color: vesperGold, borderRadius: BorderRadius.circular(10)),
        child: Text(text,
            style: const TextStyle(
                fontSize: 12,
                height: 1.2,
                fontWeight: FontWeight.w700,
                color: Color(0xFF1D1203))),
      );
}

/// A finger or a mouse wheel leaves the list at a row too.
class _WholeRows extends ScrollPhysics {
  const _WholeRows(this.row, {super.parent});
  final double row;

  @override
  _WholeRows applyTo(ScrollPhysics? ancestor) =>
      _WholeRows(row, parent: buildParent(ancestor));

  @override
  Simulation? createBallisticSimulation(
      ScrollMetrics position, double velocity) {
    if (row <= 1 || position.outOfRange) {
      return super.createBallisticSimulation(position, velocity);
    }
    final free = super.createBallisticSimulation(position, velocity);
    final end = free == null ? position.pixels : free.x(double.infinity);
    final target = ((end.isFinite ? end : position.pixels) / row).round() * row;
    final to = target.clamp(position.minScrollExtent, position.maxScrollExtent);
    final tolerance = toleranceFor(position);
    if ((to - position.pixels).abs() < tolerance.distance) return null;
    return ScrollSpringSimulation(spring, position.pixels, to, velocity,
        tolerance: tolerance);
  }

  @override
  bool get allowImplicitScrolling => false;
}
