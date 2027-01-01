// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../utils/dunes.dart';
import '../utils/eclipse_glow.dart';
import '../utils/filament.dart';
import '../utils/focus_look.dart';
import '../utils/frost_look.dart';
import '../utils/hero_look.dart';
import 'dunes_sand.dart';
import 'filament_light.dart';
import 'frost_glass.dart';
import 'hero_box.dart';
import 'hold_to_activate.dart';
import 'phone_pill_bar.dart';
import 'update_dot.dart';

/// One slot of the [TvTopPill]: a tab (selected when it's the one on
/// screen) or a button (Search, Settings, More...). [onTap] gets the
/// slot's own context, for a menu that unrolls under it (More).
class TvPillItem {
  const TvPillItem({
    required this.id,
    required this.icon,
    required this.label,
    required this.onTap,
    this.selected = false,
    this.focusNode,
    this.onHold,
    this.onMoveStep,
    this.updateDot = false,
  });

  /// The way to Settings: a gold dot while an update waits.
  final bool updateDot;

  /// Stable id ('TV', 'search', 'more'...): keys the slot and its focus node.
  final String id;
  final IconData icon;
  final String label;
  final void Function(BuildContext slotContext) onTap;
  final bool selected;

  /// The node the TV home already keeps for this tab (so "focus the TV
  /// tab" works in both styles); null = the pill makes its own.
  final FocusNode? focusNode;

  /// Hold OK (remote) / long press: a menu for the slot (On Demand: its
  /// default choice). Null = a hold is a press.
  final void Function(BuildContext slotContext)? onHold;

  /// Move mode (owner, 2026-12-08: "Hold - move - left right"): the slot
  /// shows ‹ › arrows; Left / Right (or a tap on an arrow) call this with
  /// -1 / +1 and OK / Back end it (the item's own [onTap] / the screen's
  /// Back). Null = not moving.
  final ValueChanged<int>? onMoveStep;
}

/// Opens [TvTopPill]'s sub-pill from outside (OK on its anchor slot: the
/// TV home's On Demand).
class TvTopPillController {
  _TvTopPillState? _state;

  /// Shows the sub-pill and moves the remote onto its selected slot (after
  /// the next frame: its slots aren't built while it's closed).
  void openSub() => _state?._openSub();

  /// The sub-pill is showing.
  bool get subOpen => _state?._subOpen ?? false;
}

/// Home's own copy of the TV home's pill (Home is a page over it): its
/// slots, built with Home's context ([items]), and whether it slides away
/// while the remote is below it.
class TopPillSpec {
  const TopPillSpec({required this.items, this.slides = false, this.trailing});

  final List<TvPillItem> Function(BuildContext homeContext) items;
  final bool slides;

  /// Inside the pill after its slots (the clock).
  final Widget? trailing;
}

/// What the top pill stands on: with Filament or Dunes its words are a bar
/// across the screen, 56 px high, Filament's on a thin line; else nothing.
/// The TV home and Home, a page over it, draw the same bar at the same place
/// (owner, 2026-12-28: Home had the round pill with Filament on).
class TopPillGround extends StatelessWidget {
  const TopPillGround(
      {super.key,
      required this.filament,
      required this.dunes,
      required this.borderless,
      required this.child});

  final bool filament, dunes;

  /// Filament's Borderless: no line.
  final bool borderless;
  final Widget child;

  static const height = 56.0;

  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: !filament
            ? const BoxDecoration()
            : FilamentLines(
                bottom: true, color: borderless ? null : Filament.rule),
        // As tall as the pill it replaces: the guide below keeps its whole
        // rows (a shorter bar left the last one half cut).
        child: ConstrainedBox(
          constraints:
              BoxConstraints(minHeight: filament || dunes ? height : 0),
          child: child,
        ),
      );
}

