// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

/// News layout "Full picture" (owner, 2027-01-01, with a photo of a reader
/// app): the story the remote rests on behind the page, its words at the
/// left, one row of cards per topic along the bottom and the next row's name
/// under it. One card per event: "2 sources" when several of the viewer's
/// outlets have it ([groupStories]).
///
/// Cost (CLAUDE.md §10): a step draws the rows only. The picture and the
/// words change once the remote rests, and the picture only when it is in
/// memory; the darkening over it is baked ([BakedBackdrop]); every move is a
/// jump. A topic's feeds are read when its row is near, one topic at a time.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../l10n/l10n.dart';
import '../../services/news/news_groups.dart';
import '../../services/news/news_service.dart';
import '../../services/news/news_story.dart';
import '../../utils/desktop_platform.dart';
import '../../utils/eclipse_glow.dart';
import '../../utils/focus_look.dart';
import '../../widgets/baked_backdrop.dart';
import '../../widgets/desktop_row_scroller.dart';
import '../../widgets/hd_network_image.dart';
import 'news_labels.dart';

/// Room for the picture and a whole row: TVs, computers and tablets, as
/// Media Hub's Full picture. Anything smaller keeps the list.
bool newsFullFits(Size size) => size.width >= 700 && size.height >= 520;

double _scaleOf(Size size) =>
    math.min(size.width / 960, size.height / 540).clamp(1.0, 1.7).toDouble();

const _ground = Color(0xFF08070A);

/// Left (the words), bottom (the rows), top (the bar): solid where the
/// picture's own edges are, so they never show.
const List<Decoration> _scrim = [
  BoxDecoration(
    gradient: LinearGradient(
      colors: [
        Color(0xFF08070A),
        Color(0xFF08070A),
        Color(0xB308070A),
        Color(0x3308070A),
        Color(0x0008070A)
      ],
      stops: [0.0, 0.29, 0.44, 0.60, 0.74],
    ),
  ),
  BoxDecoration(
    gradient: LinearGradient(
      begin: Alignment.bottomCenter,
      end: Alignment.topCenter,
      colors: [
        Color(0xFF08070A),
        Color(0xFF08070A),
        Color(0x8008070A),
        Color(0x0008070A)
      ],
      stops: [0.0, 0.22, 0.40, 0.58],
    ),
  ),
  BoxDecoration(
    gradient: LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [Color(0x9908070A), Color(0x0008070A)],
      stops: [0.0, 0.2],
    ),
  ),
];

/// The page's background: the picture of the story in [shown].
class NewsFullPicture extends StatefulWidget {
  const NewsFullPicture({super.key, required this.shown});

  final ValueNotifier<NewsGroup?> shown;

  @override
  State<NewsFullPicture> createState() => _NewsFullPictureState();
}

class _NewsFullPictureState extends State<NewsFullPicture> {
  /// Part of the screen the picture covers, from the top right: feeds carry
  /// pictures of 400-1200 px, too few for a whole TV.
  static const _across = 0.72;
  static const _down = 0.80;

  String? _url;
  int _turn = 0;

  @override
  void initState() {
    super.initState();
    widget.shown.addListener(_next);
    WidgetsBinding.instance.addPostFrameCallback((_) => _next());
  }

  @override
  void dispose() {
    _turn++;
    widget.shown.removeListener(_next);
    super.dispose();
  }

  ImageProvider _provider(String url) => ResizeImage(NetworkImage(url),
      width: HdNetworkImage.screenDecodeWidth(
          context, MediaQuery.sizeOf(context).width * _across));

  void _next() {
    if (!mounted) return;
    final turn = ++_turn;
    final url = widget.shown.value?.imageUrl;
    if (url == _url) return;
    void put(String? url) {
      if (mounted && turn == _turn) setState(() => _url = url);
    }

    if (url == null) {
      put(null);
      return;
    }
    var failed = false;
    unawaited(precacheImage(_provider(url), context,
            onError: (_, __) => failed = true)
        .then((_) => put(failed ? null : url)));
  }

