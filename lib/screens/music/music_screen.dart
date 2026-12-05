// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../l10n/l10n.dart';
import '../../services/app_preferences.dart';
import '../../services/music/music_player.dart';
import '../../utils/refined_finish.dart';
import '../../widgets/phone_pill_bar.dart';
import '../../widgets/tv_top_pill.dart';
import 'music_now_playing.dart';
import 'music_search.dart';
import 'music_settings_screen.dart';
import 'music_tabs.dart';
import 'music_widgets.dart';

enum MusicTab { home, explore, radio, library, search }

/// Opens V-Musik (the tabs column, the phone pill, Vesper "open music").
Future<void> openMusic(BuildContext context,
        {MusicTab tab = MusicTab.home, String? query}) =>
    Navigator.of(context).push(MaterialPageRoute(
        settings: const RouteSettings(name: 'music'),
        builder: (_) => MusicScreen(initialTab: tab, query: query)));

/// V-Musik (owner, 2026-12-04: "the music section", Square's look): Home
/// (quick picks from what this profile plays), New, Radio, Library, Search;
/// the mini player over the tabs. Music goes on after leaving the page
/// (the phone's notification has its controls).
class MusicScreen extends StatefulWidget {
  const MusicScreen({super.key, this.initialTab = MusicTab.home, this.query});

  final MusicTab initialTab;
  final String? query;

  @override
  State<MusicScreen> createState() => _MusicScreenState();
}

class _MusicScreenState extends State<MusicScreen> {
  late MusicTab _tab =
      widget.query != null ? MusicTab.search : widget.initialTab;
  final _pill = FocusScopeNode(debugLabel: 'music-pill');
  final _content = FocusScopeNode(debugLabel: 'music-content');
  final _mini = FocusScopeNode(debugLabel: 'music-mini');

  /// The tab on screen fills it: focus its first row (or the search field).
  final _firstRow = MusicFirstRow();

  /// Phones, V-Musik settings > Merge the bars when scrolling (owner,
  /// 2026-12-05, Square): the page is scrolled down ([_scrolled]: the mini
  /// player and the tabs are one bar), and its Home button showed the tabs
  /// ([_tabsShown], until the next scroll or the top of the page).
  bool _scrolled = false;
  bool _tabsShown = false;

