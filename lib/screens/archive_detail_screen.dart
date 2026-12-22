import 'dart:async';

import '../widgets/glass_menu.dart';
import '../widgets/tv_dialog_option.dart';
import '../widgets/hold_to_activate.dart';
import '../widgets/archive_discovery_panel.dart';
import '../widgets/detail_trailer.dart';
import '../services/app_preferences.dart';
import '../widgets/trailer_button.dart';
import '../services/trailer_service.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../l10n/l10n.dart';
import '../models/archive_models.dart';
import '../services/archive_service.dart';
import '../services/play_on_tv/play_on_tv.dart';
import '../services/play_on_tv/play_on_tv_items.dart';
import '../widgets/play_on_tv_sheet.dart';
import '../services/storage_service.dart';
import '../services/tracker_sync.dart';
import '../services/external_player.dart';
import '../widgets/detail_header.dart';
import '../widgets/download_sheet.dart';
import '../widgets/watch_list_button.dart';
import '../services/vesper_ai/watch_list.dart';
import 'archive_playback.dart';
import '../utils/desktop_platform.dart';

/// An Archive movie's page: backdrop, poster, year/genres, description and
/// Play. Built from the same `detail_header.dart` pieces as
/// MovieDetailScreen. Play goes through [playArchiveTitle] (stream lookup,
/// picker when there are several, then the normal player), so resume
/// positions work like any VOD. Archive shows open the regular
/// SeriesDetailScreen instead — see [openArchiveSeries].
class ArchiveDetailScreen extends StatefulWidget {
  const ArchiveDetailScreen(
      {super.key, required this.source, required this.preview});

  final ArchiveSource source;
  final ArchiveMeta preview;

  @override
  State<ArchiveDetailScreen> createState() => _ArchiveDetailScreenState();
}

class _ArchiveDetailScreenState extends State<ArchiveDetailScreen> {
  final _backgroundTrailer = GlobalKey<DetailTrailerState>();
  TrailerRequest get _trailerRequest => TrailerRequest(
      title: _meta.name,
      series: false,
      year: int.tryParse(_meta.year ?? ''),
      imdbId: _meta.imdb,
      supplied: widget.source.suppliesOwnMetadata ? _meta.trailers : const [],
      suppliedStreams:
          widget.source.suppliesOwnMetadata ? _meta.trailerStreams : const [],
      language: L10n.code,
      tmdbKey: context.read<StorageService>().getTmdbApiKey() ?? '');

  final _trailerNode = FocusNode(debugLabel: 'trailer');
  final _playNode = FocusNode(debugLabel: 'archive-play');
  final _plotNode = FocusNode(debugLabel: 'archive-plot');
  final _restartNode = FocusNode(debugLabel: 'archive-restart');
  final _discoveryNode = FocusNode(debugLabel: 'archive-discovery');
  final _externalNode = FocusNode(debugLabel: 'archive-external');
  final _watchListNode = FocusNode(debugLabel: 'archive-watch-list');
  final _downloadNode = FocusNode(debugLabel: 'archive-download');
  final _moreNode = FocusNode(debugLabel: 'archive-more');
  final _rowsBelow = ArchiveDiscoveryController();
  final _pageScroll = ScrollController();

  ArchiveMeta? _full;
  bool _starting = false;

  ArchiveMeta get _meta => _full ?? widget.preview;

