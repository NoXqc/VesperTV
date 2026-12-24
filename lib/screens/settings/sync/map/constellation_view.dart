// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../../l10n/l10n.dart';
import '../../../../models/viewer_profile.dart';
import '../../../../services/sync_map.dart';
import '../../../../services/sync_map_cursor.dart';
import '../../../../utils/focus_look.dart';
import '../../../../utils/refined_finish.dart';
import '../../../../widgets/profile_card.dart';
import 'sync_map_view.dart';

/// The sync map as three columns (Devices, Profiles, Playlists; or Profiles
/// first, then the devices each one is on) joined by lines of light with
/// Vesper's star at each end. The lines of what the remote is on are lit;
/// the root's other branches stay faint. A column longer than the page shows
/// the part around the remote.
class ConstellationView extends StatelessWidget {
  const ConstellationView({super.key, required this.view});

  final SyncMapView view;

  static const _header = 24.0;
  static const _gap = 7.0;

  @override
  Widget build(BuildContext context) {
    final data = view.data, tree = view.tree;
    if (tree.roots == 0) return const SizedBox.shrink();
    final scale = MediaQuery.textScalerOf(context).scale(10) / 10;
    final row = 50.0 * scale.clamp(1.0, 1.4);
    return LayoutBuilder(builder: (context, box) {
      final fits = math.max(
          1, ((box.maxHeight - _header * scale) + _gap) ~/ (row + _gap));
      final wire = (box.maxWidth * 0.085).clamp(44.0, 120.0);
      final width = (box.maxWidth - 2 * wire) / 3;
      final at = view.cursor;
      final roots = _Window(tree.roots, fits, at.root);
      final branches = _Window(tree.branches, fits, at.branch ?? 0);
      final lists = _Window(
          data.lists.length, fits, at.zone == SyncMapZone.lists ? at.list : 0);
      double left(int column) => column * (width + wire);
      double top(int place) => _header * scale + place * (row + _gap);

      final scheme = Theme.of(context).colorScheme;

      // The lines, between the rows that show.
      final hot = <_Wire>[], dim = <_Wire>[];
      double mid(int place) => top(place) + row / 2;
      final from = Offset(left(0) + width, mid(roots.place(at.root)!));
      for (final i in branches.indexes) {
        final y = branches.place(i)!;
        final on = tree.isOn(at.root, i);
        final lit = at.branch == null || at.branch == i;
        if (on) {
          (lit ? hot : dim)
              .add(_Wire(from, Offset(left(1), mid(y)), from.dx + wire * 0.5));
        } else if (at.branch != i) {
          continue;
        }
        for (final (j, l) in data.lists.indexed) {
          final to = lists.place(j);
          if (to == null || !tree.reaches(at.root, i, l)) continue;
          // Each branch's lines turn at their own place, so two of them
          // never run on top of each other.
          final turn = left(1) +
              width +
              wire * (0.24 + 0.52 * (y + 0.5) / branches.shown);
          (lit && on ? hot : dim).add(_Wire(
              Offset(left(1) + width, mid(y)), Offset(left(2), mid(to)), turn));
        }
      }

      Widget place(int column, int at, Widget child) => Positioned(
          left: left(column),
          top: top(at),
          width: width,
          height: row,
          child: child);

      final who = tree.byProfile
          ? data.profiles[at.root]
          : at.branch == null
              ? null
              : data.profiles[at.branch!];
      final playlists = who == null
          ? tr('Playlists')
          : tr('Playlists of {name}', {'name': who.displayName});
      final (first, second) = tree.byProfile
          ? (
              tr('Profiles'),
              tr('Devices showing {name}', {'name': who!.displayName})
            )
          : (
              tr('Devices'),
              tr('Profiles on {device}',
                  {'device': syncMapDeviceName(data.devices[at.root])})
            );
      return Stack(clipBehavior: Clip.none, children: [
        Positioned.fill(
          child: RepaintBoundary(
            child: CustomPaint(
                painter: _Lines(hot, dim, scheme.primary,
                    thin: FocusLook.lineOf(context))),
          ),
        ),
        for (final (c, title, w) in [
          (0, first, roots),
          (1, second, branches),
          (2, playlists, lists),
        ])
          Positioned(
              left: left(c),
              top: 0,
              width: width,
              height: _header * scale - 4,
              child: _ColumnTitle(title, w)),
        for (final i in roots.indexes)
          place(
              0,
              roots.place(i)!,
              tree.byProfile
                  ? _profile(i, root: true)
                  : _device(context, i, root: true)),
        for (final i in branches.indexes)
          place(
              1,
              branches.place(i)!,
              tree.byProfile
                  ? _device(context, i, root: false)
                  : _profile(i, root: false)),
        for (final i in lists.indexes)
          place(2, lists.place(i)!, _list(context, i)),
      ]);
    });
  }

