// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

/// A collection tile's page in the Media Hub's own look (the page was still
/// the old one, its second row cut in half: owner, 2026-12-21): Slices
/// (hub_slices.dart) or Full picture (hub_full.dart), the tile's name where
/// the Media Hub has its top bar. On Demand's Movies / TV Shows draw their
/// rows with it too (`OnDemandScreen`): their own bar, and what the cards say
/// from the playlists instead of the Media Hub's sources ([HubLookSource]).
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../l10n/l10n.dart';
import '../models/archive_models.dart';
import '../models/hub_collection.dart';
import '../services/app_preferences.dart';
import '../services/archive_service.dart';
import '../utils/desktop_platform.dart';
import '../utils/hub_title_order.dart';
import 'card_trailer.dart';
import 'desktop_row_scroller.dart';
import 'hd_network_image.dart';
import 'hub_full.dart';
import 'hub_slices.dart';
import 'trimmed_logo.dart';
import 'wide_card_art.dart';

/// What a card says besides its title.
class HubLookCard {
  const HubLookCard({
    this.progress,
    this.closedLabel,
    this.actionLabel,
    this.tag,
    this.tagStrong = false,
    this.favorite = false,
  });

  /// 0..1, Continue watching.
  final double? progress;

  /// Slices, closed: under the name. Null = the year.
  final String? closedLabel;

  /// What OK does, when that isn't just opening the title ("Resume").
  final String? actionLabel;
  final String? tag;
  final bool tagStrong, favorite;
}

/// Where a page's titles come from, when that isn't the Media Hub.
abstract class HubLookSource {
  HubLookCard cardOf(ArchiveRow row, int i);

  /// The title with what only its own page has (a backdrop, its story);
  /// asked while the remote rests on it. Null = nothing more.
  Future<ArchiveMeta?> details(ArchiveRow row, int i);
  Future<Uri?> trailer(BuildContext context, ArchiveRow row, int i,
      {required bool large});

  /// The remote is near [row]'s end: its next titles, if it has more. True
  /// when some came in.
  Future<bool> more(ArchiveRow row);
}

/// The page's own bar reaches the rows through it.
class HubLookRemote {
  _HubFolderLookState? _look;

  /// The remote is on a title.
  bool get inRows => _look?._held ?? false;

  /// Row [key] holds other titles now (another order): the remote goes to its
  /// first one.
  void toStart(String key) {
    final look = _look;
    if (look == null) return;
    look._last[key] = 0;
    final scroll = look._rowScrolls[key];
    if (scroll?.hasClients ?? false) scroll!.jumpTo(0);
    toRow(key);
  }

  /// The remote goes into the rows, where it was last.
  void enter() {
    final look = _look;
    if (look == null) return;
    look._used = true;
    look._focusRow(look._rowAt);
  }

  /// The rows are in another order: the page shows its first one again, the
  /// remote stays where it is.
  void showTop() {
    final look = _look;
    if (look == null || look.widget.rows.isEmpty) return;
    look
      .._used = false
      .._followed = null
      .._use(look.widget.rows.first);
    if (look._scroll.hasClients) look._scroll.jumpTo(0);
    look._enter();
  }

  /// To row [key]'s titles.
  void toRow(String key) {
    final look = _look;
    if (look == null) return;
    final r = look.widget.rows.indexWhere((row) => row.key == key);
    if (r < 0) return;
    look._used = true;
    look._focusRow(r);
  }
}

class HubFolderLook extends StatefulWidget {
  const HubFolderLook({
    super.key,
    this.folder,
    this.collection,
    required this.rows,
    required this.full,
    required this.nameOf,
    required this.onOpen,
    required this.onHold,
    required this.empty,
    this.top,
    this.onTop,
    this.mayTakeRemote,
    this.onRow,
    this.remote,
    this.source,
  }) : assert(folder != null || top != null);

  final HubFolder? folder;
  final String? collection;

  /// Instead of the tile's name; as tall ([HubBarFrame]).
  final Widget? top;

  /// Up from the first row.
  final VoidCallback? onTop;