  @override
  void initState() {
    super.initState();
    MusicPlayer.instance.restore();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (context.read<AppPreferences?>()?.isTelevision ?? false) {
        _pill.requestFocus();
      }
    });
  }

  @override
  void dispose() {
    _pill.dispose();
    _content.dispose();
    _mini.dispose();
    super.dispose();
  }

  void _select(MusicTab tab) {
    if (tab == _tab) {
      _focusContent();
      return;
    }
    setState(() {
      _tab = tab;
      // A tab starts at its top: both bars.
      _scrolled = false;
      _tabsShown = false;
    });
  }

  /// The page's own vertical list (not a shelf's row): scrolled down = one
  /// bar; scrolling again after Home showed the tabs = one bar again; the
  /// top of the page = both bars.
  bool _onScroll(ScrollNotification n) {
    if (n.depth != 0 || n.metrics.axis != Axis.vertical) return false;
    if (!MusicPlayer.instance.mergeBars) return false;
    final top = n.metrics.pixels <= 8;
    final dragged = (n is ScrollUpdateNotification && n.dragDetails != null) ||
        (n is ScrollStartNotification && n.dragDetails != null);
    final scrolled = !top;
    final tabsShown = top ? false : (_tabsShown && !dragged);
    if (scrolled != _scrolled || tabsShown != _tabsShown) {
      setState(() {
        _scrolled = scrolled;
        _tabsShown = tabsShown;
      });
    }
    return false;
  }

  /// Down from the tabs / Up from the mini player: where the remote was in
  /// the content, else its first row (the scope alone has nothing focused).
  void _focusContent() {
    if (_content.focusedChild != null) {
      _content.requestFocus();
    } else if (!_firstRow.focus()) {
      _content.requestFocus();
    }
  }

  void _focusPill() => _pill.requestFocus();

  void _focusMini() {
    if (MusicPlayer.instance.active) _mini.requestFocus();
  }

  /// Back on a TV: the content → the tabs → leave.
  void _back() {
    if (_content.hasFocus || _mini.hasFocus) {
      _focusPill();
      return;
    }
    Navigator.of(context).pop();
  }

  KeyEventResult _mediaKeys(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final player = MusicPlayer.instance;
    if (!player.active) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.mediaPlayPause ||
        key == LogicalKeyboardKey.mediaPlay ||
        key == LogicalKeyboardKey.mediaPause) {
      unawaited(player.toggle());
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.mediaTrackNext) {
      unawaited(player.next());
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.mediaTrackPrevious) {
      unawaited(player.previous());
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  List<(MusicTab, IconData, String)> get _tabs => [
        (MusicTab.home, Icons.home_rounded, tr('Home')),
        (MusicTab.explore, Icons.grid_view_rounded, tr('New')),
        (MusicTab.radio, Icons.radio, tr('Radio')),
        (MusicTab.library, Icons.library_music, tr('Library')),
        (MusicTab.search, Icons.search, tr('Search')),
      ];

  Widget _body({required bool tv}) {
    final key = ValueKey(_tab);
    return switch (_tab) {
      MusicTab.home => MusicHomeTab(
          key: key,
          tv: tv,
          onUpTop: _focusPill,
          onDownEnd: _focusMini,
          firstRow: _firstRow),
      MusicTab.explore => MusicExploreTab(
          key: key,
          tv: tv,
          onUpTop: _focusPill,
          onDownEnd: _focusMini,
          firstRow: _firstRow),
      MusicTab.radio => MusicRadioTab(
          key: key,
          tv: tv,
          onUpTop: _focusPill,
          onDownEnd: _focusMini,
          firstRow: _firstRow),
      MusicTab.library => MusicLibraryTab(
          key: key,
          tv: tv,
          onUpTop: _focusPill,
          onDownEnd: _focusMini,
          firstRow: _firstRow),
      MusicTab.search => MusicSearchTab(
          key: key,
          tv: tv,
          initialQuery: widget.query,
          onUpTop: _focusPill,
          onDownEnd: _focusMini,
          firstRow: _firstRow),
    };
  }

  /// The phone's bottom: the mini player over the tabs (Square's two rows),
  /// or, with Merge the bars on and the page scrolled down, one bar of Home,
  /// the mini player and Search; its Home shows the whole tab row (no
  /// player) until the next scroll.
  Widget _phoneBars({required bool typing}) {
    final player = MusicPlayer.instance;
    final merged =
        player.mergeBars && _scrolled && player.current != null && !typing;
    final tabs = PhonePillBar(
      frosted: true,
      items: [
        for (final (tab, icon, label) in _tabs)
          PhonePillItem(
            icon: icon,
            label: label,
            selected: _tab == tab,
            onTap: () => _select(tab),
          ),
      ],
    );
    final Widget bars;
    if (merged && !_tabsShown) {
      bars = _MergedBar(
        key: const ValueKey('music-bars-one'),
        onHome: () => setState(() => _tabsShown = true),
        onSearch: () => _select(MusicTab.search),
      );
    } else if (merged) {
      bars = KeyedSubtree(key: const ValueKey('music-bars-tabs'), child: tabs);
    } else {
      bars = Column(
        key: const ValueKey('music-bars-two'),
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!typing)
            const Padding(
              padding: EdgeInsets.fromLTRB(10, 0, 10, 6),
              child: MusicMiniPlayer(),
            ),
          tabs,
        ],
      );
    }
    return AnimatedSize(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      alignment: Alignment.bottomCenter,
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 180),
        layoutBuilder: (current, previous) => Stack(
          alignment: Alignment.bottomCenter,
          children: [...previous, if (current != null) current],
        ),
        child: bars,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final prefs = context.watch<AppPreferences?>();
    final tv = prefs?.isTelevision ?? false;
    final size = MediaQuery.sizeOf(context);
    final phone = !tv && size.width < 600;
    // Typing: the keyboard leaves little room, the mini player waits.
    final typing = MediaQuery.viewInsetsOf(context).bottom > 0;
    final content = FocusScope(node: _content, child: _body(tv: tv));
    final Widget page;
    if (phone) {
      page = PhonePillLayout(
        frosted: true,
        body: NotificationListener<ScrollNotification>(
            onNotification: _onScroll, child: content),
        pill: ListenableBuilder(
          listenable: MusicPlayer.instance,
          builder: (context, _) => _phoneBars(typing: typing),
        ),
      );
    } else {
      page = Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
          child: Row(children: [
            const _VMusikTitle(),
            Expanded(
              child: Center(
                child: TvTopPill(
                  scope: _pill,
                  slotWidth: 84,
                  onDown: _focusContent,
                  items: [
                    for (final (tab, icon, label) in _tabs)
                      TvPillItem(
                        id: 'music-${tab.name}',
                        icon: icon,
                        label: label,
                        selected: _tab == tab,
                        onTap: (_) => _select(tab),
                      ),
                    // V-Musik settings: the YouTube Music account, the sound.
                    TvPillItem(
                      id: 'music-settings',
                      icon: Icons.settings_outlined,
                      label: tr('Settings'),
                      onTap: (_) => unawaited(openMusicSettings(context)),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: _titleWidth),
          ]),
        ),
        Expanded(child: content),
        if (!typing)
          FocusScope(
            node: _mini,
            child: Focus(
              canRequestFocus: false,
              skipTraversal: true,
              onKeyEvent: (_, event) {
                if (event is KeyUpEvent) return KeyEventResult.ignored;
                if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
                  _content.requestFocus();
                  return KeyEventResult.handled;
                }
                return KeyEventResult.ignored;
              },
              child: const Padding(
                padding: EdgeInsets.fromLTRB(24, 4, 24, 14),
                child: MusicMiniPlayer(bar: true),
              ),
            ),
          ),
      ]);
    }
    return PopScope(
      canPop: !tv,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: _mediaKeys,
        child: Scaffold(
          backgroundColor: MusicStyle.background,
          body: SafeArea(bottom: !phone, child: page),
        ),
      ),
    );
  }
}

