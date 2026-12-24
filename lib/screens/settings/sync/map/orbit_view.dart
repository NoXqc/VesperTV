// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../../l10n/l10n.dart';
import '../../../../models/viewer_profile.dart';
import '../../../../services/sync_map.dart';
import '../../../../services/sync_map_cursor.dart';
import '../../../../utils/focus_look.dart';
import '../../../../utils/time_format.dart';
import '../../../../widgets/profile_card.dart';
import 'constellation_view.dart';
import 'sync_map_view.dart';

/// The sync map as a solar system (owner, 2026-12-23): the device is the
/// sun, its profiles the planets, the chosen profile's playlists the moons;
/// the devices are a strip under the sky. Started from the profiles, the
/// profile is the sun and the devices are its planets. A planet that isn't
/// connected is hollow, on a dotted orbit. The remote's moves:
/// orbit_move.dart.
///
/// What a box pays for it (CLAUDE.md §10 "Frame cost"): the sky with its
/// stars and the sun's light is one picture made once per size; the orbits
/// are painted again only when the sun, a connection or the chosen planet
/// changes; a step along the moons or the strip repaints the planets and
/// names alone. Nothing moves by itself: the planets slide for [slide] when
/// another one is chosen (not with Focus style Quiet), then everything rests.
class OrbitView extends StatefulWidget {
  const OrbitView({super.key, required this.view});

  final SyncMapView view;

  static const slide = Duration(milliseconds: 180);

  @override
  State<OrbitView> createState() => _OrbitViewState();
}

/// The first of the [fit] shown out of [count]: [first] as it was, moved only
/// as far as [at] needs to be among them.
@visibleForTesting
int orbitWindow(int first, int at, int count, int fit) => count <= fit
    ? 0
    : (at < first ? at : math.max(first, at - fit + 1)).clamp(0, count - fit);

/// A planet's place: its centre, its size, the ring its moons are on and the
/// box of its name.
@immutable
class OrbitPlanet {
  const OrbitPlanet(
      {required this.index,
      required this.at,
      required this.radius,
      required this.ring,
      required this.name,
      required this.above,
      required this.near});

  /// The branch it is (`SyncMapTree`).
  final int index;
  final Offset at;
  final double radius, ring;
  final Rect name;

  /// The name is over the planet, not under it: every other one, so two names
  /// are never beside each other.
  final bool above;

  /// The chosen one.
  final bool near;

  static OrbitPlanet lerp(OrbitPlanet a, OrbitPlanet b, double t) =>
      OrbitPlanet(
          index: b.index,
          at: Offset.lerp(a.at, b.at, t)!,
          radius: ui.lerpDouble(a.radius, b.radius, t)!,
          ring: ui.lerpDouble(a.ring, b.ring, t)!,
          name: Rect.lerp(a.name, b.name, t)!,
          above: b.above,
          near: b.near);

  @override
  bool operator ==(Object other) =>
      other is OrbitPlanet &&
      other.index == index &&
      other.at == at &&
      other.radius == radius &&
      other.ring == ring &&
      other.name == name &&
      other.above == above &&
      other.near == near;

  @override
  int get hashCode => Object.hash(index, at, radius, ring, name, above, near);
}

/// A moon's place on the chosen planet's ring, with its playlist's name.
@immutable
class OrbitMoon {
  const OrbitMoon({required this.index, required this.box});

  /// In `SyncMapData.lists`.
  final int index;

  /// The tick (on the ring) and the longest name there is room for.
  final Rect box;
}

/// "3 more": [index] is the nearest one left out.
@immutable
class OrbitMore {
  const OrbitMore(
      {required this.index, required this.count, required this.box});
  final int index, count;
  final Rect box;
}

/// The sizes that follow from the sky's size, the text size and how many
/// branches and playlists there are. They don't depend on where the remote
/// is, so moving it never changes how many planets or moons show.
@immutable
class OrbitSizes {
  factory OrbitSizes(
      {required Size sky,
      required double text,
      required int branches,
      required int lists,
      double longest = 190}) {
    final most =
        math.min(sky.width / 930, sky.height / 330).clamp(0.85, 1.6).toDouble();
    // On a big screen the bodies get smaller before a planet is left out,
    // down to what a TV shows.
    final least = math.min(most, 1.0);
    OrbitSizes? best;
    for (var unit = most;; unit = math.max(least, unit - 0.1)) {
      final sizes = OrbitSizes._at(unit, sky, text, branches, lists, longest);
      if (best == null || sizes.planets > best.planets) best = sizes;
      if (sizes.planets >= branches || unit <= least) return best;
    }
  }

  factory OrbitSizes._at(double unit, Size sky, double text, int branches,
      int lists, double longest) {
    final font = unit.clamp(1.0, 1.25).toDouble();
    final em = font * text;
    final names = (nameSize + subSize) * lineHeight * em + 3;
    final row = moonSize * lineHeight * em + 9;
    // The chosen planet's ring: its name over (or under) it has to fit too.
    final most =
        math.min(92 * unit, math.max(row * 1.5, (sky.height - names - 18) / 2));
    // Half a row past the ring's end at most, so the first moon's name stays
    // clear of the planet's.
    double reach(double ring) => math.min(ring * 0.92, ring - row / 2 + 2);
    final fit = math.max(3, (2 * reach(most) / row + 1e-6).floor() + 1);
    final rows = math.min(lists, fit);
    final gap = rows < 2
        ? 0.0
        : math.min(2 * reach(most) / (rows - 1),
            math.max(row, math.min(152 * unit / (rows - 1), 38 * unit)));
    final half = (rows - 1) / 2 * gap;
    final ring = rows <= 0
        ? 44.0 * unit
        : math.max(math.min(62 * unit, most),
            math.max(half / 0.92, half + row / 2 - 2));
    final sizes = OrbitSizes._(
        sky: sky,
        unit: unit,
        font: font,
        em: em,
        names: names,
        row: row,
        rows: math.max(0, rows),
        gap: gap,
        near: ring,
        branches: branches,
        lists: lists,
        longest: longest,
        planets: 0);
    var n = math.max(1, branches);
    while (n > 1 && !sizes._fits(n)) {
      n--;
    }
    return sizes._showing(math.min(n, branches));
  }