  /// Whether rows that come in may take the remote (not while it is used on
  /// [top]).
  final bool Function()? mayTakeRemote;

  /// The remote came to this row.
  final ValueChanged<int>? onRow;
  final HubLookRemote? remote;
  final HubLookSource? source;
  final List<ArchiveRow> rows;

  /// Full picture, else Slices.
  final bool full;
  final String Function(ArchiveRow row) nameOf;
  final void Function(ArchiveRow row, int i) onOpen, onHold;

  /// Instead of the rows while there are none.
  final Widget empty;

  @override
  State<HubFolderLook> createState() => _HubFolderLookState();
}

class _HubFolderLookState extends State<HubFolderLook> {
  final _scroll = ScrollController();
  final _rowScrolls = <String, ScrollController>{};
  final _nodes = <String, Map<int, FocusNode>>{};

  /// The title the remote is on in each row, or was on last.
  final _last = <String, int>{};

  /// The row in use, and what redraws when that changes.
  String? _at;
  final _atTick = ValueNotifier<int>(0);

  /// One per row: its open slice or larger card changed.
  final _ticks = <String, ValueNotifier<int>>{};

  /// Slices: the open one (row, index, title), and its wide picture.
  (String, int, String)? _open;
  String? _openArt;
  WideCardArt? _art;
  Timer? _artTimer, _openTimer, _storyTimer;

  /// A mouse or finger picked this one: it shows at once.
  (String, int)? _clicked;

  /// Full picture: what fills the screen.
  final _show = HubFullShow();
  final _trailer = CardTrailerSlot();
  final _trailerOn = ValueNotifier<bool>(false);

  /// The remote was used: until then the page stands on its first row,
  /// whichever catalog came in first.
  bool _used = false;
  double _room = 0;

  static const _gap = 14.0;

  bool get _television =>
      context.read<AppPreferences?>()?.isTelevision ?? false;

  @override
  void initState() {
    super.initState();
    _trailer.current.addListener(_onTrailer);
    widget.remote?._look = this;
    _enter();
  }

  @override
  void didUpdateWidget(HubFolderLook old) {
    super.didUpdateWidget(old);
    if (old.remote != widget.remote) {
      if (old.remote?._look == this) old.remote?._look = null;
      widget.remote?._look = this;
    }
    _enter();
  }

  @override
  void dispose() {
    if (widget.remote?._look == this) widget.remote?._look = null;
    _artTimer?.cancel();
    _openTimer?.cancel();
    _storyTimer?.cancel();
    _art?.release();
    _show.dispose();
    _trailer.current.removeListener(_onTrailer);
    _trailer.dispose();
    _trailerOn.dispose();
    _atTick.dispose();
    for (final tick in _ticks.values) {
      tick.dispose();
    }
    _scroll.dispose();
    for (final c in _rowScrolls.values) {
      c.dispose();
    }
    for (final row in _nodes.values) {
      for (final node in row.values) {
        node.dispose();
      }
    }
    super.dispose();
  }

  // ---- What is where -------------------------------------------------------

  ValueNotifier<int> _tickOf(ArchiveRow row) =>
      _ticks.putIfAbsent(row.key, () => ValueNotifier(0));
  ScrollController _scrollOf(ArchiveRow row) =>
      _rowScrolls.putIfAbsent(row.key, ScrollController.new);
  FocusNode _node(ArchiveRow row, int i) => _nodes
      .putIfAbsent(row.key, () => {})
      .putIfAbsent(i, () => FocusNode(debugLabel: 'folder-card'));
  int _lastOf(ArchiveRow row) =>
      (_last[row.key] ?? 0).clamp(0, row.items.length - 1);

  int get _rowAt => math.max(0, widget.rows.indexWhere((r) => r.key == _at));

  HubSliceMetrics get _metrics => widget.full
      ? HubSliceMetrics.full(MediaQuery.sizeOf(context))
      : HubSliceMetrics.of(MediaQuery.sizeOf(context));
  double get _titleSize => widget.full ? 18 : 22;
  double get _header =>
      MediaQuery.textScalerOf(context).scale(_titleSize) * 1.2 + 14;
  double get _smallHeader =>
      MediaQuery.textScalerOf(context).scale(18) * 1.2 + 10;

