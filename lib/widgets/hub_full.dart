// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

/// Media Hub look "Full picture" (owner, 2026-12-21: "The picture is your
/// page the trailer should play in the picture similar to the IPTV detail
/// page"): the title the remote is on fills the screen, its logo, facts and
/// plot at the left, one row of whole 16:9 cards along the bottom and the
/// next row's name under it. Never a row or a card cut in half.
///
/// The screen changes once the remote rests, picture and words together, and
/// only when the new picture is in memory: moving along a row costs the row
/// alone ([HubSliceRow] lays its cards out again, nothing is rebuilt).
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:flutter/material.dart';

import '../models/cyberpunk_palette.dart';
import '../utils/eclipse_glow.dart';
import '../l10n/l10n.dart';
import '../models/archive_models.dart';
import '../utils/focus_look.dart';
import '../utils/image_urls.dart';
import 'baked_backdrop.dart';
import 'hd_network_image.dart';
import 'hold_to_activate.dart';
import 'hub_slices.dart';
import 'ink_layer.dart';
import 'trimmed_logo.dart';
import 'wide_card_art.dart';

/// What fills the screen: a title, or a collection's tile.
@immutable
class HubFullTitle {
  const HubFullTitle({
    required this.place,
    required this.id,
    required this.name,
    this.logo,
    this.facts = const [],
    this.rating,
    this.text,
    this.poster,
    this.art,
    this.waiting = false,
  });

  /// Its row's key, and its own id in it.
  final String place;
  final String id;
  final String name;
  final String? logo;
  final List<String> facts;
  final String? rating;
  final String? text;
  final String? poster;

  /// The wide picture, already in memory. Null = none ([poster] stands in),
  /// or still on its way ([waiting]).
  final String? art;
  final bool waiting;

  bool isSame(HubFullTitle other) => other.place == place && other.id == id;

  HubFullTitle withArt(String? art, {bool waiting = false}) => HubFullTitle(
      place: place,
      id: id,
      name: name,
      logo: logo,
      facts: facts,
      rating: rating,
      text: text,
      poster: poster,
      art: art,
      waiting: waiting);
}

/// Which title fills the screen: the one the remote rests on, once its picture
/// is in memory. It stays while the remote moves on.
class HubFullShow {
  /// At a quick pace only the cards move.
  static const rest = Duration(milliseconds: 350);

  /// Longest wait for the picture before the words change without it.
  static const patience = Duration(milliseconds: 900);

  final title = ValueNotifier<HubFullTitle?>(null);
  int _turn = 0;
  Timer? _timer;
  WideCardArt? _art;

  /// Nothing shows and nothing is on its way.
  bool get isEmpty => title.value == null && _art == null;

  /// [next] fills the screen after [after] ([patience] at most for its
  /// picture: that one follows).
  void show(BuildContext context, HubFullTitle next,
      {String? backdrop,
      Future<String?> Function()? otherBackdrop,
      String source = '',
      Duration after = rest}) {
    final turn = ++_turn;
    _timer?.cancel();
    final now = title.value;
    if (now != null && now.isSame(next)) {
      // Back on it (from its page: new progress): the picture is there.
      title.value = next.withArt(now.art, waiting: now.waiting);
      if (now.art != null) return;
      after = Duration.zero;
    }
    void load() {
      if (turn != _turn || !context.mounted) return;
      final art = WideCardArt.load(context,
          backdrop: backdrop,
          otherBackdrop: otherBackdrop,
          logo: next.logo,
          width: 280,
          decodeWidth: HdNetworkImage.screenDecodeWidth(
              context, MediaQuery.sizeOf(context).width),
          source: source);
      final before = _art;
      _art = art;
      void put({required bool waiting}) {
        if (turn != _turn) return;
        title.value =
            next.withArt(art.url, waiting: waiting && art.url == null);
        before?.release();
      }

      _timer = Timer(patience, () => put(waiting: true));
      art.ready.then((_) {
        if (turn != _turn) return;
        _timer?.cancel();
        put(waiting: false);
      });
    }

    if (after == Duration.zero) {
      load();
    } else {
      _timer = Timer(after, load);
    }
  }

  void _stop() {
    _turn++;
    _timer?.cancel();
    _art?.release();
    _art = null;
  }

