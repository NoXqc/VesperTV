// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Moves a list of equal rows to where a step of the remote needs it: a short
/// glide instead of a jump (2026-12-26: beside TiviMate on the Homatics,
/// a held Down drew one picture per row, TiviMate's about two).
///
/// Never `ScrollController.animateTo`: over a big list that builds every row
/// on the way (an ANR-length freeze, CLAUDE.md §10). Here a step further than
/// [farthest] rows jumps as before, the time is fixed, and a new step while
/// one is under way carries on from where the view is.
class RowGlide {
  RowGlide(TickerProvider vsync, this._scroll) {
    _ticker = vsync.createTicker(_tick);
  }

  final ScrollController _scroll;
  late final Ticker _ticker;

  /// A step on its own.
  static const single = Duration(milliseconds: 130);

  /// Steps that follow each other faster than [heldGap]: a held key. Android
  /// repeats one every 50 ms; a little longer than that at an even speed, and
  /// the rows run on without a stop between two steps. The guide's way; lists
  /// that keep the row in the middle have [to]'s window.
  static const held = Duration(milliseconds: 60);
  static const heldGap = Duration(milliseconds: 110);

  /// Rows: further away is a jump.
  static const farthest = 3.5;

  /// Tests that look at where a step lands, not at the way there.
  static bool debugJumps = false;

  static final _running = Stopwatch()..start();
  static Duration _runningTime() => _running.elapsed;

  /// The time between two steps; a widget test sets its own clock.
  static Duration Function() clock = _runningTime;

  double _from = 0;
  double? _target;

  /// Where the last frame put the view, and how far it may be from there:
  /// further and something else moved it (a jump to a group, a finger), and
  /// the glide lets go. Rows of differing heights shift it a little.
  double _at = 0;
  double _slack = 0;
  Duration _length = single;
  Duration _last = Duration.zero;
  double _doneMs = 0;
  bool _first = false;
  Duration? _steppedAt;

  /// The glide's own time, in ms, and [clock] when it was last read.
  double _t = 0;
  Duration _tickedAt = Duration.zero;

  /// A held key's steps: from when, where to. The first one is where the
  /// view was before them.
  final List<(double, double)> _steps = [];

  /// A held key's place in the list, which may lie past its ends ([to]'s
  /// [from]), and who follows it: called for every picture of a held key and
  /// once when the view has stopped.
  double _value = 0;
  VoidCallback? _follow;

  /// A held key's glide that goes on by itself ([run]): its next step, null
  /// once the key was let go; a row's height; what a picture takes lately.
  bool Function()? _next;
  bool _runs = false;
  double _row = 0;
  double _pictureMs = 16;

  /// A row while [_runs]: Android's own 50 ms between two repeats, longer
  /// where a picture takes more than half of that (at a row or more per
  /// picture the rows only flicker).
  static const _fastest = 50.0, _slowest = 100.0;

  /// The held key's glide under way goes on at one speed from here, and takes
  /// [next]'s steps itself as it gets there, until that says no (the view then
  /// stops on the last one) or [letGo]. The key's own repeats don't do: a busy
  /// box brings the next one only once it is done with a picture, 60 to 250 ms
  /// apart, and the view stood still in between (the Homatics' guide,
  /// 2026-12-29: "still laggy").
  void run(double row, bool Function() next) {
    if (_target == null || _steps.isEmpty || !_ticker.isActive) return;
    _next = next;
    _runs = true;
    _row = row;
    _steps.clear();
  }

  void letGo() => _next = null;

  /// Where the view is going, else where it is.
  double get offset => switch (_target) {
        final target? => _within(target),
        null => _scroll.offset,
      };

  bool get moving => _target != null;

  /// Each step of the remote, whether the view has to move or not, so that a
  /// held key is known by the time it reaches the edge: true when it follows
  /// the last one within [heldGap].
  bool step() {
    final now = clock(), last = _steppedAt;
    _steppedAt = now;
    return !debugJumps && last != null && now - last < heldGap;
  }

