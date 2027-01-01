import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../utils/eclipse_glow.dart';
import '../utils/text_direction.dart';
import '../l10n/l10n.dart';
import '../services/app_preferences.dart';
import '../utils/desktop_platform.dart';
import '../utils/reveal_on_screen.dart';
import 'glass_menu.dart';

import '../utils/image_urls.dart';
import 'hd_network_image.dart';
import 'hold_to_activate.dart';
import '../utils/refined_finish.dart';
import 'tv_dialog_option.dart';

/// Shared pieces of the series and movie detail pages
/// (`SeriesDetailScreen`, `MovieDetailScreen`): the pill buttons, metadata
/// chips, the fanart backdrop and the side poster — one look for both.

/// The app's standard focus look (see `_SelectableRow` in tv_home_screen):
/// black -> accent -> black diagonal sheen, `scheme.primary` border and a
/// soft glow. [selected] is the quieter persistent marker (active season,
/// favorited), [emphasized] the primary action's resting tint.
BoxDecoration detailFocusDecoration(
  ColorScheme scheme, {
  required bool focused,
  bool selected = false,
  bool emphasized = false,
  required double radius,
}) {
  return BoxDecoration(
    borderRadius: BorderRadius.circular(radius),
    gradient: focused
        ? LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Colors.black,
              Color.lerp(Colors.black, scheme.primaryContainer, 0.45)!,
              Colors.black,
            ],
            stops: const [0.0, 0.5, 1.0],
          )
        : null,
    color: focused
        ? null
        : emphasized
            ? Color.alphaBlend(
                scheme.primary.withValues(alpha: 0.22), Colors.black)
            : Colors.black.withValues(alpha: 0.45),
    border: Border.all(
      color: focused
          ? scheme.primary
          : (selected || emphasized)
              ? scheme.primary.withValues(alpha: 0.75)
              : Colors.white24,
      width: focused ? 2.5 : 1.2,
    ),
    boxShadow: GlassBlur.shadows(focused
        ? [
            BoxShadow(
                color: scheme.primary.withValues(alpha: 0.35), blurRadius: 10),
          ]
        : const []),
  );
}

/// The closest of [nodes] on the next wrapped button row below (`down`) or
/// above the focused one, or null when it is already on the last / first
/// row. The detail pages' action rows are a `Wrap` with explicit D-pad
/// handling, so Up/Down must pick the row themselves.
FocusNode? detailNodeInRow(List<FocusNode> nodes, {required bool down}) {
  final current = nodes.where((n) => n.hasFocus).firstOrNull;
  if (current == null || current.context == null) return null;
  final from = current.rect;
  FocusNode? best;
  var bestDy = double.infinity, bestDx = double.infinity;
  for (final n in nodes) {
    if (n == current || n.context == null) continue;
    final r = n.rect;
    final dy = down ? r.center.dy - from.bottom : from.top - r.center.dy;
    if (dy <= 0) continue; // same row or the wrong way
    final dx = (r.center.dx - from.center.dx).abs();
    if (dy < bestDy - 1 || (dy <= bestDy + 1 && dx < bestDx)) {
      best = n;
      bestDy = dy;
      bestDx = dx;
    }
  }
  return best;
}

/// The [DetailPillButton]s under this are small round icons with their name
/// under the one the remote is on; only the emphasized one (Play) keeps its
/// words beside its icon. Owner, 2026-12-21, on a Media Hub film's seven big
/// pills on four lines: "make the detailed page cleaner too. Those options
/// are way too big", then "fix everywhere": the film page, the show page
/// and the IPTV movie page.
class DetailRoundActions extends InheritedWidget {
  const DetailRoundActions(
      {super.key,
      this.namesShown = false,
      this.gap = 12,
      required super.child});

  /// Every name shows (by touch nothing has the focus to show it).
  final bool namesShown;

  /// After each button, part of the button: one that isn't there (no
  /// trailer) leaves no hole.
  final double gap;

