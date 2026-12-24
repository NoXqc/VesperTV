// The sync map's Orbit look: where the remote goes (orbit_move.dart), that
// nothing covers anything at any size and count, and that it costs a box
// nothing while it rests.
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/viewer_profile.dart';
import 'package:nox_iptv/screens/settings/sync/map/orbit_view.dart';
import 'package:nox_iptv/screens/settings/sync/map/sync_map_view.dart';
import 'package:nox_iptv/services/orbit_move.dart';
import 'package:nox_iptv/services/sync_map.dart';
import 'package:nox_iptv/services/sync_map_cursor.dart';
import 'package:nox_iptv/utils/focus_look.dart';

SyncMapData _data(
        {int devices = 3,
        int profiles = 4,
        int lists = 4,
        String tail = '',
        bool own = false}) =>
    SyncMapData(
      devices: [
        for (var i = 0; i < devices; i++)
          SyncMapDevice(
              slot: 's$i',
              name: 'Device $i$tail',
              kind: 'tv',
              you: i == 0,
              mother: i == 0,
              editable: true,
              ownLists: own && i == 1,
              seen: DateTime.now().subtract(const Duration(hours: 2)))
      ],
      profiles: [
        for (var i = 0; i < profiles; i++)
          ViewerProfile(
              id: 'p$i',
              name: 'Viewer $i$tail',
              colorIndex: i,
              isRestricted: false,
              createdAt: DateTime(2026))
      ],
      lists: [
        for (var i = 0; i < lists; i++)
          SyncMapList(id: 'l$i', name: 'List $i$tail')
      ],
      // Every fourth profile is off every device; the last device shows only
      // the second.
      shown: {
        for (var d = 0; d < devices; d++)
          's$d': {
            for (var p = 0; p < profiles; p++)
              if (d == devices - 1 && d > 0 ? p == 1 : p % 4 != 3) 'p$p'
          }
      },
      uses: {
        for (var p = 0; p < profiles; p++)
          'p$p': {
            for (var l = 0; l < lists; l++)
              if ((l + p).isEven) 'l$l'
          }
      },
      activeId: 'p0',
    );

SyncMapCursor _at(SyncMapZone zone,
        {int root = 0, int? branch = 0, int list = 0, int bar = 1}) =>
    SyncMapCursor(zone: zone, root: root, branch: branch, list: list, bar: bar);