  /// [reach]: how far a glide may go, in pixels ([farthest] rows).
  /// [window]: a held key's view is where the steps of the last [window] were
  /// on average: an even speed whatever the time between two pictures. At the
  /// Homatics' 30 a second a glide of its own per step ([held]) moved the
  /// groups 10, 36, 28, 10, 36, 28 px (owner, 2026-12-29: "still feels like
  /// it will jump at times"). Only a multiple of the key's 50 ms: over 60 ms
  /// one picture per row moved twice as far as the others.
  /// [from]: with a [target] that may lie past the list's ends, where in that
  /// sense the view is now ([RowRing]).
  void to(double target,
      {required double rowExtent,
      bool heldKey = false,
      double? reach,
      double? from,
      Duration? window}) {
    final at = from ?? _scroll.offset;
    if (debugJumps || (target - at).abs() > (reach ?? rowExtent * farthest)) {
      jump(target);
      return;
    }
    if (target == _target) return;
    if (_runs && heldKey) {
      _target = target;
      return;
    }
    _runs = false;
    _next = null;
    final running = _ticker.isActive;
    if (!running) _t = 0;
    if (heldKey && window != null) {
      if (_steps.isEmpty || !running) {
        _steps
          ..clear()
          ..add((double.negativeInfinity, at));
      }
      // Between two pictures: later than the last one by the clock.
      final since = running ? (clock() - _tickedAt).inMicroseconds / 1000 : 0.0;
      _steps.add((
        math.max(_t + since.clamp(0, 100), _steps.last.$1),
        target,
      ));
    } else {
      _steps.clear();
    }
    _from = at;
    _at = _scroll.offset;
    _slack = rowExtent;
    _target = target;
    _length = heldKey ? window ?? held : single;
    _doneMs = 0;
    _first = true;
    // Under way already: its clock goes on.
    if (!running) {
      _last = Duration.zero;
      _ticker.start();
    }
  }

  void _tick(Duration elapsed) {
    // A ticker's first time is 0: it counts as one frame, or the view would
    // stand still for it.
    final ms = elapsed == Duration.zero && _first
        ? 16.0
        : (elapsed - _last).inMicroseconds / 1000;
    _first = false;
    _last = elapsed;
    // A late picture: the rows it missed come over the next ones, not all at
    // once.
    _t += _steps.isNotEmpty ? math.min(ms, _length.inMilliseconds / 2) : ms;
    _tickedAt = clock();
    if (ms > 0) _pictureMs += (math.min(ms, 100) - _pictureMs) * 0.15;
    var target = _target;
    if (target == null || _scroll.positions.length != 1) return stop();
    if ((_scroll.offset - _at).abs() > _slack) return stop();
    if (_runs) {
      final every = (_pictureMs * 2).clamp(_fastest, _slowest);
      final by = _row * math.min(ms, 60) / every;
      if ((target - _value).abs() <= by && _next?.call() != true) {
        _next = null;
      }
      target = _target;
      // The step took the view elsewhere.
      if (target == null || !_runs) return;
      final left = target - _value;
      if (left.abs() <= by) return jump(target);
      _value += by * left.sign;
      _scroll.jumpTo(_at = _within(_value));
      _follow?.call();
      return;
    }
    if (_steps.isNotEmpty) {
      final to = _evened(_length.inMilliseconds.toDouble());
      if (to == null) return jump(target);
      _value = to;
      _scroll.jumpTo(_at = _within(to));
      _follow?.call();
      return;
    }
    _doneMs += ms;
    final t = math.min(1.0, _doneMs / _length.inMilliseconds);
    if (t >= 1) return jump(target);
    final k = _length == held ? t : Curves.easeOutCubic.transform(t);
    _scroll.jumpTo(_at = _from + (target - _from) * k);
  }

  /// Where the held key's steps were on average over the last [window] ms;
  /// null once the last of them is older than that (the view is there).
  double? _evened(double window) {
    final start = _t - window;
    while (_steps.length > 1 && _steps[1].$1 <= start) {
      _steps.removeAt(0);
    }
    if (_steps.length == 1) return null;
    var sum = 0.0;
    for (var i = 0; i < _steps.length; i++) {
      final from = math.max(start, _steps[i].$1);
      final until = i + 1 < _steps.length ? math.min(_t, _steps[i + 1].$1) : _t;
      if (until > from) sum += (until - from) * _steps[i].$2;
    }
    return sum / window;
  }

