// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../l10n/l10n.dart';
import '../models/archive_models.dart';
import '../services/app_preferences.dart';
import '../services/archive_ready_watch.dart';
import '../services/archive_service.dart';
import '../services/archive_stream_session.dart';
import '../services/device_memory_service.dart';
import '../services/hub_search.dart';
import '../utils/desktop_platform.dart';
import '../utils/hub_title_order.dart';
import '../utils/poster_look.dart';
import '../utils/reveal_on_screen.dart';
import '../utils/title_search.dart';
import '../utils/tv_theme.dart';
import '../utils/typing_pause.dart';
import '../widgets/desktop_row_scroller.dart';
import '../widgets/glass_filter_chip.dart';
import '../widgets/glass_menu.dart';
import '../widgets/hold_to_activate.dart';
import '../widgets/poster_card.dart';
import '../widgets/row_side_clip.dart';
import '../widgets/title_hold_menu.dart';
import '../widgets/tv_dialog_option.dart';
import '../widgets/tv_text_field_gate.dart';
import 'archive_catalog_screen.dart';
import 'archive_detail_screen.dart';
import 'archive_playback.dart';

/// The Media Hub's search, a page of its own: the text field on top, what it
/// found under it in two rows, Movies and TV Shows, each with Expand catalog
/// ([ArchiveCatalogScreen.search]). Every look of the Media Hub opens it
/// from its Search (owner, 2026-12-27: "just have the text field as it was
/// with vesper keyboard opening then the results for both movies and tv
/// shows appear under in their rows with expand catalog option").
///
/// A TV opens VesperTV's keyboard at once, whatever keyboard is set: it
/// covers the page's lower half only, so the first row fills in while the
/// remote types. The keyboard closed = the first title (nothing typed: the
/// recent searches).
///
/// The remote: Up from a row's titles (or Left from its first) = its Expand
/// catalog, Up again = the row above, then the field; Right from the field =
/// Sources. Back leaves the page.
class HubSearchScreen extends StatefulWidget {
  const HubSearchScreen({super.key, this.initialQuery, this.other = false});

  /// Searched on opening, with the remote on its first title.
  final String? initialQuery;

  /// The Media Hub was on Other: search those sources alone.
  final bool other;

  @override
  State<HubSearchScreen> createState() => _HubSearchScreenState();
}

/// Movies or TV Shows: its own scroll, its place, its Expand catalog.
class _Row {
  _Row(this.type);

  final ArchiveType type;
  final box = GlobalKey();
  final expand = FocusNode(debugLabel: 'hub-search-expand');
  final scroll = ScrollController();

  /// The title the remote is on, or was.
  int index = 0;

  String get label =>
      type == ArchiveType.series ? tr('TV Shows') : tr('Movies');

  void dispose() {
    expand.dispose();
    scroll.dispose();
  }
}

class _HubSearchScreenState extends State<HubSearchScreen> {
  late final ArchiveService _hub = context.read<ArchiveService>();
  late final HubSearch _search = HubSearch(_hub, other: widget.other)
    ..addListener(_onSearch);
  late final _controller =
      TextEditingController(text: widget.initialQuery?.trim() ?? '')
        ..addListener(_onText);
  late String _heard = _controller.text;

  final bool _tv = DeviceTypeService.television;

  /// Results come while typing: the remote's way between two letters holds
  /// them back ([TypingWait]), a phone types fast.
  late final _wait = TypingWait(
      keyboardWait: const Duration(milliseconds: 700),
      textWait:
          _tv ? TypingWait.defaultTextWait : const Duration(milliseconds: 450));

  final _field = FocusNode(debugLabel: 'hub-search-field');
  final _sourceNode = FocusNode(debugLabel: 'hub-search-sources');

  /// Has the remote while a picked recent search loads: its button is gone
  /// with the empty field.
  final _holder =
      FocusNode(debugLabel: 'hub-search-holder', skipTraversal: true);
  final List<FocusNode> _recentNodes = [];

  final _rows = [_Row(ArchiveType.movie), _Row(ArchiveType.series)];

  /// One per title, so the frame stays on its title when a row grows.
  final Map<String, FocusNode> _cards = {};
  final _scroll = ScrollController();

  late List<String> _recent = _hub.recentSearches;

  bool _inRows = false;

  /// A row's Expand catalog is open over this page.
  bool _expanded = false;