  void clear() {
    _stop();
    title.value = null;
  }

  void dispose() {
    _stop();
    title.dispose();
  }
}

/// Dark enough for the words over a bright picture: the left, the foot (the
/// cards) and the bar at the top.
const List<Decoration> hubFullScrim = [
  BoxDecoration(
    gradient: LinearGradient(
      colors: [
        Color(0xEB08070A),
        Color(0xC708070A),
        Color(0x5908070A),
        Color(0x0008070A)
      ],
      stops: [0.0, 0.24, 0.45, 0.66],
    ),
  ),
  BoxDecoration(
    gradient: LinearGradient(
      begin: Alignment.bottomCenter,
      end: Alignment.topCenter,
      colors: [Color(0xFF08070A), Color(0xD908070A), Color(0x0008070A)],
      stops: [0.04, 0.29, 0.54],
    ),
  ),
  BoxDecoration(
    gradient: LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [Color(0xD108070A), Color(0x6B08070A), Color(0x0008070A)],
      stops: [0.0, 0.11, 0.24],
    ),
  ),
];

/// The page's background: the title's picture, its trailer over it.
class HubFullPicture extends StatelessWidget {
  const HubFullPicture({super.key, required this.shown, required this.video});
  final ValueListenable<HubFullTitle?> shown;

  /// The title's trailer, nothing until it is found.
  final Widget Function(HubFullTitle title) video;

  static const changeFor = Duration(milliseconds: 350);

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
        valueListenable: shown,
        builder: (context, title, _) => Stack(fit: StackFit.expand, children: [
          const ColoredBox(color: Color(0xFF08070A)),
          RepaintBoundary(
            child: AnimatedSwitcher(
              duration: changeFor,
              // The new picture comes in over the old one, which stays as it
              // is until then: no dip to black, one fading layer.
              switchOutCurve: const Threshold(0),
              layoutBuilder: (current, previous) => Stack(
                  fit: StackFit.expand,
                  children: [...previous, if (current != null) current]),
              child: title == null
                  ? const SizedBox.expand(key: ValueKey('none'))
                  : _Picture(
                      key: ValueKey(
                          (title.place, title.id, title.art, title.waiting)),
                      title: title),
            ),
          ),
          if (title != null) video(title),
          const BakedBackdrop(layers: hubFullScrim),
        ]),
      );
}

class _Picture extends StatelessWidget {
  const _Picture({super.key, required this.title});
  final HubFullTitle title;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final art = title.art;
    if (art != null) {
      return HdNetworkImage(
        url: art,
        kind: ImageKind.backdrop,
        decodeWidth: HdNetworkImage.screenDecodeWidth(context, size.width),
        // Faces sit in the upper half.
        alignment: const Alignment(0, -0.6),
        fadeInDuration: Duration.zero,
        errorWidget: (_) => _poster(context, size),
      );
    }
    return _poster(context, size);
  }

  /// No wide picture: the whole poster at the right over a dim soft copy of
  /// itself (decoded 24 px wide and stretched: no live blur).
  Widget _poster(BuildContext context, Size size) {
    final url = title.poster;
    if (url == null || url.isEmpty) return const SizedBox.expand();
    final height = size.height * 0.52;
    return Stack(fit: StackFit.expand, children: [
      HdNetworkImage(
        url: url,
        kind: ImageKind.poster,
        decodeWidth: 24,
        fadeInDuration: Duration.zero,
        errorWidget: (_) => const SizedBox.shrink(),
      ),
      const ColoredBox(color: Color(0x99000000)),
      if (!title.waiting)
        Positioned(
          right: HubSliceMetrics.side + 27,
          top: size.height * 0.13,
          height: height,
          width: height * 2 / 3,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(HubSliceMetrics.radius),
            child: HdNetworkImage(
              url: url,
              kind: ImageKind.poster,
              decodeWidth: HdNetworkImage.cardDecodeWidth(
                  context, height * 2 / 3,
                  oversample: 1),
              errorWidget: (_) => const SizedBox.shrink(),
            ),
          ),
        ),
    ]);
  }
}