/// Settings > Appearance > Menu & tabs > Main tabs > Top pill (owner, 2026-11-29:
/// "our left tab becomes a top pill style (similar to our bottom one on
/// phone) with all our left tab options sitting at the top scrollable if
/// too long"): the tabs column's entries in one pill along the top, the
/// phone pill's shape ([PhonePillShell]) with a remote's focus ring.
///
/// Its own [scope]: Left / Right move along it (stopping at the ends),
/// Down leaves it ([onDown]), Up does nothing. Landing in it with nothing
/// focused there yet focuses the selected slot.
class TvTopPill extends StatefulWidget {
  const TvTopPill({
    super.key,
    required this.items,
    required this.scope,
    this.onDown,
    this.onFocusChange,
    this.slotWidth = 72,
    this.trailing,
    this.subItems = const [],
    this.subAnchorId,
    this.controller,
  });

  final List<TvPillItem> items;
  final FocusScopeNode scope;

  /// Down out of the pill (the sub-pill's Down too).
  final VoidCallback? onDown;
  final ValueChanged<bool>? onFocusChange;
  final double slotWidth;

  /// A smaller pill hung under the main pill's [subAnchorId] slot, centred
  /// on it (owner, 2026-12-08: On Demand's Movies | Series), in the same
  /// focus [scope]: Down from [subAnchorId] lands on its selected slot, its
  /// Left / Right stop at its ends, its Up goes back to the anchor slot and
  /// its Down leaves the pill ([onDown]). Empty = none.
  final List<TvPillItem> subItems;
  final String? subAnchorId;

  /// Opens the sub-pill from outside ([TvTopPillController.openSub]).
  final TvTopPillController? controller;

  /// Not focusable, inside the pill after the slots (the TV home's clock:
  /// beside the pill it pushed the pill off centre, owner 1077).
  final Widget? trailing;

  /// How much lower the pill is since build 1414 (owner, 2026-12-23: "make
  /// it thinner"; it was 56 px): the TV home's small preview takes it, so
  /// the guide's rows end where they did.
  static const thinnerBy = 12.0;

  @override
  State<TvTopPill> createState() => _TvTopPillState();
}

class _TvTopPillState extends State<TvTopPill> {
  final _own = <String, FocusNode>{};
  final _scroll = ScrollController();

  /// Where the sub-pill hangs: the anchor slot's bottom centre.
  final _anchor = LayerLink();

  static const _subFontSize = 12.0;

  bool get _hasSub =>
      widget.subItems.isNotEmpty &&
      widget.items.any((i) => i.id == widget.subAnchorId);

  /// The sub-pill shows only while the remote is in it (owner, 1243:
  /// "there's no way to close that sub menu"): OK / Down on its anchor
  /// opens it with the remote on its selected slot, and it closes as soon
  /// as the remote leaves it (Up to the anchor, Down into the page, another
  /// slot). An overlay over the page's top edge: the page never moves.
  bool _subOpen = false;

  /// The remote reached the open sub-pill (until then a move elsewhere,
  /// before its slots were built, doesn't close it).
  bool _subEntered = false;

  final _portal = OverlayPortalController();

  /// The portal is in the tree (built with a sub-pill at least once since).
  bool _portalBuilt = false;

  @override
  void initState() {
    super.initState();
    widget.controller?._state = this;
  }