  const OrbitSizes._(
      {required this.sky,
      required this.unit,
      required this.font,
      required this.em,
      required this.names,
      required this.row,
      required this.rows,
      required this.gap,
      required this.near,
      required this.branches,
      required this.lists,
      required this.longest,
      required this.planets});

  OrbitSizes _showing(int planets) => OrbitSizes._(
      sky: sky,
      unit: unit,
      font: font,
      em: em,
      names: names,
      row: row,
      rows: rows,
      gap: gap,
      near: near,
      branches: branches,
      lists: lists,
      longest: longest,
      planets: planets);

  static const nameSize = 14.5, subSize = 12.0, moonSize = 13.5;
  static const lineHeight = 1.25;

  final Size sky;

  /// Bodies and distances against the drawing on a TV (928 x 385).
  final double unit;

  /// Texts against the same: they grow less, and never shrink.
  final double font;

  /// [font] with the viewer's text size.
  final double em;

  /// Height of a planet's name with the line under it.
  final double names;

  /// Height of a moon's row, how many there are, and from one to the next.
  final double row, gap;
  final int rows;

  /// The chosen planet's ring.
  final double near;
  final int branches, lists;

  /// The longest playlist name's width, at a text size of 1.
  final double longest;

  /// How many planets show at once.
  final int planets;

  double get far => 34 * unit;
  double get sunRadius => 45 * unit;
  Offset get sun => Offset(118 * unit, sky.height / 2);
  double get tick => 8.5 * font;
  double get dot => 4.4 * unit;

  /// From a ring to its planet's name: past the dots on the small ones.
  double clear(bool near) => near ? 4 : dot + 3;

  /// The root's name under the sun.
  double get sunTextTop => sun.dy + sunRadius + 6 * unit;

  /// The lines under that name: two, one in a very low window.
  int get sunLines => sunTextTop + _sunText(2) <= sky.height ? 2 : 1;
  double get sunText => _sunText(sunLines);
  double _sunText(int lines) => (16 + lines * subSize) * lineHeight * em;

  /// The moons' names reach this far over and under their planet's middle.
  double get moonsHalf => rows == 0 ? 0 : (rows - 1) / 2 * gap + row / 2;

  /// Rows that carry a playlist: with more than fit, the first and the last
  /// row say how many more there are.
  int get moons => lists > rows ? rows - 2 : rows;

  double get moreWidth => 72 * em;

  /// The narrowest and the widest room for a moon's name.
  double get _labelMin => math.min(96, longest + 3) * em;
  double get _labelMax => math.min(190, longest + 3) * em;

  /// From the chosen planet's ring to the end of its moons' names.
  double _reach(double label) =>
      rows == 0 ? 6 * unit : tick + 7 * font + label + 10 * font;

  /// Half of the narrowest name box: "Not on this device" on one line.
  double get _halfName => 55 * em;

  /// Where the names may start: right of the sun and of "3 more" over it.
  double get _left =>
      sun.dx +
      (branches > planets ? math.max(40 * unit, moreWidth / 2) + 2 : 28 * unit);

  double get _right => sky.width - (branches > planets ? moreWidth : 2);

  /// The planets' distance from the left edge, the narrowest way.
  List<double> _across(int n, int chosen, double label) {
    final start = sun.dx + sunRadius;
    final xs = <double>[
      math.max(chosen == 0 ? start + 16 * unit + near : start + 22 * unit + far,
          _left + _halfName)
    ];
    for (var i = 1; i < n; i++) {
      xs.add(xs.last +
          (i == chosen
              ? far + near + 12 * unit
              : i == chosen + 1
                  ? near +
                      _reach(label) +
                      math.max(far + 10 * unit, _halfName + 6)
                  : math.max(2 * far + 10 * unit, _halfName + 4)));
    }
    return xs;
  }

  /// How much of the sky's width [n] planets leave with [chosen] open.
  double _spare(int n, int chosen, double label) {
    final last = _across(n, chosen, label).last;
    final body = chosen == n - 1 ? near + _reach(label) : far + 6;
    return math.min(_right - last - body, sky.width - last - _halfName);
  }

  bool _fits(int n) {
    // Fewer planets than branches need room for "3 more".
    final s = _showing(n);
    for (var i = 0; i < n; i++) {
      if (s._spare(n, i, _labelMin) < 0) return false;
    }
    return true;
  }

  @override
  bool operator ==(Object other) =>
      other is OrbitSizes &&
      other.sky == sky &&
      other.em == em &&
      other.font == font &&
      other.branches == branches &&
      other.lists == lists &&
      other.longest == longest;

  @override
  int get hashCode => Object.hash(sky, em, font, branches, lists, longest);
}