/// The title's logo (or name), facts and two lines of plot.
class HubFullInfo extends StatelessWidget {
  const HubFullInfo({super.key, required this.shown});
  final ValueListenable<HubFullTitle?> shown;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final s = math
        .min(size.width / 960, size.height / 540)
        .clamp(1.0, 1.7)
        .toDouble();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: HubSliceMetrics.side),
      child: ValueListenableBuilder(
        valueListenable: shown,
        builder: (context, title, _) => AnimatedSwitcher(
          duration: HubFullPicture.changeFor,
          // Two titles' words over each other can't be read: the old ones go
          // at once.
          switchOutCurve: const Threshold(1),
          layoutBuilder: (current, previous) => Stack(
              alignment: Alignment.bottomLeft,
              children: [...previous, if (current != null) current]),
          child: title == null
              ? const SizedBox.shrink()
              : FittedBox(
                  key: ValueKey((title.place, title.id)),
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.bottomLeft,
                  child: ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: 420 * s),
                      child: _words(context, title, s)),
                ),
        ),
      ),
    );
  }

  Widget _words(BuildContext context, HubFullTitle title, double s) {
    final name = Text(title.name,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
            color: Colors.white,
            fontSize: 40 * s,
            height: 1.02,
            letterSpacing: -0.5,
            fontWeight: FontWeight.w800));
    final logo = title.logo;
    final fact = TextStyle(
        color: Colors.white, fontSize: 15 * s, fontWeight: FontWeight.w500);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (logo == null || logo.isEmpty)
          name
        else
          TrimmedLogo(
              key: ValueKey(logo),
              url: logo,
              height: 96 * s,
              maxWidth: 280 * s,
              avoidDark: true,
              loading: SizedBox(height: 96 * s),
              fallback: name),
        SizedBox(height: 11 * s),
        Row(mainAxisSize: MainAxisSize.min, children: [
          if (title.rating case final rating?) ...[
            Icon(Icons.star_rounded,
                color: Theme.of(context).colorScheme.primary, size: 18 * s),
            SizedBox(width: 3 * s),
            Text(rating, style: fact),
            if (title.facts.isNotEmpty) Text('  ·  ', style: fact),
          ],
          Flexible(
              child: Text(title.facts.join('  ·  '),
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: fact)),
        ]),
        if (title.text case final text? when text.isNotEmpty) ...[
          SizedBox(height: 7 * s),
          Text(text,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  color: const Color(0xFFE4DDCF),
                  fontSize: 14 * s,
                  height: 1.4)),
        ],
      ],
    );
  }
}

/// A 16:9 card at the foot of its slot: the slot of the title the remote is
/// on is wider, so its card is larger ([HubSliceMetrics.full]).
class HubFullCard extends StatefulWidget {
  const HubFullCard({
    super.key,
    required this.metrics,
    required this.label,
    required this.focusNode,
    required this.picture,
    required this.onTap,
    required this.onFocusGained,
    this.onHold,
    this.onSelect,
    this.selectFirst = false,
    this.showName = true,
    this.movingPicture,
    this.progress,
    this.tag,
    this.tagStrong = false,
    this.favorite = false,
  });

  final HubSliceMetrics metrics;
  final String label;
  final FocusNode focusNode;
  final Widget picture;
  final VoidCallback onTap;
  final VoidCallback onFocusGained;
  final VoidCallback? onHold;

  /// Mouse and touch: the first press shows the title, the second opens it.
  final bool selectFirst;
  final VoidCallback? onSelect;

  /// Off for a tile whose cover already says it.
  final bool showName;

  /// A tile's animated picture, played while the remote is on it.
  final String? movingPicture;
  final double? progress;
  final String? tag;
  final bool tagStrong;
  final bool favorite;

  @override
  State<HubFullCard> createState() => _HubFullCardState();
}

class _HubFullCardState extends State<HubFullCard> {
  bool _focused = false;

