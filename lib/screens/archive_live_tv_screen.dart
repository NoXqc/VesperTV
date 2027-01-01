import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../l10n/l10n.dart';
import '../models/archive_models.dart';
import '../models/channel.dart';
import '../services/app_preferences.dart';
import '../services/archive_playback_sources.dart';
import '../services/archive_service.dart';
import '../services/desktop_mini_player.dart';
import '../services/external_player.dart';
import '../services/hub_live_channels.dart';
import '../services/playback_service.dart';
import '../widgets/glass_menu.dart';
import '../widgets/sports_mode_live_panel.dart';
import '../widgets/tv_dialog_option.dart';
import 'desktop_multiview_screen.dart';
import 'desktop_player_screen.dart';
import 'multiview_screen.dart';
import 'player_screen.dart';
import '../utils/desktop_platform.dart';

/// Media Hub > Live TV (owner, 2026-11-05): the channels of the user's TV
/// add-ons ([ArchiveSource.isLiveTv]: Stremio `tv`/`channel` types, or the
/// "TV add-on" switch), as rows of channel tiles. OK plays full screen as a
/// live channel: Up/Down zap through the row, no resume or history. Hold OK
/// on one, or the Multiview button above the rows (Up from the first one):
/// Multiview, whose picker lists these channels beside the playlists' ones
/// (owner, 2026-12-29: "so they can choose where to start").
///
/// One focus target with a virtual cursor (row, column) instead of a node
/// per tile: a TV add-on can list well over a thousand channels, and lazy
/// rows can't focus a tile they haven't built (CLAUDE.md §10).
class ArchiveLiveTvScreen extends StatefulWidget {
  const ArchiveLiveTvScreen({super.key});

  @override
  State<ArchiveLiveTvScreen> createState() => _ArchiveLiveTvScreenState();
}

class _ArchiveLiveTvScreenState extends State<ArchiveLiveTvScreen> {
  static const _rowExtent = 172.0;
  static const _tileExtent = 188.0;

  List<LiveTvRow>? _rows;
  int _row = 0;
  final Map<int, int> _cols = {};
  final _vertical = ScrollController();
  final Map<int, ScrollController> _horizontal = {};
  String? _starting;

  /// The rows' focus; [_multiviewNode] is the button above them.
  final _gridNode = FocusNode(debugLabel: 'hub-live-grid');
  final _multiviewNode = FocusNode(debugLabel: 'hub-live-multiview');

  /// OK plays on its release, so that holding it opens the menu instead.
  bool _okDown = false;
  bool _okHeld = false;

  /// Bumped on every cursor step: the tiles and row titles redraw their
  /// highlight, not the whole grid (frame-cost audit, 2026-11-13).
  final _cursor = ValueNotifier<int>(0);

  @override
  void initState() {
    super.initState();
    _playback = context.read<PlaybackService>();
    _gridNode.addListener(_onGridFocus);
    unawaited(_load());
  }

  void _onGridFocus() {
    if (!_gridNode.hasFocus) _okDown = _okHeld = false;
    _cursor.value++;
  }

  late final PlaybackService _playback;

  /// Leaving the player (or this screen) turns a Live TV channel off: this
  /// screen has no preview for it, and it used to carry on into the main
  /// player behind the TV home (owner, 2026-11-05).
  void _stopLiveTv() {
    final current = _playback.currentChannel;
    if (current != null && Channel.isHubLiveId(current.rawId)) {
      unawaited(_playback.stop());
    }
    if (_playback.zapList?.any((c) => Channel.isHubLiveId(c.rawId)) ?? false) {
      _playback.zapList = null;
    }
  }