  /// The rows the remote is not on: the next one fills what is left under the
  /// tall one, whole, down to a TV's safe edge.
  HubSliceMetrics get _small {
    final screen = MediaQuery.sizeOf(context);
    return HubSliceMetrics.compactFor(
        screen,
        _room -
            _header -
            _metrics.height -
            _gap -
            _smallHeader -
            screen.height * 0.04);
  }

  double get _tallExtent => _header + _metrics.height + _gap;
  double get _smallExtent => _smallHeader + _small.height + _gap;

  /// On a TV a row the bottom of the screen would cut is left out (a mouse or
  /// a finger scrolls, theirs all show).
  bool _fits(int r) {
    if (!_television || r <= _rowAt) return true;
    return _tallExtent + (r - _rowAt) * _smallExtent - _gap <=
        _room - MediaQuery.sizeOf(context).height * 0.04 + 1;
  }

  void _use(ArchiveRow row) {
    if (_at == row.key) return;
    _at = row.key;
    _atTick.value++;
    widget.onRow?.call(_rowAt);
  }

  // ---- The remote ----------------------------------------------------------

  bool get _held =>
      _nodes.values.any((row) => row.values.any((node) => node.hasFocus));

  /// The rows changed: the first title takes the remote as soon as there is
  /// one, and it is never left on nothing.
  void _enter() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final rows = widget.rows;
      if (!mounted || rows.isEmpty) return;
      final held = _held;
      if (held && (_used || rows.first.key == _at)) {
        _pin();
        _follow(rows[_rowAt]);
      } else if (!held && widget.mayTakeRemote?.call() == false) {
        // The remote is on the page's bar: the first title only shows.
        final first = rows.first, i = _lastOf(first);
        if (widget.full &&
            !_used &&
            _followed != (first.key, first.items[i].id)) {
          _followed = (first.key, first.items[i].id);
          _fill(first, i, Duration.zero);
        }
      } else if (ModalRoute.of(context)?.isCurrent != false) {
        // The start, or the row in use is gone.
        _focusRow(_used ? _rowAt : 0);
      }
    });
  }

  /// The rows were made again and the card in use is another title, or the
  /// same one with more to show: it opens (or fills the screen) again.
  void _follow(ArchiveRow row) {
    final i = _lastOf(row);
    if (_followed == (row.key, row.items[i].id) || !_node(row, i).hasFocus) {
      return;
    }
    _onFocus(row, i);
  }

  (String, String)? _followed;

  /// A row came in above the one in use: that one stays where it is.
  void _pin() {
    if (widget.full || !_television || !_scroll.hasClients) return;
    final to =
        (_rowAt * _smallExtent).clamp(0.0, _scroll.position.maxScrollExtent);
    if ((_scroll.offset - to).abs() > 0.5) _scroll.jumpTo(to);
  }

  void _focusRow(int r) {
    final rows = widget.rows;
    if (r < 0 || r >= rows.length) return;
    final row = rows[r];
    _use(row);
    if (!widget.full && _scroll.hasClients) {
      _scroll.jumpTo(
          (r * _smallExtent).clamp(0.0, _scroll.position.maxScrollExtent));
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusCard(row, _lastOf(row));
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  /// A card far along its row isn't built yet and can't take the remote: the
  /// row goes there first.
  void _focusCard(ArchiveRow row, int i) {
    final c = _rowScrolls[row.key];
    final node = _node(row, i);
    if (c != null && c.hasClients) {
      final count = row.items.length;
      final to = !widget.full
          ? _metrics.revealMoving(c.offset, i, count, _openAt(row))
          : node.context?.mounted ?? false
              ? c.offset
              : _metrics.revealOpen(c.offset, i, count);
      if ((to - c.offset).abs() > 0.5) {
        c.jumpTo(to.clamp(0.0, c.position.maxScrollExtent));
      }
    }
    _focusWhenBuilt(node);
  }

  void _focusWhenBuilt(FocusNode node, [int framesLeft = 4]) {
    if (node.context?.mounted ?? false) {
      node.requestFocus();
    } else if (framesLeft > 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focusWhenBuilt(node, framesLeft - 1);
      });
      WidgetsBinding.instance.scheduleFrame();
    }
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    if (event is KeyUpEvent || widget.rows.isEmpty) {
      return KeyEventResult.ignored;
    }
    final r = _rowAt;
    final row = widget.rows[r];
    final i = _lastOf(row);
    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowDown:
        _focusRow(r + 1);
      case LogicalKeyboardKey.arrowUp:
        r == 0 ? widget.onTop?.call() : _focusRow(r - 1);
      case LogicalKeyboardKey.arrowRight:
        if (i < row.items.length - 1) _focusCard(row, i + 1);
      case LogicalKeyboardKey.arrowLeft:
        if (i > 0) _focusCard(row, i - 1);
      default:
        return KeyEventResult.ignored;
    }
    _used = true;
    return KeyEventResult.handled;
  }

  // ---- The title the remote is on ------------------------------------------

  void _onFocus(ArchiveRow row, int i) {
    final clicked = _clicked == (row.key, i);
    _clicked = null;
    _last[row.key] = i;
    _followed = (row.key, row.items[i].id);
    if (i >= row.items.length - 12) _more(row);
    _use(row);
    if (widget.full) {
      _tickOf(row).value++;
      _fill(
          row, i, clicked || _show.isEmpty ? Duration.zero : HubFullShow.rest);
    } else {
      _openSoon(row, i, atOnce: clicked);
    }
    _storySoon(row, i);
    _playSoon(row, i);
  }

  /// The remote is still on title [i] of [row], on this page.
  bool _still(ArchiveRow row, int i) =>
      mounted &&
      _node(row, i).hasFocus &&
      ModalRoute.of(context)?.isCurrent != false;

  /// A title without its story gets it once the remote rests there.
  void _storySoon(ArchiveRow row, int i) {
    _storyTimer?.cancel();
    final source = widget.source;
    if (source == null || row.items[i].description != null) return;
    _storyTimer = Timer(HubFullShow.rest, () async {
      if (!_still(row, i)) return;
      final full = await source.details(row, i);
      if (full?.description == null ||
          !mounted ||
          i >= row.items.length ||
          row.items[i].id != full!.id) {
        return;
      }
      row.items[i] = full;
      if (!_still(row, i)) return;
      widget.full ? _fill(row, i, Duration.zero) : _tickOf(row).value++;
    });
  }

  void _more(ArchiveRow row) {
    final source = widget.source;
    if (source == null) {
      context.read<ArchiveService>().loadMore(row);
      return;
    }
    source.more(row).then((came) {
      if (came && mounted) _tickOf(row).value++;
    });
  }

  Future<String?> Function() _otherBackdrop(ArchiveRow row, int i) {
    final meta = row.items[i];
    if (widget.source case final source?) {
      return () => HubBackdrops.fromMeta(meta, () => source.details(row, i));
    }
    final service = context.read<ArchiveService>();
    final source = row.sourceAt(i);
    return () => HubBackdrops.fromMeta(
        meta, () => service.meta(source, meta, registerIdentities: false));
  }

  void _fill(ArchiveRow row, int i, Duration after) {
    final meta = row.items[i];
    final card = widget.source?.cardOf(row, i);
    _show.show(
        context,
        HubFullTitle(
            place: row.key,
            id: meta.id,
            name: meta.name,
            logo: meta.logo,
            rating: meta.rating,
            facts: [
              if (meta.year case final year?) year,
              if (meta.runtime case final runtime?) runtime,
              if (meta.genres.isNotEmpty) meta.genres.first,
              if (card?.actionLabel case final action?) action,
            ],
            text: meta.description,
            poster: meta.posterUrl),
        backdrop: meta.backgroundUrl,
        otherBackdrop: _otherBackdrop(row, i),
        source: row.sourceAt(i).name,
        after: after);
  }

  /// Checked by id: a row read again may hold another title there.
  int? _openAt(ArchiveRow row) {
    final open = _open;
    if (open == null || open.$1 != row.key) return null;
    final i = open.$2;
    return i < row.items.length && row.items[i].id == open.$3 ? i : null;
  }

  void _setOpen((String, int, String)? now, [String? art]) {
    final before = _open;
    if (before == now && art == _openArt) return;
    _open = now;
    _openArt = art;
    if (before != null && before.$1 != now?.$1) _ticks[before.$1]?.value++;
    if (now != null) _ticks[now.$1]?.value++;
  }

  final _rest = SliceRest();

  void _stopOpening() {
    _openTimer?.cancel();
    _artTimer?.cancel();
    _art?.release();
    _art = null;
  }

  /// Slices: [i] opens once the remote rests on it; its picture loads
  /// meanwhile, and comes in later when it is late.
  void _openSoon(ArchiveRow row, int i, {required bool atOnce}) {
    final rest = _rest.step();
    _stopOpening();
    if (_open != null && _open!.$1 != row.key) _setOpen(null);
    final id = (row.key, i, row.items[i].id);
    void open() {
      if (!_still(row, i)) return;
      _openTimer?.cancel();
      _setOpen(id, _art?.result == true ? _art!.url : null);
    }

    if (_open != id || _openArt == null) {
      _artTimer = Timer(_rest.warm, () {
        if (!_still(row, i)) return;
        final width = _metrics.open;
        final art = _art = WideCardArt.load(context,
            backdrop: row.items[i].backgroundUrl,
            otherBackdrop: _otherBackdrop(row, i),
            logo: row.items[i].logo,
            width: width,
            decodeWidth: HdNetworkImage.screenDecodeWidth(context, width),
            source: row.sourceAt(i).name);
        art.ready.then((ok) {
          if (ok && identical(_art, art) && _open == id) open();
        });
      });
    }
    if (_open == id) return;
    if (atOnce) {
      // The focus is on its way: opened once it is there.
      WidgetsBinding.instance.addPostFrameCallback((_) => open());
      WidgetsBinding.instance.scheduleFrame();
    } else {
      _openTimer = Timer(rest, open);
    }
  }

  void _playSoon(ArchiveRow row, int i) {
    if (!CardTrailer.enabledIn(context)) return;
    final meta = row.items[i];
    if (_trailer.current.value?.id != meta.id) _trailerOn.value = false;
    _trailer.arm(
        place: row.key,
        id: meta.id,
        stillHere: () => _still(row, i),
        find: () =>
            widget.source?.trailer(context, row, i, large: widget.full) ??
            CardTrailer.findIn(context, meta, row.sourceAt(i),
                large: widget.full),
        onPlaying: () {
          if (_still(row, i)) _trailerOn.value = true;
        });
  }

  void _onTrailer() {
    if (_trailer.current.value?.done ?? true) _trailerOn.value = false;
  }

  /// A title's page or a menu is over this one: nothing plays or opens.
  void _onLeft(bool has) {
    if (has) return;
    _stopOpening();
    _trailer.stop();
  }

  // ---- What it draws -------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final rows = widget.rows;
    if (rows.isNotEmpty && !rows.any((r) => r.key == _at)) {
      _at = rows.first.key;
    }
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(children: [
        if (widget.full)
          Positioned.fill(
              child: HubFullPicture(
                  shown: _show.title,
                  video: (title) => _trailer.video(title.place, title.id))),
        SafeArea(
          left: false,
          right: false,
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            widget.top ?? _name(widget.folder!),
            Expanded(
              child: rows.isEmpty
                  ? widget.empty
                  : Focus(
                      canRequestFocus: false,
                      skipTraversal: true,
                      onFocusChange: _onLeft,
                      onKeyEvent: _onKey,
                      child: widget.full ? _stage() : _slices(),
                    ),
            ),
          ]),
        ),
      ]),
    );
  }

  /// The tile's logo or name and its collection, as tall as the Media Hub's
  /// top bar: the rows stand where they stood there.
  Widget _name(HubFolder folder) {
    final collection = widget.collection;
    final name = Text(folder.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(
            color: Colors.white, fontSize: 20, fontWeight: FontWeight.w700));
    final back = needsBackArrow || !_television;
    return Padding(
      padding: EdgeInsets.fromLTRB(
          HubSliceMetrics.side - (back ? 12 : 0), 22, HubSliceMetrics.side, 10),
      child: SizedBox(
        height: 34,
        child: Row(children: [
          if (back)
            ExcludeFocus(
              child: IconButton(
                tooltip: tr('Back'),
                padding: EdgeInsets.zero,
                icon: const Icon(Icons.arrow_back),
                onPressed: () => Navigator.of(context).maybePop(),
              ),
            ),
          Flexible(
            child: folder.logoUrl == null
                ? name
                : TrimmedLogo(
                    url: folder.logoUrl!,
                    height: 26,
                    maxWidth: 200,
                    tint: TrimmedLogo.brandColor(folder.title),
                    avoidDark: true,
                    loading: const SizedBox(height: 26),
                    fallback: name),
          ),
          if (collection != null &&
              collection.isNotEmpty &&
              collection != folder.title) ...[
            const SizedBox(width: 14),
            Flexible(
              child: Text(collection,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      color: Color(0xFFB4AC9D),
                      fontSize: 15,
                      fontWeight: FontWeight.w500)),
            ),
          ],
        ]),
      ),
    );
  }

  Widget _title(ArchiveRow row, {required bool inUse}) => SizedBox(
        height: inUse ? _header : _smallHeader,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
              HubSliceMetrics.side, 0, HubSliceMetrics.side, inUse ? 8 : 6),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(widget.nameOf(row),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: inUse ? _titleSize : 18,
                    fontWeight: FontWeight.w700,
                    color: inUse ? Colors.white : const Color(0xFFC9C1B1))),
          ),
        ),
      );

  /// Computers: drag with the mouse and arrows at both ends.
  Widget _mouse(ArchiveRow row, double height, Widget list) => !isDesktopTarget
      ? list
      : DesktopRowScroller(
          controller: _scrollOf(row),
          arrowHeight: height,
          onNearEnd: () => _more(row),
          child: list);

  Widget _slices() => LayoutBuilder(builder: (context, box) {
        _room = box.maxHeight;
        final rows = widget.rows;
        // One delegate per build: a step between rows lays the list out again
        // and rebuilds the two rows that change shape.
        final delegate = SliverChildBuilderDelegate((_, r) => _sliceRow(r),
            childCount: rows.length, findChildIndexCallback: (key) {
          final r = rows.indexWhere((row) => ValueKey(row.key) == key);
          return r < 0 ? null : r;
        });
        return CustomScrollView(
          controller: _scroll,
          scrollCacheExtent: ScrollCacheExtent.pixels(_metrics.height),
          slivers: [
            SliverPadding(
              // The last row comes up to the top too.
              padding:
                  EdgeInsets.only(bottom: _television ? box.maxHeight : 24),
              sliver: ListenableBuilder(
                listenable: _atTick,
                builder: (_, __) {
                  final at = _rowAt;
                  return SliverVariedExtentList(
                    delegate: delegate,
                    itemExtentBuilder: (r, _) => r >= rows.length
                        ? null
                        : r == at
                            ? _tallExtent
                            : _smallExtent,
                  );
                },
              ),
            ),
          ],
        );
      });

  Widget _sliceRow(int r) {
    final row = widget.rows[r];
    return HubRowShape<(bool, bool)>(
      key: ValueKey(row.key),
      listenable: _atTick,
      shape: () => (row.key == _at, _fits(r)),
      builder: (context, shape) {
        final (inUse, fits) = shape;
        if (!fits) return const SizedBox.shrink();
        final metrics = inUse ? _metrics : _small;
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _title(row, inUse: inUse),
          SizedBox(
            height: metrics.height,
            child: ValueListenableBuilder<int>(
              valueListenable: _tickOf(row),
              builder: (context, _, __) {
                final open = inUse ? _openAt(row) : null;
                return _mouse(
                    row,
                    metrics.height,
                    HubSliceRow(
                      metrics: metrics,
                      controller: _scrollOf(row),
                      itemCount: row.items.length,
                      open: open,
                      at: _lastOf(row),
                      itemBuilder: (_, i) =>
                          _slice(row, i, metrics, open: i == open),
                    ));
              },
            ),
          ),
        ]);
      },
    );
  }

  bool get _selectFirst =>
      hubSliceSelectFirst(context, television: _television);

  HubLookCard _cardOf(ArchiveRow row, int i) {
    if (widget.source case final source?) return source.cardOf(row, i);
    final meta = row.items[i];
    final tag = meta.releaseTag;
    return HubLookCard(
        tag: tag?.label,
        tagStrong: tag == HubReleaseTag.isNew,
        favorite:
            context.read<ArchiveService>().isFavorite(row.sourceAt(i), meta));
  }

  Widget _slice(ArchiveRow row, int i, HubSliceMetrics metrics,
      {required bool open}) {
    final meta = row.items[i];
    final card = _cardOf(row, i);
    return HubSliceCard(
      metrics: metrics,
      meta: meta,
      open: open,
      focusNode: _node(row, i),
      selectFirst: _selectFirst,
      onSelect: () => _clicked = (row.key, i),
      openArt: open ? _openArt : null,
      video: open && CardTrailer.enabledIn(context)
          ? _trailer.video(row.key, meta.id)
          : null,
      trailerPlaying: open ? _trailerOn : null,
      progress: card.progress,
      closedLabel: card.closedLabel ?? meta.year,
      actionLabel: card.actionLabel,
      tag: card.tag,
      tagStrong: card.tagStrong,
      favorite: card.favorite,
      onTap: () => widget.onOpen(row, i),
      onHold: () => widget.onHold(row, i),
      onFocusGained: () => _onFocus(row, i),
    );
  }

  Widget _stage() => HubFullStage(
        shown: _show.title,
        changes: _atTick,
        count: widget.rows.length,
        at: () => _rowAt,
        onRow: (r) {
          _used = true;
          _focusRow(r);
        },
        nameOf: (r) => widget.nameOf(widget.rows[r]),
        rowBuilder: _fullRow,
        television: _television,
      );

  Widget _fullRow(int r) {
    final row = widget.rows[r];
    final metrics = _metrics;
    // The row comes in where it was left: a place can only be given to a
    // controller before its list is there.
    if (_rowScrolls[row.key]?.hasClients != true) {
      _rowScrolls.remove(row.key)?.dispose();
      _rowScrolls[row.key] = ScrollController(
          keepScrollOffset: false,
          initialScrollOffset:
              metrics.revealOpen(0, _lastOf(row), row.items.length));
    }
    final selectFirst = _selectFirst;
    Widget card(BuildContext _, int i) {
      final meta = row.items[i];
      final says = _cardOf(row, i);
      return HubFullCard(
        metrics: metrics,
        label: meta.name,
        focusNode: _node(row, i),
        selectFirst: selectFirst,
        onSelect: () => _clicked = (row.key, i),
        picture: HubFullCardPicture(meta: meta, width: metrics.open),
        progress: says.progress,
        tag: says.tag,
        tagStrong: says.tagStrong,
        favorite: says.favorite,
        onTap: () => widget.onOpen(row, i),
        onHold: () => widget.onHold(row, i),
        onFocusGained: () => _onFocus(row, i),
      );
    }

    return KeyedSubtree(
      key: ValueKey('full-row-${row.key}'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Stack(children: [
          _title(row, inUse: true),
          Positioned(
              right: HubSliceMetrics.side,
              bottom: 10,
              child: HubTrailerMark(playing: _trailerOn)),
        ]),
        SizedBox(
          height: metrics.height,
          child: ValueListenableBuilder<int>(
            valueListenable: _tickOf(row),
            builder: (context, _, __) => _mouse(
                row,
                metrics.height,
                HubSliceRow(
                  metrics: metrics,
                  controller: _scrollOf(row),
                  itemCount: row.items.length,
                  open: _lastOf(row),
                  at: _lastOf(row),
                  itemBuilder: card,
                )),
          ),
        ),
      ]),
    );
  }
}