  @override
  Widget build(BuildContext context) {
    final url = _url;
    return Stack(fit: StackFit.expand, children: [
      const ColoredBox(color: _ground),
      Align(
        alignment: Alignment.topRight,
        child: FractionallySizedBox(
          widthFactor: _across,
          heightFactor: _down,
          child: RepaintBoundary(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 300),
              // The new picture comes in over the old one: no dip to black.
              switchOutCurve: const Threshold(0),
              layoutBuilder: (current, previous) => Stack(
                  fit: StackFit.expand,
                  children: [...previous, if (current != null) current]),
              child: url == null
                  ? const ColoredBox(key: ValueKey('none'), color: _ground)
                  : Image(
                      key: ValueKey(url),
                      image: _provider(url),
                      fit: BoxFit.cover,
                      // Faces sit in the upper half.
                      alignment: const Alignment(0, -0.5),
                      errorBuilder: (_, __, ___) =>
                          const ColoredBox(color: _ground)),
            ),
          ),
        ),
      ),
      const BakedBackdrop(layers: _scrim),
    ]);
  }
}

/// The words and the rows. [focusNode] is the page's (one node: a card
/// scrolled out of its lazy row can never be asked for focus).
class NewsFullPage extends StatefulWidget {
  const NewsFullPage({
    super.key,
    required this.service,
    required this.outletId,
    required this.region,
    required this.ready,
    required this.focusNode,
    required this.shown,
    required this.margin,
    required this.words,
    required this.onUp,
    required this.onOpen,
    required this.onHide,
  });

  final NewsService service;

  /// The filters' choice; null = all of them.
  final String? outletId;
  final String? region;

  /// The outlets are known (before that an empty page is still loading).
  final bool ready;
  final FocusNode focusNode;
  final ValueNotifier<NewsGroup?> shown;
  final double margin;

  /// Off while the filters have their place.
  final bool words;
  final VoidCallback onUp;
  final void Function(NewsGroup group) onOpen;
  final void Function(NewsStory story) onHide;

  @override
  State<NewsFullPage> createState() => NewsFullPageState();
}

class NewsFullPageState extends State<NewsFullPage> {
  /// At a quick pace only the cards move.
  static const rest = Duration(milliseconds: 250);

  /// The row in use and the two under it.
  static const _ahead = 3;

  final _rows = ScrollController();
  final _ok = NewsOkPress();
  final Map<String, int> _at = {};
  final Map<String, ({List<NewsStory> of, String pins, List<NewsGroup> groups})>
      _groups = {};
  final Set<String> _asked = {};
  int _row = 0;
  double _extent = 0;
  bool _loading = false;
  Timer? _rest;
  DateTime _wheelAt = DateTime(2000);

  NewsService get _news => widget.service;

  @override
  void initState() {
    super.initState();
    widget.focusNode.addListener(_focusChanged);
    _later();
  }