  @override
  void didUpdateWidget(TvTopPill old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      if (old.controller?._state == this) old.controller!._state = null;
      widget.controller?._state = this;
    }
    if (!_hasSub && _subOpen) _closeSub();
  }

  void _openSub() {
    if (!mounted || !_hasSub) return;
    if (!_subOpen) {
      setState(() {
        _subOpen = true;
        _subEntered = false;
      });
    }
    _syncPortal();
    _focusSubWhenBuilt(3);
  }

  /// The sub-pill's selected slot once its overlay has built it (a request
  /// on a node not attached yet would land whenever it attaches: §10).
  void _focusSubWhenBuilt(int frames) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_subOpen) return;
      final selected = widget.subItems.indexWhere((i) => i.selected);
      final node = _nodeOf(widget.subItems[selected < 0 ? 0 : selected]);
      if (node.context?.mounted ?? false) {
        node.requestFocus();
      } else if (frames > 0) {
        _focusSubWhenBuilt(frames - 1);
      }
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  void _closeSub() {
    if (!_subOpen) return;
    _subOpen = false;
    _subEntered = false;
    if (mounted) setState(() {});
  }

  void _syncPortal() {
    if (!mounted || !_hasSub || !(_portalBuilt)) return;
    if (_subOpen && !_portal.isShowing) {
      _portal.show();
    } else if (!_subOpen && _portal.isShowing) {
      _portal.hide();
    }
  }

  /// The remote came to / left the sub-pill.
  void _onSubFocus(bool has) {
    if (has) {
      _subEntered = true;
    } else if (_subEntered) {
      _closeSub();
    }
  }

  FocusNode _nodeOf(TvPillItem item) =>
      item.focusNode ??
      _own.putIfAbsent(
        item.id,
        () => FocusNode(debugLabel: 'top-pill-${item.id}'),
      );

  @override
  void dispose() {
    if (widget.controller?._state == this) widget.controller!._state = null;
    for (final n in _own.values) {
      n.dispose();
    }
    _scroll.dispose();
    super.dispose();
  }

  int get _focusedIndex => widget.items.indexWhere((i) => _nodeOf(i).hasFocus);

  int get _subFocusedIndex =>
      widget.subItems.indexWhere((i) => _nodeOf(i).hasFocus);

  void _focusAt(int index) {
    if (index < 0 || index >= widget.items.length) return;
    _nodeOf(widget.items[index]).requestFocus();
  }

  void _focusSubAt(int index) {
    if (index < 0 || index >= widget.subItems.length) return;
    _nodeOf(widget.subItems[index]).requestFocus();
  }

  /// The scope itself took focus (nothing remembered yet): the selected
  /// slot, else the first.
  void _onScopeFocus(bool has) {
    widget.onFocusChange?.call(has);
    if (!has) {
      _closeSub();
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || FocusManager.instance.primaryFocus != widget.scope) {
        return;
      }
      final selected = widget.items.indexWhere((i) => i.selected);
      _focusAt(selected < 0 ? 0 : selected);
    });
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final sub = _hasSub ? _subFocusedIndex : -1;
    if (sub >= 0) {
      if (key == LogicalKeyboardKey.arrowLeft) {
        if (sub > 0) _focusSubAt(sub - 1);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowRight) {
        if (sub < widget.subItems.length - 1) _focusSubAt(sub + 1);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowUp) {
        final anchor =
            widget.items.indexWhere((i) => i.id == widget.subAnchorId);
        _focusAt(anchor);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowDown) {
        if (event is KeyDownEvent) widget.onDown?.call();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    final at = _focusedIndex;
    // Move mode: Left / Right move the slot, Up / Down do nothing.
    final step = at >= 0 ? widget.items[at].onMoveStep : null;
    if (step != null) {
      if (key == LogicalKeyboardKey.arrowLeft ||
          key == LogicalKeyboardKey.arrowRight) {
        step(key == LogicalKeyboardKey.arrowLeft ? -1 : 1);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowUp ||
          key == LogicalKeyboardKey.arrowDown) {
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    // A move along the main pill before the remote reached the sub-pill.
    if (_subOpen && !_subEntered) _closeSub();
    if (key == LogicalKeyboardKey.arrowLeft) {
      if (at > 0) _focusAt(at - 1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      if (at >= 0 && at < widget.items.length - 1) _focusAt(at + 1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      if (event is KeyDownEvent) {
        // The sub-pill hangs under its anchor only: from any other slot
        // Down goes into the page, as without one.
        if (_hasSub && at >= 0 && widget.items[at].id == widget.subAnchorId) {
          _openSub();
        } else {
          widget.onDown?.call();
        }
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) return KeyEventResult.handled;
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    return FocusScope(
      node: widget.scope,
      onFocusChange: _onScopeFocus,
      child: Focus(
        // Listen-only (CLAUDE.md §10): never a target itself.
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: _onKey,
        child: _withSub(PhonePillShell(
          bar: true,
          child: Row(
              // Filament, Dunes: a bar across the screen, the clock at its
              // end.
              mainAxisSize: Filament.isOn(context) || Dunes.isOn(context)
                  ? MainAxisSize.max
                  : MainAxisSize.min,
              children: [
                Flexible(
                  fit: Filament.isOn(context) || Dunes.isOn(context)
                      ? FlexFit.tight
                      : FlexFit.loose,
                  // The Quiet focus style draws its own slots.
                  child: !FocusLook.of(context) &&
                          (Filament.isOn(context) || Dunes.isOn(context))
                      ? _barWords(context)
                      : _slots(),
                ),
                if (widget.trailing case final trailing?) trailing,
              ]),
        )),
      ),
    );
  }

  /// The slots in a row, scrolled when they are too long. [room] and [words]:
  /// a bar's ([_barWords]).
  Widget _slots({double? room, List<double>? words}) =>
      NotificationListener<ScrollMetricsNotification>(
        onNotification: _onRoomChanged,
        child: SingleChildScrollView(
          controller: _scroll,
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: _ends),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final (i, item) in widget.items.indexed)
                _anchored(
                    item,
                    _TvPillSlot(
                      key: ValueKey('top-pill-${item.id}'),
                      item: item,
                      node: _nodeOf(item),
                      width: widget.slotWidth,
                      wordWidth: words?[i],
                      room: room,
                    )),
            ],
          ),
        ),
      );

  /// Left and right of the slots.
  static const _ends = 4.0;

  /// Filament's and Dunes' bar: its words stand a little closer when the
  /// clock and a supporter's tag need the room (owner's photos, 2026-12-30:
  /// the tag was its icon alone there, and More cut off). It says how little
  /// it can do with ([_Needs]), so the tag knows whether its word fits.
  Widget _barWords(BuildContext context) {
    final dunes = Dunes.of(context) != null;
    final words = [
      for (final item in widget.items) _TvPillSlot.wordWidthOf(context, item)
    ];
    final (least, most) = _TvPillSlot.roomOf(dunes);
    final bare = words.fold(
        _ends * 2, (sum, w) => sum + w + _TvPillSlot.margin * 2);
    return _Needs(
      width: bare + least * words.length,
      child: LayoutBuilder(
        builder: (context, box) => _slots(
          words: words,
          room: words.isEmpty
              ? most
              // Whole pixels: a rounding error made it scroll by a hair.
              : ((box.maxWidth - bare) / words.length)
                  .floorToDouble()
                  .clamp(least, most),
        ),
      ),
    );
  }

  /// What [_onRoomChanged] saw last: the room and how much doesn't fit.
  (double, double)? _room;

  /// The slots got more or less room (the tag, the Updating spinner, another
  /// clock): the one the remote is on stays in sight.
  bool _onRoomChanged(ScrollMetricsNotification change) {
    final room = (
      change.metrics.viewportDimension,
      change.metrics.maxScrollExtent,
    );
    // Only scrolled (a mouse, a finger): left where it is.
    if (room == _room) return false;
    _room = room;
    final at = _focusedIndex;
    if (at < 0) return false;
    final slot = _nodeOf(widget.items[at]).context;
    if (slot != null && slot.mounted) {
      Scrollable.ensureVisible(slot, alignment: 0.5, duration: Duration.zero);
    }
    return false;
  }

  /// The anchor is wrapped with or without a sub-pill: a wrapper that came
  /// and went built the slot (and the remote's node on it) again. The tap
  /// region goes with the sub-pill's: a tap on the anchor isn't outside it.
  Widget _anchored(TvPillItem item, Widget slot) =>
      item.id == widget.subAnchorId
          ? TapRegion(
              groupId: this,
              child: CompositedTransformTarget(link: _anchor, child: slot))
          : slot;

  /// A tap / click elsewhere (touch, a computer's mouse): those don't move
  /// the focus, so nothing else would close the sub-pill.
  void _onTapOutsideSub(PointerDownEvent _) {
    if (!_subOpen) return;
    final inSub = widget.subItems.any((i) => _nodeOf(i).hasFocus);
    _closeSub();
    if (!inSub) return;
    for (final item in widget.items) {
      if (item.id == widget.subAnchorId) _nodeOf(item).requestFocus();
    }
  }

  /// The main pill, and the sub-pill in an overlay hung under the anchor
  /// slot (a scrolled pill moves it along): over the page's top edge, so the
  /// page never moves when it opens or closes. Its slots stay in this
  /// pill's focus scope and key handling (the overlay child is this
  /// widget's child in the element tree).
  Widget _withSub(Widget main) {
    // The portal is there with or without a sub-pill, so the main pill is
    // never built again when On Demand comes on screen.
    // Shown / hidden with [_subOpen] after this build (the portal's own
    // state is built below this one).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _portalBuilt = _hasSub;
      _syncPortal();
    });
    return OverlayPortal(
      controller: _portal,
      overlayChildBuilder: (_) => !_hasSub
          ? const SizedBox.shrink()
          : Stack(children: [
              Positioned(
                left: 0,
                top: 0,
                child: CompositedTransformFollower(
                  link: _anchor,
                  showWhenUnlinked: false,
                  targetAnchor: Alignment.bottomCenter,
                  followerAnchor: Alignment.topCenter,
                  offset: const Offset(0, 6),
                  child: Focus(
                    // Listen-only (CLAUDE.md §10): when the remote leaves it.
                    canRequestFocus: false,
                    skipTraversal: true,
                    onFocusChange: _onSubFocus,
                    child: TapRegion(
                        groupId: this,
                        onTapOutside: _onTapOutsideSub,
                        child: PhonePillShell(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            child:
                                Row(mainAxisSize: MainAxisSize.min, children: [
                              for (final item in widget.subItems)
                                _TvPillSlot(
                                  key: ValueKey('top-sub-pill-${item.id}'),
                                  item: item,
                                  node: _nodeOf(item),
                                  width: widget.slotWidth,
                                  small: true,
                                ),
                            ]),
                          ),
                        )),
                  ),
                ),
              ),
            ]),
      child: main,
    );
  }
}