const _titleWidth = 140.0;

/// Square's one bar (owner's screenshot, 2026-12-05): a round Home, the
/// mini player, a round Search.
class _MergedBar extends StatelessWidget {
  const _MergedBar({super.key, required this.onHome, required this.onSearch});

  final VoidCallback onHome;
  final VoidCallback onSearch;

  @override
  Widget build(BuildContext context) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 6, 10, 8),
          child: Row(children: [
            _RoundButton(
                icon: Icons.home_rounded, label: tr('Home'), onTap: onHome),
            const SizedBox(width: 8),
            const Expanded(child: MusicMiniPlayer(compact: true)),
            const SizedBox(width: 8),
            _RoundButton(
                icon: Icons.search, label: tr('Search'), onTap: onSearch),
          ]),
        ),
      );
}

class _RoundButton extends StatelessWidget {
  const _RoundButton(
      {required this.icon, required this.label, required this.onTap});

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Tooltip(
        message: label,
        child: SizedBox(
          width: 60,
          height: 60,
          child: PhonePillShell(
            frosted: true,
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                onTap: onTap,
                child: Center(child: Icon(icon, size: 28, color: Colors.white)),
              ),
            ),
          ),
        ),
      );
}

class _VMusikTitle extends StatelessWidget {
  const _VMusikTitle();

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    // Big text (accessibility) shrinks it before it pushes the tabs.
    return SizedBox(
      width: _titleWidth,
      child: Row(children: [
        Icon(Icons.graphic_eq, color: accent, size: 26),
        const SizedBox(width: 8),
        const Flexible(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text('V-Musik',
                maxLines: 1,
                style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                    letterSpacing: 0.5)),
          ),
        ),
      ]),
    );
  }
}