  void _press() {
    if (!widget.selectFirst || _focused) {
      widget.onTap();
      return;
    }
    widget.onSelect?.call();
    widget.focusNode.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final radius = BorderRadius.circular(HubSliceMetrics.radius);
    final progress = widget.progress;
    final foot = widget.showName || progress != null;
    final card = Padding(
      padding: EdgeInsets.only(right: widget.metrics.gap),
      child: Align(
        alignment: Alignment.bottomCenter,
        child: AspectRatio(
          aspectRatio: 16 / 9,
          child: InkLayer(
            child: InkWell(
              focusNode: widget.focusNode,
              borderRadius: radius,
              focusColor: Colors.transparent,
              hoverColor: Colors.white10,
              onTap: _press,
              onFocusChange: (f) {
                setState(() => _focused = f);
                if (f) widget.onFocusGained();
              },
              child: Container(
                foregroundDecoration: _focused
                    ? EclipseGlow.over(
                        context,
                        artwork: true,
                        BoxDecoration(
                            borderRadius: radius,
                            border: Border.all(
                                color: FocusLook.of(context)
                                    ? Colors.white
                                    : scheme.primary,
                                width: 3)))
                    : null,
                decoration: BoxDecoration(
                    color: const Color(0xFF17140F), borderRadius: radius),
                clipBehavior: Clip.antiAlias,
                child: Stack(fit: StackFit.expand, children: [
                  widget.picture,
                  // On its own layer: each new frame would repaint the row.
                  if (widget.movingPicture case final url? when _focused)
                    RepaintBoundary(
                      child: HdNetworkImage(
                        key: ValueKey(url),
                        url: url,
                        kind: ImageKind.backdrop,
                        decodeWidth: HdNetworkImage.cardDecodeWidth(
                            context, widget.metrics.open,
                            oversample: 1),
                        fadeInDuration: const Duration(milliseconds: 200),
                        errorWidget: (_) => const SizedBox.shrink(),
                      ),
                    ),
                  if (foot)
                    const DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.bottomCenter,
                          end: Alignment.topCenter,
                          colors: [Color(0xEB08070A), Color(0x1F08070A)],
                          stops: [0, .62],
                        ),
                      ),
                    ),
                  if (foot)
                    Positioned(
                      left: 9,
                      right: 9,
                      bottom: 8,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (widget.showName)
                            Text(widget.label,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 13,
                                    height: 1.12,
                                    letterSpacing: -0.1,
                                    fontWeight: FontWeight.w600)),
                          if (progress != null) ...[
                            const SizedBox(height: 5),
                            HubProgressBar(
                                value: progress,
                                color: scheme.primary,
                                height: 3),
                          ],
                        ],
                      ),
                    ),
                  if (widget.tag case final tag?)
                    Positioned(
                        left: 7,
                        top: 7,
                        right: 7,
                        child: Align(
                            alignment: Alignment.topLeft,
                            child: HubTag(
                                text: tag,
                                strong: widget.tagStrong,
                                scheme: scheme)))
                  else if (widget.favorite)
                    const Positioned(
                        left: 8,
                        top: 8,
                        child: Icon(Icons.star, color: vesperGold, size: 16)),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
    return Semantics(
      label: widget.label,
      button: true,
      child: widget.onHold == null
          ? card
          : HoldToActivate(
              onTap: widget.onTap, onHold: widget.onHold, child: card),
    );
  }
}

/// A title's picture on its card, decoded once at the larger size.
class HubFullCardPicture extends StatelessWidget {
  const HubFullCardPicture(
      {super.key, required this.meta, required this.width});
  final ArchiveMeta meta;
  final double width;

  @override
  Widget build(BuildContext context) {
    final decode =
        HdNetworkImage.cardDecodeWidth(context, width, oversample: 1);
    Widget poster(BuildContext _) {
      final url = meta.posterUrl;
      if (url == null || url.isEmpty) return const HubNoPicture();
      return HdNetworkImage(
        url: url,
        kind: ImageKind.poster,
        alignment: const Alignment(0, -0.5),
        decodeWidth: decode,
        fadeInDuration: const Duration(milliseconds: 200),
        errorWidget: (_) => const HubNoPicture(),
      );
    }

    final wide = HubBackdrops.pick(meta);
    if (wide == null) return poster(context);
    return HdNetworkImage(
      key: ValueKey(wide),
      url: wide,
      kind: ImageKind.backdrop,
      decodeWidth: decode,
      fadeInDuration: const Duration(milliseconds: 200),
      errorWidget: (c) {
        HubBackdrops.failed(wide);
        return poster(c);
      },
    );
  }
}

/// The page over the picture: the title's words, the row in use along the
/// bottom and the next row's name. One row at a time, so nothing is ever cut
/// in half. A mouse wheel, a swipe or a press on a name goes from row to row.
class HubFullStage extends StatefulWidget {
  const HubFullStage({
    super.key,
    required this.shown,
    required this.changes,
    required this.count,
    required this.at,
    required this.onRow,
    required this.nameOf,
    required this.rowBuilder,
    required this.television,
  });
  final ValueListenable<HubFullTitle?> shown;

  /// Tells when [at] changed.
  final Listenable changes;
  final int count;
  final int Function() at;
  final void Function(int row) onRow;
  final String Function(int row) nameOf;
  final Widget Function(int row) rowBuilder;
  final bool television;

  @override
  State<HubFullStage> createState() => _HubFullStageState();
}

class _HubFullStageState extends State<HubFullStage> {
  DateTime _wheelAt = DateTime(2000);

  void _step(int by) {
    final to = widget.at() + by;
    if (to >= 0 && to < widget.count) widget.onRow(to);
  }

  @override
  Widget build(BuildContext context) => Listener(
        // Over the picture too, where nothing else is under the pointer.
        behavior: HitTestBehavior.translucent,
        // One notch of the wheel, one row.
        onPointerSignal: (event) {
          if (event is! PointerScrollEvent) return;
          final d = event.scrollDelta;
          if (d.dy.abs() <= d.dx.abs()) return;
          final now = DateTime.now();
          if (now.difference(_wheelAt) < const Duration(milliseconds: 180)) {
            return;
          }
          _wheelAt = now;
          _step(d.dy > 0 ? 1 : -1);
        },
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onVerticalDragEnd: (d) {
            final v = d.primaryVelocity ?? 0;
            if (v.abs() > 200) _step(v < 0 ? 1 : -1);
          },
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(top: 4, bottom: 9),
                  child: HubFullInfo(shown: widget.shown),
                ),
              ),
              ListenableBuilder(
                listenable: widget.changes,
                builder: (context, _) {
                  final r = widget.at();
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      widget.rowBuilder(r),
                      const SizedBox(height: 6),
                      HubNextRow(
                          next: r + 1 < widget.count
                              ? widget.nameOf(r + 1)
                              : null,
                          onNext: () => _step(1),
                          previous: !widget.television && r > 0
                              ? widget.nameOf(r - 1)
                              : null,
                          onPrevious: () => _step(-1)),
                      SizedBox(
                          height: MediaQuery.sizeOf(context).height * 0.035),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      );
}

/// The row under this one, by name (and the one before it for a mouse or a
/// finger: [onPrevious]).
class HubNextRow extends StatelessWidget {
  const HubNextRow(
      {super.key, this.next, this.previous, this.onNext, this.onPrevious});
  final String? next, previous;
  final VoidCallback? onNext, onPrevious;

  static const height = 28.0;

  Widget _name(IconData icon, String text, VoidCallback? onTap) => Flexible(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 20, color: const Color(0xFFB3AB9B)),
            const SizedBox(width: 5),
            Flexible(
              child: Text(text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      color: Color(0xFFB3AB9B),
                      fontSize: 14,
                      fontWeight: FontWeight.w600)),
            ),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) => ExcludeFocus(
        child: SizedBox(
          height: height,
          child: Padding(
            padding:
                const EdgeInsets.symmetric(horizontal: HubSliceMetrics.side),
            child: Row(children: [
              if (next case final name?)
                _name(Icons.keyboard_arrow_down_rounded, name, onNext),
              if (previous case final name?) ...[
                if (next != null) const SizedBox(width: 26),
                _name(Icons.keyboard_arrow_up_rounded, name, onPrevious),
              ],
            ]),
          ),
        ),
      );
}

/// The Trailer mark while one plays in the picture.
class HubTrailerMark extends StatelessWidget {
  const HubTrailerMark({super.key, required this.playing});
  final ValueListenable<bool> playing;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
        valueListenable: playing,
        builder: (context, on, _) => !on
            ? const SizedBox.shrink()
            : Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.volume_up_rounded,
                    color: Theme.of(context).colorScheme.primary, size: 17),
                const SizedBox(width: 6),
                Text(tr('Trailer'),
                    style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13,
                        fontWeight: FontWeight.w600)),
              ]),
      );
}
