// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/utils/theme_light.dart';
import 'package:nox_iptv/utils/vesper_sky.dart';
import 'package:nox_iptv/widgets/black_hole.dart';
import 'package:nox_iptv/widgets/filament_light.dart' show FilamentStage;
import 'package:nox_iptv/widgets/vesper_backdrop.dart';

/// Cosmos' black hole (owner, 2026-12-30: "A very slow motion that wouldn't
/// be too hard on a device with a depth almost 3d effect"; "make it expand a
/// bit into the guide while keeping it visible").
void main() {
  setUp(() => ThemeLight.load(null));
  tearDown(() => ThemeLight.load(null));

  const frame = Duration(milliseconds: 90);

  ui.Image? shown(WidgetTester tester) =>
      tester.widget<RawImage>(find.byKey(const ValueKey('black-hole'))).image;

  Future<void> show(WidgetTester tester, Widget page) async {
    // A small page: what is asked here is when, not how it looks.
    tester.view.physicalSize = const Size(192, 108);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(BlackHole.hold);
    await tester.pumpWidget(MaterialApp(home: page));
    await tester.pump();
    addTearDown(() async {
      BlackHole.release();
    });
  }

  /// Off the page, and its picture let go.
  Future<void> leave(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    BlackHole.release();
    await tester.pump(const Duration(seconds: 7));
    // [show]'s own.
    await tester.runAsync(BlackHole.hold);
  }

  /// Whether a new picture came within a second.
  Future<bool> moves(WidgetTester tester) async {
    final before = shown(tester);
    for (var i = 0; i < 11; i++) {
      await tester.pump(frame);
    }
    return !identical(before, shown(tester));
  }

  testWidgets('drifts once the remote has rested, a press stops it at once',
      (tester) async {
    await show(tester, const VesperBackdrop(VesperGround.blackHole));
    expect(shown(tester), isNotNull);
    expect(await moves(tester), isFalse, reason: 'not before the rest');
    await tester.pump(FilamentStage.rest);
    expect(await moves(tester), isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    expect(await moves(tester), isFalse, reason: 'a press');
    await tester.pump(FilamentStage.rest);
    expect(await moves(tester), isTrue);

    await tester.tapAt(const Offset(20, 20));
    expect(await moves(tester), isFalse, reason: 'a touch');
    await tester.pump(FilamentStage.rest);
    expect(await moves(tester), isTrue);
    await leave(tester);
  });

  testWidgets('comes to rest by itself on a box nobody touches',
      (tester) async {
    BlackHoleSky.debugAwake = const Duration(seconds: 12);
    addTearDown(() => BlackHoleSky.debugAwake = null);
    await show(tester, const VesperBackdrop(VesperGround.blackHole));
    await tester.pump(FilamentStage.rest);
    expect(await moves(tester), isTrue);
    for (var i = 0; i < BlackHoleSky.awake.inSeconds; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(await moves(tester), isFalse);
    expect(await moves(tester), isFalse);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump(FilamentStage.rest);
    expect(await moves(tester), isTrue);
    await leave(tester);
  });

  testWidgets('still under another page, in Settings, with animations off',
      (tester) async {
    await show(tester, const VesperBackdrop(VesperGround.blackHole));
    await tester.pump(FilamentStage.rest);
    expect(await moves(tester), isTrue);
    final nav = tester.state<NavigatorState>(find.byType(Navigator));
    nav.push(PageRouteBuilder<void>(
        opaque: false, pageBuilder: (_, __, ___) => const SizedBox.expand()));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(await moves(tester), isFalse);
    await tester.pump(FilamentStage.rest);
    expect(await moves(tester), isFalse);
    nav.pop();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(FilamentStage.rest);
    expect(await moves(tester), isTrue);

    await tester.pumpWidget(const MaterialApp(
        home: VesperBackdrop(VesperGround.blackHole,
            shootingStars: false, dim: 0.5)));
    await tester.pump(FilamentStage.rest);
    expect(await moves(tester), isFalse);

    await tester.pumpWidget(const MaterialApp(
        home: MediaQuery(
            data: MediaQueryData(disableAnimations: true),
            child: VesperBackdrop(VesperGround.blackHole))));
    await tester.pump(FilamentStage.rest);
    await tester.pump(FilamentStage.rest);
    expect(await moves(tester), isFalse);
    await leave(tester);
  });

  testWidgets('covers a page of any shape, darker where words are',
      (tester) async {
    await tester.runAsync(() async {
      final hole = await BlackHole.hold();
      Future<(double, int)> light(Size size, HoleVeil? veil, Rect part) async {
        final recorder = ui.PictureRecorder();
        hole.paint(Canvas(recorder), size, seconds: 3, veil: veil);
        final image = await recorder
            .endRecording()
            .toImage(size.width.round(), size.height.round());
        final data = (await image.toByteData())!;
        image.dispose();
        var sum = 0.0, holes = 0, n = 0;
        for (var y = (part.top * size.height).round();
            y < (part.bottom * size.height).round();
            y++) {
          for (var x = (part.left * size.width).round();
              x < (part.right * size.width).round();
              x++) {
            final i = (y * size.width.round() + x) * 4;
            sum += (data.getUint8(i) +
                    data.getUint8(i + 1) +
                    data.getUint8(i + 2)) /
                3;
            if (data.getUint8(i + 3) != 255) holes++;
            n++;
          }
        }
        return (sum / n, holes);
      }

      const all = Rect.fromLTRB(0, 0, 1, 1);
      for (final size in const [
        Size(960, 540),
        Size(1200, 540), // a phone on its side
        Size(393, 852),
        Size(800, 1280),
        Size(240, 135),
      ]) {
        final (mean, holes) = await light(size, null, all);
        expect(mean, inInclusiveRange(12, 110), reason: '$size');
        expect(holes, 0, reason: '$size');
      }
      // The channels' names, and the programme's details left of the ring.
      const tv = Size(960, 540);
      const names = Rect.fromLTRB(0.04, 0.55, 0.28, 0.95);
      const details = Rect.fromLTRB(0.35, 0.14, 0.60, 0.42);
      expect((await light(tv, holeGuideVeil, names)).$1, lessThan(12));
      expect((await light(tv, holeGuideVeil, details)).$1, lessThan(40));
      // The guide's hours higher or lower on the page (tabs at the left,
      // another interface size): the bright gas is just above them.
      Future<double> above(double hours, double from) async {
        final recorder = ui.PictureRecorder();
        hole.paint(Canvas(recorder), tv, seconds: 0, veil: null, hours: hours);
        final image = await recorder.endRecording().toImage(960, 540);
        final data = (await image.toByteData())!;
        image.dispose();
        var sum = 0.0, bare = 0;
        for (var x = 700; x < 800; x++) {
          for (var y = (from * 540).round(); y < (from + 0.03) * 540; y++) {
            sum += data.getUint8((y * 960 + x) * 4 + 1);
          }
        }
        for (var x = 0; x < 960; x++) {
          for (final y in [0, 539]) {
            if (data.getUint8((y * 960 + x) * 4 + 3) != 255) bare++;
          }
        }
        expect(bare, 0, reason: 'hours at $hours');
        return sum;
      }

      for (final hours in [0.40, 0.496, 0.528, 0.60]) {
        expect(await above(hours, hours - 0.09),
            greaterThan(2 * await above(hours, hours)),
            reason: '$hours');
      }
      // The hole's own ring keeps its light over the guide.
      const ring = Rect.fromLTRB(0.70, 0.14, 0.86, 0.20);
      final (lit, _) = await light(tv, holeGuideVeil, ring);
      final (bare, _) = await light(tv, null, ring);
      expect(lit, closeTo(bare, bare * 0.03));
      BlackHole.release();
    });
    await tester.pump(const Duration(seconds: 7));
  });

  testWidgets('a programme\'s details stand beside it, or on a shade',
      (tester) async {
    tester.view.physicalSize = const Size(960, 540);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Future<void> panel(double left) => tester.pumpWidget(MaterialApp(
        home: Padding(
            padding: EdgeInsets.only(left: left),
            child: const SizedBox(
                height: 170,
                child: BesideBlackHole(child: SizedBox.expand())))));
    await panel(325);
    final beside =
        tester.getRect(find.byKey(const ValueKey('beside-black-hole')));
    expect(beside.left, 325);
    expect(beside.right, closeTo(960 * 0.635, 1));
    // The groups open: no room left of the ring.
    await panel(585);
    expect(find.byKey(const ValueKey('beside-black-hole')), findsNothing);
    expect(find.byKey(const ValueKey('over-black-hole')), findsOneWidget);
  });
}