/// Where everything in the sky is, with the planet at [chosen] open.
@immutable
class OrbitLayout {
  factory OrbitLayout(OrbitSizes s,
      {required int chosen, int first = 0, int firstMoon = 0}) {
    final n = s.planets, open = chosen - first;
    final sun = s.sun, sky = s.sky;
    final sunText = Rect.fromCenter(
        center: Offset(sun.dx, 0), width: 2 * (90 * s.unit), height: 0);
    final planets = <OrbitPlanet>[];
    var label = s._labelMin;
    if (n > 0) {
      // What is left goes to the moons' names first, then between planets.
      var spare = math.max(0.0, s._spare(n, open, label));
      final wider = math.min(spare * 0.5, s._labelMax - label);
      label += wider;
      spare -= wider;
      final step = math.min(spare / (n + 1), 90 * s.unit);
      final xs = [
        for (final (i, x) in s._across(n, open, label).indexed)
          x + step * (i + 0.6)
      ];
      double centre(int i) {
        final ring = i == open ? s.near : s.far;
        final off = 14 * s.unit + 0.04 * (xs[i] - sun.dx);
        // The ring and the name inside the sky.
        final most = sun.dy - ring - s.clear(i == open) - s.names - 2;
        final other = sun.dy - ring - 6;
        final up = math.min(off, math.min(most, other));
        return sun.dy + (i.isEven ? -up : up);
      }

      final ys = [for (var i = 0; i < n; i++) centre(i)];
      for (var i = 0; i < n; i++) {
        final near = i == open, above = i.isEven;
        final ring = near ? s.near : s.far;
        final out = ring + s.clear(near);
        final edge = ys[i] + (above ? -out : out);
        final x = xs[i];
        // A name has the room up to the next one on its side of the orbits,
        // the edges, the sun's name and the chosen planet's ring and moons.
        var half = math.min(math.min(88 * s.em, x - s._left), sky.width - x);
        for (final j in [i - 2, i + 2]) {
          if (j >= 0 && j < n) half = math.min(half, (xs[j] - x).abs() / 2 - 4);
        }
        // Beside them, not over or under them.
        bool beside(double top, double bottom) =>
            (above ? edge - s.names : edge) < bottom &&
            (above ? edge : edge + s.names) > top;
        if (beside(s.sunTextTop, s.sunTextTop + s.sunText)) {
          half = math.min(half, x - sunText.right - 4);
        }
        if (i == open + 1 &&
            beside(ys[open] - s.moonsHalf, ys[open] + s.moonsHalf)) {
          half = math.min(half, x - xs[open] - s.near - s._reach(label) - 4);
        }
        if ((i - open).abs() == 1) {
          final r = s.near + 3, off = (edge - ys[open]).abs();
          if (off < r) {
            half = math.min(
                half, (x - xs[open]).abs() - math.sqrt(r * r - off * off));
          }
        }
        planets.add(OrbitPlanet(
            index: first + i,
            at: Offset(x, ys[i]),
            radius: (near ? 25 : 20) * s.unit,
            ring: ring,
            above: above,
            near: near,
            name: Rect.fromLTRB(x - half, above ? edge - s.names : edge,
                x + half, above ? edge : edge + s.names)));
      }
    }

    final last = planets.isEmpty ? null : planets.last;
    // The outermost orbit stays inside the sky.
    var tilt = 0.245;
    for (final p in planets) {
      final d = p.at - sun, half = sun.dy - 5;
      tilt = math.min(
          tilt, math.sqrt(math.max(1, half * half - d.dy * d.dy)) / d.dx);
    }
    final row = math.max(20.0, OrbitSizes.subSize * 1.25 * s.em + 6);
    final after = s.branches - first - n;
    final side = s._left - 2 - sun.dx;

    final open_ = planets.where((p) => p.near).firstOrNull;
    final list = <OrbitMoon>[];
    OrbitMore? over, under;
    if (open_ != null && s.rows > 0) {
      Rect at(int r) {
        final y = (r - (s.rows - 1) / 2) * s.gap;
        final x = math.sqrt(math.max(0, s.near * s.near - y * y));
        return Rect.fromLTWH(
            open_.at.dx + x - s.tick - 4 * s.font,
            open_.at.dy + y - s.row / 2 + 1,
            2 * s.tick + 21 * s.font + label,
            s.row - 2);
      }

      final windowed = s.lists > s.rows, shift = windowed ? 1 : 0;
      for (var i = 0; i < s.moons; i++) {
        list.add(OrbitMoon(index: firstMoon + i, box: at(i + shift)));
      }
      if (windowed && firstMoon > 0) {
        over = OrbitMore(index: firstMoon - 1, count: firstMoon, box: at(0));
      }
      final rest = s.lists - firstMoon - s.moons;
      if (windowed && rest > 0) {
        under = OrbitMore(
            index: firstMoon + s.moons, count: rest, box: at(s.rows - 1));
      }
    }
    return OrbitLayout._(
        sizes: s,
        tilt: tilt,
        sunText: Rect.fromLTRB(
            sunText.left, s.sunTextTop, sunText.right, sky.height),
        planets: planets,
        moons: list,
        moreMoonsOver: over,
        moreMoonsUnder: under,
        before: first == 0
            ? null
            : OrbitMore(
                index: first - 1,
                count: first,
                box: Rect.fromLTRB(
                    sun.dx - side,
                    sun.dy - s.sunRadius - 8 * s.unit - row,
                    sun.dx + side,
                    sun.dy - s.sunRadius - 8 * s.unit)),
        after: after <= 0 || last == null
            ? null
            : OrbitMore(
                index: first + n,
                count: after,
                box: Rect.fromLTRB(sky.width - s.moreWidth, sun.dy - row / 2,
                    sky.width, sun.dy + row / 2)));
  }

  const OrbitLayout._(
      {required this.sizes,
      required this.tilt,
      required this.sunText,
      required this.planets,
      required this.moons,
      required this.before,
      required this.after,
      required this.moreMoonsOver,
      required this.moreMoonsUnder});

  final OrbitSizes sizes;

  /// An orbit's height against its width.
  final double tilt;
  final Rect sunText;
  final List<OrbitPlanet> planets;
  final List<OrbitMoon> moons;
  final OrbitMore? before, after, moreMoonsOver, moreMoonsUnder;

  /// From [a] to [b]: only while the same planets show.
  static OrbitLayout lerp(OrbitLayout a, OrbitLayout b, double t) {
    if (t >= 1 ||
        a.sizes != b.sizes ||
        a.planets.length != b.planets.length ||
        a.planets.isEmpty ||
        a.planets.first.index != b.planets.first.index) {
      return b;
    }
    final planets = [
      for (var i = 0; i < b.planets.length; i++)
        OrbitPlanet.lerp(a.planets[i], b.planets[i], t)
    ];
    // The moons come with their planet.
    final by = planets.firstWhere((p) => p.near).at -
        b.planets.firstWhere((p) => p.near).at;
    OrbitMore? moved(OrbitMore? m) => m == null
        ? null
        : OrbitMore(index: m.index, count: m.count, box: m.box.shift(by));
    return OrbitLayout._(
        sizes: b.sizes,
        tilt: ui.lerpDouble(a.tilt, b.tilt, t)!,
        sunText: b.sunText,
        planets: planets,
        moons: [
          for (final m in b.moons)
            OrbitMoon(index: m.index, box: m.box.shift(by))
        ],
        before: b.before,
        after: b.after,
        moreMoonsOver: moved(b.moreMoonsOver),
        moreMoonsUnder: moved(b.moreMoonsUnder));
  }
}