  /// There at once.
  void jump(double target) {
    stop();
    if (!_scroll.hasClients) return;
    target = _within(target);
    if (_scroll.offset != target) _scroll.jumpTo(target);
  }

  double _within(double offset) {
    final position = _scroll.position;
    return position.hasContentDimensions
        ? offset.clamp(position.minScrollExtent, position.maxScrollExtent)
        : offset;
  }

  /// Lands where it was going (the page is covered, a mouse takes over).
  void finish() {
    if (_target case final target?) jump(target);
  }

  void stop() {
    final moved = _target != null;
    _target = null;
    _runs = false;
    _next = null;
    _steps.clear();
    if (_ticker.isActive) _ticker.stop();
    if (moved) _follow?.call();
  }

  void dispose() => _ticker.dispose();
}

/// A list whose rows bring themselves to its middle when the remote reaches
/// them, gliding there ([RowGlide]): the live groups, the Movies / TV Shows
/// groups, the plain channel list. A jump per press looked rough beside the
/// guide (owner, 2026-12-26: "the same channels scroll fixes to the groups").
class RowGlideList extends StatefulWidget {
  const RowGlideList(
      {super.key, required this.controller, this.ring, required this.child});

  /// The one of the list in [child].
  final ScrollController controller;

  /// The highlight as a piece of its own, for a held key ([RowRing]): its
  /// ground behind the rows and what goes over them ([front]), as large as a
  /// row. Null = the highlight is always the row's own.
  final Widget Function(BuildContext context, {required bool front})? ring;
  final Widget child;

  /// Two of Android's 50 ms key repeats: an exactly even speed. Not for the
  /// guide: its highlight runs along the edge, and would be cut by it this far
  /// behind.
  static const heldWindow = Duration(milliseconds: 100);

  /// Brings the row at [context] to the middle of its list. False when it
  /// isn't in such a list, or that list isn't laid out yet. [ringed]: the
  /// same row, when it can hand its highlight to the list's [ring].
  static bool center(BuildContext context, {RingedRow? ringed}) {
    final of = context.getInheritedWidgetOfExactType<_GlideOf>();
    final glide = of?.glide;
    final row = context.findRenderObject();
    final scroll = glide?._scroll;
    if (glide == null ||
        row is! RenderBox ||
        !row.hasSize ||
        scroll!.positions.length != 1 ||
        !identical(Scrollable.maybeOf(context)?.position, scroll.position) ||
        !scroll.position.hasContentDimensions) {
      return false;
    }
    final position = scroll.position;
    final middle =
        RenderAbstractViewport.of(row).getOffsetToReveal(row, 0.5).offset;
    final target =
        middle.clamp(position.minScrollExtent, position.maxScrollExtent);
    final held = glide.step();
    if (of!.ring case final ring?) {
      final stop =
          ringed == null ? null : _Stop(ringed, middle, row.size.height);
      if ((held || ring._down && !RowGlide.debugJumps) &&
          stop != null &&
          ring._to(stop, heldWindow)) {
        return true;
      }
      ring._rest(stop);
    }
    if (target != glide.offset) {
      // The remote only reaches rows that are built, a screen away at most:
      // rows of differing heights and a late picture made [RowGlide.farthest]
      // rows of this one's height too short, and the list jumped.
      glide.to(target,
          rowExtent: row.size.height,
          heldKey: held,
          reach: position.viewportDimension,
          window: heldWindow);
    }
    return true;
  }

  @override
  State<RowGlideList> createState() => _RowGlideListState();
}

class _RowGlideListState extends State<RowGlideList>
    with SingleTickerProviderStateMixin {
  late RowGlide _glide = RowGlide(this, widget.controller);
  late RowRing _ring = RowRing(_glide);

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_key);
  }

  bool _key(KeyEvent event) {
    _ring.onKey(event);
    return false;
  }

  @override
  void didUpdateWidget(RowGlideList old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      _glide.dispose();
      _ring.dispose();
      _glide = RowGlide(this, widget.controller);
      _ring = RowRing(_glide);
    }
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_key);
    _glide.dispose();
    _ring.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ring = widget.ring;
    return _GlideOf(
      glide: _glide,
      ring: ring == null ? null : _ring,
      child: ring == null
          ? widget.child
          : Stack(fit: StackFit.passthrough, children: [
              RowRingLayer(_ring, (context) => ring(context, front: false)),
              widget.child,
              RowRingLayer(_ring, (context) => ring(context, front: true)),
            ]),
    );
  }
}