/// What's playing, small: a floating pill over the phone's tabs (Square),
/// a bar along a TV's bottom. Tap / OK opens Now playing.
class MusicMiniPlayer extends StatelessWidget {
  const MusicMiniPlayer({super.key, this.bar = false, this.compact = false});

  final bool bar;

  /// In the phone's one bar ([_MergedBar]): Play / Pause only.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final player = MusicPlayer.instance;
    return ListenableBuilder(
      listenable: player,
      builder: (context, _) {
        final song = player.current;
        if (song == null) return const SizedBox.shrink();
        final accent = Theme.of(context).colorScheme.primary;
        final controls = [
          if (bar)
            _MiniButton(
                icon: Icons.skip_previous,
                label: tr('Previous'),
                onTap: () => unawaited(player.previous())),
          _MiniButton(
              icon: player.playWhenReady ? Icons.pause : Icons.play_arrow,
              label: player.playWhenReady ? tr('Pause') : tr('Play'),
              busy: player.buffering,
              onTap: () => unawaited(player.toggle())),
          if (!compact)
            _MiniButton(
                icon: Icons.skip_next,
                label: tr('Next'),
                onTap: () => unawaited(player.next())),
        ];
        return Container(
          decoration: BoxDecoration(
            color: const Color(0xEE1C1C1C),
            borderRadius: BorderRadius.circular(bar ? 18 : 30),
            border: Border.all(color: Colors.white12),
            boxShadow: GlassBlur.shadows(const [
              BoxShadow(color: Colors.black54, blurRadius: 18, spreadRadius: 2)
            ]),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(bar ? 18 : 30),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Row(children: [
                Expanded(
                  child: MusicTile(
                    radius: bar ? 18 : 30,
                    onTap: () => unawaited(openNowPlaying(context)),
                    padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
                    builder: (context, focused) => Row(children: [
                      MusicArt(
                          url: song.thumbnailAt(120),
                          size: bar ? 50 : 46,
                          radius: bar ? 10 : 23),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(song.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    fontSize: 16.5,
                                    color: Colors.white,
                                    fontWeight: FontWeight.w500)),
                            Text(song.artistLine,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    fontSize: 14, color: MusicStyle.muted)),
                          ],
                        ),
                      ),
                    ]),
                  ),
                ),
                ...controls,
                const SizedBox(width: 6),
              ]),
              // The song's progress along the bottom edge.
              ValueListenableBuilder<int>(
                valueListenable: player.tick,
                builder: (context, _, __) {
                  final total = player.duration ?? song.duration;
                  final fraction = total == null || total.inMilliseconds <= 0
                      ? 0.0
                      : (player.position.inMilliseconds / total.inMilliseconds)
                          .clamp(0.0, 1.0);
                  return LinearProgressIndicator(
                    value: fraction,
                    minHeight: 2.5,
                    color: accent,
                    backgroundColor: Colors.transparent,
                  );
                },
              ),
            ]),
          ),
        );
      },
    );
  }
}

class _MiniButton extends StatelessWidget {
  const _MiniButton(
      {required this.icon,
      required this.label,
      required this.onTap,
      this.busy = false});

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool busy;

  @override
  Widget build(BuildContext context) => Tooltip(
        message: label,
        child: MusicTile(
          onTap: onTap,
          radius: 24,
          padding: const EdgeInsets.all(8),
          builder: (context, focused) => SizedBox(
            width: 32,
            height: 32,
            child: busy
                ? const Padding(
                    padding: EdgeInsets.all(5),
                    child: CircularProgressIndicator(
                        strokeWidth: 2.2, color: Colors.white))
                : Icon(icon, size: 30, color: Colors.white),
          ),
        ),
      );
}