  /// The page's buttons in a line (it can wrap), names shown by touch. On a
  /// phone Play has a line of its own and the others an even grid under it.
  static Widget line(BuildContext context,
      {required double scale,
      required bool narrow,
      required List<Widget> children}) {
    final first = children.firstOrNull;
    final apart = narrow &&
        children.length > 1 &&
        first is DetailPillButton &&
        first.emphasized;
    final wrap = Wrap(
        runSpacing: (narrow ? 4 : 10) * scale,
        children: apart ? children.sublist(1) : children);
    return DetailRoundActions(
        namesShown: narrow || _touch(context),
        gap: (narrow ? 4 : 12) * scale,
        child: !apart
            ? wrap
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [first, SizedBox(height: 12 * scale), wrap]));
  }

  /// iPhone / iPad, or an Android device that isn't a TV.
  static bool _touch(BuildContext context) =>
      isIosTarget ||
      (defaultTargetPlatform == TargetPlatform.android &&
          !(context.read<AppPreferences?>()?.isTelevision ?? false));

  static DetailRoundActions? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DetailRoundActions>();

  @override
  bool updateShouldNotify(DetailRoundActions old) =>
      old.namesShown != namesShown || old.gap != gap;
}

/// One of a title page's rarely used actions ([DetailMoreButton]).
typedef DetailMoreAction = ({
  IconData icon,
  String label,
  VoidCallback onPressed
});

/// What a title page's line has no room for: a single action is its own
/// button, several are a menu under More.
class DetailMoreButton extends StatelessWidget {
  const DetailMoreButton(
      {super.key,
      required this.focusNode,
      required this.title,
      required this.actions,
      required this.scale,
      this.onFocused})
      : assert(actions.length > 0);
  final FocusNode focusNode;
  final String title;
  final List<DetailMoreAction> actions;
  final double scale;
  final VoidCallback? onFocused;

  Future<void> _menu(BuildContext context) async {
    final picked = await showGlassMenu<int>(
      context: context,
      builder: (dialogContext) => SwallowHeldActivate(
        child: GlassMenuDialog(
          title: Text(title),
          children: [
            for (final (i, action) in actions.indexed)
              TvDialogOption(
                autofocus: i == 0,
                onPressed: () => Navigator.of(dialogContext).pop(i),
                child: Text(action.label),
              ),
          ],
        ),
      ),
    );
    if (!context.mounted) return;
    focusNode.requestFocus();
    if (picked != null) actions[picked].onPressed();
  }

  @override
  Widget build(BuildContext context) {
    final one = actions.length == 1 ? actions.single : null;
    return DetailPillButton(
      focusNode: focusNode,
      icon: one?.icon ?? Icons.more_horiz_rounded,
      label: one?.label ?? tr('More'),
      scale: scale,
      onPressed: one?.onPressed ?? () => _menu(context),
      onFocused: onFocused,
    );
  }
}

/// A title's facts as one quiet line (rating, year, length, genres), not a
/// box round every word; only [badges] (4K DV, Watched) keep their box.
class DetailFacts extends StatelessWidget {
  const DetailFacts(
      {super.key,
      this.rating,
      required this.facts,
      this.badges = const [],
      this.source,
      this.scale = 1,
      this.maxLines = 1});
  final String? rating;
  final List<String> facts;
  final List<String> badges;

  /// Where a Media Hub title comes from, dimmer, last.
  final String? source;
  final double scale;
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    final s = scale;
    final rating = this.rating;
    final source = this.source;
    final line = Text.rich(
      TextSpan(children: [
        if (rating != null) ...[
          WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Icon(Icons.star_rounded,
                  size: 18 * s, color: Theme.of(context).colorScheme.primary)),
          TextSpan(
              text: ' $rating',
              style: const TextStyle(fontWeight: FontWeight.w700)),
          if (facts.isNotEmpty) const TextSpan(text: '  ·  '),
        ],
        TextSpan(text: facts.join('  ·  ')),
        if (source != null)
          TextSpan(
              text: rating == null && facts.isEmpty ? source : '  ·  $source',
              style: const TextStyle(color: Colors.white54)),
      ]),
      maxLines: maxLines,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
          color: Colors.white,
          fontSize: 14.5 * s,
          fontWeight: FontWeight.w500,
          shadows: GlassBlur.shadows(
              const [Shadow(color: Colors.black, blurRadius: 8)])),
    );
    if (badges.isEmpty) return line;
    return Row(mainAxisSize: MainAxisSize.min, children: [
      if (rating != null || facts.isNotEmpty || source != null) ...[
        Flexible(child: line),
        SizedBox(width: 10 * s),
      ],
      for (final badge in badges)
        Padding(
            padding: EdgeInsets.only(right: 6 * s),
            child: DetailMetaChip(scale: s, label: badge)),
    ]);
  }
}