class _OrbitViewState extends State<OrbitView>
    with SingleTickerProviderStateMixin {
  // Rests at 1; runs once per chosen planet, never by itself.
  late final AnimationController _move =
      AnimationController(vsync: this, duration: OrbitView.slide, value: 1);
  OrbitLayout? _from, _to;
  int _firstPlanet = 0, _firstMoon = 0, _firstRoot = 0;

  /// Worked out once per size and count, not on every press.
  OrbitSizes? _sizes;
  Object? _sizesFor;
  double _longest = 0;
  Object? _longestFor;

  SyncMapView get _view => widget.view;
  SyncMapDraft get _draft => _view.draft;
  SyncMapData get _data => _view.data;
  SyncMapTree get _tree => _view.tree;
  SyncMapCursor get _cursor => _view.cursor;
  int get _root => _cursor.root;

  static int _chosenIn(SyncMapView view) {
    final tree = view.tree, at = view.cursor;
    return tree.branches == 0
        ? 0
        : (at.branch ?? tree.firstBranch(at.root)).clamp(0, tree.branches - 1);
  }

  @override
  void didUpdateWidget(OrbitView old) {
    super.didUpdateWidget(old);
    final to = _to, before = old.view.tree;
    if (to == null || _tree.roots == 0 || before.roots == 0) return;
    if (_chosenIn(old.view) == _chosenIn(_view) ||
        old.view.start != _view.start ||
        before.rootId(old.view.cursor.root) != _tree.rootId(_root)) {
      return;
    }
    if (FocusLook.of(context) ||
        (MediaQuery.maybeDisableAnimationsOf(context) ?? false)) {
      _move.value = 1;
      return;
    }
    // From where they are, also in the middle of the last slide.
    _from = _at(to);
    _move.forward(from: 0);
  }

  @override
  void dispose() {
    _move.dispose();
    super.dispose();
  }

  OrbitLayout _at(OrbitLayout to) => _from == null || _move.isCompleted
      ? to
      : OrbitLayout.lerp(
          _from!, to, Curves.easeOutCubic.transform(_move.value));

  @override
  Widget build(BuildContext context) {
    if (_tree.roots == 0) return const SizedBox.shrink();
    // Its own layer: a step on the map doesn't repaint the page around it.
    return RepaintBoundary(
        child: MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3,
      child: LayoutBuilder(builder: (context, constraints) {
        final size = constraints.biggest;
        if (!size.isFinite || size.isEmpty) return const SizedBox.shrink();
        final text = MediaQuery.textScalerOf(context).scale(100) / 100;
        final font =
            math.min(size.width / 930, size.height / 385).clamp(1.0, 1.25);
        final strip = math.max(44.0 * font, 14 * 1.25 * font * text + 22);
        final gap = 10.0 * font;
        final sky = Size(size.width, math.max(1, size.height - strip - gap));
        return Column(children: [
          SizedBox.fromSize(size: sky, child: _sky(context, sky, text)),
          SizedBox(height: gap),
          SizedBox(
              height: strip,
              child: _strip(context, size.width, strip, font, text)),
        ]);
      }),
    ));
  }

  /// The width of the longest playlist name ([OrbitSizes.longest]): short
  /// names leave the room to the planets.
  double _longestName(BuildContext context) {
    final style = DefaultTextStyle.of(context).style.merge(const TextStyle(
        fontSize: OrbitSizes.moonSize, fontWeight: FontWeight.w500));
    final facts =
        Object.hash(style, Object.hashAll(_data.lists.map((l) => l.name)));
    if (facts == _longestFor) return _longest;
    _longestFor = facts;
    _longest = 0;
    final painter = TextPainter(textDirection: TextDirection.ltr, maxLines: 1);
    for (final l in _data.lists) {
      painter
        ..text = TextSpan(text: l.name, style: style)
        ..layout();
      _longest = math.max(_longest, painter.width);
    }
    painter.dispose();
    return _longest;
  }

  // ---- the sky ----

  Widget _sky(BuildContext context, Size sky, double text) {
    final chosen = _chosenIn(_view);
    // Its playlists aren't known here: no moons, and no room for them.
    final branches = _tree.branches;
    final lists = branches > 0 && _tree.listsKnown(_root, chosen)
        ? _data.lists.length
        : 0;
    final longest = lists == 0 ? 0.0 : _longestName(context);
    final facts = (sky, text, branches, lists, longest);
    if (_sizes == null || facts != _sizesFor) {
      _sizesFor = facts;
      _sizes = OrbitSizes(
          sky: sky,
          text: text,
          branches: branches,
          lists: lists,
          longest: longest);
    }
    final sizes = _sizes!;
    _firstPlanet = orbitWindow(_firstPlanet, chosen, branches, sizes.planets);
    _firstMoon =
        orbitWindow(_firstMoon, _cursor.list, lists, math.max(1, sizes.moons));
    final layout = _to = OrbitLayout(sizes,
        chosen: chosen, first: _firstPlanet, firstMoon: _firstMoon);
    final colours = _OrbitColours(Theme.of(context).colorScheme.primary,
        quiet: FocusLook.of(context));
    return ClipRect(
      child: AnimatedBuilder(
          animation: _move,
          builder: (context, _) => _bodies(context, _at(layout), colours)),
    );
  }

  Widget _bodies(BuildContext context, OrbitLayout at, _OrbitColours colours) {
    final s = at.sizes;
    return Stack(clipBehavior: Clip.none, children: [
      Positioned.fill(
        child: RepaintBoundary(
          key: const ValueKey('orbit-orbits'),
          child: Stack(fit: StackFit.expand, children: [
            _Sky(sizes: s, accent: colours.accent),
            CustomPaint(
                painter: OrbitPainter(layout: at, accent: colours.accent, on: [
              for (final p in at.planets) _tree.isOn(_root, p.index)
            ], moons: [
              for (final p in at.planets) p.near ? 0 : _countOf(p.index) ?? 0
            ])),
          ]),
        ),
      ),
      ..._sun(at, colours),
      if (at.before case final m?)
        _more(m, _cursor.to(SyncMapZone.branches, branch: m.index), s,
            Icons.chevron_left),
      if (at.after case final m?)
        _more(m, _cursor.to(SyncMapZone.branches, branch: m.index), s,
            Icons.chevron_right),
      for (final p in at.planets) _planet(p, s, colours),
      for (final m in at.moons) _moon(m, at, s, colours),
      if (at.moreMoonsOver case final m?)
        _more(m, _moonAt(at, m.index), s, Icons.keyboard_arrow_up),
      if (at.moreMoonsUnder case final m?)
        _more(m, _moonAt(at, m.index), s, Icons.keyboard_arrow_down),
    ]);
  }

  /// How many playlists the profile of [branch] uses; null = not known for
  /// its device.
  int? _countOf(int branch) => _tree.listsKnown(_root, branch)
      ? _draft.listsOf(_tree.profile(_root, branch).id).length
      : null;

  SyncMapCursor _moonAt(OrbitLayout at, int list) =>
      _cursor.to(SyncMapZone.lists,
          branch: at.planets.firstWhere((p) => p.near).index, list: list);

  List<Widget> _sun(OrbitLayout at, _OrbitColours colours) {
    final s = at.sizes;
    final (String name, String sub, Widget face) = _tree.byProfile
        ? _profileSun(_data.profiles[_root], s)
        : _deviceSun(_data.devices[_root], s, colours);
    return [
      Positioned.fromRect(
        rect: Rect.fromCircle(center: s.sun, radius: s.sunRadius),
        // The strip says it already.
        child: ExcludeSemantics(
          child: _view.tap(_cursor.to(SyncMapZone.roots),
              label: '', child: Center(child: face)),
        ),
      ),
      Positioned.fromRect(
        rect: at.sunText,
        child: IgnorePointer(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            _Plate(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text(name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                        color: _OrbitColours.ink,
                        fontSize: 16 * s.font,
                        height: 1.25,
                        fontWeight: FontWeight.w700)),
                if (sub.isNotEmpty)
                  Text(sub,
                      maxLines: s.sunLines,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                          color: _OrbitColours.muted,
                          fontSize: 12 * s.font,
                          height: 1.25)),
              ]),
            ),
          ]),
        ),
      ),
    ];
  }

  (String, String, Widget) _deviceSun(
          SyncMapDevice d, OrbitSizes s, _OrbitColours colours) =>
      (
        syncMapDeviceName(d),
        [
          if (d.you) tr('This device'),
          if (d.mother) tr('Mother ship'),
          if (!d.you && d.seen != null)
            tr('Last sync: {time}', {'time': _age(d.seen!)}),
        ].join(' · '),
        Icon(syncMapDeviceIcon(d), size: 34 * s.unit, color: colours.onAccent),
      );

  /// The profile's face in the sun, whose light stays around it.
  (String, String, Widget) _profileSun(ViewerProfile p, OrbitSizes s) {
    final size = 1.44 * s.sunRadius;
    return (
      p.displayName,
      [
        syncMapDeviceCount(_draft.devicesWith(p.id)),
        syncMapListCount(_draft.listsOf(p.id).length),
      ].join(' · '),
      SizedBox.square(dimension: size, child: _Globe(profile: p, size: size)),
    );
  }

  Widget _planet(OrbitPlanet p, OrbitSizes s, _OrbitColours colours) {
    final byProfile = _tree.byProfile;
    final profile = _tree.profile(_root, p.index);
    final device = _tree.device(_root, p.index);
    final name = byProfile ? syncMapDeviceName(device) : profile.displayName;
    final on = _tree.isOn(_root, p.index);
    final lit = _view.focused && _cursor.zone == SyncMapZone.branches && p.near;
    final count = _countOf(p.index);
    final sub = !on
        ? (byProfile ? tr('Not shown') : tr('Not on this device'))
        : byProfile && device.you
            ? tr('This device')
            : count == null
                ? null
                : syncMapListCount(count);
    final disc = Rect.fromCircle(center: p.at, radius: p.radius);
    final box = disc.expandToInclude(p.name);
    final body = disc.shift(-box.topLeft);
    return Positioned.fromRect(
      rect: box,
      child: _view.tap(
        _cursor.to(SyncMapZone.branches, branch: p.index),
        label: name,
        checked: on,
        holds: true,
        child: Stack(clipBehavior: Clip.none, children: [
          if (lit && !colours.quiet)
            Positioned.fromRect(
              rect: body.inflate(22 * s.unit),
              child: DecoratedBox(
                  decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: RadialGradient(colors: [
                        colours.accent.withValues(alpha: 0.75),
                        colours.accent.withValues(alpha: 0.55),
                        colours.accent.withValues(alpha: 0),
                      ], stops: const [
                        0,
                        0.52,
                        1
                      ]))),
            ),
          Positioned.fromRect(
              rect: body,
              child: byProfile
                  ? (on
                      ? _DeviceGlobe(
                          device: device, size: body.width, colours: colours)
                      : _Hollow(
                          child: Icon(syncMapDeviceIcon(device),
                              size: body.width * 0.46,
                              color: _OrbitColours.muted)))
                  : on
                      ? _Globe(profile: profile, size: body.width)
                      : _Hollow(
                          child: Text(
                              profile.displayName.isEmpty
                                  ? '?'
                                  : profile.displayName.characters.first
                                      .toUpperCase(),
                              textScaler: TextScaler.noScaling,
                              style: TextStyle(
                                  color: _OrbitColours.muted,
                                  fontSize: body.width * 0.42,
                                  height: 1,
                                  fontWeight: FontWeight.bold)))),
          if (lit)
            Positioned.fromRect(
              rect: body.inflate(colours.quiet ? 1.5 : 2),
              child: DecoratedBox(
                  decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                          color:
                              colours.quiet ? FocusLook.outline : colours.light,
                          width: colours.quiet
                              ? FocusLook.outlineWidth
                              : 2.5 * s.font))),
            ),
          Positioned.fromRect(
            rect: p.name.shift(-box.topLeft),
            child: Align(
              alignment: p.above ? Alignment.bottomCenter : Alignment.topCenter,
              child: _Plate(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text(name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          color: on ? _OrbitColours.ink : _OrbitColours.dim,
                          fontSize: OrbitSizes.nameSize * s.font,
                          height: OrbitSizes.lineHeight,
                          fontWeight: FontWeight.w600)),
                  if (sub != null)
                    Text(sub,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            color: _OrbitColours.muted,
                            fontSize: OrbitSizes.subSize * s.font,
                            height: OrbitSizes.lineHeight)),
                ]),
              ),
            ),
          ),
        ]),
      ),
    );
  }

  Widget _moon(
      OrbitMoon m, OrbitLayout at, OrbitSizes s, _OrbitColours colours) {
    final list = _data.lists[m.index];
    final place = _moonAt(at, m.index);
    final used = _draft.isUsed(_tree.profile(_root, place.branch!).id, list.id);
    final lit = _view.focused &&
        _cursor.zone == SyncMapZone.lists &&
        _cursor.list == m.index;
    return Positioned(
      left: m.box.left,
      top: m.box.top,
      height: m.box.height,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: m.box.width),
        child: _view.tap(
          place,
          label: list.name,
          checked: used,
          child: DecoratedBox(
            decoration: colours.pill(lit: lit, idle: _OrbitColours.plate),
            child: Padding(
              padding: EdgeInsets.only(left: 4 * s.font, right: 10 * s.font),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                SizedBox.square(
                    dimension: 2 * s.tick,
                    child: used
                        ? DecoratedBox(
                            decoration: BoxDecoration(
                                shape: BoxShape.circle, color: colours.accent),
                            child: Icon(Icons.check,
                                size: 1.5 * s.tick, color: colours.onAccent))
                        : const _Hollow()),
                SizedBox(width: 7 * s.font),
                Flexible(
                    child: Text(list.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            color: lit || used
                                ? _OrbitColours.ink
                                : _OrbitColours.dim,
                            fontSize: OrbitSizes.moonSize * s.font,
                            height: OrbitSizes.lineHeight,
                            fontWeight: FontWeight.w500))),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  /// "3 more", with the way to them; a click goes to the nearest.
  Widget _more(OrbitMore m, SyncMapCursor to, OrbitSizes s, IconData icon) =>
      Positioned.fromRect(
          rect: m.box,
          child: _view.tap(to,
              label: tr('{n} more', {'n': m.count}),
              child: _MoreMark(
                  count: m.count,
                  icon: icon,
                  font: s.font,
                  start: icon == Icons.keyboard_arrow_up ||
                      icon == Icons.keyboard_arrow_down)));

  // ---- the strip: the devices, or the profiles ----

  Widget _strip(BuildContext context, double width, double height, double font,
      double text) {
    final colours = _OrbitColours(Theme.of(context).colorScheme.primary,
        quiet: FocusLook.of(context));
    final n = _tree.roots, gap = 10.0 * font, em = font * text;
    int fitIn(double w) => math.max(1, ((w + gap) / (160 * em + gap)).floor());
    var fit = fitIn(width), room = width;
    final more = 72 * em;
    if (n > fit) {
      room = width - 2 * (more + gap);
      fit = fitIn(room);
    }
    final shown = math.min(n, fit);
    _firstRoot = orbitWindow(_firstRoot, _root, n, fit);
    final pill = math.min((room - (shown - 1) * gap) / shown, 230 * em);
    Widget mark(int count, int to, IconData icon) => SizedBox(
        width: more,
        height: height,
        child: _view.tap(_cursor.to(SyncMapZone.roots, root: to),
            label: tr('{n} more', {'n': count}),
            child: _MoreMark(count: count, icon: icon, font: font)));
    final before = _firstRoot, after = n - _firstRoot - shown;
    return Row(children: [
      if (before > 0) ...[
        mark(before, before - 1, Icons.chevron_left),
        SizedBox(width: gap),
      ],
      for (var i = before; i < before + shown; i++) ...[
        if (i > before) SizedBox(width: gap),
        SizedBox(width: pill, height: height, child: _pill(i, font, colours)),
      ],
      if (after > 0) ...[
        SizedBox(width: gap),
        mark(after, before + shown, Icons.chevron_right),
      ],
    ]);
  }

  Widget _pill(int i, double font, _OrbitColours colours) {
    final here = i == _root;
    final lit = _view.focused && here && _cursor.zone == SyncMapZone.roots;
    final String name;
    final Widget face;
    if (_tree.byProfile) {
      final p = _data.profiles[i];
      name = p.displayName;
      face = SyncMapFace(profile: p, size: 25 * font);
    } else {
      final d = _data.devices[i];
      name = syncMapDeviceName(d);
      face = SizedBox.square(
        dimension: 25 * font,
        child: DecoratedBox(
          decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: here ? colours.accent : _OrbitColours.edge),
          child: Icon(syncMapDeviceIcon(d),
              size: 15 * font,
              color: here ? colours.onAccent : _OrbitColours.muted),
        ),
      );
    }
    return _view.tap(
      _cursor.to(SyncMapZone.roots, root: i),
      label: name,
      selected: here,
      child: DecoratedBox(
        decoration: colours.pill(
            lit: lit,
            idle: _OrbitColours.box,
            edge: here
                ? colours.accent.withValues(alpha: 0.5)
                : _OrbitColours.edge),
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: 11 * font),
          child: Row(children: [
            face,
            SizedBox(width: 9 * font),
            Flexible(
                child: Text(name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        color: here ? _OrbitColours.ink : _OrbitColours.muted,
                        fontSize: 14 * font,
                        height: 1.25,
                        fontWeight: FontWeight.w500))),
          ]),
        ),
      ),
    );
  }
}