  @override
  void didUpdateWidget(NewsFullPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.outletId != widget.outletId ||
        oldWidget.region != widget.region) {
      _row = 0;
      _at.clear();
      _asked.clear();
      _groups.clear();
      if (_rows.hasClients) _rows.jumpTo(0);
    }
    _later();
  }

  @override
  void dispose() {
    _rest?.cancel();
    _ok.reset();
    widget.focusNode.removeListener(_focusChanged);
    _rows.dispose();
    super.dispose();
  }

  void _focusChanged() {
    if (!widget.focusNode.hasFocus) _ok.reset();
    if (mounted) setState(() {});
  }

  /// After this frame: loading tells its listeners at once, and this page is
  /// built by one of them.
  void _later() => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        unawaited(_load());
        _show();
      });

  List<NewsStory>? _storiesOf(String topic) =>
      _news.stories(widget.outletId, topic, region: widget.region);

  /// One row per topic the viewer shows that an outlet has a feed for; a
  /// topic that turned out empty goes.
  List<String> _topics() {
    final only = widget.outletId;
    final outlets = [
      for (final o in _news.outletsOf(widget.region))
        if (only == null || o.id == only) o
    ];
    return [
      for (final t in _news.prefs.shownTopics)
        if (outlets.any((o) => o.feeds[t] != null))
          if (_storiesOf(t)?.isNotEmpty ?? true) t,
    ];
  }

  List<NewsGroup>? _groupsOf(String topic) {
    final stories = _storiesOf(topic);
    if (stories == null) return null;
    final pinned =
        topic == 'top' && widget.outletId == null && widget.region == null
            ? _news.pinned()
            : const <NewsStory>[];
    final pins = pinned.map((s) => s.key).join('\n');
    final kept = _groups[topic];
    if (kept != null && identical(kept.of, stories) && kept.pins == pins) {
      return kept.groups;
    }
    final keys = {for (final p in pinned) p.key};
    final groups = groupStories(
        [...pinned, ...stories.where((s) => !keys.contains(s.key))],
        now: DateTime.now(), pinned: keys);
    _groups[topic] = (of: stories, pins: pins, groups: groups);
    return groups;
  }

  /// The rows near the remote, the one in use first, one at a time.
  Future<void> _load() async {
    if (_loading) return;
    _loading = true;
    try {
      while (mounted) {
        final topics = _topics();
        final next = topics
            .skip(math.min(_row, math.max(0, topics.length - 1)))
            .take(_ahead)
            .where((t) => _storiesOf(t) == null && !_asked.contains(t))
            .firstOrNull;
        if (next == null) break;
        _asked.add(next);
        await _news.load(widget.outletId, next, region: widget.region);
      }
    } finally {
      _loading = false;
    }
  }

  /// Refresh: the rows near the remote now, the others when it gets there.
  Future<void> refresh() async {
    final topics = _topics();
    final near = topics.skip(_row).take(_ahead).toList();
    for (final t in topics) {
      if (!near.contains(t)) {
        _news.forget(widget.outletId, t, region: widget.region);
      }
    }
    _asked.clear();
    for (final t in near) {
      if (!mounted) return;
      await _news.load(widget.outletId, t, region: widget.region, force: true);
    }
  }

  NewsGroup? get _current {
    final topics = _topics();
    if (topics.isEmpty) return null;
    final topic = topics[_row.clamp(0, topics.length - 1)];
    final groups = _groupsOf(topic);
    if (groups == null || groups.isEmpty) return null;
    return groups[(_at[topic] ?? 0).clamp(0, groups.length - 1)];
  }

  /// The words and the picture follow once the remote rests (at once on an
  /// empty page).
  void _show() {
    final now = _current;
    if (now == null || identical(now, widget.shown.value)) return;
    _rest?.cancel();
    if (widget.shown.value == null) {
      widget.shown.value = now;
      return;
    }
    _rest = Timer(rest, () {
      if (mounted) widget.shown.value = _current ?? widget.shown.value;
    });
  }

  void _toRow(int row) {
    final topics = _topics();
    if (row < 0 || row >= topics.length || row == _row) return;
    setState(() => _row = row);
    if (_rows.hasClients) _rows.jumpTo(row * _extent);
    unawaited(_load());
    _show();
  }

  void _toCard(String topic, int card) {
    final groups = _groupsOf(topic) ?? const <NewsGroup>[];
    if (card < 0 || card >= groups.length || card == (_at[topic] ?? 0)) return;
    setState(() => _at[topic] = card);
    _show();
  }

  /// A press with the mouse or a finger: shows the story, again = opens it.
  void _press(int row, String topic, int card) {
    final groups = _groupsOf(topic) ?? const <NewsGroup>[];
    if (card >= groups.length) return;
    final already = row == _row && card == (_at[topic] ?? 0);
    widget.focusNode.requestFocus();
    if (already) {
      widget.onOpen(groups[card]);
      return;
    }
    setState(() => _at[topic] = card);
    _toRow(row);
    _show();
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (_ok.handle(event, onTap: () {
      if (_current case final g?) widget.onOpen(g);
    }, onHold: () {
      if (_current case final g?) widget.onHide(g.lead);
    })) {
      return KeyEventResult.handled;
    }
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final topics = _topics();
    final topic =
        topics.isEmpty ? null : topics[_row.clamp(0, topics.length - 1)];
    final card = topic == null ? 0 : _at[topic] ?? 0;
    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowUp:
        // A held Up stops on the first row, like the list.
        if (_row > 0) {
          _toRow(_row - 1);
        } else if (event is KeyDownEvent) {
          widget.onUp();
        }
      case LogicalKeyboardKey.arrowDown:
        _toRow(_row + 1);
      case LogicalKeyboardKey.arrowLeft:
        if (topic != null) _toCard(topic, card - 1);
      case LogicalKeyboardKey.arrowRight:
        if (topic != null) _toCard(topic, card + 1);
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final s = _scaleOf(size);
    final text = MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3);
    final look = _CardLook(s, text);
    _extent = look.rowExtent;
    final topics = _topics();
    if (_row >= topics.length) _row = math.max(0, topics.length - 1);
    return Focus(
      focusNode: widget.focusNode,
      autofocus: true,
      onKeyEvent: _key,
      child: topics.isEmpty
          ? Center(
              child: widget.ready
                  ? Text(tr('No stories here right now.'),
                      style: const TextStyle(color: Colors.white60))
                  : const CircularProgressIndicator())
          : Listener(
              behavior: HitTestBehavior.translucent,
              // One notch of the wheel, one row.
              onPointerSignal: (event) {
                if (event is! PointerScrollEvent) return;
                final d = event.scrollDelta;
                if (d.dy.abs() <= d.dx.abs()) return;
                final now = DateTime.now();
                if (now.difference(_wheelAt) <
                    const Duration(milliseconds: 180)) {
                  return;
                }
                _wheelAt = now;
                _toRow(_row + (d.dy > 0 ? 1 : -1));
              },
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onVerticalDragEnd: (d) {
                  final v = d.primaryVelocity ?? 0;
                  if (v.abs() > 200) _toRow(_row + (v < 0 ? 1 : -1));
                },
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: widget.words
                          ? _Words(
                              shown: widget.shown,
                              service: _news,
                              margin: widget.margin,
                              scale: s)
                          : const SizedBox.expand(),
                    ),
                    SizedBox(height: 14 * s),
                    SizedBox(
                      height: look.rowExtent + look.peek,
                      child: ListView.builder(
                        key: const ValueKey('news-rows'),
                        controller: _rows,
                        physics: const NeverScrollableScrollPhysics(),
                        itemExtent: look.rowExtent,
                        // The last row comes up like the others.
                        padding: EdgeInsets.only(bottom: look.peek),
                        itemCount: topics.length,
                        itemBuilder: (_, r) {
                          final topic = topics[r];
                          final groups = _groupsOf(topic);
                          final at = _at[topic] ?? 0;
                          return _TopicRow(
                            key: ValueKey('news-row-$topic'),
                            title: newsTopicLabel(topic),
                            groups: groups,
                            at: groups == null || groups.isEmpty
                                ? 0
                                : at.clamp(0, groups.length - 1),
                            current: r == _row,
                            focused: r == _row && widget.focusNode.hasFocus,
                            look: look,
                            margin: widget.margin,
                            service: _news,
                            onPress: (i) => _press(r, topic, i),
                            onHold: (i) => widget.onHide(groups![i].lead),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
    );
  }
}

/// A card's measures: rows are all the same height, whatever the titles.
class _CardLook {
  _CardLook(this.s, this.text)
      : width = 200 * s,
        gap = 14 * s,
        head = text.scale(17 * s) * 1.25 + 8 * s,
        words = text.scale(11.5 * s) * 1.3 + text.scale(13.5 * s) * 1.22 * 2;

  final double s;
  final TextScaler text;
  final double width;
  final double gap;

  /// The row's name.
  final double head;
  final double words;

  double get picture => width * 9 / 16;
  double get rowExtent => head + picture + 7 * s + words + 12 * s;

  /// How much of the next row shows: its name.
  double get peek => head - 2 * s;
}

class _TopicRow extends StatefulWidget {
  const _TopicRow({
    super.key,
    required this.title,
    required this.groups,
    required this.at,
    required this.current,
    required this.focused,
    required this.look,
    required this.margin,
    required this.service,
    required this.onPress,
    required this.onHold,
  });

  final String title;

  /// Null while it loads.
  final List<NewsGroup>? groups;
  final int at;
  final bool current;
  final bool focused;
  final _CardLook look;
  final double margin;
  final NewsService service;
  final void Function(int card) onPress;
  final void Function(int card) onHold;

  @override
  State<_TopicRow> createState() => _TopicRowState();
}

class _TopicRowState extends State<_TopicRow> {
  late final ScrollController _cards =
      ScrollController(initialScrollOffset: _offsetFor(widget.at));

  double get _step => widget.look.width + widget.look.gap;

  /// The card first in its row, as long as there are cards after it.
  double _offsetFor(int card) => card * _step;

  @override
  void didUpdateWidget(_TopicRow old) {
    super.didUpdateWidget(old);
    if (old.at == widget.at && old.look.width == widget.look.width) return;
    // Its place is known after the frame that made the row longer.
    WidgetsBinding.instance.addPostFrameCallback((_) => _reveal());
  }

  /// Keeps the card whole, with a part of its neighbour; a card already
  /// there doesn't move (a press with the mouse).
  void _reveal() {
    if (!mounted || !_cards.hasClients) return;
    final pos = _cards.position;
    final left = _offsetFor(widget.at);
    final right = left + widget.look.width;
    final room = widget.margin;
    final seen = pos.viewportDimension - widget.margin;
    double? to;
    if (left < pos.pixels + 1) {
      to = left - (widget.at > 0 ? room : 0);
    } else if (right + room > pos.pixels + seen) {
      to = right + room - seen;
    }
    if (to != null) _cards.jumpTo(to.clamp(0.0, pos.maxScrollExtent));
  }

  @override
  void dispose() {
    _cards.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final look = widget.look;
    final groups = widget.groups;
    final list = ListView.builder(
      controller: _cards,
      scrollDirection: Axis.horizontal,
      itemExtent: _step,
      padding: EdgeInsets.symmetric(horizontal: widget.margin),
      itemCount: groups?.length ?? 5,
      itemBuilder: (_, i) => groups == null
          ? _Waiting(look: look)
          : _StoryCard(
              group: groups[i],
              outlet:
                  widget.service.outletById(groups[i].lead.outletId)?.name ??
                      '',
              region: widget.service.regionNameOf(groups[i].lead.outletId),
              breaking: groups[i].stories.any(widget.service.isPinned),
              focused: widget.focused && i == widget.at,
              look: look,
              onTap: () => widget.onPress(i),
              onLongPress: () => widget.onHold(i),
            ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: look.head,
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: widget.margin),
            child: Text(widget.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textScaler: look.text,
                style: TextStyle(
                    color: widget.current ? Colors.white : Colors.white60,
                    fontSize: 17 * look.s,
                    height: 1.25,
                    fontWeight: FontWeight.w700)),
          ),
        ),
        Expanded(
          child: isDesktopTarget
              ? DesktopRowScroller(
                  controller: _cards, arrowHeight: look.picture, child: list)
              : list,
        ),
      ],
    );
  }
}