class DetailPillButton extends StatefulWidget {
  const DetailPillButton({
    super.key,
    required this.focusNode,
    required this.onPressed,
    required this.scale,
    this.icon,
    this.label,
    this.emphasized = false,
    this.selected = false,
    this.compact = false,
    this.onFocused,
    this.onHold,
  });

  final FocusNode focusNode;
  final VoidCallback onPressed;
  final double scale;
  final IconData? icon;
  final String? label;
  final bool emphasized;
  final bool selected;
  final bool compact;
  final VoidCallback? onFocused;
  final VoidCallback? onHold;

  /// How wide a pill with an icon and [label] comes out (not [compact]), for
  /// a row that has to know whether its words fit.
  static double labelledWidth(BuildContext context, String label, double s) =>
      62 * s + 5 + _boldWidth(context, label, 14.5 * s);

  /// The label's width in bold (focused): the label always takes at least
  /// this, so focusing never widens the pill.
  static double _boldWidth(
      BuildContext context, String label, double fontSize) {
    final painter = TextPainter(
      text: TextSpan(
          text: label,
          style: DefaultTextStyle.of(context).style.merge(
              TextStyle(fontSize: fontSize, fontWeight: FontWeight.bold))),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final w = painter.width.ceilToDouble();
    painter.dispose();
    return w;
  }

  @override
  State<DetailPillButton> createState() => _DetailPillButtonState();
}

class _DetailPillButtonState extends State<DetailPillButton> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final actions = DetailRoundActions.maybeOf(context);
    final round = actions != null && !widget.emphasized && widget.icon != null;
    final s = widget.scale * (actions == null ? 1 : 0.9);
    final radius = 22 * s;
    final fg = (_focused || widget.selected) ? scheme.primary : Colors.white;
    final iconColor = _focused
        ? scheme.tertiary
        : (widget.emphasized || widget.selected)
            ? scheme.primary
            : Colors.white;
    final label = round ? null : widget.label;
    final button = Material(
      type: MaterialType.transparency,
      child: InkWell(
        focusNode: widget.focusNode,
        borderRadius: BorderRadius.circular(radius),
        focusColor: Colors.transparent,
        highlightColor: Colors.transparent,
        hoverColor: Colors.white10,
        onTap: widget.onPressed,
        onFocusChange: (f) {
          setState(() => _focused = f);
          if (f) widget.onFocused?.call();
        },
        child: Container(
          // + the border's growth (1.2 -> 2.5) when not focused, so focus
          // never changes the pill's size (see the label's Stack below).
          padding: EdgeInsets.symmetric(
            horizontal: (label == null ? 9 : (widget.compact ? 14 : 18)) * s +
                (_focused ? 0 : 1.3),
            vertical: (widget.compact ? 7 : 9) * s + (_focused ? 0 : 1.3),
          ),
          decoration: EclipseGlow.over(
              context,
              focused: _focused,
              detailFocusDecoration(scheme,
                  focused: _focused,
                  selected: widget.selected,
                  emphasized: widget.emphasized,
                  radius: radius)),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.icon != null)
                Icon(widget.icon, size: 20 * s, color: iconColor),
              if (widget.icon != null && label != null) SizedBox(width: 6 * s),
              if (label != null)
                // Always as wide as the bold (focused) label: a focused
                // pill that grew pushed its neighbour to the next row of
                // the Wrap (uzumaki, Fire TV, German: Trailer focused sent
                // Merkliste down, so Right / Down never reached it).
                Flexible(
                    child: ConstrainedBox(
                  constraints: BoxConstraints(
                      minWidth: DetailPillButton._boldWidth(
                          context, label, (widget.compact ? 13 : 14.5) * s)),
                  child: Text(
                    label,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: fg,
                      fontSize: (widget.compact ? 13 : 14.5) * s,
                      fontWeight:
                          (_focused || widget.selected || widget.emphasized)
                              ? FontWeight.bold
                              : FontWeight.w500,
                    ),
                  ),
                )),
            ],
          ),
        ),
      ),
    );
    final held = widget.onHold == null
        ? button
        : HoldToActivate(
            onTap: widget.onPressed, onHold: widget.onHold!, child: button);
    final gap = EdgeInsets.only(right: actions?.gap ?? 0);
    if (!round) {
      return actions == null ? held : Padding(padding: gap, child: held);
    }
    final name = widget.label ?? '';
    final all = actions.namesShown;
    final caption = Text(name,
        maxLines: all ? 2 : 1,
        overflow: TextOverflow.ellipsis,
        textAlign: TextAlign.center,
        style: TextStyle(
            color: _focused || widget.selected
                ? scheme.primary
                : Colors.white70,
            fontSize: all ? 11 : 12.5,
            height: 1.2,
            fontWeight: FontWeight.w600));
    return Semantics(
      label: name,
      button: true,
      child: Padding(padding: gap, child: Column(mainAxisSize: MainAxisSize.min, children: [
        // A mouse rests on it to read its name.
        if (isDesktopTarget && !all)
          Tooltip(message: name, excludeFromSemantics: true, child: held)
        else
          held,
        const SizedBox(height: 4),
        // The name's room is always there: nothing moves with the remote.
        if (all)
          SizedBox(width: 72, height: 28, child: ExcludeSemantics(child: caption))
        else
          SizedBox(
            width: 40 * s,
            height: 17,
            child: _focused
                ? ExcludeSemantics(
                    child: OverflowBox(
                        maxWidth: 280, minWidth: 0, child: caption))
                : null,
          ),
      ])),
    );
  }
}