/// "2 h ago", as Settings > Sync says it.
String _age(DateTime at) {
  final d = DateTime.now().difference(at);
  if (d.inMinutes < 1) return tr('just now');
  if (d.inMinutes < 60) return tr('{n} min ago', {'n': d.inMinutes});
  if (d.inHours < 24) return tr('{n} h ago', {'n': d.inHours});
  return TimeFormat.dateTime(at.toLocal());
}

/// The accent and what goes with it; the sky's own colours stay the same with
/// every theme colour.
class _OrbitColours {
  _OrbitColours(this.accent, {required this.quiet});

  final Color accent;
  final bool quiet;

  late final Color onAccent = Color.lerp(accent, Colors.black, 0.84)!;
  late final Color light = Color.lerp(accent, Colors.white, 0.82)!;

  static const sky = Color(0xFF08080B);

  /// Behind a text: the orbits stop there instead of crossing the letters.
  static const plate = Color(0xD108080B);
  static const box = Color(0xFF121216);
  static const edge = Color(0xFF26262C);
  static const ink = Color(0xFFF5F1E8);
  static const muted = Color(0xFFB9B3A7);
  static const dim = Color(0xFFA8A297);
  static const off = Color(0xFF8A847A);

  BoxDecoration pill({required bool lit, required Color idle, Color? edge}) {
    final round = BorderRadius.circular(40);
    if (!lit) {
      return BoxDecoration(
          color: idle,
          borderRadius: round,
          border: Border.all(color: edge ?? Colors.transparent, width: 1.5));
    }
    return BoxDecoration(
        // Over the orbits the tint alone would let them through.
        color: quiet
            ? Color.alphaBlend(FocusLook.tint, box)
            : Color.alphaBlend(accent.withValues(alpha: 0.17), box),
        borderRadius: round,
        border:
            Border.all(color: quiet ? FocusLook.outline : accent, width: 1.5));
  }
}