class _Waiting extends StatelessWidget {
  const _Waiting({required this.look});
  final _CardLook look;

  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.topLeft,
        child: Container(
          width: look.width,
          height: look.picture,
          decoration: BoxDecoration(
              color: const Color(0x14FFFFFF),
              borderRadius: BorderRadius.circular(_StoryCard.radius)),
        ),
      );
}

class _StoryCard extends StatelessWidget {
  const _StoryCard({
    required this.group,
    required this.outlet,
    required this.region,
    required this.breaking,
    required this.focused,
    required this.look,
    required this.onTap,
    required this.onLongPress,
  });

  static const radius = 10.0;

  final NewsGroup group;
  final String outlet;
  final String? region;
  final bool breaking;
  final bool focused;
  final _CardLook look;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final s = look.s;
    final corners = BorderRadius.circular(radius);
    final url = group.imageUrl;
    const none = ColoredBox(
        color: Color(0xFF1B191F),
        child: Icon(Icons.newspaper, color: Colors.white24, size: 34));
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return Padding(
      padding: EdgeInsets.only(right: look.gap),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        onLongPress: onLongPress,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: look.width,
              height: look.picture,
              clipBehavior: Clip.antiAlias,
              // Seen while the picture loads.
              decoration: BoxDecoration(
                  color: const Color(0xFF1B191F), borderRadius: corners),
              foregroundDecoration: focused
                  ? EclipseGlow.over(
                      context,
                      artwork: true,
                      BoxDecoration(
                          borderRadius: corners,
                          border: Border.all(
                              color: FocusLook.of(context)
                                  ? Colors.white
                                  : Theme.of(context).colorScheme.primary,
                              width: 3)))
                  : null,
              child: Stack(fit: StackFit.expand, children: [
                if (url == null)
                  none
                else
                  Image.network(url,
                      fit: BoxFit.cover,
                      alignment: const Alignment(0, -0.3),
                      // Decoded at its box size (CLAUDE.md §10 (6)).
                      cacheWidth: (look.width * dpr).round(),
                      errorBuilder: (_, __, ___) => none),
                if (breaking)
                  const Positioned(left: 7, top: 7, child: NewsBreakingTag()),
                if (group.sources > 1)
                  Positioned(
                    left: 7,
                    bottom: 7,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 7, vertical: 3),
                      decoration: BoxDecoration(
                          color: const Color(0xCC08070A),
                          borderRadius: BorderRadius.circular(6)),
                      child: Text(tr('{n} sources', {'n': group.sources}),
                          textScaler: look.text,
                          style: TextStyle(
                              color: Colors.white,
                              fontSize: 11 * s,
                              fontWeight: FontWeight.w600)),
                    ),
                  ),
              ]),
            ),
            SizedBox(height: 7 * s),
            Text(newsByline(outlet, region, group.lead.published),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textScaler: look.text,
                style: TextStyle(
                    color: Colors.white60, fontSize: 11.5 * s, height: 1.3)),
            Text(group.lead.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textScaler: look.text,
                style: TextStyle(
                    color: focused ? Colors.white : Colors.white70,
                    fontSize: 13.5 * s,
                    height: 1.22,
                    fontWeight: FontWeight.w600)),
          ],
        ),
      ),
    );
  }
}