class DetailMetaChip extends StatelessWidget {
  const DetailMetaChip({
    super.key,
    required this.scale,
    required this.label,
    this.leading,
    this.strong = false,
  });

  final double scale;
  final String label;
  final Widget? leading;
  final bool strong;

  @override
  Widget build(BuildContext context) {
    final s = scale;
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 8 * s, vertical: 3 * s),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(6 * s),
        border: Border.all(color: Colors.white24),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (leading != null) ...[leading!, SizedBox(width: 3 * s)],
          Text(
            label,
            style: TextStyle(
              color: strong ? Colors.white : Colors.white70,
              fontSize: 12 * s,
              fontWeight: strong ? FontWeight.bold : FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}

/// Fanart, darkened toward the text side and faded into the black page.
/// Plain gradients only — no blur (weak Fire Sticks). Without a landscape
/// image it's just a faint accent wash (the poster shows beside the title).
/// HD via [HdNetworkImage]: decode capped at the box's physical width
/// (max 1920 on Android).
class DetailBackdrop extends StatelessWidget {
  const DetailBackdrop(
      {super.key, required this.url, required this.fadeLeft, this.onFailed});

  final String? url;
  final bool fadeLeft;

  /// Called (during build) when [url] doesn't load.
  final ValueChanged<String>? onFailed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final url = this.url;
    final progress = DetailTrailerBackdrop.progressOf(context);
    if (url == null) {
      return Opacity(
          opacity: 1 - progress,
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topRight,
                end: Alignment.bottomLeft,
                colors: [
                  Color.alphaBlend(
                      scheme.primary.withValues(alpha: 0.16), Colors.black),
                  Colors.black,
                ],
              ),
            ),
          ));
    }
    return LayoutBuilder(builder: (context, c) {
      return RepaintBoundary(
        child: Stack(
          fit: StackFit.expand,
          children: [
            Opacity(
                opacity: 1 - progress,
                child: HdSwapImage(
                  url: url,
                  kind: ImageKind.backdrop,
                  decodeWidth:
                      HdNetworkImage.screenDecodeWidth(context, c.maxWidth),
                  alignment: Alignment.topCenter,
                  fadeInDuration: const Duration(milliseconds: 300),
                  onFailed:
                      onFailed == null ? null : () => onFailed!.call(url),
                )),
            if (fadeLeft)
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.centerLeft,
                    end: Alignment.centerRight,
                    colors: [
                      Colors.black,
                      Color(0xB3000000),
                      Color(0x00000000)
                    ],
                    stops: [0.0, 0.35, 0.75],
                  ),
                ),
              ),
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0x33000000), Color(0x00000000), Colors.black],
                  stops: [0.0, 0.35, 1.0],
                ),
              ),
            ),
          ],
        ),
      );
    });
  }
}