  SyncMapCursor _place(int i, {required bool root}) => root
      ? view.cursor.to(SyncMapZone.roots, root: i, all: true)
      : view.cursor.to(SyncMapZone.branches, branch: i);

  Widget _device(BuildContext context, int i, {required bool root}) {
    final d = view.data.devices[i];
    final here = _place(i, root: root);
    final on = root ? null : view.tree.isOn(view.cursor.root, i);
    final n = view.draft.profilesOn(d.slot).length;
    final sub = [
      if (d.you) tr('This device'),
      if (!d.known)
        tr('Not known yet')
      else if (n == view.data.profiles.length && n > 1)
        tr('All profiles')
      else
        n == 1 ? tr('1 profile') : tr('{n} profiles', {'n': n}),
    ].join(' · ');
    final name = syncMapDeviceName(d);
    return view.tap(
      here,
      label: [name, sub, if (d.mother) tr('Mother ship')].join(', '),
      checked: on,
      selected: root && i == view.cursor.root,
      child: SyncMapBox(
        lit: on ?? i == view.cursor.root,
        focused: view.focused && here == view.cursor,
        leading: Icon(syncMapDeviceIcon(d), size: 22),
        title: name,
        subtitle: sub,
        trailing: d.mother
            ? Tooltip(
                message: tr('Mother ship'),
                child: CustomPaint(
                    size: const Size.square(14),
                    painter: _Star(Theme.of(context).colorScheme.primary)))
            : null,
        checked: on,
      ),
    );
  }

  Widget _profile(int i, {required bool root}) {
    final p = view.data.profiles[i];
    final here = _place(i, root: root);
    final on = root ? null : view.tree.isOn(view.cursor.root, i);
    final sub = [
      if (root) syncMapDeviceCount(view.draft.devicesWith(p.id)),
      syncMapListCount(view.draft.listsOf(p.id).length),
    ].join(' · ');
    return view.tap(
      here,
      label: '${p.displayName}, $sub',
      checked: on,
      selected: root && i == view.cursor.root,
      child: SyncMapBox(
        lit: on ?? i == view.cursor.root,
        focused: view.focused && here == view.cursor,
        leading: SyncMapFace(profile: p, size: 28, dim: !(on ?? true)),
        title: p.displayName,
        subtitle: sub,
        checked: on,
      ),
    );
  }

  Widget _list(BuildContext context, int i) {
    final l = view.data.lists[i];
    final here = view.cursor.to(SyncMapZone.lists, list: i);
    final tree = view.tree, root = view.cursor.root;
    final branch = view.cursor.branch;
    final on = branch != null
        ? view.draft.isUsed(tree.profile(root, branch).id, l.id) &&
            tree.listsKnown(root, branch)
        : tree.byProfile
            ? view.draft.isUsed(view.data.profiles[root].id, l.id)
            : Iterable<int>.generate(tree.branches)
                .any((b) => tree.isOn(root, b) && tree.reaches(root, b, l));
    final sub = syncMapListText(view, l);
    return view.tap(
      here,
      label: '${l.name}, $sub',
      checked: on,
      child: SyncMapBox(
        lit: on,
        focused: view.focused && here == view.cursor,
        leading: const Icon(Icons.playlist_play, size: 22),
        title: l.name,
        subtitle: sub,
        checked: on,
      ),
    );
  }
}