/// The least width [child] can do with, for a parent that asks before it
/// lays it out (its LayoutBuilder can't be asked).
class _Needs extends SingleChildRenderObjectWidget {
  const _Needs({required this.width, required super.child});

  final double width;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderNeeds(width);

  @override
  void updateRenderObject(BuildContext context, _RenderNeeds render) =>
      render.width = width;
}

class _RenderNeeds extends RenderProxyBox {
  _RenderNeeds(this._width);

  double _width;
  set width(double value) {
    if (value == _width) return;
    _width = value;
    markNeedsLayout();
  }

  @override
  double computeMinIntrinsicWidth(double height) => _width;
  @override
  double computeMaxIntrinsicWidth(double height) => _width;
}

class _TvPillSlot extends StatefulWidget {
  const _TvPillSlot({
    super.key,
    required this.item,
    required this.node,
    required this.width,
    this.small = false,
    this.wordWidth,
    this.room,
  });

  /// Around every slot, left and right.
  static const margin = 2.0;

  /// Filament, Dunes: the room beside a word, both sides together (Filament's
  /// lines too), from the least (a full bar) to its own.
  static (double, double) roomOf(bool dunes) => dunes ? (9, 23) : (10, 32);

  /// [wordWidthOf] when the bar has measured it, and the room it gives the
  /// word ([roomOf]); null = measured here, the look's own room.
  final double? wordWidth;
  final double? room;