/// A text's dark ground, no wider than the text.
class _Plate extends StatelessWidget {
  const _Plate({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => DecoratedBox(
      decoration: BoxDecoration(
          color: _OrbitColours.plate, borderRadius: BorderRadius.circular(7)),
      child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4), child: child));
}

class _MoreMark extends StatelessWidget {
  const _MoreMark(
      {required this.count,
      required this.icon,
      required this.font,
      this.start = false});
  final int count;
  final IconData icon;
  final double font;

  /// At the start of its box (a moon's row), not in the middle.
  final bool start;

  @override
  Widget build(BuildContext context) {
    final arrow = Icon(icon, size: 16 * font, color: _OrbitColours.muted);
    return Align(
      alignment: start ? Alignment.centerLeft : Alignment.center,
      child: _Plate(
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (icon != Icons.chevron_right) arrow,
          Flexible(
              child: Text(tr('{n} more', {'n': count}),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      color: _OrbitColours.muted,
                      fontSize: OrbitSizes.subSize * font,
                      height: OrbitSizes.lineHeight))),
          if (icon == Icons.chevron_right) arrow,
        ]),
      ),
    );
  }
}

/// A globe is lit from the sun's side, as in the drawing.
const _sunlit = DecoratedBox(
    decoration: BoxDecoration(
        gradient: RadialGradient(
            center: Alignment(-0.36, -0.44),
            radius: 1.05,
            colors: [
      Color(0x4DFFFFFF),
      Color(0x00FFFFFF),
      Color(0x00000000),
      Color(0x73000000),
    ],
            stops: [
      0,
      0.42,
      0.55,
      1
    ])));

