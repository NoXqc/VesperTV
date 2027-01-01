import 'dart:async';
import 'dart:math' as math;

import '../services/app_preferences.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../l10n/l10n.dart';
import '../models/archive_models.dart';
import '../services/archive_service.dart';
import '../services/storage_service.dart';
import '../services/vesper_ai/watch_list.dart';
import '../utils/poster_look.dart';
import '../widgets/hub_row_label.dart';
import '../widgets/poster_card.dart';
import '../widgets/row_side_clip.dart';
import '../widgets/watch_list_menu.dart';
import 'archive_playback.dart';
import '../utils/hub_title_order.dart';

/// Media Hub > Watch List: the viewer's Media Hub titles on their watch
/// list (Watch list button on a movie / show page, or Vesper AI), in two
/// rows, Movies and TV Shows. OK opens the title, hold OK = Mark as done /
/// Remove from watch list (done titles: a check, after the others).
///
/// Under them the lists the profile's Trakt / Simkl account keeps (Trakt
/// watchlist, Simkl plan to watch), each its own rows, never mixed in: every
/// watch list in one place (cillfog, Discord, 2026-12-30). Hold OK there =
/// the menu those titles have everywhere in the Media Hub.
class ArchiveWatchListScreen extends StatefulWidget {
  const ArchiveWatchListScreen({super.key});

  @override
  State<ArchiveWatchListScreen> createState() => _ArchiveWatchListScreenState();
}

/// A row's remote and scroll state, kept across rebuilds.
class _RowState {
  _RowState(this.label);

  final String label;
  final nodes = <FocusNode>[];
  final scroll = ScrollController();

  /// The whole row, its title included.
  final key = GlobalKey();

  /// One node per card (a removed card's node stays unused until the row
  /// grows again).
  void grow(int count) {
    while (nodes.length < count) {
      nodes.add(FocusNode(debugLabel: '$label-${nodes.length}'));
    }
  }

  void dispose() {
    scroll.dispose();
    for (final n in nodes) {
      n.dispose();
    }
  }
}

/// One row of the page: its title, how many cards, and card [i].
typedef _Row = ({
  _RowState state,
  String title,
  int count,
  Widget Function(int i, FocusNode node, VoidCallback onFocusGained) card,
});

class _ArchiveWatchListScreenState extends State<ArchiveWatchListScreen> {
  // Follow the poster look's size, width and height (120 x 172 at 100 %).
  static double get _cardWidth =>
      120.0 * PosterLook.current.scale * PosterLook.current.widthFactor;
  static double get _posterHeight =>
      172.0 * PosterLook.current.scale * PosterLook.current.heightFactor;

  /// A row's cards, without [_zoomRoom].
  static double get _cardsHeight =>
      _posterHeight +
      PosterCard.titleHeight * (_cardWidth / PosterCard.width) +
      16;

  /// Room between a row's title and its cards for the focused card, which
  /// grows 5 % of the row's height upwards (8 px of it are under the title
  /// already). The row used to cut it flat (owner photo, 2026-12-23).
  static double get _zoomRoom => math.max(6.0, _cardsHeight * 0.05 - 6);

  static const _rowPadding = 18.0;

  final _states = <String, _RowState>{};
  bool _focusedOnce = false;
  final _page = ScrollController();