/// Who a playlist is for, in a few words.
String syncMapListText(SyncMapView view, SyncMapList l) {
  if (l.hereOnly) return tr('On this device only');
  final owner = l.owner;
  if (owner != null) {
    for (final p in view.data.profiles) {
      if (p.id == owner) return tr('Only {name}', {'name': p.displayName});
    }
  }
  final n =
      view.data.profiles.where((p) => view.draft.isUsed(p.id, l.id)).length;
  if (n == 0) return tr('No profile');
  return n == 1 ? tr('1 profile') : tr('{n} profiles', {'n': n});
}

/// A profile's picture or first letter, round.
class SyncMapFace extends StatelessWidget {
  const SyncMapFace(
      {super.key, required this.profile, required this.size, this.dim = false});
  final ViewerProfile profile;
  final double size;
  final bool dim;

  @override
  Widget build(BuildContext context) {
    final color = kProfileColors[profile.colorIndex % kProfileColors.length];
    // A photo keeps the portrait's own rules; the letter is drawn here: the
    // portrait's kids / lock badge is as big as this whole face.
    final face = profile.photoVersion > 0
        ? ProfilePortrait(
            profile: ViewerProfile(
                id: profile.id,
                name: profile.name,
                colorIndex: profile.colorIndex,
                isRestricted: false,
                createdAt: profile.createdAt,
                photoVersion: profile.photoVersion),
            width: size,
            height: size)
        : ColoredBox(
            color: color,
            child: Center(
                child: Text(
                    profile.displayName.isEmpty
                        ? '?'
                        : profile.displayName.characters.first.toUpperCase(),
                    textScaler: TextScaler.noScaling,
                    style: TextStyle(
                        fontSize: size * 0.5,
                        height: 1,
                        fontWeight: FontWeight.w700,
                        color: Colors.white))));
    return SizedBox.square(
        dimension: size,
        child: ClipOval(
            child: dim
                ? ColorFiltered(
                    colorFilter: const ColorFilter.mode(
                        Color(0xB0101012), BlendMode.srcATop),
                    child: face)
                : face));
  }
}

/// One box of the map: an icon, a name, a line under it, a tick.
class SyncMapBox extends StatelessWidget {
  const SyncMapBox(
      {super.key,
      required this.lit,
      required this.focused,
      required this.leading,
      required this.title,
      required this.subtitle,
      this.checked,
      this.trailing});

  /// On the lines of the root the remote is on.
  final bool lit;
  final bool focused;
  final Widget leading;
  final String title;
  final String subtitle;

  /// Null = no tick box (a root).
  final bool? checked;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    final quiet = FocusLook.of(context), line = FocusLook.lineOf(context);
    final ink = lit || focused ? Colors.white : Colors.white60;
    final edge = focused
        ? (quiet ? FocusLook.outline : accent)
        : accent.withValues(alpha: lit ? 0.45 : 0);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Color.alphaBlend(
            focused
                ? (quiet ? FocusLook.tint : accent.withValues(alpha: 0.17))
                : lit
                    ? accent.withValues(alpha: 0.07)
                    : Colors.white.withValues(alpha: 0.04),
            const Color(0xE60B0B0D)),
        borderRadius: BorderRadius.circular(line ? 2 : 12),
        border: Border.all(
            color: focused || lit ? edge : Colors.white12,
            // Inside the box: a thicker ring never moves the text.
            width: focused ? 2 : 1),
        boxShadow: GlassBlur.shadows(focused && !quiet
            ? [BoxShadow(color: accent.withValues(alpha: 0.28), blurRadius: 14)]
            : null),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(children: [
          IconTheme(
              data: IconThemeData(
                  color: lit || focused ? accent : Colors.white54),
              child: SizedBox(width: 28, child: Center(child: leading))),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: 15,
                        height: 1.2,
                        fontWeight: FontWeight.w600,
                        color: ink)),
                Text(subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: 12,
                        height: 1.25,
                        color:
                            lit || focused ? Colors.white70 : Colors.white54)),
              ],
            ),
          ),
          if (trailing != null) ...[const SizedBox(width: 8), trailing!],
          if (checked case final on?) ...[
            const SizedBox(width: 8),
            SyncMapTick(on: on),
          ],
        ]),
      ),
    );
  }
}