class _GlideOf extends InheritedWidget {
  const _GlideOf(
      {required this.glide, required this.ring, required super.child});

  final RowGlide? glide;
  final RowRing? ring;

  @override
  bool updateShouldNotify(_GlideOf old) =>
      old.glide != glide || old.ring != ring;
}

/// Over rows that take part in a [ring] of their list's own (the Timeline
/// guide, which finds its rows and moves its view itself: [RowRing.go]).
class RowRingScope extends StatelessWidget {
  const RowRingScope({super.key, required this.ring, required this.child});
  final RowRing ring;
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      _GlideOf(glide: null, ring: ring, child: child);
}

/// A row that takes part in a list's [RowRing].
abstract interface class RingedRow {
  /// Draw again: the ring came, went, or set off.
  void ringChanged();

  /// The remote is on this row.
  bool get hasRemote;

  /// The part of the row the ring goes around, as wide as the ring's layer
  /// ([RowRingLayer]) counts; null = all of it.
  ({double left, double width})? get ringSpan;
}

/// A row's state with a highlight that a held key takes off it ([RowRing]).
mixin RingedRowState<T extends StatefulWidget> on State<T>
    implements RingedRow {
  RowRing? _ring;
  bool _remote = false;

  @override
  bool get hasRemote => _remote;

  @override
  ({double left, double width})? get ringSpan => null;

  /// The ring is passing over it ([RowRing.clears]).
  bool get ringOver => ringAway && _ring!._over.contains(this);

  /// In such a list at all.
  bool get ringed => _ring != null;

  /// The highlight is on its way through the list, not on a row.
  bool get ringAway => _ring?.moving ?? false;

  /// The row to show as the remote's: the one the ring is over.
  bool get lit => ringAway ? identical(_ring!.lit, this) : _remote;

  /// From the row's onFocusChange, before [RowGlideList.center].
  void remoteMoved(bool here) {
    _remote = here;
    // Under way the ring says which row is lit, not the remote.
    if (!ringAway) setState(() {});
    here ? _ring?._reached(this) : _ring?._left(this);
  }

  @override
  void ringChanged() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _ring = context.dependOnInheritedWidgetOfExactType<_GlideOf>()?.ring;
  }

  @override
  void dispose() {
    _ring?._forget(this);
    super.dispose();
  }
}

/// Where a held key has been: a row, the list's place with it in the middle
/// (past the ends for the first and last rows), and its height.
class _Stop {
  const _Stop(this.row, this.middle, this.height);
  final RingedRow row;
  final double middle;
  final double height;
}

/// A held key's highlight. On its row it went down a row with every step and
/// was drawn back to the middle by the list, twenty times a second, and
/// settled there at the end (owner, 2026-12-29: "the gold lines around the
/// group names tried to settle during the glide", "still skipping"). While a
/// key is held it is a piece of its own instead: it stands still in the
/// middle, the names run through it, and the one in it is the one lit. Where
/// the list can't move, at its ends, it runs along the rows as evenly.
///
/// A step on its own keeps the row's own highlight.
class RowRing extends ChangeNotifier {
  RowRing(this._glide, {this.clears = false}) {
    _glide._follow = _follow;
  }

  final RowGlide _glide;

  /// Rows with a box of their own: the two the ring is over at a time draw
  /// again without it ([RingedRowState.ringOver]), or it would hide the ring's.
  final bool clears;
  Set<RingedRow> _over = const {};

  /// Where it stands still, from the view's top; null = the middle.
  double? slot;

  /// Where it is now, from the view's top.
  double get top => _top;

  /// What it goes around ([RingedRow.ringSpan]): from the one row's to the
  /// next one's while it passes from one to the other.
  ({double left, double width})? get _span {
    final a = _stops.firstOrNull?.row.ringSpan;
    final b = _stops.length > 1 ? _stops[1].row.ringSpan : a;
    if (a == null || b == null) return a ?? b;
    return (
      left: a.left + (b.left - a.left) * _way,
      width: a.width + (b.width - a.width) * _way,
    );
  }

  double _way = 0;