/// A device that shows the profile: its icon on a globe.
class _DeviceGlobe extends StatelessWidget {
  const _DeviceGlobe(
      {required this.device, required this.size, required this.colours});
  final SyncMapDevice device;
  final double size;
  final _OrbitColours colours;

  @override
  Widget build(BuildContext context) => ClipOval(
        child: Stack(fit: StackFit.expand, children: [
          ColoredBox(
              color: Color.alphaBlend(
                  colours.accent.withValues(alpha: 0.3), _OrbitColours.edge)),
          _sunlit,
          Icon(syncMapDeviceIcon(device),
              size: size * 0.5, color: colours.light),
        ]),
      );
}

/// A profile: its photo or letter, as a globe.
class _Globe extends StatelessWidget {
  const _Globe({required this.profile, required this.size});
  final ViewerProfile profile;
  final double size;

  @override
  Widget build(BuildContext context) => ClipOval(
        child: Stack(fit: StackFit.expand, children: [
          ProfilePortrait(
              // Without the lock / child badge: it would cover the face.
              profile: ViewerProfile(
                  id: profile.id,
                  name: profile.displayName,
                  colorIndex: profile.colorIndex,
                  isRestricted: false,
                  createdAt: profile.createdAt,
                  photoVersion: profile.photoVersion),
              width: size,
              height: size),
          _sunlit,
        ]),
      );
}

/// Not connected: a dashed circle, with [child] in it.
class _Hollow extends StatelessWidget {
  const _Hollow({this.child});
  final Widget? child;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(painter: const _DashedCircle(), child: Center(child: child));
}

class _DashedCircle extends CustomPainter {
  const _DashedCircle();

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero), r = size.shortestSide / 2;
    canvas.drawCircle(c, r, Paint()..color = _OrbitColours.box);
    final n = (2 * math.pi * r / 6.5).round().clamp(8, 40);
    final step = 2 * math.pi / n;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..color = _OrbitColours.off;
    final dashes = Path();
    for (var i = 0; i < n; i++) {
      dashes.addArc(
          Rect.fromCircle(center: c, radius: r - 0.75), i * step, step * 0.58);
    }
    canvas.drawPath(dashes, paint);
  }

  @override
  bool shouldRepaint(_DashedCircle old) => false;
}

/// The orbits, the rings with a dot per playlist, and the sun's disc.
@visibleForTesting
class OrbitPainter extends CustomPainter {
  const OrbitPainter(
      {required this.layout,
      required this.accent,
      required this.on,
      required this.moons});

  final OrbitLayout layout;
  final Color accent;

  /// Per planet of [layout]: it is on the device, and its dots.
  final List<bool> on;
  final List<int> moons;