/// Where it comes from, the headline and two lines, over the picture.
class _Words extends StatelessWidget {
  const _Words(
      {required this.shown,
      required this.service,
      required this.margin,
      required this.scale});

  final ValueNotifier<NewsGroup?> shown;
  final NewsService service;
  final double margin;
  final double scale;

  @override
  Widget build(BuildContext context) {
    final s = scale;
    final width = MediaQuery.sizeOf(context).width * 0.54;
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: margin),
      child: ValueListenableBuilder(
        valueListenable: shown,
        builder: (context, group, _) {
          if (group == null) return const SizedBox.expand();
          final lead = group.lead;
          String name(NewsStory s) =>
              service.outletById(s.outletId)?.name ?? '';
          final also = {
            for (final o in group.others)
              if (name(o).isNotEmpty) name(o)
          }.take(3).join(', ');
          return Align(
            alignment: Alignment.bottomLeft,
            child: FittedBox(
              key: const ValueKey('news-words'),
              fit: BoxFit.scaleDown,
              alignment: Alignment.bottomLeft,
              child: SizedBox(
                width: width,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      if (group.stories.any(service.isPinned)) ...[
                        const NewsBreakingTag(),
                        const SizedBox(width: 7),
                      ],
                      Flexible(
                        child: Text.rich(
                            TextSpan(children: [
                              TextSpan(
                                  text: name(lead),
                                  style: const TextStyle(
                                      color: Colors.white,
                                      fontWeight: FontWeight.w700)),
                              TextSpan(
                                  text: [
                                '',
                                if (service.regionNameOf(lead.outletId)
                                    case final r?)
                                  r,
                                if (newsAge(lead.published) case final a
                                    when a.isNotEmpty)
                                  a,
                                if (also.isNotEmpty)
                                  tr('Also at {outlets}', {'outlets': also}),
                              ].join('  ·  ')),
                            ]),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                color: Colors.white70, fontSize: 13 * s)),
                      ),
                    ]),
                    SizedBox(height: 7 * s),
                    Text(lead.title,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            color: Colors.white,
                            fontSize: 26 * s,
                            height: 1.12,
                            letterSpacing: -0.2,
                            fontWeight: FontWeight.w800)),
                    if (lead.summary.isNotEmpty) ...[
                      SizedBox(height: 8 * s),
                      Text(lead.summary,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              color: const Color(0xFFD8D5DE),
                              fontSize: 14 * s,
                              height: 1.38)),
                    ],
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
