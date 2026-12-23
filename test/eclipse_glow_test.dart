// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

// The Eclipse theme colour's light (utils/eclipse_glow.dart; owner,
// 2026-12-22): on the focused box only, one glint, then nothing ticks.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:nox_iptv/utils/eclipse_glow.dart';
import 'package:nox_iptv/utils/focus_look.dart';
import 'package:nox_iptv/utils/refined_finish.dart';
import 'package:nox_iptv/utils/tv_theme.dart';
import 'package:nox_iptv/widgets/mode_button.dart';

ThemeData _theme(String id, {bool refined = false, bool quiet = false}) =>
    tvThemeFor(
        AppConstants.cyberpunkPalettes.firstWhere((p) => p.id == id), refined,
        quiet: quiet);

const _box = BoxDecoration(
    color: Color(0xFF202020),
    borderRadius: BorderRadius.all(Radius.circular(8)),
    border: Border.fromBorderSide(BorderSide(color: Colors.white, width: 3)),
    boxShadow: [BoxShadow(blurRadius: 10)]);

Future<BoxDecoration> _decorated(WidgetTester tester, ThemeData theme,
    {bool focused = true,
    bool artwork = false,
    bool keepFill = false,
    bool overVideo = false,
    bool still = false}) async {
  late BoxDecoration out;
  await tester.pumpWidget(MaterialApp(
      key: UniqueKey(),
      theme: theme,
      home: MediaQuery(
          data: MediaQueryData(disableAnimations: still),
          child: RefinedFinishBackdrop(
              translucent: overVideo,
              child: Builder(builder: (context) {
                out = RefinedFinish.decorate(context, _box,
                    focused: focused, artwork: artwork, keepFill: keepFill);
                return Center(
                    child: Container(width: 240, height: 40, decoration: out));
              })))));
  return out;
}