  @override
  void paint(Canvas canvas, Size size) {
    final s = layout.sizes, sun = s.sun, w = s.unit;
    // The orbits go on past the sky's edges: they fade there.
    Paint line(Color c, double width) => Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..shader = ui.Gradient.linear(
          Offset.zero,
          Offset(size.width, 0),
          [c.withValues(alpha: 0), c, c, c.withValues(alpha: 0)],
          [0, math.min(0.3, 90 * w / size.width), 1 - 26 * w / size.width, 1]);
    void orbit(OrbitPlanet p, Paint paint, {bool dotted = false}) {
      final d = p.at - sun;
      final a =
          math.sqrt(d.dx * d.dx + d.dy * d.dy / (layout.tilt * layout.tilt));
      final b = a * layout.tilt;
      if (!dotted) {
        canvas.drawOval(
            Rect.fromCenter(center: sun, width: 2 * a, height: 2 * b), paint);
        return;
      }
      // Points along it, not a measured path: this runs on every frame of a
      // slide.
      final points = <double>[];
      final dash = 2.4 * w, step = 8.5 * w;
      for (var t = 0.0; t < 2 * math.pi;) {
        final x = -a * math.sin(t), y = b * math.cos(t);
        final speed = math.sqrt(x * x + y * y);
        final p = sun + Offset(a * math.cos(t), b * math.sin(t));
        if (p.dx > -4 && p.dx < size.width + 4) {
          points
            ..add(p.dx)
            ..add(p.dy)
            ..add(p.dx + x / speed * dash)
            ..add(p.dy + y / speed * dash);
        }
        t += step / speed;
      }
      canvas.drawRawPoints(
          ui.PointMode.lines, Float32List.fromList(points), paint);
    }

    OrbitPlanet? near;
    var nearOn = false;
    for (final (i, p) in layout.planets.indexed) {
      if (p.near) {
        near = p;
        nearOn = on[i];
        continue;
      }
      orbit(
          p,
          on[i]
              ? line(accent.withValues(alpha: 0.36), 1.2 * w)
              : line(_OrbitColours.off.withValues(alpha: 0.5), 1.1 * w),
          dotted: !on[i]);
    }
    // The chosen one's over the others.
    if (near != null) {
      orbit(
          near,
          nearOn
              ? line(accent, 2 * w)
              : line(_OrbitColours.off.withValues(alpha: 0.9), 1.4 * w),
          dotted: !nearOn);
    }
    for (final (i, p) in layout.planets.indexed) {
      final colour = on[i] ? accent : _OrbitColours.off;
      canvas.drawCircle(
          p.at,
          p.ring,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = (p.near ? 1.2 : 0.9) * w
            ..color = colour.withValues(alpha: p.near ? 0.6 : 0.36));
      final n = math.min(moons[i], 12);
      final dot = Paint()
        ..color =
            on[i] ? Color.lerp(accent, Colors.white, 0.45)! : _OrbitColours.off;
      for (var m = 0; m < n; m++) {
        final a = 2 * math.pi * m / n + 0.7;
        canvas.drawCircle(p.at + Offset(math.cos(a), math.sin(a)) * p.ring,
            n > 8 ? s.dot * 0.72 : s.dot, dot);
      }
    }
    final disc = Rect.fromCircle(center: sun, radius: s.sunRadius);
    canvas.drawCircle(
        sun,
        s.sunRadius,
        Paint()
          ..shader = RadialGradient(
              center: const Alignment(-0.24, -0.32),
              radius: 0.72,
              colors: [
                Color.lerp(accent, Colors.white, 0.72)!,
                Color.lerp(accent, Colors.white, 0.32)!,
                accent,
                Color.lerp(accent, Colors.black, 0.16)!,
              ],
              stops: const [
                0,
                0.38,
                0.7,
                1
              ]).createShader(disc));
  }

  @override
  bool shouldRepaint(OrbitPainter old) =>
      old.accent != accent ||
      old.layout.sizes != layout.sizes ||
      old.layout.tilt != layout.tilt ||
      !listEquals(old.layout.planets, layout.planets) ||
      !listEquals(old.on, on) ||
      !listEquals(old.moons, moons);
}

/// The night behind it with its stars and the sun's light, painted once into
/// a picture (CLAUDE.md §10 rule 19). Its edges fade out, so it sits on any
/// page background.
class _Sky extends StatefulWidget {
  const _Sky({required this.sizes, required this.accent});
  final OrbitSizes sizes;
  final Color accent;

  @override
  State<_Sky> createState() => _SkyState();
}

class _SkyState extends State<_Sky> {
  ui.Image? _image;
  Object? _key;

  @override
  void dispose() {
    _image?.dispose();
    super.dispose();
  }

  static ui.Image _bake(OrbitSizes s, Color accent) {
    final size = s.sky, sun = s.sun, sunRadius = s.sunRadius;
    final w = size.width.ceil().clamp(8, 1920);
    final h = size.height.ceil().clamp(8, 1080);
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..scale(w / size.width, h / size.height);
    final all = Offset.zero & size;
    canvas.drawRect(all, Paint()..color = _OrbitColours.sky);
    final glow = Rect.fromCircle(center: sun, radius: sunRadius * 2);
    canvas.drawRect(
        glow,
        Paint()
          ..shader = RadialGradient(colors: [
            accent.withValues(alpha: 0.42),
            accent.withValues(alpha: 0.16),
            accent.withValues(alpha: 0),
          ], stops: const [
            0,
            0.52,
            1
          ]).createShader(glow));
    // The light ends softly where the device's name is.
    canvas.drawRRect(
        RRect.fromRectAndRadius(
            Rect.fromLTWH(sun.dx - 88 * s.unit, s.sunTextTop - 3, 176 * s.unit,
                48 * s.em),
            const Radius.circular(14)),
        Paint()
          ..color = _OrbitColours.sky
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, 9 * s.unit));
    final random = math.Random(1760);
    final count = (size.width * size.height / 3300).round().clamp(24, 260);
    final star = Paint();
    final tint = Color.lerp(accent, Colors.white, 0.72)!;
    for (var i = 0; i < count; i++) {
      star.color = tint.withValues(alpha: 0.25 + random.nextDouble() * 0.45);
      canvas.drawCircle(
          Offset(random.nextDouble() * size.width,
              random.nextDouble() * size.height),
          0.55 + random.nextDouble() * 0.75,
          star);
    }
    // A long, soft fade: no edge to see on a page that isn't black.
    void fade(Offset to, double edge) => canvas.drawRect(
        all,
        Paint()
          ..blendMode = BlendMode.dstIn
          ..shader = ui.Gradient.linear(Offset.zero, to, const [
            Color(0x00000000),
            Color(0x33000000),
            Color(0xCC000000),
            Color(0xFF000000),
            Color(0xFF000000),
            Color(0xCC000000),
            Color(0x33000000),
            Color(0x00000000),
          ], [
            0,
            edge * 0.25,
            edge * 0.7,
            edge,
            1 - edge,
            1 - edge * 0.7,
            1 - edge * 0.25,
            1
          ]));
    fade(Offset(size.width, 0), math.min(0.3, 120 * s.unit / size.width));
    fade(Offset(0, size.height), math.min(0.3, 80 * s.unit / size.height));
    final picture = recorder.endRecording();
    final image = picture.toImageSync(w, h);
    picture.dispose();
    return image;
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.sizes, key = (s, widget.accent);
    if (key != _key) {
      _key = key;
      _image?.dispose();
      _image = _bake(s, widget.accent);
    }
    return RawImage(
        key: const ValueKey('orbit-sky'),
        image: _image,
        fit: BoxFit.fill,
        filterQuality: FilterQuality.low);
  }
}