/// Connected or not.
class SyncMapTick extends StatelessWidget {
  const SyncMapTick({super.key, required this.on, this.size = 19});
  final bool on;
  final double size;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
          color: on ? scheme.primary : null,
          borderRadius: BorderRadius.circular(5),
          border: Border.all(
              color: on ? scheme.primary : Colors.white54, width: 1.6)),
      child: on
          ? Icon(Icons.check, size: size - 4, color: scheme.onPrimary)
          : null,
    );
  }
}

/// The rows of a column that show: [fits] of [count], around [at].
class _Window {
  _Window(this.count, int fits, int at)
      : shown = math.min(count, fits),
        start = (at - fits ~/ 2).clamp(0, math.max(0, count - fits));
  final int count, shown, start;

  int get above => start;
  int get below => count - start - shown;
  Iterable<int> get indexes => Iterable.generate(shown, (i) => start + i);

  /// The place of row [i], null when it doesn't show.
  int? place(int i) => i >= start && i < start + shown ? i - start : null;
}

class _ColumnTitle extends StatelessWidget {
  const _ColumnTitle(this.text, this.rows);
  final String text;
  final _Window rows;

  @override
  Widget build(BuildContext context) {
    const style = TextStyle(
        fontSize: 12.5, fontWeight: FontWeight.w600, color: Colors.white70);
    return Row(children: [
      Expanded(
          child: Text(text,
              maxLines: 1, overflow: TextOverflow.ellipsis, style: style)),
      for (final (n, icon) in [
        (rows.above, Icons.keyboard_arrow_up),
        (rows.below, Icons.keyboard_arrow_down),
      ])
        if (n > 0) ...[
          Icon(icon, size: 16, color: Colors.white70),
          Text('$n', style: style),
        ],
    ]);
  }
}

class _Wire {
  const _Wire(this.from, this.to, this.turn);
  final Offset from, to;

  /// Where it turns up or down.
  final double turn;

  void addTo(Path path) {
    path.moveTo(from.dx, from.dy);
    final dy = to.dy - from.dy;
    if (dy.abs() < 1) {
      path.lineTo(to.dx, to.dy);
      return;
    }
    final s = dy.sign;
    final r = math.min(9.0, dy.abs() / 2);
    path
      ..lineTo(turn - r, from.dy)
      ..quadraticBezierTo(turn, from.dy, turn, from.dy + s * r)
      ..lineTo(turn, to.dy - s * r)
      ..quadraticBezierTo(turn, to.dy, turn + r, to.dy)
      ..lineTo(to.dx, to.dy);
  }

  @override
  bool operator ==(Object other) =>
      other is _Wire &&
      other.from == from &&
      other.to == to &&
      other.turn == turn;

  @override
  int get hashCode => Object.hash(from, to, turn);
}

class _Lines extends CustomPainter {
  const _Lines(this.hot, this.dim, this.color, {required this.thin});
  final List<_Wire> hot, dim;
  final Color color;
  final bool thin;

  @override
  void paint(Canvas canvas, Size size) {
    Path pathOf(List<_Wire> wires) {
      final path = Path();
      for (final w in wires) {
        w.addTo(path);
      }
      return path;
    }

    Paint pen(double width, double alpha) => Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeJoin = StrokeJoin.round
      ..color = color.withValues(alpha: alpha);

    if (dim.isNotEmpty) canvas.drawPath(pathOf(dim), pen(1, 0.28));
    if (hot.isEmpty) return;
    final path = pathOf(hot);
    canvas
      ..drawPath(path, pen(thin ? 4 : 6.5, 0.16))
      ..drawPath(path, pen(thin ? 1.1 : 1.8, 1));
    final stars = Path();
    for (final end in {
      for (final w in hot) ...[w.from, w.to]
    }) {
      addVesperStar(stars, end, 6.5);
    }
    canvas.drawPath(
        stars, Paint()..color = Color.lerp(color, Colors.white, 0.35)!);
  }

  @override
  bool shouldRepaint(_Lines old) =>
      old.color != color ||
      old.thin != thin ||
      !_same(old.hot, hot) ||
      !_same(old.dim, dim);

  static bool _same(List<_Wire> a, List<_Wire> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

class _Star extends CustomPainter {
  const _Star(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path();
    addVesperStar(path, size.center(Offset.zero), size.width / 2);
    canvas.drawPath(path, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_Star old) => old.color != color;
}