  @override
  void dispose() {
    _stopLiveTv();
    _gridNode
      ..removeListener(_onGridFocus)
      ..dispose();
    _multiviewNode.dispose();
    _cursor.dispose();
    _vertical.dispose();
    for (final c in _horizontal.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    // Read again on every visit: live lists change through the day.
    final rows = await HubLiveChannels.instance
        .rows(context.read<ArchiveService>(), again: true);
    if (mounted) setState(() => _rows = rows);
  }

  int _col(int row) => _cols[row] ?? 0;

  ScrollController _hFor(int row) =>
      _horizontal.putIfAbsent(row, () => ScrollController());

  /// Jumps (never animates, CLAUDE.md §10) so the cursor's tile is on screen.
  void _reveal() {
    void keep(ScrollController c, double start, double extent) {
      if (!c.hasClients) return;
      final p = c.position;
      if (start < p.pixels) {
        c.jumpTo(start.clamp(0, p.maxScrollExtent));
      } else if (start + extent > p.pixels + p.viewportDimension) {
        c.jumpTo(
            (start + extent - p.viewportDimension).clamp(0, p.maxScrollExtent));
      }
    }

    keep(_vertical, _row * _rowExtent, _rowExtent);
    keep(_hFor(_row), _col(_row) * _tileExtent, _tileExtent);
  }

  bool get _canMultiview =>
      !(context.read<AppPreferences?>()?.hideMultiview ?? false);

  /// Multiview with [first] on screen 1, or with its channel picker open on
  /// this row's group. Nothing plays here meanwhile (every screen is a
  /// player of its own).
  Future<void> _openMultiview({Channel? first}) async {
    final rows = _rows;
    if (_starting != null) return;
    if (rows != null && rows.isNotEmpty) {
      SportsModeLivePanelState.startOnHub(
          HubLiveGroup.keyOf(rows[_row].source, rows[_row].title));
    }
    _stopLiveTv();
    if (usesMediaKit) {
      DesktopMiniPlayer.instance.clear();
    } else if (_playback.currentChannel != null) {
      await _playback.stop();
      if (!mounted) return;
    }
    await Navigator.of(context).push<Object?>(MaterialPageRoute(
        builder: (_) => usesMediaKit
            ? DesktopMultiviewScreen(
                initialChannel: first, pickFirst: first == null)
            : MultiviewScreen(
                initialChannel: first, pickFirst: first == null)));
    if (mounted) _gridNode.requestFocus();
  }

  /// Hold OK (touch: a long press) on a channel.
  Future<void> _channelMenu(LiveTvRow row, int index) async {
    if (_starting != null || index >= row.metas.length) return;
    final meta = row.metas[index];
    final action = await showGlassMenu<String>(
      context: context,
      builder: (context) => GlassMenuDialog(
        title: Text(meta.name),
        children: [
          TvDialogOption(
            autofocus: true,
            onPressed: () => Navigator.of(context).pop('play'),
            child: Text(tr('Play')),
          ),
          TvDialogOption(
            onPressed: () => Navigator.of(context).pop('multiview'),
            child: Text(tr('Play in Multiview')),
          ),
          TvDialogOption(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(tr('Cancel')),
          ),
        ],
      ),
    );
    if (!mounted) return;
    _gridNode.requestFocus();
    if (action == 'play') {
      await _play(row, index);
    } else if (action == 'multiview') {
      await _openMultiview(
          first: context
              .read<ArchiveService>()
              .liveChannelFor(row.source, meta, group: row.title));
    }
  }

  static bool _isOk(LogicalKeyboardKey key) =>
      key == LogicalKeyboardKey.select ||
      key == LogicalKeyboardKey.enter ||
      key == LogicalKeyboardKey.numpadEnter ||
      key == LogicalKeyboardKey.gameButtonA;

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    final rows = _rows;
    if (!_gridNode.hasPrimaryFocus || rows == null) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    // The button is there with no rows too.
    if (key == LogicalKeyboardKey.arrowUp &&
        event is KeyDownEvent &&
        (rows.isEmpty || _row == 0) &&
        _canMultiview) {
      _multiviewNode.requestFocus();
      return KeyEventResult.handled;
    }
    if (rows.isEmpty) return KeyEventResult.ignored;
    if (_isOk(key)) {
      if (event is KeyDownEvent) {
        _okDown = true;
        _okHeld = false;
      } else if (event is KeyRepeatEvent) {
        if (_okDown && !_okHeld && _canMultiview) {
          _okHeld = true;
          unawaited(_channelMenu(rows[_row], _col(_row)));
        }
      } else {
        // Only a press that started here: the one that opened this page
        // ends here too.
        if (_okDown && !_okHeld) unawaited(_play(rows[_row], _col(_row)));
        _okDown = _okHeld = false;
      }
      return KeyEventResult.handled;
    }
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    void move(int row, int col) {
      _row = row.clamp(0, rows.length - 1);
      _cols[_row] = col.clamp(0, rows[_row].metas.length - 1);
      _cursor.value++;
      WidgetsBinding.instance.addPostFrameCallback((_) => _reveal());
    }

    if (key == LogicalKeyboardKey.arrowRight) {
      move(_row, _col(_row) + 1);
    } else if (key == LogicalKeyboardKey.arrowLeft) {
      move(_row, _col(_row) - 1);
    } else if (key == LogicalKeyboardKey.arrowDown) {
      move(_row + 1, _col(_row + 1));
    } else if (key == LogicalKeyboardKey.arrowUp) {
      move(_row - 1, _col(_row - 1));
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  Future<void> _play(LiveTvRow row, int index) async {
    if (_starting != null) return;
    final service = context.read<ArchiveService>();
    final playback = _playback;
    final channels = [
      for (final m in row.metas)
        service.liveChannelFor(row.source, m, group: row.title)
    ];
    final target = channels[index];
    setState(() => _starting = target.id);
    try {
      final options = await service.liveStreams(target.id);
      if (!mounted) return;
      if (options.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(tr('No playable stream for this title.'))));
        return;
      }
      // The add-on's first stream, like a TV channel; others are in the
      // player's Sources (options row).
      final picked = options.first;
      final channel = await ArchiveService.withLiveStream(target, picked);
      if (!mounted) return;
      final selected = <String, ArchiveStreamOption>{channel.id: picked};
      Channel? byId(String id) => channels.where((c) => c.id == id).firstOrNull;
      final sources = ArchivePlaybackSources(
        load: service.liveStreams,
        current: (id) => selected[id],
        select: (id, option) async {
          final base = byId(id);
          return base == null
              ? null
              : ArchiveService.withLiveStream(base, option);
        },
        remember: (id, option) async => selected[id] = option,
      );
      playback.zapList = channels;
      playback.resolveLive = service.resolveLive;
      if (usesMediaKit) {
        DesktopMiniPlayer.instance.clear();
        await Navigator.of(context).push(MaterialPageRoute(
            builder: (_) =>
                DesktopPlayerScreen(channel: channel, sources: sources)));
      } else if (!await ExternalPlayer.instance.handOff(channel)) {
        // (Settings > Playback > external player took it otherwise.)
        await playback.play(channel);
        if (!mounted) return;
        await Navigator.of(context).push(PlayerPageRoute(
            builder: (_) => PlayerScreen(channel: channel, sources: sources)));
      }
      _stopLiveTv();
    } catch (e) {
      debugPrint('HubLive: play failed ${e.runtimeType}');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(tr('No playable stream for this title.'))));
      }
    } finally {
      if (mounted) setState(() => _starting = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    final multiview =
        !(context.watch<AppPreferences?>()?.hideMultiview ?? false);
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        title: Text(tr('Live TV')),
        actions: [
          if (multiview)
            CallbackShortcuts(
              bindings: {
                const SingleActivator(LogicalKeyboardKey.arrowDown):
                    _gridNode.requestFocus,
              },
              child: Padding(
                padding: const EdgeInsets.only(right: 12),
                child: TextButton.icon(
                  focusNode: _multiviewNode,
                  // The channels' own ring: the plain focus tint couldn't be
                  // seen from a couch. Painted inside the button, so nothing
                  // moves.
                  style: ButtonStyle(
                    side: WidgetStateProperty.resolveWith((states) =>
                        states.contains(WidgetState.focused)
                            ? BorderSide(
                                color: Theme.of(context).colorScheme.primary,
                                width: 3)
                            : null),
                  ),
                  onPressed:
                      rows == null ? null : () => unawaited(_openMultiview()),
                  icon: const Icon(Icons.grid_view, size: 18),
                  label: Text(tr('Multiview')),
                ),
              ),
            ),
        ],
      ),
      body: SafeArea(
// Beside the clock strip of a closed iPhone Duo, a notch on its side.
          top: false,
          bottom: false,
          child: Focus(
            focusNode: _gridNode,
            autofocus: true,
            onKeyEvent: _onKey,
            child: rows == null
                ? const Center(child: CircularProgressIndicator())
                : rows.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(
                            tr('No live channels. In Media Hub sources, turn on TV add-on for a source of live channels.'),
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: Colors.white70),
                          ),
                        ),
                      )
                    : ListView.builder(
                        controller: _vertical,
                        itemExtent: _rowExtent,
                        itemCount: rows.length,
                        itemBuilder: (context, i) => _buildRow(rows[i], i),
                      ),
          )),
    );
  }

  Widget _buildRow(LiveTvRow row, int index) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
          child: ValueListenableBuilder<int>(
            valueListenable: _cursor,
            builder: (context, _, __) => Text(
              '${row.title} · ${tr('{n} channels', {'n': row.metas.length})}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  color: index == _row ? Colors.white : Colors.white70,
                  fontSize: 16,
                  fontWeight: FontWeight.w600),
            ),
          ),
        ),
        Expanded(
          child: ListView.builder(
            controller: _hFor(index),
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            itemExtent: _tileExtent,
            itemCount: row.metas.length,
            itemBuilder: (context, i) => _tile(row, index, i),
          ),
        ),
      ],
    );
  }

  Widget _tile(LiveTvRow row, int rowIndex, int i) {
    final meta = row.metas[i];
    final accent = Theme.of(context).colorScheme.primary;
    final image = meta.logoUrl ?? meta.posterUrl;
    return GestureDetector(
      onTap: () {
        _row = rowIndex;
        _cols[rowIndex] = i;
        _cursor.value++;
        unawaited(_play(row, i));
      },
      onLongPress: !_canMultiview
          ? null
          : () {
              _row = rowIndex;
              _cols[rowIndex] = i;
              _cursor.value++;
              unawaited(_channelMenu(row, i));
            },
      child: ValueListenableBuilder<int>(
        valueListenable: _cursor,
        builder: (context, _, __) => _tileBody(
            meta,
            // The remote is on the button above: the place stays, quietly.
            _multiviewNode.hasFocus ? accent.withValues(alpha: .35) : accent,
            image,
            rowIndex == _row && i == _col(rowIndex)),
      ),
    );
  }

  Widget _tileBody(
      ArchiveMeta meta, Color accent, String? image, bool selected) {
    return Padding(
      padding: const EdgeInsets.all(4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AspectRatio(
            aspectRatio: 16 / 9,
            child: Container(
              decoration: BoxDecoration(
                color: const Color(0xFF1C1C1C),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                    color: selected ? accent : Colors.transparent, width: 3),
              ),
              clipBehavior: Clip.antiAlias,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (image != null && image.isNotEmpty)
                    Image.network(
                      image,
                      fit: BoxFit.contain,
                      cacheWidth: 360,
                      errorBuilder: (_, __, ___) => const Icon(Icons.live_tv,
                          color: Colors.white38, size: 36),
                    )
                  else
                    const Icon(Icons.live_tv, color: Colors.white38, size: 36),
                  if (_starting != null && selected && _starting!.isNotEmpty)
                    const ColoredBox(
                      color: Colors.black54,
                      child: Center(
                          child: SizedBox(
                              width: 28,
                              height: 28,
                              child:
                                  CircularProgressIndicator(strokeWidth: 3))),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            meta.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
                color: selected ? Colors.white : Colors.white70, fontSize: 13),
          ),
        ],
      ),
    );
  }
}