  static double _size(bool small, bool dunes) => dunes
      ? (small ? _TvTopPillState._subFontSize - 0.5 : 11.0)
      : small
          ? _TvTopPillState._subFontSize
          : 11.5;

  static TextStyle _heroText(HeroLook hero, bool small,
          {Color color = Colors.white}) => hero
      .type(small ? _TvTopPillState._subFontSize - 0.5 : 11, color: color)
      .copyWith(height: small ? 14 / 12 : 13 / 11);

  /// The width a slot's word gets: its boldest, so nothing moves with the
  /// remote.
  static double wordWidthOf(BuildContext context, TvPillItem item,
      {bool small = false}) {
    final filament = FocusLook.of(context) ? null : Filament.of(context);
    final dunes = FocusLook.of(context) ? null : Dunes.of(context);
    final hero = FocusLook.of(context) ? null : HeroLook.of(context);
    final size = _size(small, dunes != null);
    final painter = TextPainter(
      text: TextSpan(
          text: filament != null || dunes != null
              ? item.label.toUpperCase()
              : item.label,
          style: DefaultTextStyle.of(context).style.merge(dunes != null
              ? Dunes.text(size,
                  weight: 600, spacing: size * 0.13, color: dunes.ink)
              : filament != null
                  // The open tab's weight, the widest: nothing moves.
                  ? Filament.text(size, weight: 800, spacing: 0.5)
                  : hero != null
                  ? _heroText(hero, small)
                  : TextStyle(
                      fontSize: small ? _TvTopPillState._subFontSize : 11,
                      height: small ? 14 / 12 : 13 / 11,
                      fontWeight: FontWeight.w700))),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final width = painter.width.ceilToDouble();
    painter.dispose();
    return width;
  }

  final TvPillItem item;
  final FocusNode node;
  final double width;

  /// The sub-pill's slot: a label only, smaller.
  final bool small;

  @override
  State<_TvPillSlot> createState() => _TvPillSlotState();
}

class _TvPillSlotState extends State<_TvPillSlot> {
  bool _focused = false;