/// The side poster shown when there is no landscape backdrop.
class DetailPoster extends StatelessWidget {
  const DetailPoster({super.key, required this.url, required this.width});

  final String url;
  final double width;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      height: width * 1.5,
      decoration: BoxDecoration(
        color: Colors.grey.shade900,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.white24),
      ),
      clipBehavior: Clip.antiAlias,
      child: HdNetworkImage(
        url: url,
        kind: ImageKind.poster,
        decodeWidth:
            HdNetworkImage.cardDecodeWidth(context, width, oversample: 1),
        errorWidget: (_) =>
            const Icon(Icons.tv_rounded, color: Colors.white24, size: 40),
      ),
    );
  }
}

/// Keeps the existing readability gradients but replaces static artwork only
/// while a trailer fades in behind the detail content.
class DetailTrailerBackdrop extends InheritedWidget {
  const DetailTrailerBackdrop(
      {super.key,
      required this.playing,
      this.progress = 0,
      required super.child});
  final bool playing;
  final double progress;
  static double progressOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<DetailTrailerBackdrop>()
          ?.progress ??
      0;
  static bool active(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<DetailTrailerBackdrop>()
          ?.playing ??
      false;
  @override
  bool updateShouldNotify(DetailTrailerBackdrop oldWidget) =>
      oldWidget.playing != playing || oldWidget.progress != progress;
}

/// [preferred] when the description is cut and can take the remote (see
/// [DetailDescription]), else [fallback]: Up from the first button row.
FocusNode descriptionOr(FocusNode preferred, FocusNode fallback) =>
    preferred.canRequestFocus && (preferred.context?.mounted ?? false)
        ? preferred
        : fallback;

/// A detail page's description (plot), cut at [maxLines] with "…". Only
/// when it really is cut (TextPainter.didExceedMaxLines at its laid-out
/// width) it takes the remote: a focus ring + a small "More" pill, OK (or a
/// tap / click) opens the whole text in a panel the remote scrolls, Back
/// closes it and the remote comes back here. Not cut = plain text, no focus
/// stop (`canRequestFocus: false, skipTraversal: true`, CLAUDE.md §10).
/// A Discord user (French UI, TV) could never read past the 4th line.
class DetailDescription extends StatefulWidget {
  const DetailDescription({
    super.key,
    required this.text,
    required this.style,
    required this.maxLines,
    required this.focusNode,
    this.title,
    this.onUp,
    this.onDown,
  });

  final String text;
  final TextStyle style;
  final int maxLines;
  final FocusNode focusNode;

  /// The panel's heading (the title's name).
  final String? title;
  final VoidCallback? onUp;
  final VoidCallback? onDown;

  /// The panel's open state, for tests.
  static Future<void> open(BuildContext context,
      {required String text, String? title}) {
    return showDialog<void>(
      context: context,
      barrierColor: Colors.black54,
      builder: (_) => _FullDescriptionPanel(text: text, title: title),
    );
  }

  @override
  State<DetailDescription> createState() => _DetailDescriptionState();
}

class _DetailDescriptionState extends State<DetailDescription> {
  bool _cut = false;
  bool _focused = false;
  double _width = -1;

  @override
  void initState() {
    super.initState();
    _measureSoon();
  }

  @override
  void didUpdateWidget(DetailDescription old) {
    super.didUpdateWidget(old);
    if (old.text != widget.text ||
        old.maxLines != widget.maxLines ||
        old.style != widget.style) {
      _width = -1;
      _measureSoon();
    }
  }

  void _measureSoon() {
    WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
  }