void main() {
  test('only Eclipse has the rim light', () {
    expect([
      for (final p in AppConstants.cyberpunkPalettes)
        if (p.rimLight) p.id
    ], [
      'eclipse'
    ]);
  });

  testWidgets('lights the focused box, and only with Eclipse', (tester) async {
    final lit = await _decorated(tester, _theme('eclipse'));
    expect(lit, isA<EclipseDecoration>());
    expect((lit as EclipseDecoration).ringWidth, 3);
    // Its own glow replaces the box's, and the layout keeps the border.
    expect(lit.boxShadow, isNull);
    expect(lit.padding, _box.padding);
    expect(await _decorated(tester, _theme('eclipse'), focused: false), _box);
    expect(await _decorated(tester, _theme('dark_gold')), _box);
    // Refined finish: the same light, no glass under it.
    expect(await _decorated(tester, _theme('eclipse', refined: true)),
        isA<EclipseDecoration>());
    // Focus style Quiet keeps its own look.
    expect(_theme('eclipse', quiet: true).extension<FocusLook>()!.rim, isFalse);
  });

  testWidgets('a poster and RedZone keep their fill', (tester) async {
    final plain = await _decorated(tester, _theme('eclipse'));
    expect(plain.gradient, isNotNull);
    for (final kept in [
      await _decorated(tester, _theme('eclipse'), artwork: true),
      await _decorated(tester, _theme('eclipse'), keepFill: true),
    ]) {
      expect(kept, isA<EclipseDecoration>());
      expect(kept.gradient, isNull);
      expect(kept.color, _box.color);
    }
  });

  testWidgets('one glint once the remote rests, then no frame is asked for',
      (tester) async {
    await _decorated(tester, _theme('eclipse'));
    await tester.pumpAndSettle(); // the test app's own page opening
    // Time passes without drawing: did anything ask for a frame?
    Future<bool> asks(Duration d) async {
      await tester.binding.delayed(d);
      final asked = tester.binding.hasScheduledFrame;
      await tester.pump();
      return asked;
    }

    expect(await asks(EclipseGlow.rest - const Duration(milliseconds: 150)),
        isFalse);
    var frames = 0;
    for (var i = 0; i < 60; i++) {
      if (await asks(const Duration(milliseconds: 33))) frames++;
    }
    final most = EclipseGlow.glint.inMilliseconds ~/ 33 + 1;
    expect(frames, inInclusiveRange(20, most));
    for (var i = 0; i < 30; i++) {
      expect(await asks(const Duration(seconds: 1)), isFalse);
    }
  });

  testWidgets('no glint over video, over Multiview or with animations off',
      (tester) async {
    Future<bool> glints({bool overVideo = false, bool still = false}) async =>
        (await _decorated(tester, _theme('eclipse'),
                overVideo: overVideo, still: still) as EclipseDecoration)
            .glint;
    expect(await glints(), isTrue);
    expect(await glints(overVideo: true), isFalse);
    expect(await glints(still: true), isFalse);
    GlassBlur.videoScreenOpened();
    addTearDown(GlassBlur.videoScreenClosed);
    expect(await glints(), isFalse);
  });

  testWidgets('leaving before the glint leaves no timer behind',
      (tester) async {
    await _decorated(tester, _theme('eclipse'));
    await tester.pump(const Duration(milliseconds: 100));
    await _decorated(tester, _theme('eclipse'), focused: false);
    // A timer still pending fails the test when it ends.
  });

  testWidgets('boxes of one height share a halo; few are kept', (tester) async {
    Future<void> show(double w, double h) => tester.pumpWidget(MaterialApp(
        home: Center(
            child: Container(
                width: w,
                height: h,
                decoration: EclipseDecoration(_box,
                    color: Colors.orange, ringWidth: 2)))));
    await show(300, 41);
    final kept = EclipseGlow.halosKept;
    await show(420, 41);
    await show(511, 41);
    expect(EclipseGlow.halosKept, kept);
    for (var h = 50.0; h < 90; h++) {
      await show(300, h);
    }
    expect(EclipseGlow.halosKept, lessThanOrEqualTo(24));
  });

  test('an animated card fades the light in, and out at once', () {
    final lit = EclipseDecoration(_box,
        color: Colors.orange, ringWidth: 3, glint: true);
    const idle = BoxDecoration(color: Colors.black);
    final half = Decoration.lerp(idle, lit, 0.5)! as EclipseDecoration;
    expect(half.strength, 0.5);
    expect(half.glint, isFalse);
    expect(Decoration.lerp(idle, lit, 1), lit);
    expect(Decoration.lerp(lit, idle, 0.5), isNot(isA<EclipseDecoration>()));
    expect(Decoration.lerp(lit, idle, 1), idle);
  });

  testWidgets('a focused button: the lit ring instead of the Material one',
      (tester) async {
    final node = FocusNode();
    addTearDown(node.dispose);
    await tester.pumpWidget(MaterialApp(
        theme: _theme('eclipse'),
        home: Scaffold(
            body: Center(
                child: SizedBox(
                    width: 200,
                    child: ModeButton(
                        icon: Icons.tv,
                        label: 'TV',
                        selected: false,
                        focusNode: node,
                        onTap: () {}))))));
    node.requestFocus();
    await tester.pumpAndSettle();
    final box = tester.widget<Container>(find
        .descendant(
            of: find.byType(ModeButton), matching: find.byType(Container))
        .first);
    expect(box.decoration, isA<EclipseDecoration>());
    final material = tester.widget<Material>(find
        .descendant(
            of: find.byType(ModeButton), matching: find.byType(Material))
        .first);
    expect((material.shape! as RoundedRectangleBorder).side, BorderSide.none);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('the eclipse sign: still between flares', (tester) async {
    await tester
        .pumpWidget(const MaterialApp(home: Center(child: EclipseSign())));
    await tester.pump();
    for (var i = 0; i < 9; i++) {
      await tester.binding.delayed(const Duration(seconds: 1));
      expect(tester.binding.hasScheduledFrame, isFalse);
    }
    await tester.pump(const Duration(seconds: 12));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