void main() {
  group('the remote', () {
    const n = SyncMapCounts(roots: 3, branches: 4, lists: 3, bar: true);
    const up = SyncMapKey.up, down = SyncMapKey.down;
    const left = SyncMapKey.left, right = SyncMapKey.right;
    const roots = SyncMapZone.roots, branches = SyncMapZone.branches;
    const lists = SyncMapZone.lists, bar = SyncMapZone.bar;
    const top = SyncMapZone.top;

    test('devices: along the strip, up to the planet, down to Undo / Save', () {
      final at = _at(roots, root: 1, branch: 2);
      expect(orbitMove(at, left, n), _at(roots, root: 0, branch: 2));
      expect(orbitMove(at, right, n), _at(roots, root: 2, branch: 2));
      expect(orbitMove(at, up, n), _at(branches, root: 1, branch: 2));
      expect(orbitMove(at, down, n).zone, bar);
      expect(orbitMove(at, down, n).bar, 1, reason: 'Save first');
      for (final (d, key) in [(0, left), (2, right)]) {
        expect(orbitMove(_at(roots, root: d), key, n), _at(roots, root: d));
      }
      const none = SyncMapCounts(roots: 3, branches: 4, lists: 3, bar: false);
      expect(orbitMove(at, down, none), at, reason: 'nothing to save');
    });

    test('planets: along them, up to the moons, down to the devices', () {
      final at = _at(branches, root: 1, branch: 2);
      expect(orbitMove(at, left, n), _at(branches, root: 1, branch: 1));
      expect(orbitMove(at, right, n), _at(branches, root: 1, branch: 3));
      expect(orbitMove(at, down, n), _at(roots, root: 1, branch: 2));
      expect(orbitMove(at, up, n), _at(lists, root: 1, branch: 2));
      for (final (p, key) in [(0, left), (3, right)]) {
        expect(orbitMove(_at(branches, branch: p), key, n),
            _at(branches, branch: p));
      }
      const none = SyncMapCounts(roots: 3, branches: 4, lists: 0, bar: true);
      expect(orbitMove(at, up, none).zone, top);
    });

    test('moons: up and down along them, sideways and past the last = planet',
        () {
      final at = _at(lists, branch: 2, list: 1);
      expect(orbitMove(at, up, n), _at(lists, branch: 2, list: 0));
      expect(orbitMove(at, down, n), _at(lists, branch: 2, list: 2));
      expect(orbitMove(at, left, n), _at(branches, branch: 2, list: 1));
      expect(orbitMove(at, right, n), _at(branches, branch: 2, list: 1));
      expect(orbitMove(_at(lists, list: 0), up, n).zone, top);
      expect(orbitMove(_at(lists, list: 2), down, n).zone, branches);
    });

    test('the same moon on the next planet', () {
      var at = _at(lists, branch: 1, list: 2);
      for (final key in [left, right, up]) {
        at = orbitMove(at, key, n);
      }
      expect(at, _at(lists, branch: 2, list: 2));
    });

    test('Undo / Save and the page\'s top bar', () {
      expect(orbitMove(_at(bar), left, n).bar, 0);
      expect(orbitMove(_at(bar, bar: 0), right, n).bar, 1);
      expect(orbitMove(_at(bar), up, n).zone, roots);
      expect(orbitMove(_at(bar), down, n), _at(bar));
      expect(orbitMove(_at(top, branch: 2), down, n), _at(branches, branch: 2));
      for (final key in [up, left, right]) {
        expect(orbitMove(_at(top), key, n), _at(top));
      }
    });

    test('no profile chosen yet = the one the device shows first', () {
      final at = _at(roots, branch: null);
      for (final key in [up, right]) {
        expect(orbitMove(at, key, n, firstBranch: 2).branch, 2);
      }
    });

    test('nowhere to go never throws or leaves the map\'s zones', () {
      for (final counts in [
        const SyncMapCounts(roots: 1, branches: 0, lists: 0, bar: false),
        const SyncMapCounts(roots: 1, branches: 0, lists: 5, bar: true),
        const SyncMapCounts(roots: 1, branches: 1, lists: 1, bar: false),
      ]) {
        for (final zone in SyncMapZone.values) {
          for (final key in SyncMapKey.values) {
            final to = orbitMove(_at(zone, branch: null), key, counts);
            expect(to.within(counts).root, 0);
            if (counts.branches == 0 && zone != branches && zone != lists) {
              expect(to.zone, isNot(anyOf(branches, lists)),
                  reason: '$zone $key');
            }
          }
        }
      }
    });
  });

  test('the window moves only as far as it has to', () {
    expect(orbitWindow(3, 1, 4, 6), 0, reason: 'everything fits');
    expect(orbitWindow(0, 4, 12, 5), 0);
    expect(orbitWindow(0, 5, 12, 5), 1);
    expect(orbitWindow(4, 3, 12, 5), 3);
    expect(orbitWindow(9, 11, 12, 5), 7);
  });

  // The area on a TV (the strip and its gap off), a tighter one, a small
  // window, computers.
  const skies = [
    Size(928, 331),
    Size(912, 312),
    Size(750, 320),
    Size(1280, 540),
    Size(1900, 830),
    Size(1500, 420),
    // A window made low.
    Size(928, 280),
    Size(1300, 260),
    Size(700, 270),
    // The smallest window the page still draws the map in (680 x 400).
    Size(648, 188),
  ];

  test('nothing covers a name, whatever the size and the counts', () {
    for (final sky in skies) {
      for (final text in [1.0, 1.15, 1.3]) {
        for (var profiles = 1; profiles <= 12; profiles++) {
          for (final lists in [0, 1, 2, 3, 4, 5, 7, 20]) {
            // Long names, and short ones on every other count.
            final s = OrbitSizes(
                sky: sky,
                text: text,
                branches: profiles,
                lists: lists,
                longest: (profiles + lists).isEven ? 190 : 35);
            for (var chosen = 0; chosen < profiles; chosen++) {
              for (final first in {
                orbitWindow(0, chosen, profiles, s.planets),
                orbitWindow(profiles, chosen, profiles, s.planets),
              }) {
                _check(s, chosen, first,
                    '$sky x$text, $profiles profiles, $lists lists, $chosen');
              }
            }
          }
        }
      }
    }
  });

  test('a TV shows what the automatic choice counts on', () {
    // SyncMapLook.automatic: Orbit up to that many.
    final s = OrbitSizes(
        sky: const Size(928, 331),
        text: 1,
        branches: SyncMapLook.orbitPlanets,
        lists: SyncMapLook.orbitLists);
    expect(s.planets, SyncMapLook.orbitPlanets);
    expect(s.moons, SyncMapLook.orbitLists);
  });

  test('a big screen draws smaller planets before it leaves one out', () {
    OrbitSizes on(int profiles) => OrbitSizes(
        sky: const Size(1900, 830), text: 1, branches: profiles, lists: 7);
    expect(on(12).planets, 12);
    expect(on(4).unit, greaterThan(on(12).unit));
    expect(on(12).unit, greaterThanOrEqualTo(1), reason: 'as on a TV');
  });

  testWidgets('the room beside the moons follows the playlists\' names',
      (t) async {
    Future<double> gap(SyncMapData data) async {
      await t.pumpWidget(const SizedBox());
      await _pump(t, SyncMapDraft(data), _at(SyncMapZone.branches));
      final planets = _painter(t).layout.planets;
      return planets[1].at.dx - planets[0].at.dx;
    }

    final short = await gap(_data(profiles: 6));
    expect(short, lessThan(await gap(_data(profiles: 6, tail: ' long name'))));
  });

  testWidgets('12 profiles, 20 playlists, 8 devices and long names', (t) async {
    // The test font's letters are as wide as they are high: longer than any
    // real name.
    final draft = SyncMapDraft(_data(
        devices: 8,
        profiles: 12,
        lists: 20,
        tail: ' with a name that goes on and on'));
    for (final size in const [
      Size(928, 385),
      Size(750, 385),
      Size(1900, 900),
      Size(648, 242)
    ]) {
      for (final text in [1.0, 1.3, 2.0]) {
        for (final (start, at) in [
          (SyncMapStart.devices, _at(SyncMapZone.roots, root: 7, branch: null)),
          (SyncMapStart.devices, _at(SyncMapZone.branches, root: 4, branch: 6)),
          (
            SyncMapStart.devices,
            _at(SyncMapZone.lists, root: 1, branch: 11, list: 19)
          ),
          (
            SyncMapStart.devices,
            _at(SyncMapZone.lists, root: 0, branch: 1, list: 9)
          ),
          (
            SyncMapStart.profiles,
            _at(SyncMapZone.roots, root: 11, branch: null)
          ),
          (
            SyncMapStart.profiles,
            _at(SyncMapZone.branches, root: 3, branch: 0)
          ),
          (
            SyncMapStart.profiles,
            _at(SyncMapZone.lists, root: 6, branch: 7, list: 19)
          ),
        ]) {
          await _pump(t, draft, at, size: size, text: text, start: start);
          await t.pumpAndSettle();
          expect(t.takeException(), isNull);
          _texts(t, size, '$size x$text ${start.name} ${at.zone.name}');
          expect(
              MediaQuery.textScalerOf(t.element(find.byType(Text).first))
                  .scale(10),
              moreOrLessEquals(10 * (text > 1.3 ? 1.3 : text)),
              reason: 'a bigger text than there is room for');
        }
      }
    }
  });

  testWidgets('what does not fit is counted, and a click goes there',
      (t) async {
    final draft = SyncMapDraft(_data(devices: 8, profiles: 12, lists: 20));
    final did = await _pump(
        t, draft, _at(SyncMapZone.lists, root: 5, branch: 6, list: 9));
    final marks = find.textContaining(' more');
    expect(marks, findsNWidgets(6), reason: 'both ends of all three');
    for (final icon in [
      Icons.chevron_left,
      Icons.chevron_right,
      Icons.keyboard_arrow_up,
      Icons.keyboard_arrow_down,
    ]) {
      await t.tap(find.byIcon(icon).first);
    }
    expect([
      for (final c in did) (c as SyncMapCursor).zone
    ], [
      SyncMapZone.branches,
      SyncMapZone.branches,
      SyncMapZone.lists,
      SyncMapZone.lists,
    ]);
    final to = did.cast<SyncMapCursor>();
    expect(to[0].branch! < 6 && to[1].branch! > 6, isTrue);
    expect(to[2].list < 9 && to[3].list >= 9, isTrue);
    expect(to[2].branch, 6);
  });

  testWidgets('a click points, a click on what the remote is on presses',
      (t) async {
    final draft = SyncMapDraft(_data());
    final did =
        await _pump(t, draft, _at(SyncMapZone.branches, root: 1, branch: 0));
    await t.tap(find.text('List 2'));
    await t.tap(find.text('Viewer 1'));
    await t.tap(find.text('Device 2'));
    await t.tap(find.text('Viewer 0'));
    expect(did, [
      _at(SyncMapZone.lists, root: 1, branch: 0, list: 2),
      _at(SyncMapZone.branches, root: 1, branch: 1),
      _at(SyncMapZone.roots, root: 2, branch: 0),
      'press',
    ]);
  });

  testWidgets('from a profile: its devices are the planets', (t) async {
    final draft = SyncMapDraft(_data(own: true));
    const start = SyncMapStart.profiles;
    // Viewer 1, on all three devices.
    final did = await _pump(
        t, draft, _at(SyncMapZone.branches, root: 1, branch: 0),
        start: start);
    expect(find.text('3 devices · 2 playlists'), findsOneWidget);
    expect(find.text('Device 0'), findsOneWidget);
    expect(find.text('This device'), findsOneWidget);
    expect(find.text('Not shown'), findsNothing);
    // The strip has the profiles, the sun its own name again.
    expect(find.text('Viewer 1'), findsNWidgets(2));
    expect(find.text('Viewer 0'), findsOneWidget);
    expect(find.byIcon(Icons.check), findsNWidgets(2));
    await t.tap(find.text('Device 2'));
    await t.tap(find.text('Viewer 2'));
    await t.tap(find.text('List 1'));
    await t.tap(find.text('Device 0'));
    expect(did, [
      _at(SyncMapZone.branches, root: 1, branch: 2),
      _at(SyncMapZone.roots, root: 2, branch: 0),
      _at(SyncMapZone.lists, root: 1, branch: 0, list: 1),
      'press',
    ]);
    // Viewer 0 isn't on the last device.
    await _pump(t, draft, _at(SyncMapZone.roots, root: 0, branch: 0),
        start: start);
    expect(find.text('2 devices · 2 playlists'), findsOneWidget);
    expect(find.text('Not shown'), findsOneWidget);
    // The device that keeps its own playlists: no moons on it.
    await _pump(t, draft, _at(SyncMapZone.branches, root: 0, branch: 1),
        start: start);
    expect(find.text('List 0'), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('from a profile: the planets slide, another sun does not',
      (t) async {
    final draft = SyncMapDraft(_data());
    const start = SyncMapStart.profiles;
    await _pump(t, draft, _at(SyncMapZone.branches, root: 1, branch: 0),
        start: start);
    await t.pumpAndSettle();
    await _pump(t, draft, _at(SyncMapZone.branches, root: 1, branch: 1),
        start: start);
    expect(t.hasRunningAnimations, isTrue);
    await t.pumpAndSettle();
    await _pump(t, draft, _at(SyncMapZone.roots, root: 0, branch: 0),
        start: start);
    expect(t.hasRunningAnimations, isFalse);
    // Nor does the map from its other end, whatever the places are.
    await _pump(t, draft, _at(SyncMapZone.roots, root: 0, branch: 2));
    expect(t.hasRunningAnimations, isFalse);
  });

  testWidgets('on the device or not, and its playlists', (t) async {
    final draft = SyncMapDraft(_data());
    await _pump(t, draft, _at(SyncMapZone.branches, root: 1, branch: 0));
    expect(find.text('Not on this device'), findsOneWidget);
    expect(find.text('2 playlists'), findsNWidgets(3));
    expect(find.byIcon(Icons.check), findsNWidgets(2));
    // The last device: only the second profile, which is the one in front
    // when none was chosen.
    final last = _at(SyncMapZone.roots, root: 2, branch: null);
    await _pump(t, draft, last);
    expect(find.text('Not on this device'), findsNWidgets(3));
    expect(_painter(t).layout.planets.singleWhere((p) => p.near).index, 1);
    draft.toggleProfile('s2', 'p0');
    draft.toggleList('p1', 'l0');
    await _pump(t, draft, last.to(SyncMapZone.roots, branch: 1));
    expect(find.text('Not on this device'), findsNWidgets(2));
    expect(find.text('3 playlists'), findsOneWidget);
  });

  testWidgets('a device that keeps its own playlists has no moons', (t) async {
    final draft = SyncMapDraft(_data(own: true));
    await _pump(t, draft, _at(SyncMapZone.branches, root: 1));
    expect(find.textContaining('List '), findsNothing);
    expect(find.textContaining('playlist'), findsNothing);
    expect(_painter(t).moons, everyElement(0));
    expect(find.text('Viewer 0'), findsOneWidget);
  });

  testWidgets('no profiles, no playlists, one of everything', (t) async {
    for (final data in [
      _data(devices: 1, profiles: 0, lists: 0),
      _data(devices: 1, profiles: 0, lists: 3),
      _data(devices: 1, profiles: 1, lists: 0),
      _data(devices: 1, profiles: 1, lists: 1),
      _data(devices: 0, profiles: 1, lists: 1),
      _data(devices: 0, profiles: 0, lists: 1),
    ]) {
      for (final zone in SyncMapZone.values) {
        for (final start in SyncMapStart.values) {
          await _pump(t, SyncMapDraft(data), _at(zone, branch: null),
              start: start);
        }
        expect(t.takeException(), isNull);
      }
    }
  });

  testWidgets('one short slide for another planet, then it rests', (t) async {
    final draft = SyncMapDraft(_data());
    await _pump(t, draft, _at(SyncMapZone.branches, branch: 0));
    // The test app's own first frame asks for one more.
    await t.pump();
    expect(t.binding.hasScheduledFrame, isFalse, reason: 'nothing moves');
    final before = _painter(t).layout.planets;
    await _pump(t, draft, _at(SyncMapZone.branches, branch: 1));
    await t.pump(const Duration(milliseconds: 40));
    final during = _painter(t).layout.planets;
    await t.pump(const Duration(milliseconds: 160));
    final after = _painter(t).layout.planets;
    // The next one goes out of the way of the new planet's moons.
    expect(during[2].at.dx, greaterThan(before[2].at.dx - 200));
    expect(during[1].at, isNot(before[1].at));
    expect(during[1].at, isNot(after[1].at));
    await t.pump();
    expect(t.binding.hasScheduledFrame, isFalse);
    // The moons and the devices: no slide.
    await _pump(t, draft, _at(SyncMapZone.lists, branch: 1, list: 2));
    expect(t.binding.hasScheduledFrame, isFalse);
    await _pump(t, draft, _at(SyncMapZone.roots, root: 1, branch: 1));
    expect(t.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('Focus style Quiet: no slide and no glow', (t) async {
    final draft = SyncMapDraft(_data());
    int glows() => t
        .widgetList<DecoratedBox>(find.byType(DecoratedBox))
        .map((b) => b.decoration)
        .whereType<BoxDecoration>()
        .where((b) => b.shape == BoxShape.circle && b.gradient != null)
        .length;
    await _pump(t, draft, _at(SyncMapZone.branches, branch: 0));
    expect(glows(), 1);
    await _pump(t, draft, _at(SyncMapZone.branches, branch: 0), quiet: true);
    // The app's theme fades over; only the map counts here.
    await t.pumpAndSettle();
    expect(glows(), 0);
    await _pump(t, draft, _at(SyncMapZone.branches, branch: 1), quiet: true);
    expect(t.binding.hasScheduledFrame, isFalse);
    expect(_painter(t).layout.planets.singleWhere((p) => p.near).index, 1);
  });

  testWidgets('the orbits are painted again only when they change', (t) async {
    final draft = SyncMapDraft(_data());
    await _pump(t, draft, _at(SyncMapZone.branches, branch: 1));
    await t.pumpAndSettle();
    var old = _painter(t);
    bool again() {
      final now = _painter(t), paints = now.shouldRepaint(old);
      old = now;
      return paints;
    }

    for (final at in [
      _at(SyncMapZone.lists, branch: 1),
      _at(SyncMapZone.lists, branch: 1, list: 3),
      _at(SyncMapZone.roots, branch: 1),
      _at(SyncMapZone.bar, branch: 1),
    ]) {
      await _pump(t, draft, at);
      expect(again(), isFalse, reason: at.zone.name);
    }
    await _pump(t, draft, _at(SyncMapZone.roots, root: 2, branch: 1));
    expect(again(), isTrue, reason: 'another device shows other profiles');
    draft.toggleProfile('s2', 'p0');
    await _pump(t, draft, _at(SyncMapZone.roots, root: 2, branch: 1));
    expect(again(), isTrue, reason: 'a connection');
    await _pump(t, draft, _at(SyncMapZone.branches, root: 2, branch: 2));
    await t.pumpAndSettle();
    expect(again(), isTrue, reason: 'another planet');
    // One picture of the sky for all of it, in the orbits' own layer.
    expect(
        find.descendant(
            of: find.byKey(const ValueKey('orbit-orbits')),
            matching: find.byKey(const ValueKey('orbit-sky'))),
        findsOneWidget);
    expect(find.byType(BackdropFilter), findsNothing);
  });

  testWidgets('only what the remote is on is lit, and only while it is there',
      (t) async {
    final draft = SyncMapDraft(_data());
    final semantics = t.ensureSemantics();
    for (final focused in [true, false]) {
      await _pump(t, draft, _at(SyncMapZone.lists, branch: 0, list: 1),
          focused: focused);
      expect(
          t.getSemantics(find.bySemanticsLabel('List 1')),
          matchesSemantics(
              label: 'List 1',
              isButton: true,
              isFocusable: true,
              isFocused: focused,
              hasSelectedState: true,
              hasCheckedState: true,
              hasTapAction: true));
      expect(
          t.getSemantics(find.bySemanticsLabel('List 0')),
          matchesSemantics(
              label: 'List 0',
              isButton: true,
              isFocusable: true,
              hasSelectedState: true,
              hasCheckedState: true,
              isChecked: true,
              hasTapAction: true));
      // One accent outline: the moon's (the current device has a faint one).
      final accent =
          Theme.of(t.element(find.text('List 1'))).colorScheme.primary;
      final lit = t.widgetList<DecoratedBox>(find.byType(DecoratedBox)).where(
          (b) =>
              b.decoration is BoxDecoration &&
              (b.decoration as BoxDecoration).border?.top.color == accent);
      expect(lit, hasLength(focused ? 1 : 0));
    }
    semantics.dispose();
  });
}

OrbitPainter _painter(WidgetTester t) => t
    .widgetList<CustomPaint>(find.byType(CustomPaint))
    .map((p) => p.painter)
    .whereType<OrbitPainter>()
    .single;

/// Every text of the look: readable, inside the area, none over another.
void _texts(WidgetTester t, Size size, String where) {
  final boxes = <(String, Rect)>[];
  for (final e in find.byType(RichText).evaluate()) {
    final text = e.widget as RichText;
    final span = text.text as TextSpan;
    // Icons are letters of a font too.
    if (span.style?.fontFamily == 'MaterialIcons') continue;
    final box = e.renderObject! as RenderParagraph;
    final rect = box.localToGlobal(Offset.zero) & box.size;
    final words = span.toPlainText();
    final read = text.textScaler.scale(span.style!.fontSize!);
    expect(read, greaterThanOrEqualTo(11.5), reason: '$where: $words');
    expect((Offset.zero & size).inflate(0.5).expandToInclude(rect),
        (Offset.zero & size).inflate(0.5),
        reason: '$where: "$words" at $rect leaves the map');
    boxes.add((words, rect));
  }
  for (var i = 0; i < boxes.length; i++) {
    for (var j = i + 1; j < boxes.length; j++) {
      expect(
          boxes[i].$2.deflate(0.5).overlaps(boxes[j].$2.deflate(0.5)), isFalse,
          reason: '$where: ${boxes[i]} and ${boxes[j]}');
    }
  }
}

/// [OrbitLayout] with [chosen] open: the boxes the names get.
void _check(OrbitSizes s, int chosen, int first, String where) {
  final firstMoon = s.moons <= 0 ? 0 : orbitWindow(0, 3, s.lists, s.moons);
  final at = OrbitLayout(s, chosen: chosen, first: first, firstMoon: firstMoon);
  final sky = (Offset.zero & s.sky).inflate(0.5);
  final sun = Rect.fromCircle(center: s.sun, radius: s.sunRadius);
  final marks = [at.before, at.after, at.moreMoonsOver, at.moreMoonsUnder]
      .nonNulls
      .toList();
  void ok(bool that, String what) {
    if (!that) fail('$where: $what');
  }

  ok(at.planets.where((p) => p.near).single.index == chosen, 'chosen shows');
  ok(
      (at.before?.count ?? 0) + at.planets.length + (at.after?.count ?? 0) ==
          s.branches,
      'every planet shows or is counted');
  ok(
      (at.moreMoonsOver?.count ?? 0) +
              at.moons.length +
              (at.moreMoonsUnder?.count ?? 0) ==
          s.lists,
      'every playlist shows or is counted');

  final boxes = <String, Rect>{
    for (final p in at.planets) 'name ${p.index}': p.name,
    for (final m in at.moons) 'moon ${m.index}': m.box,
    for (final (i, m) in marks.indexed) 'mark $i': m.box,
    // The name and two lines under it.
    'sun text': Rect.fromLTWH(
        at.sunText.left, s.sunTextTop, at.sunText.width, s.sunText),
    'sun': sun,
  };
  for (final e in boxes.entries) {
    ok(sky.expandToInclude(e.value) == sky, '${e.key} ${e.value} leaves');
  }
  for (final p in at.planets) {
    // "Not on this device" on one line; a very low window cuts it.
    ok(p.name.width >= (s.sky.height < 300 ? 60 : 108.5) * s.em,
        'name ${p.index} has ${p.name.width}');
  }
  final list = boxes.entries.toList();
  for (var i = 0; i < list.length; i++) {
    for (var j = i + 1; j < list.length; j++) {
      final both = {list[i].key, list[j].key};
      if (both.containsAll(['sun', 'sun text'])) continue;
      ok(!list[i].value.deflate(0.5).overlaps(list[j].value.deflate(0.5)),
          '${list[i]} over ${list[j]}');
    }
  }
  for (final p in at.planets) {
    final disc = Rect.fromCircle(center: p.at, radius: p.radius);
    for (final e in list) {
      ok(!e.value.deflate(0.5).overlaps(disc),
          '${e.key} over planet ${p.index}');
      // No name over a ring but its own moons'.
      if (e.key.startsWith('moon') || e.key.startsWith('mark')) continue;
      final near = Offset(p.at.dx.clamp(e.value.left, e.value.right),
          p.at.dy.clamp(e.value.top, e.value.bottom));
      ok(e.key == 'sun text' || (near - p.at).distance >= p.ring - 0.5,
          '${e.key} over the ring of ${p.index}');
    }
    for (final q in at.planets) {
      if (q.index <= p.index) continue;
      ok((q.at - p.at).distance >= p.ring + q.ring,
          'rings ${p.index} and ${q.index}');
    }
  }
}

Future<List<Object>> _pump(
    WidgetTester tester, SyncMapDraft draft, SyncMapCursor cursor,
    {Size size = const Size(928, 385),
    double text = 1,
    bool quiet = false,
    bool focused = true,
    SyncMapStart start = SyncMapStart.devices}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  final did = <Object>[];
  await tester.pumpWidget(MaterialApp(
    theme: ThemeData(
        brightness: Brightness.dark, extensions: [FocusLook(quiet: quiet)]),
    builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(text)),
        child: child!),
    home: Material(
        child: OrbitView(
            view: SyncMapView(
                draft: draft,
                start: start,
                cursor: cursor,
                focused: focused,
                onPoint: did.add,
                onPress: () => did.add('press')))),
  ));
  return did;
}