  /// Dunes: above and under a tab's word, the crest's room.
  static const double _dunesPad = 8;

  /// Frost theme: [slot] on its glass tile (white focused, lighter when it's
  /// the tab in use), the old margin around it.
  Widget _frostSlot(bool frost, Widget slot) => frost
      ? Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
          child: FrostGlass(
            kind: _focused
                ? FrostKind.focus
                : widget.item.selected
                    ? FrostKind.selected
                    : FrostKind.none,
            radius: 26,
            child: slot,
          ),
        )
      : slot;

  void _onFocus(bool f) {
    setState(() => _focused = f);
    // Scrolled pill: bring the slot in (a jump, never an animation: §10).
    if (f) {
      Scrollable.ensureVisible(
        context,
        alignment: 0.5,
        duration: Duration.zero,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    final item = widget.item;
    final lit = _focused || item.selected;
    // Frost theme: the slot's baked glass tile, white when focused.
    final frost = FrostScope.of(context);
    // Filament: words only, the open tab a cream block.
    final filament = FocusLook.of(context) ? null : Filament.of(context);
    final block = filament != null && item.selected && !_focused;
    // Dunes: words only, a crest under the open tab, sand under the remote's.
    final dunes = FocusLook.of(context) ? null : Dunes.of(context);
    final plain = widget.small || filament != null || dunes != null;
    // Hero: the open tab in its colour from edge to edge, the remote's on its
    // plate.
    final hero = FocusLook.of(context) ? null : HeroLook.of(context);
    final dunesSize = _TvPillSlot._size(widget.small, true);
    final room = widget.room ?? _TvPillSlot.roomOf(dunes != null).$2;
    final labelText = Text(
      filament != null || dunes != null
          ? item.label.toUpperCase()
          : item.label,
      maxLines: 1,
      softWrap: false,
      style: dunes != null
          ? Dunes.text(dunesSize,
              weight: lit ? 600 : 500,
              spacing: dunesSize * 0.13,
              color: _focused
                  ? dunes.on
                  : item.selected
                      ? dunes.mark
                      : dunes.ink)
          : filament != null
          ? Filament.text(_TvPillSlot._size(widget.small, false),
              weight: block ? 800 : 700,
              spacing: 0.5,
              color: block
                  ? filament.ground!.edge
                  : _focused
                      ? const Color(0xFFFFF7EA)
                      : Filament.cream)
          : hero != null
          ? _TvPillSlot._heroText(hero, widget.small,
              color: _focused
                  ? hero.on
                  : item.selected
                      ? hero.onTab
                      : const Color(0xFFD9DFE8))
          : TextStyle(
              color: _focused
                  ? (frost ? Frost.onFocus : accent)
                  : item.selected
                      ? Colors.white
                      : Colors.white70,
              fontSize: widget.small ? _TvTopPillState._subFontSize : 11,
              // Tight lines: the pill is as thin as its icon and name.
              height: widget.small ? 14 / 12 : 13 / 11,
              fontWeight: lit ? FontWeight.w700 : FontWeight.w500,
            ),
    );
    // The label is bold when lit: given the bold width either way (measured,
    // one Text), a sub-pill slot doesn't widen (its neighbours shifting)
    // and a main slot's shrink-to-fit scale (its height) doesn't change as
    // focus moves.
    final centred = SizedBox(
      width: widget.wordWidth ??
          _TvPillSlot.wordWidthOf(context, item, small: widget.small),
      child: Center(child: labelText),
    );
    final steadyLabel = dunes == null
        ? centred
        : CustomPaint(
            painter: DunesCrest(
                item.selected && !_focused ? dunes.mark : null,
                drop: _dunesPad),
            child: centred);
    final slot = Semantics(
      selected: item.selected,
      button: true,
      label: item.label,
      child: RepaintBoundary(
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            focusNode: widget.node,
            onTap: () => item.onTap(context),
            onLongPress:
                item.onHold == null ? null : () => item.onHold!(context),
            onFocusChange: _onFocus,
            borderRadius: BorderRadius.circular(26),
            focusColor: Colors.transparent,
            hoverColor: Colors.white10,
            child: _frostSlot(
                frost,
                AnimatedContainer(
                  // Sand has nothing between here and there.
                  duration: dunes != null || hero != null
                      ? Duration.zero
                      : const Duration(milliseconds: 120),
                  width: plain ? null : widget.width,
                  margin: frost
                      ? EdgeInsets.zero
                      : EdgeInsets.symmetric(
                          horizontal: hero != null ? 1 : _TvPillSlot.margin,
                          vertical: filament != null || dunes != null ? 3 : 2),
                  // The border is 1 px at rest and 2 focused: the padding gives
                  // the difference back, so a slot is the same size either way
                  // and the pill never changes height as the remote moves
                  // along it.
                  padding: dunes != null
                      // The slab's loose end is past the word.
                      ? EdgeInsets.fromLTRB((room - 3) / 2, _dunesPad,
                          (room + 3) / 2, _dunesPad)
                      : hero != null
                      // As much as the others' line and padding.
                      ? EdgeInsets.symmetric(
                          horizontal: plain ? 16 : 3, vertical: plain ? 7 : 4)
                      : plain
                      ? EdgeInsets.symmetric(
                          horizontal: room / 2 - (_focused ? 2 : 1),
                          vertical: (filament != null ? 7 : 6) -
                              (_focused ? 1 : 0))
                      : EdgeInsets.fromLTRB(_focused ? 0 : 1, _focused ? 2 : 3,
                          _focused ? 0 : 1, _focused ? 2 : 3),
                  decoration: frost
                      ? BoxDecoration(
                          borderRadius: BorderRadius.circular(26),
                          border: Border.all(
                              color: item.onMoveStep != null
                                  ? accent
                                  : Colors.transparent,
                              width: _focused ? 2 : 1))
                      : dunes != null
                      ? (_focused
                          ? SandDecoration(dunes, maxTail: 10)
                          : BoxDecoration(
                              color: item.onMoveStep != null
                                  ? accent.withValues(alpha: 0.2)
                                  : null))
                      : hero != null
                      ? _focused
                          ? HeroBox(hero, HeroPart.plate, fine: true)
                          : item.selected
                              ? HeroBox(hero, HeroPart.tab,
                                  inset: const EdgeInsets.symmetric(
                                      vertical: -2))
                              : BoxDecoration(
                                  color: item.onMoveStep != null
                                      ? accent.withValues(alpha: 0.2)
                                      : null)
                      : block
                          ? BoxDecoration(
                              color: Filament.cream,
                              // As wide as at rest elsewhere: the bar (and
                              // the page) keeps its height as focus moves.
                              border: Border.all(color: Colors.transparent))
                          : filament != null && !_focused
                              ? BoxDecoration(
                                  color: item.onMoveStep != null
                                      ? accent.withValues(alpha: 0.2)
                                      : null,
                                  border: Border.all(color: Colors.transparent))
                              : EclipseGlow.over(
                                  context,
                                  focused: _focused,
                                  BoxDecoration(
                                    // The tab in use: a lighter bubble of the pill's glass,
                                    // not a grey one (owner's Apple TV photo, 2026-11-30).
                                    color: _focused
                                        ? accent.withValues(alpha: 0.22)
                                        : item.selected
                                            ? Colors.white
                                                .withValues(alpha: 0.10)
                                            : Colors.transparent,
                                    borderRadius: BorderRadius.circular(26),
                                    border: Border.all(
                                      color: _focused || item.onMoveStep != null
                                          ? accent
                                          : item.selected
                                              ? Colors.white
                                                  .withValues(alpha: 0.18)
                                              : Colors.transparent,
                                      width: _focused ? 2 : 1,
                                    ),
                                  )),
                  child: plain
                      ? WithUpdateDot(on: item.updateDot, child: steadyLabel)
                      : Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            WithUpdateDot(
                              on: item.updateDot,
                              child: Icon(
                                item.icon,
                                size: 18,
                                color: frost && _focused
                                    ? Frost.ink(accent)
                                    : hero != null
                                    ? (_focused
                                        ? hero.on
                                        : item.selected
                                            ? hero.tabIcon
                                            : const Color(0xFFD9DFE8))
                                    : lit
                                        ? accent
                                        : Colors.white.withValues(alpha: 0.8),
                              ),
                            ),
                            const SizedBox(height: 1),
                            Padding(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 4),
                              // One line always (a longer name or the bolder
                              // focused one shrinks, never wraps or gets "…"):
                              // a second line made the slot taller and the
                              // whole pill jump as the remote moved.
                              child: FittedBox(
                                  fit: BoxFit.scaleDown, child: steadyLabel),
                            ),
                          ],
                        ),
                )),
          ),
        ),
      ),
    );
    // Move mode: ‹ › at the slot's sides (taps move it too).
    final moved = item.onMoveStep == null
        ? slot
        : Stack(clipBehavior: Clip.none, children: [
            slot,
            for (final (side, step) in const [(-1.0, -1), (1.0, 1)])
              Positioned.fill(
                child: Align(
                  alignment: Alignment(side, 0),
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => item.onMoveStep!(step),
                    child: Icon(
                        step < 0 ? Icons.chevron_left : Icons.chevron_right,
                        size: 18,
                        color: accent),
                  ),
                ),
              ),
          ]);
    final onHold = item.onMoveStep == null ? item.onHold : null;
    // A held OK = the slot's menu, a press = the slot.
    return onHold == null
        ? moved
        : HoldToActivate(
            onTap: () => item.onTap(context),
            onHold: () => onHold(context),
            child: slot);
  }
}