  @override
  void initState() {
    super.initState();
    context
        .read<ArchiveService>()
        .registerIdentity(widget.source, widget.preview);
    _loadMeta();
    _syncTrackers();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _playNode.context != null) _playNode.requestFocus();
    });
  }

  /// Trakt / Simkl: a watch or pause made elsewhere fills in this movie's
  /// mark / resume point (by IMDb id). Its play is registered when it
  /// starts (`playArchiveTitle`).
  Future<void> _syncTrackers() async {
    final imdb = widget.preview.imdb;
    if (imdb == null) return;
    final changed = await TrackerSync.instance.applyToMovie(
        context.read<StorageService>(),
        imdb: imdb,
        channelId: ArchiveService.channelId(widget.source, widget.preview.id,
            episode: false));
    if (changed && mounted) setState(() {});
  }

  @override
  void dispose() {
    _trailerNode.dispose();
    _playNode.dispose();
    _plotNode.dispose();
    _restartNode.dispose();
    _externalNode.dispose();
    _moreNode.dispose();
    _watchListNode.dispose();
    _downloadNode.dispose();
    _discoveryNode.dispose();
    _pageScroll.dispose();
    super.dispose();
  }

  /// The full meta has a longer description than the catalog preview.
  Future<void> _loadMeta() async {
    ArchiveMeta? full;
    try {
      full = await context
          .read<ArchiveService>()
          .meta(widget.source, widget.preview);
    } catch (_) {
      full = null; // the preview is enough for a movie
    }
    if (mounted && full != null) {
      context.read<ArchiveService>().registerIdentity(widget.source, full);
      setState(() => _full = full);
    }
  }

  /// [external]: Play in external player (the stream picked as Play does).
  Future<void> _play({bool restart = false, bool external = false}) async {
    if (_starting) return;
    await _backgroundTrailer.currentState?.stop();
    if (!mounted || _starting) return;
    setState(() => _starting = true);
    if (restart) {
      await context.read<StorageService>().setLastPosition(
          ArchiveService.channelId(widget.source, _meta.id, episode: false), 0);
    }
    if (!mounted) return;
    try {
      await playArchiveTitle(context,
          source: widget.source, meta: _meta, external: external);
    } finally {
      if (mounted) setState(() => _starting = false); // + refresh progress
    }
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final narrow = size.width < 700;
    final meta = _meta;
    final backdrop = meta.backgroundUrl;
    // Windows has no remote Back: Esc pops, and the arrow is shown at every
    // width (it was narrow-only, so wide windows had no way out).
    return CallbackShortcuts(
      bindings: {
        if (isDesktop)
          const SingleActivator(LogicalKeyboardKey.escape): () =>
              Navigator.of(context).maybePop(),
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: DetailTrailer(
          key: _backgroundTrailer,
          enabled: context.watch<AppPreferences?>()?.autoTrailers ?? false,
          request: _trailerRequest,
          child: Stack(
            children: [
              Positioned.fill(
                child: DetailBackdrop(
                    url: backdrop ?? meta.posterUrl, fadeLeft: !narrow),
              ),
              SafeArea(
                child: ListView(
                  controller: _pageScroll,
                  padding: EdgeInsets.fromLTRB(
                      narrow ? 16 : 40, narrow ? 8 : 32, narrow ? 16 : 40, 32),
                  children: [
                    if (narrow || isDesktop)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: ExcludeFocus(
                          excluding: !narrow,
                          child: IconButton(
                            tooltip: tr('Back'),
                            icon: const Icon(Icons.arrow_back),
                            onPressed: () => Navigator.of(context).maybePop(),
                          ),
                        ),
                      ),
                    // Focus back on Play/Trailer (Up from Explore more) shows the
                    // whole header again: requestFocus alone never scrolled the
                    // page, so the title and description stayed cut off.
                    Focus(
                        canRequestFocus: false,
                        skipTraversal: true,
                        onFocusChange: (has) {
                          if (has &&
                              _pageScroll.hasClients &&
                              _pageScroll.offset != 0) {
                            _pageScroll.jumpTo(0);
                          }
                        },
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (meta.posterUrl != null && !narrow) ...[
                              DetailPoster(url: meta.posterUrl!, width: 150),
                              const SizedBox(width: 24),
                            ],
                            // Wide: the text keeps to the left part (same
                            // split as MovieDetailScreen).
                            Expanded(
                              child: narrow
                                  ? _buildInfo(meta)
                                  : Align(
                                      alignment: Alignment.topLeft,
                                      child: ConstrainedBox(
                                        constraints: BoxConstraints(
                                            maxWidth: size.width * 0.6 -
                                                (meta.posterUrl != null
                                                    ? 174
                                                    : 0)),
                                        child: _buildInfo(meta),
                                      ),
                                    ),
                            ),
                          ],
                        )),
                    ArchiveDiscoveryPanel(
                        source: widget.source,
                        meta: meta,
                        entryNode: _discoveryNode,
                        controller: _rowsBelow,
                        onReturn: () => _playNode.requestFocus()),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildInfo(ArchiveMeta meta) {
    final storage = context.read<StorageService>();
    final scheme = Theme.of(context).colorScheme;
    final narrow = MediaQuery.sizeOf(context).width < 700;
    final movieId =
        ArchiveService.channelId(widget.source, meta.id, episode: false);
    final positionMs = storage.getLastPosition(movieId);
    final watched = storage.isFullyWatched(movieId);
    final resume = positionMs > 0 && !watched;
    // As on the playlist movie page (owner, 2026-12-03): Play in external
    // player in the Cast button's place (the names are in the line above,
    // Cast and credits below), on Android with a Player app set up.
    final external = ExternalPlayer.inUse(storage);
    final another = external && ExternalPlayer.appName(storage) != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(meta.name,
            style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        // One quiet line, not a box round every word.
        Text.rich(
            TextSpan(children: [
              if (meta.rating != null) ...[
                WidgetSpan(
                    alignment: PlaceholderAlignment.middle,
                    child: Icon(Icons.star_rounded,
                        size: 18, color: scheme.primary)),
                TextSpan(
                    text: ' ${meta.rating!}',
                    style: const TextStyle(
                        color: Colors.white, fontWeight: FontWeight.w700)),
              ],
              TextSpan(
                  text: [
                if (meta.rating != null) '',
                if (meta.year != null) meta.year!,
                if (meta.runtime != null) meta.runtime!,
                if (meta.genres.isNotEmpty) meta.genres.take(2).join(', '),
              ].join('  ·  ')),
              TextSpan(
                  text: '  ·  ${widget.source.name}',
                  style: const TextStyle(color: Colors.white54)),
            ]),
            maxLines: narrow ? 2 : 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
                color: Colors.white,
                fontSize: 14.5,
                fontWeight: FontWeight.w500)),
        const SizedBox(height: 12),
        if (meta.description != null)
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: DetailDescription(
                text: meta.description!,
                maxLines: narrow ? 6 : 4,
                focusNode: _plotNode,
                title: meta.name,
                onUp: () => _plotNode.focusInDirection(TraversalDirection.up),
                onDown: _playNode.requestFocus,
                style: const TextStyle(fontSize: 14, color: Colors.white70)),
          ),
        if (meta.cast.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(tr('Cast: {names}', {'names': meta.cast.take(4).join(', ')}),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12, color: Colors.white54)),
        ],
        const SizedBox(height: 16),
        _pillArrows(
          nodes: [
            _playNode,
            _trailerNode,
            if (resume) _restartNode,
            _watchListNode,
            if (downloadsAvailable) _downloadNode,
            if (external) _externalNode,
            _moreNode,
          ],
          child: DetailRoundActions(
              namesShown: narrow,
              child: Wrap(
                  spacing: narrow ? 4 : 12, runSpacing: 10, children: [
            DetailPillButton(
              focusNode: _playNode,
              icon: _starting ? Icons.hourglass_top : Icons.play_arrow_rounded,
              label: resume ? tr('Resume') : tr('Play'),
              emphasized: true,
              scale: 1,
              onPressed: () => _play(restart: watched),
            ),
            TrailerButton(
                focusNode: _trailerNode,
                beforeOpen: () async => _backgroundTrailer.currentState?.stop(),
                request: _trailerRequest),
            if (resume)
              DetailPillButton(
                focusNode: _restartNode,
                icon: Icons.replay_rounded,
                label: tr('Restart'),
                scale: 1,
                onPressed: () => _play(restart: true),
              ),
            WatchListButton(
              item:
                  WatchListItem(hub: HubTitle(widget.source.manifestUrl, meta)),
              focusNode: _watchListNode,
              scale: 1,
            ),
            if (downloadsAvailable)
              DownloadButton(
                sourceId: movieId,
                focusNode: _downloadNode,
                scale: 1,
                build: (context) => archiveDownloadItems(context,
                    source: widget.source, meta: _meta),
              ),
            if (external)
              DetailPillButton(
                focusNode: _externalNode,
                icon: Icons.open_in_new_rounded,
                label: ExternalPlayer.openLabel(storage,
                    otherwise: tr('Play in external player')),
                scale: 1,
                onPressed: () {
                  ExternalPlayer.instance.choose(ask: false);
                  _play(restart: watched, external: true);
                },
              ),
            DetailPillButton(
              focusNode: _moreNode,
              icon: Icons.more_horiz_rounded,
              label: tr('More'),
              scale: 1,
              onPressed: () => _more(meta,
                  another: another,
                  watched: watched,
                  positionMs: resume ? positionMs : null),
            ),
          ])),
        ),
      ],
    );
  }

  /// What is used now and then: another player for this film, the phone's
  /// Play on TV, the order of the rows below.
  Future<void> _more(ArchiveMeta meta,
      {required bool another,
      required bool watched,
      required int? positionMs}) async {
    final options = [
      if (PlayOnTv.canSend) ('tv', tr('Play on TV')),
      if (another) ('player', tr('Open in another player…')),
      ('customize', tr('Customize title page')),
    ];
    final choice = await showGlassMenu<String>(
      context: context,
      builder: (dialogContext) => SwallowHeldActivate(
        child: GlassMenuDialog(
          title: Text(meta.name),
          children: [
            for (final (i, (id, label)) in options.indexed)
              TvDialogOption(
                autofocus: i == 0,
                onPressed: () => Navigator.of(dialogContext).pop(id),
                child: Text(label),
              ),
          ],
        ),
      ),
    );
    if (!mounted) return;
    _moreNode.requestFocus();
    switch (choice) {
      case 'tv':
        await showPlayOnTvSheet(
            context, PlayOnTvItems.hub(widget.source, meta),
            positionMs: positionMs);
      case 'player':
        ExternalPlayer.instance.choose(ask: true);
        await _play(restart: watched, external: true);
      case 'customize':
        await _rowsBelow.customize();
        if (mounted) _moreNode.requestFocus();
    }
  }

  /// Left / Right walk the buttons in order, Up / Down the wrapped rows, as on
  /// the IPTV movie page. Long labels (German) wrap them onto three rows:
  /// Trailer ended row 1, so Right from it went by screen position to the
  /// first poster right of it, far below, and Watch list was never next
  /// (German Fire TV user, +917's report again, video 2026-11-21). Past the
  /// last row, Up / Down keep the default search (Back arrow above on phones,
  /// Explore more below).
  Widget _pillArrows({required List<FocusNode> nodes, required Widget child}) {
    void move(int delta) {
      final active = nodes.where((node) => node.context != null).toList();
      final i = active.indexWhere((node) => node.hasFocus);
      final next = i + delta;
      if (i >= 0 && next >= 0 && next < active.length) {
        active[next].requestFocus();
      }
    }

    void vertical({required bool down}) {
      final target = detailNodeInRow(nodes, down: down);
      if (target != null) {
        target.requestFocus();
      } else if (!down && descriptionOr(_plotNode, _playNode) == _plotNode) {
        // A cut description above the buttons takes the remote (More).
        _plotNode.requestFocus();
      } else if (down && _rowsBelow.enter()) {
        // Straight into the first row (Explore more is gone).
      } else {
        FocusManager.instance.primaryFocus?.focusInDirection(
            down ? TraversalDirection.down : TraversalDirection.up);
      }
    }

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () => move(-1),
        const SingleActivator(LogicalKeyboardKey.arrowRight): () => move(1),
        const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
            vertical(down: false),
        const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
            vertical(down: true),
      },
      child: child,
    );
  }
}