  /// The keyboard closed, a recent search: on to the first title once there
  /// is one.
  bool _goToTitles = false;
  String _shown = '';

  /// The TV shows answered first: the movies' row comes above them, so the
  /// remote waits this long for it.
  static const _moviesWait = Duration(seconds: 1);
  Timer? _moviesLate;
  bool _moviesWaited = false;

  /// The row the remote is in, and how many there were.
  _Row? _onRow;
  int _rowCount = 0;

  /// The page's side margin; a row's cards run to the screen's edges.
  static const _side = 20.0;

  /// Room above the cards for the focused one's zoom.
  static const _zoomRoom = 6.0;

  @override
  void initState() {
    super.initState();
    for (final c in [_scroll, for (final r in _rows) r.scroll]) {
      c.addListener(_onPlace);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_controller.text.isNotEmpty) {
        if (_tv) _holder.requestFocus();
        _searchNow(go: true);
      } else if (_tv) {
        _field.requestFocus();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _field.hasFocus) TvTextFieldGate.startEditing(_field);
        });
        WidgetsBinding.instance.ensureVisualUpdate();
      }
    });
  }

  @override
  void dispose() {
    _wait.cancel();
    _moviesLate?.cancel();
    _search.dispose();
    _controller.dispose();
    _scroll.dispose();
    for (final r in _rows) {
      r.dispose();
    }
    for (final n in [
      _field,
      _sourceNode,
      ..._recentNodes,
      ..._cards.values,
      _holder,
    ]) {
      n.dispose();
    }
    super.dispose();
  }

  // ---- typing ---------------------------------------------------------------

  void _onText() {
    final text = _controller.text;
    if (text == _heard) return;
    _heard = text;
    _goToTitles = false;
    _wait.cancel();
    // One letter matches nearly everything.
    final long = TitleSearch(text).compact.runes.length;
    if (long >= TypingPause.defaultMinLetters) {
      _wait.schedule(_searchNow);
    } else if (long == 0) {
      unawaited(_search.search(''));
    }
    setState(() {});
  }

  void _searchNow({bool go = false}) {
    _wait.cancel();
    _moviesLate?.cancel();
    _moviesLate = null;
    _moviesWaited = false;
    _goToTitles = go && (_tv || isDesktopTarget);
    unawaited(_search.search(_controller.text));
    // Already there: the same words again.
    if (go && !_search.searching) _onSearch();
  }

  /// The TV's keyboard closed with the remote still on the field.
  void _onTypingEnded() {
    if (_goToTitles) return;
    if (!_empty) {
      _searchNow(go: true);
    } else if (_built(_recentNodes.firstOrNull)) {
      _recentNodes.first.requestFocus();
    }
  }

  void _onSearch() {
    if (!mounted) return;
    if (!_search.stale && _shown != _search.query) {
      _shown = _search.query;
      _toStart();
    }
    setState(() {});
    // A row came above (or left) the one the remote is in.
    final count = _shownRows.length;
    if (count != _rowCount && _inRows && _onRow != null) _reveal(_onRow!);
    _rowCount = count;
    if (!_goToTitles || _search.stale) return;
    if (_inRows || _sourceNode.hasFocus) {
      // The remote went on by itself meanwhile.
      _goToTitles = false;
    } else if (_search.hits.isNotEmpty) {
      if (_search.of(ArchiveType.movie).isEmpty &&
          _search.asking(ArchiveType.movie) &&
          !_moviesWaited) {
        _moviesLate ??= Timer(_moviesWait, () {
          _moviesWaited = true;
          _onSearch();
        });
        return;
      }
      _goToTitles = false;
      _focusFirstRow();
    } else if (!_search.searching) {
      _goToTitles = false;
      if (_holder.hasPrimaryFocus) _field.requestFocus();
    }
  }

  void _toStart() {
    for (final r in _rows) {
      r.index = 0;
    }
    for (final c in [_scroll, for (final r in _rows) r.scroll]) {
      if (c.hasClients) c.jumpTo(0);
    }
  }

  void _useRecent(String query) {
    _holder.requestFocus();
    _controller.value = TextEditingValue(
        text: query, selection: TextSelection.collapsed(offset: query.length));
    unawaited(_hub.rememberSearch(query));
    _recent = _hub.recentSearches;
    _searchNow(go: true);
  }

  void _remember() {
    unawaited(_hub.rememberSearch(_search.query));
    _recent = _hub.recentSearches;
  }

  // ---- the rows -------------------------------------------------------------

  bool get _empty => TitleSearch(_controller.text).isEmpty;

  /// Movies first; a row without titles isn't there.
  List<_Row> get _shownRows => [
        if (!_empty)
          for (final r in _rows)
            if (_search.of(r.type).isNotEmpty) r,
      ];

  bool get _hasSources => !_empty && _search.sources.length > 1;

  static bool _built(FocusNode? node) => node?.context?.mounted ?? false;

  void _open(HubSearchHit hit) {
    _remember();
    if (hit.meta.type == ArchiveType.series) {
      unawaited(openArchiveSeries(context, hit.source, hit.meta));
      return;
    }
    Navigator.of(context).push(MaterialPageRoute(
        builder: (_) =>
            ArchiveDetailScreen(source: hit.source, preview: hit.meta)));
  }

  /// The whole row as a grid with Sort and Filter, as Expand catalog on a
  /// Media Hub row.
  Future<void> _expand(_Row row) async {
    _remember();
    _expanded = true;
    _onPlace();
    await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => ArchiveCatalogScreen.search(
            search: _search,
            type: row.type,
            title: '${row.label}   ·   ${_search.query}')));
    if (!mounted) return;
    _expanded = false;
    // Back to the button that opened it, not wherever focus is restored.
    if (_built(row.expand)) row.expand.requestFocus();
    _onPlace();
  }

  /// Titles the frame or a finger is among keep their places.
  void _onPlace() => _search.keepOrder = _expanded ||
      _inRows ||
      [_scroll, for (final r in _rows) r.scroll]
          .any((c) => c.hasClients && c.offset > 0);

  FocusNode _card(HubSearchHit hit) => _cards.putIfAbsent(
      hit.key, () => FocusNode(debugLabel: 'hub-search-title'));

  bool get _wideCards => context.read<AppPreferences?>()?.wideCards ?? false;
  double get _slot =>
      (_wideCards ? PosterCard.wideStyleWidth : PosterCard.width) +
      PosterCard.gap;

  void _focusFirstRow() {
    if (_shownRows.firstOrNull case final row?) _focusCard(row, row.index);
  }

  void _focusCard(_Row row, int index) {
    final hits = _search.of(row.type);
    if (hits.isEmpty) return;
    final i = row.index = index.clamp(0, hits.length - 1);
    if (row.scroll.hasClients) {
      // The least that shows it with some of its neighbour.
      final p = row.scroll.position;
      final at = i * _slot;
      final to = math
          .min(
              math.max(
                  p.pixels, at + _slot * 1.5 + 2 * _side - p.viewportDimension),
              at - (p.viewportDimension > 3 * _slot ? _slot * .5 : 0))
          .clamp(0.0, p.maxScrollExtent)
          .toDouble();
      if (to != p.pixels) row.scroll.jumpTo(to);
    }
    bool go(int i) {
      final node = i < hits.length ? _cards[hits[i].key] : null;
      if (!_built(node)) return false;
      node!.requestFocus();
      _reveal(row);
      return true;
    }

    if (go(i)) return;
    // Built only: a request on another node would land minutes later.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && row.index == i && !go(i)) go(0);
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  /// The row with its heading, under the field.
  void _reveal(_Row row) {
    _onRow = row;
    if (row.box.currentContext case final box?) {
      revealOnScreenSoon(box, margin: 4);
    }
  }

  void _focusExpand(_Row row) {
    row.expand.requestFocus();
    _reveal(row);
  }

  void _focusAbove(_Row row) {
    final rows = _shownRows;
    final i = rows.indexOf(row);
    if (i > 0) {
      _focusCard(rows[i - 1], rows[i - 1].index);
    } else {
      _field.requestFocus();
    }
  }

  KeyEventResult _onCardKey(_Row row, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final press = event is KeyDownEvent;
    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowLeft:
        if (row.index > 0) {
          _focusCard(row, row.index - 1);
        } else if (press) {
          _focusExpand(row);
        }
      case LogicalKeyboardKey.arrowRight:
        if (row.index < _search.of(row.type).length - 1) {
          _focusCard(row, row.index + 1);
        }
      case LogicalKeyboardKey.arrowUp:
        if (press) _focusExpand(row);
      case LogicalKeyboardKey.arrowDown:
        final rows = _shownRows;
        final i = rows.indexOf(row);
        if (press && i < rows.length - 1) {
          _focusCard(rows[i + 1], rows[i + 1].index);
        }
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  KeyEventResult _onExpandKey(_Row row, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final press = event is KeyDownEvent;
    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowDown:
        if (press) _focusCard(row, row.index);
      case LogicalKeyboardKey.arrowUp:
        if (press) _focusAbove(row);
      case LogicalKeyboardKey.arrowLeft || LogicalKeyboardKey.arrowRight:
        break;
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  KeyEventResult _onSourceKey(KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowLeft || LogicalKeyboardKey.arrowUp:
        _field.requestFocus();
      case LogicalKeyboardKey.arrowDown:
        _focusFirstRow();
      case LogicalKeyboardKey.arrowRight:
        break;
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  Future<void> _pickSource() async {
    String word(ArchiveSourceStatus s) => switch (s) {
          ArchiveSourceStatus.loading => tr('Loading'),
          ArchiveSourceStatus.ready => tr('Results'),
          ArchiveSourceStatus.empty => tr('No results'),
          ArchiveSourceStatus.failed => tr('Unavailable'),
        };
    final picked = await showGlassMenu<String>(
      context: context,
      builder: (dialogContext) => SwallowHeldActivate(
        child: ListenableBuilder(
          listenable: _search,
          builder: (_, __) => GlassMenuDialog(
            title: Text(tr('Search sources')),
            maxWidth: 460,
            children: [
              TvDialogOption(
                autofocus: _search.source == null,
                onPressed: () => Navigator.of(dialogContext).pop(''),
                child: GlassMenuChoice(
                    label: tr('All sources'), on: _search.source == null),
              ),
              for (final s in _search.sources)
                TvDialogOption(
                  autofocus: _search.source == s.key,
                  onPressed: () => Navigator.of(dialogContext).pop(s.key),
                  child: GlassMenuChoice(
                      label: '${s.name}  ·  ${word(s.status)}',
                      on: _search.source == s.key),
                ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || picked == null) return;
    _toStart();
    _search.source = picked.isEmpty ? null : picked;
  }

  // ---- what it draws --------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    context.watch<AppPreferences?>();
    final wide = MediaQuery.sizeOf(context).width >= 700;
    PosterLook.followText(context);
    return withTvThemeIfNeeded(
      context,
      (context) => Scaffold(
        backgroundColor: Colors.black,
        body: SafeArea(
          minimum: EdgeInsets.only(top: wide ? 14 : 6),
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(_tv ? _side : 6, 0, 0, 8),
                child: Row(children: [
                  if (!_tv)
                    ExcludeFocus(
                      child: IconButton(
                        tooltip: tr('Back'),
                        icon: const Icon(Icons.arrow_back),
                        onPressed: () => Navigator.maybePop(context),
                      ),
                    ),
                  Expanded(child: _textField(context)),
                  if (wide && _hasSources) ...[
                    const SizedBox(width: 10),
                    _sourcesChip(),
                  ],
                  SizedBox(width: wide ? _side : 12),
                ]),
              ),
              if (!wide && _hasSources)
                Padding(
                  padding: const EdgeInsets.fromLTRB(_side, 0, _side, 4),
                  child: Align(
                      alignment: Alignment.centerLeft, child: _sourcesChip()),
                ),
              Expanded(
                child: Focus(
                  focusNode: _holder,
                  child: _empty ? _recents(context) : _results(context),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _textField(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    OutlineInputBorder border(Color color, double width) => OutlineInputBorder(
        borderRadius: BorderRadius.circular(28),
        borderSide: BorderSide(color: color, width: width));
    void down() {
      if (!_empty) {
        _focusFirstRow();
      } else if (_built(_recentNodes.firstOrNull)) {
        _recentNodes.first.requestFocus();
      }
    }

    return CallbackShortcuts(
      bindings: {
        const TvNavigationActivator(LogicalKeyboardKey.arrowDown): down,
        if (_tv)
          const TvNavigationActivator(LogicalKeyboardKey.arrowRight): () {
            if (_built(_sourceNode)) _sourceNode.requestFocus();
          },
      },
      child: TvTextFieldGate(
        focusNode: _field,
        preferOwnKeyboard: true,
        onTypingEnded: _onTypingEnded,
        builder: (context, readOnly) => TextField(
          controller: _controller,
          focusNode: _field,
          readOnly: readOnly,
          autofocus: !_tv && (widget.initialQuery ?? '').trim().isEmpty,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            isDense: true,
            hintText: tr('Search'),
            hintMaxLines: 1,
            hintStyle: const TextStyle(color: Colors.white54),
            prefixIcon: const Icon(Icons.search),
            suffixIcon: _suffix(),
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            filled: true,
            fillColor: Colors.white.withValues(alpha: 0.06),
            border: border(Colors.white24, 1),
            enabledBorder: border(Colors.white24, 1),
            focusedBorder: border(scheme.primary, 2),
          ),
          onSubmitted: (_) => _searchNow(go: true),
        ),
      ),
    );
  }

  Widget? _suffix() {
    final busy = !_empty && _search.searching;
    final clear = !_tv && _controller.text.isNotEmpty;
    if (!busy && !clear) return null;
    return Row(mainAxisSize: MainAxisSize.min, children: [
      if (busy)
        Padding(
          padding: EdgeInsets.only(right: clear ? 0 : 16),
          child: SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(
                strokeWidth: 2, semanticsLabel: tr('Searching…')),
          ),
        ),
      if (clear)
        IconButton(
          tooltip: tr('Clear search'),
          icon: const Icon(Icons.close, size: 20),
          onPressed: () {
            _controller.clear();
            _field.requestFocus();
          },
        ),
    ]);
  }

  Widget _sourcesChip() {
    final source =
        _search.sources.where((s) => s.key == _search.source).firstOrNull?.name;
    return GlassFilterChip(
      focusNode: _sourceNode,
      icon: Icons.filter_list,
      label: source ?? tr('Sources'),
      maxLabelWidth: 170,
      selected: source != null,
      onSelect: _pickSource,
      onKey: _onSourceKey,
    );
  }

  Widget _recents(BuildContext context) {
    if (_recent.isEmpty) return const SizedBox.expand();
    final entries = <(IconData, String, VoidCallback)>[
      for (final q in _recent) (Icons.history, q, () => _useRecent(q)),
      (
        Icons.delete_outline,
        tr('Clear recent searches'),
        () {
          unawaited(_hub.forgetRecentSearches());
          _field.requestFocus();
          setState(() => _recent = const []);
        }
      ),
    ];
    while (_recentNodes.length < entries.length) {
      _recentNodes.add(FocusNode(debugLabel: 'hub-search-recent'));
    }
    KeyEventResult onKey(int i, KeyEvent event) {
      if (event is KeyUpEvent) return KeyEventResult.ignored;
      int? to;
      switch (event.logicalKey) {
        case LogicalKeyboardKey.arrowUp:
          _field.requestFocus();
        case LogicalKeyboardKey.arrowLeft:
          to = i - 1;
        case LogicalKeyboardKey.arrowRight:
          to = i + 1;
        case LogicalKeyboardKey.arrowDown:
          break;
        default:
          return KeyEventResult.ignored;
      }
      if (to != null && to >= 0 && to < entries.length) {
        final node = _recentNodes[to]..requestFocus();
        if (_built(node)) {
          Scrollable.ensureVisible(node.context!, alignment: 0.5);
        }
      }
      return KeyEventResult.handled;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(_side + 2, 8, _side, 8),
          child: Text(tr('Recent searches'),
              style: const TextStyle(fontSize: 13, color: Colors.white54)),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: _side),
          child: Row(children: [
            for (final (i, (icon, label, onTap)) in entries.indexed)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: GlassFilterChip(
                  focusNode: _recentNodes[i],
                  icon: icon,
                  label: label,
                  maxLabelWidth: 240,
                  selected: false,
                  onSelect: onTap,
                  onKey: (e) => onKey(i, e),
                ),
              ),
          ]),
        ),
      ],
    );
  }

  Widget _results(BuildContext context) {
    final rows = _shownRows;
    if (rows.isEmpty) {
      return _shown.isEmpty || _search.searching
          ? const SizedBox.expand()
          : Align(alignment: const Alignment(0, -0.6), child: _nothing());
    }
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: (has) {
        _inRows = has;
        _onPlace();
      },
      child: SingleChildScrollView(
        controller: _scroll,
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding:
            EdgeInsets.only(bottom: 16 + MediaQuery.paddingOf(context).bottom),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [for (final r in rows) _row(context, r)],
        ),
      ),
    );
  }

  Widget _row(BuildContext context, _Row row) {
    final hits = _search.of(row.type);
    final wide = _wideCards;
    final byKey = {for (final (i, h) in hits.indexed) h.key: i};
    Widget cards = ListView.builder(
      controller: row.scroll,
      scrollDirection: Axis.horizontal,
      // The focused card's zoom draws past the row's top and bottom.
      clipBehavior: Clip.none,
      padding: const EdgeInsets.fromLTRB(_side, _zoomRoom, _side, 0),
      itemExtent: _slot,
      itemCount: hits.length,
      findChildIndexCallback: (key) => byKey[(key as ValueKey<String>).value],
      itemBuilder: (context, i) => _title(row, hits[i], i, wide),
    );
    if (isDesktopTarget) {
      cards = DesktopRowScroller(
        controller: row.scroll,
        arrowTop: _zoomRoom,
        arrowHeight:
            wide ? PosterCard.wideStylePosterHeight : PosterCard.posterHeight,
        child: cards,
      );
    }
    return Column(
      key: row.box,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(_side + 2, 4, _side, 2),
          child: Row(children: [
            Flexible(
              child: Text(row.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context)
                      .textTheme
                      .titleMedium
                      ?.copyWith(fontWeight: FontWeight.bold)),
            ),
            const SizedBox(width: 8),
            Text('${hits.length}',
                style: const TextStyle(color: Colors.white54)),
            const SizedBox(width: 14),
            GlassFilterChip(
              focusNode: row.expand,
              icon: Icons.grid_view_rounded,
              label: tr('Expand catalog'),
              maxLabelWidth: 180,
              selected: false,
              onSelect: () => _expand(row),
              onKey: (e) => _onExpandKey(row, e),
            ),
          ]),
        ),
        SizedBox(
          height: _zoomRoom +
              (wide ? PosterCard.wideStyleHeight : PosterCard.height) +
              PosterCard.sourceHeight * (wide ? PosterCard.wideStyleScale : 1) +
              10,
          child: Focus(
            canRequestFocus: false,
            skipTraversal: true,
            onKeyEvent: (_, e) => _onCardKey(row, e),
            child: RowSideClip(child: cards),
          ),
        ),
      ],
    );
  }

  Widget _title(_Row row, HubSearchHit hit, int i, bool wide) {
    final meta = hit.meta;
    return ValueListenableBuilder<Set<String>>(
      key: ValueKey(hit.key),
      valueListenable: ArchiveReadyWatch.instance.tags,
      builder: (context, ready, _) => PosterCard(
        focusNode: _card(hit),
        title: meta.name,
        imageUrl: meta.posterUrl,
        ready: ready.contains(meta.id),
        fetching: ArchiveReadyWatch.instance.fetching.value.contains(meta.id),
        tag: meta.releaseTag?.label,
        tagStrong: meta.releaseTag == HubReleaseTag.isNew,
        // The year, and a media server's own copy.
        sourceLabel: [
          // A show still running says "2024–".
          if (meta.year?.replaceFirst(RegExp(r'\s*[–-]\s*$'), '')
              case final year? when year.isNotEmpty)
            year,
          if (hit.source.server != null) hit.sourceName,
        ].join(' · '),
        scrollText: true,
        cardWidth: wide ? PosterCard.wideStyleWidth : PosterCard.width,
        cardPosterHeight:
            wide ? PosterCard.wideStylePosterHeight : PosterCard.posterHeight,
        wideStyle: wide,
        backdropUrl: meta.backgroundUrl,
        artKey: 'hub:${meta.type.wire}:${meta.id}',
        isFavorite: _hub.isFavorite(hit.source, meta),
        onTap: () => _open(hit),
        onToggleFavorite: () => holdHubTitleMenu(context, hit.source, meta),
        onFocusGained: () => row.index = i,
      ),
    );
  }

  Widget _nothing() {
    final failed = [
      for (final s in _search.sources)
        if (s.status == ArchiveSourceStatus.failed) s.name,
    ];
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Text(tr('No results for "{query}"', {'query': _search.query}),
            textAlign: TextAlign.center, style: const TextStyle(fontSize: 16)),
        if (failed.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text('${tr('Unavailable')}: ${failed.join(', ')}',
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 13, color: Colors.white60)),
          ),
      ]),
    );
  }
}