  @override
  void initState() {
    super.initState();
    WatchList.instance.changes.addListener(_changed);
    // After this frame: it tells its listeners at once.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(context.read<ArchiveService>().refreshTrackerWatchLists());
      }
    });
  }

  @override
  void dispose() {
    WatchList.instance.changes.removeListener(_changed);
    _page.dispose();
    for (final s in _states.values) {
      s.dispose();
    }
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  _RowState _state(String label, int count) =>
      _states.putIfAbsent(label, () => _RowState(label))..grow(count);

  /// Card [i] of a row whole on screen, its zoom and frame too: a card at
  /// the very edge had its side cut.
  void _revealInRow(ScrollController row, int i) {
    if (!row.hasClients) return;
    final at = row.position;
    final slot = _cardWidth + PosterCard.gap;
    final last = i * slot;
    final first = _rowPadding * 2 + (i + 1) * slot - at.viewportDimension;
    final to = math.min(math.max(at.pixels, first), last);
    if (to != at.pixels) {
      row.jumpTo(to.clamp(at.minScrollExtent, at.maxScrollExtent));
    }
  }

  Future<void> _open(HubTitle title, ArchiveSource? source) async {
    if (source == null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content:
              Text(tr("This title's Media Hub source is not available."))));
      return;
    }
    await openArchiveTitlePage(context, source, title.meta);
  }

  /// Up / Down between the rows, to the card in the same position (or the
  /// row's last one). Left / Right stay inside the row.
  KeyEventResult _onRowKey(KeyEvent event, int row, List<_Row> rows) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    final delta = key == LogicalKeyboardKey.arrowDown
        ? 1
        : key == LogicalKeyboardKey.arrowUp
            ? -1
            : 0;
    if (delta == 0) return KeyEventResult.ignored;
    final target = row + delta;
    if (target < 0 || target >= rows.length) return KeyEventResult.handled;
    final index = rows[row].state.nodes.indexWhere((n) => n.hasFocus);
    final to = rows[target];
    final at = index.clamp(0, to.count - 1);
    final next = to.state.nodes[at];
    if (next.context?.mounted ?? false) {
      next.requestFocus();
      return KeyEventResult.handled;
    }
    // Far to the right in a long row: that card isn't built, and asking an
    // unbuilt one for focus does nothing. The row goes there first.
    _revealInRow(to.state.scroll, at);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && (next.context?.mounted ?? false)) next.requestFocus();
    });
    return KeyEventResult.handled;
  }

  /// Card [i] of row [row] has the remote: whole, with its row's title.
  void _show(int row, _RowState state, int i) {
    // The row's top first, then the card's bottom: only the end was looked
    // at once, so Up to a row above the screen left it cut (uzumaki, Discord,
    // 2026-12-22).
    if (state.key.currentContext case final whole?) {
      Scrollable.ensureVisible(whole,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart);
    }
    if (state.nodes[i].context case final card?) {
      Scrollable.ensureVisible(card,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd);
    }
    _revealInRow(state.scroll, i);
    // The first row with its title.
    if (row == 0 && _page.hasClients) _page.jumpTo(0);
  }

  /// The viewer's own list: [items] of one type.
  _Row _ownRow(String label, String title, List<WatchListItem> items,
          Map<String, ArchiveSource> byUrl) =>
      (
        state: _state(label, items.length),
        title: '$title (${items.length})',
        count: items.length,
        card: (i, node, onFocusGained) {
          final item = items[i];
          final title = item.hub!;
          return PosterCard(
            title: title.meta.name,
            imageUrl: item.posterUrl,
            fallbackImageUrl: title.meta.imdbPosterUrl,
            rating: title.meta.rating,
            tag: item.isDone ? null : title.meta.releaseTag?.label,
            tagStrong: title.meta.releaseTag == HubReleaseTag.isNew,
            watched: item.isDone,
            cardWidth: _cardWidth,
            cardPosterHeight: _posterHeight,
            focusNode: node,
            onTap: () => _open(title, byUrl[title.sourceUrl]),
            onToggleFavorite: () => showWatchListItemMenu(context, item),
            onFocusGained: onFocusGained,
          );
        }
      );

  /// A Trakt / Simkl list. No count in its title: a long list comes page by
  /// page.
  _Row _trackerRow(ArchiveService hub, ArchiveRow row) => (
        state: _state('hub-watch-${row.key}', row.items.length),
        title: '${hubRowLabel(row)} · '
            '${row.catalog.type == ArchiveType.series ? tr('TV Shows') : tr('Movies')}',
        count: row.items.length,
        card: (i, node, onFocusGained) {
          final meta = row.items[i];
          return PosterCard(
            title: meta.name,
            imageUrl: meta.posterUrl,
            fallbackImageUrl: meta.imdbPosterUrl,
            rating: meta.rating,
            tag: meta.releaseTag?.label,
            tagStrong: meta.releaseTag == HubReleaseTag.isNew,
            cardWidth: _cardWidth,
            cardPosterHeight: _posterHeight,
            focusNode: node,
            isFavorite: hub.isFavorite(row.source, meta),
            onTap: () => openArchiveTitlePage(context, row.source, meta),
            onToggleFavorite: () =>
                holdArchiveTitle(context, row, row.source, meta),
            onFocusGained: () {
              if (i >= row.items.length - 12) unawaited(hub.loadMore(row));
              onFocusGained();
            },
          );
        }
      );

  Widget _section(int index, List<_Row> rows) {
    final row = rows[index];
    return Column(
      key: row.state.key,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 8),
          child: Text(row.title,
              style:
                  const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
        ),
        SizedBox(
          height: _zoomRoom + _cardsHeight,
          child: Focus(
            canRequestFocus: false,
            skipTraversal: true,
            onKeyEvent: (_, e) => _onRowKey(e, index, rows),
            // Cut at the sides only: the focused card draws past the row.
            child: RowSideClip(
                child: ListView.builder(
              controller: row.state.scroll,
              scrollDirection: Axis.horizontal,
              clipBehavior: Clip.none,
              padding:
                  EdgeInsets.fromLTRB(_rowPadding, _zoomRoom, _rowPadding, 0),
              itemExtent: _cardWidth + PosterCard.gap,
              itemCount: row.count,
              itemBuilder: (context, i) => row.card(
                  i, row.state.nodes[i], () => _show(index, row.state, i)),
            )),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final storage = context.read<StorageService>();
    // Poster look (size, corners, spacing, titles): PosterCard's sizes
    // follow it; rebuild when it changes.
    context.select<AppPreferences?, PosterLook?>((p) => p?.posterLook);
    PosterLook.followText(context);
    final hub = context.watch<ArchiveService>();
    final byUrl = hub.titleSources;
    final items = [
      for (final i in WatchList.instance.load(storage))
        if (i.hub != null) i
    ];
    final movies = items.where((i) => !i.isShow).toList();
    final shows = items.where((i) => i.isShow).toList();
    final rows = [
      if (movies.isNotEmpty)
        _ownRow('hub-watch-movie', tr('Movies'), movies, byUrl),
      if (shows.isNotEmpty)
        _ownRow('hub-watch-show', tr('TV Shows'), shows, byUrl),
      for (final row in hub.trackerWatchListRows()) _trackerRow(hub, row),
    ];
    final own = (movies.isEmpty ? 0 : 1) + (shows.isEmpty ? 0 : 1);
    if (!_focusedOnce && rows.isNotEmpty) {
      _focusedOnce = true;
      final first = rows.first.state.nodes.first;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && first.context != null) first.requestFocus();
      });
    }

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        title: Text(tr('Watch List')),
      ),
      body: SafeArea(
// Beside the clock strip of a closed iPhone Duo, a notch on its side.
          top: false,
          bottom: false,
          child: rows.isEmpty
              ? Center(
                  child: hub.trackerWatchListsLoading
                      ? const CircularProgressIndicator()
                      : Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(
                            tr('Nothing on your watch list yet. Open a movie or show and choose Watch list.'),
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: Colors.white70),
                          ),
                        ),
                )
              : ListView(
                  controller: _page,
                  children: [
                    for (var i = 0; i < own; i++) _section(i, rows),
                    // Under the viewer's own rows: a Trakt list isn't changed
                    // from here.
                    if (own > 0)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(24, 16, 24, 8),
                        child: Text(
                          tr('Hold OK on a title to mark it done or take it off the list.'),
                          style: const TextStyle(
                              color: Colors.white54, fontSize: 12),
                        ),
                      ),
                    for (var i = own; i < rows.length; i++) _section(i, rows),
                    const SizedBox(height: 16),
                  ],
                )),
    );
  }
}