  /// The rows the remote went over that the ring has not left behind; the
  /// last one is where the remote is.
  final List<_Stop> _stops = [];

  /// It is on its own.
  bool get moving => shown.value;
  final ValueNotifier<bool> shown = ValueNotifier(false);

  /// The row it is over.
  RingedRow? get lit => _lit;
  RingedRow? _lit;

  double _top = 0, _height = 0;

  /// The row the remote is on and the one before: a click moves it without
  /// moving the list, and the ring doesn't set off from elsewhere.
  RingedRow? _on, _before;

  void _reached(RingedRow row) {
    if (identical(_on, row)) return;
    _before = _on;
    _on = row;
  }

  /// The key repeats. Between two steps that come late the ring then waits on
  /// the row it reached, still on its own.
  bool _down = false;

  /// Every key, from HardwareKeyboard: whether Up / Down is held, from the key
  /// itself. A busy box brings the repeats further apart than
  /// [RowGlide.heldGap].
  void onKey(KeyEvent event) {
    if (event.logicalKey != LogicalKeyboardKey.arrowDown &&
        event.logicalKey != LogicalKeyboardKey.arrowUp) {
      return;
    }
    _down = event is KeyRepeatEvent;
    if (_down) {
      _repeatedAt = RowGlide.clock();
    } else {
      _glide.letGo();
    }
    if (!_down && moving && !_glide.moving) _end();
  }

  Duration _repeatedAt = Duration.zero;

  /// No repeat for this long: the key was let go and nobody said so (another
  /// app came over this one).
  static const _lost = Duration(milliseconds: 700);

  /// The held key's steps come from the ring itself ([RowGlide.run]): its
  /// repeats have nothing to do.
  bool get runs => _glide._next != null;

  /// After a step the ring took ([go]): it takes the next ones itself.
  void run(double row, bool Function() next) {
    if (!moving || !_down || RowGlide.debugJumps) return;
    _glide.run(
        row, () => moving && RowGlide.clock() - _repeatedAt < _lost && next());
  }

  void letGo() => _glide.letGo();

  /// A step to [row] in a list that moves its view itself: [middle] is the
  /// view's offset with the row in the ring's place ([slot]), past the ends for
  /// the first and last rows. True = the ring goes there with the view;
  /// false = the row has its own highlight, and the view is the list's to move.
  bool go(RingedRow row,
      {required double middle, required double height, required bool held}) {
    _reached(row);
    final stop = _Stop(row, middle, height);
    if ((held || _down && !RowGlide.debugJumps) &&
        _to(stop, RowGlideList.heldWindow)) {
      return true;
    }
    _rest(stop);
    return false;
  }

  /// The remote goes to a row that isn't built yet, or by itself.
  void rest() => _rest(null);

  /// A held key's step. False = the ring can't take it from here.
  bool _to(_Stop stop, Duration window) {
    final scroll = _glide._scroll;
    final position = scroll.position;
    double? from;
    if (!moving) {
      final last = _stops.lastOrNull;
      if (last == null ||
          identical(last.row, stop.row) ||
          !identical(last.row, _before)) {
        return false;
      }
      // Another highlight is under way, or the list is elsewhere.
      if (_glide._steps.isNotEmpty) return false;
      final there = _glide._within(last.middle);
      if ((scroll.offset - there).abs() > last.height) return false;
      from = scroll.offset + last.middle - there;
    }
    _glide.to(stop.middle,
        rowExtent: stop.height,
        heldKey: true,
        // Of a three-row guide too, on a box that is late.
        reach: math.max(position.viewportDimension, 6 * stop.height),
        from: from ?? _glide._value,
        window: window);
    if (!_glide.moving) return false;
    _stops.add(stop);
    if (from != null) {
      _glide._value = from;
      _place();
      shown.value = true;
      // The row it sets off from, and the one that would have it.
      for (final row in {_lit, stop.row, ..._over}) {
        row?.ringChanged();
      }
    }
    return true;
  }

  /// The remote is on a row with its own highlight.
  void _rest(_Stop? stop) {
    _end();
    _stops.clear();
    if (stop != null) _stops.add(stop);
  }

  void _follow() {
    if (!moving) return;
    if (_glide.moving) {
      _place();
    } else if (_down && _waits) {
      _glide._value = _stops.last.middle;
      _place();
    } else {
      _end();
    }
  }