  void _measure() {
    if (!mounted) return;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    final width = box.size.width;
    if (width == _width) return;
    _width = width;
    final painter = TextPainter(
      text: TextSpan(
          text: widget.text,
          style: DefaultTextStyle.of(context).style.merge(widget.style)),
      maxLines: widget.maxLines,
      textDirection:
          directionOf(widget.text) ?? Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout(maxWidth: width);
    final cut = painter.didExceedMaxLines;
    painter.dispose();
    if (cut != _cut) setState(() => _cut = cut);
  }

  Future<void> _open() async {
    final hadFocus = widget.focusNode.hasFocus;
    await DetailDescription.open(context,
        text: widget.text, title: widget.title);
    if (!mounted || !hadFocus) return;
    if (widget.focusNode.context?.mounted ?? false) {
      widget.focusNode.requestFocus();
    }
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) {
      // A held OK must not open it again and again.
      return isActivateKey(event.logicalKey)
          ? KeyEventResult.handled
          : KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (isActivateKey(key)) {
      unawaited(_open());
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      widget.onDown?.call();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      widget.onUp?.call();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowRight) {
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = NotificationListener<SizeChangedLayoutNotification>(
      onNotification: (_) {
        _measureSoon();
        return false;
      },
      child: SizeChangedLayoutNotifier(
        child: Text(
          widget.text,
          textDirection: directionOf(widget.text),
          maxLines: widget.maxLines,
          overflow: TextOverflow.ellipsis,
          style: widget.style,
        ),
      ),
    );
    return Focus(
      focusNode: widget.focusNode,
      canRequestFocus: _cut,
      skipTraversal: !_cut,
      onKeyEvent: _onKey,
      onFocusChange: (focused) {
        setState(() => _focused = focused);
        if (focused) {
          revealOnScreenSoon(context, whileFocused: widget.focusNode);
        }
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _cut ? _open : null,
        child: MouseRegion(
          cursor: _cut ? SystemMouseCursors.click : MouseCursor.defer,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              if (_focused && _cut)
                Positioned(
                  left: -8,
                  top: -6,
                  right: -8,
                  bottom: -6,
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.45),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: scheme.primary, width: 2),
                      ),
                    ),
                  ),
                ),
              text,
              if (_focused && _cut)
                Positioned(
                  right: -4,
                  bottom: -14,
                  child: IgnorePointer(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        color: scheme.primary,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Text(tr('More'),
                            style: TextStyle(
                                color: scheme.onPrimary,
                                fontSize: 11,
                                fontWeight: FontWeight.w700)),
                        Icon(Icons.expand_more_rounded,
                            size: 14, color: scheme.onPrimary),
                      ]),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The whole description in a glass panel (a darker fill, never a live
/// blur: CLAUDE.md §10 (15)). Up / Down jump half a view (jumpTo, §10),
/// Back or a tap outside closes it.
class _FullDescriptionPanel extends StatefulWidget {
  const _FullDescriptionPanel({required this.text, this.title});

  final String text;
  final String? title;

  @override
  State<_FullDescriptionPanel> createState() => _FullDescriptionPanelState();
}

class _FullDescriptionPanelState extends State<_FullDescriptionPanel> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final down = key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.pageDown;
    final up =
        key == LogicalKeyboardKey.arrowUp || key == LogicalKeyboardKey.pageUp;
    if (!down && !up) {
      // Left / Right / OK have nothing to do here.
      return key == LogicalKeyboardKey.arrowLeft ||
              key == LogicalKeyboardKey.arrowRight ||
              isActivateKey(key)
          ? KeyEventResult.handled
          : KeyEventResult.ignored;
    }
    if (_scroll.hasClients) {
      final p = _scroll.position;
      final step = p.viewportDimension * 0.5;
      _scroll.jumpTo((p.pixels + (down ? step : -step))
          .clamp(p.minScrollExtent, p.maxScrollExtent));
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final title = widget.title;
    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: (size.width * 0.86).clamp(0, 720).toDouble(),
          maxHeight: size.height * 0.82,
        ),
        child: Material(
          type: MaterialType.transparency,
          child: GlassMenuSurface(
            child: Focus(
              autofocus: true,
              onKeyEvent: _onKey,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 20, 24, 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (title != null && title.isNotEmpty) ...[
                      Text(title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              color: Colors.white,
                              fontSize: 20,
                              fontWeight: FontWeight.w700)),
                      const SizedBox(height: 12),
                    ],
                    Flexible(
                      child: Scrollbar(
                        controller: _scroll,
                        child: SingleChildScrollView(
                          controller: _scroll,
                          padding: const EdgeInsets.only(right: 12),
                          child: Text(widget.text,
                              textDirection: directionOf(widget.text),
                              style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.9),
                                  fontSize: 15,
                                  height: 1.45)),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