  /// The list is where the last step wanted it, not moved by something else.
  bool get _waits {
    final last = _stops.lastOrNull;
    final scroll = _glide._scroll;
    return last != null &&
        scroll.positions.length == 1 &&
        (scroll.offset - _glide._at).abs() <= last.height;
  }

  void _place() {
    final value = _glide._value;
    final position = _glide._scroll.position;
    // Behind it for good: the ones before the last row it passed.
    while (_stops.length > 2 &&
        (_stops[1].middle - value) * (_stops[1].middle - _stops[0].middle) <=
            0) {
      _stops.removeAt(0);
    }
    final a = _stops.first, b = _stops.length > 1 ? _stops[1] : a;
    final way = b.middle - a.middle;
    final t = way == 0 ? 1.0 : ((value - a.middle) / way).clamp(0.0, 1.0);
    _way = t;
    _height = a.height + (b.height - a.height) * t;
    _top = value -
        _glide._within(value) +
        (slot ?? (position.viewportDimension - _height) / 2);
    // Over the row its middle is on.
    final edge = a.middle + way.sign * a.height / 2;
    final lit = (value - edge) * way.sign < 0 ? a.row : b.row;
    if (!identical(lit, _lit)) {
      final old = _lit;
      _lit = lit;
      if (moving) {
        old?.ringChanged();
        lit.ringChanged();
      }
    }
    if (clears &&
        (_over.length != (way == 0 ? 1 : 2) ||
            !_over.contains(a.row) ||
            !_over.contains(b.row))) {
      final old = _over;
      _over = {a.row, b.row};
      if (moving) {
        for (final row in old.union(_over)) {
          if (!old.contains(row) || !_over.contains(row)) row.ringChanged();
        }
      }
    }
    notifyListeners();
  }

  void _end() {
    if (!moving) return;
    shown.value = false;
    final rows = {_lit, _stops.lastOrNull?.row, ..._over};
    _lit = null;
    _over = const {};
    for (final row in rows) {
      row?.ringChanged();
    }
  }

  /// The remote left [row]: with no other row reached, it left the list.
  void _left(RingedRow row) {
    if (!moving) return;
    scheduleMicrotask(() {
      if (moving && identical(_stops.lastOrNull?.row, row) && !row.hasRemote) {
        _end();
      }
    });
  }

  void _forget(RingedRow row) {
    if (identical(_lit, row)) _lit = null;
    if (identical(_on, row)) _on = null;
    if (identical(_before, row)) _before = null;
    if (_over.contains(row)) _over = {..._over}..remove(row);
    if (!_stops.any((s) => identical(s.row, row))) return;
    _stops.removeWhere((s) => identical(s.row, row));
    if (_stops.isEmpty && moving) shown.value = false;
  }

  @override
  void dispose() {
    _glide._follow = null;
    shown.dispose();
    super.dispose();
  }
}

/// One of the ring's two halves, behind or over the rows: cut where the rows
/// are, moved without being drawn again.
class RowRingLayer extends StatelessWidget {
  const RowRingLayer(this.ring, this.builder, {super.key});
  final RowRing ring;
  final WidgetBuilder builder;

  @override
  Widget build(BuildContext context) => Positioned.fill(
        child: IgnorePointer(
          child: RepaintBoundary(
            child: ValueListenableBuilder<bool>(
              valueListenable: ring.shown,
              builder: (context, shown, _) => !shown
                  ? const SizedBox.expand()
                  : ClipRect(
                      child: CustomSingleChildLayout(
                        delegate: _RingPlace(ring),
                        child: RepaintBoundary(child: builder(context)),
                      ),
                    ),
            ),
          ),
        ),
      );
}

class _RingPlace extends SingleChildLayoutDelegate {
  _RingPlace(this.ring) : super(relayout: ring);
  final RowRing ring;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints.tightFor(
          width: ring._span?.width ?? constraints.maxWidth,
          height: ring._height);

  @override
  Offset getPositionForChild(Size size, Size childSize) =>
      Offset(ring._span?.left ?? 0, ring._top);

  @override
  bool shouldRelayout(_RingPlace old) => old.ring != ring;
}
