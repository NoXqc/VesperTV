// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../services/app_preferences.dart';
import '../../services/music/music_look.dart';
import '../../utils/looks.dart';
import '../../widgets/dunes_sand.dart';
import '../../widgets/filament_light.dart';
import '../../widgets/frost_glass.dart';
import '../../widgets/settings_scaffold.dart' show SettingsBackdrop;
import '../../widgets/vesper_backdrop.dart';
import 'music_widgets.dart';

/// The viewer's own look (Settings > Appearance > Theme) as V-Musik's ground
/// (owner, 2026-12-25: "I'd add a : use VesperTV theme. So instead of plain
/// black I could have the other theme behind"). Every ground is a picture
/// drawn once: nothing here is blurred or painted again while a page scrolls.
class MusicThemeGround extends StatelessWidget {
  const MusicThemeGround({super.key, this.alive = false});

  /// Under covers and titles, as on Home: now and then a shooting star on the
  /// Vesper theme, Dunes a little lighter. Else (V-Musik's settings: small
  /// text all over) as behind VesperTV's own Settings.
  final bool alive;

  @override
  Widget build(BuildContext context) {
    final prefs = context.watch<AppPreferences?>();
    final ground = RepaintBoundary(
      child: switch (prefs?.look ?? AppLook.standard) {
        AppLook.vesper ||
        AppLook.cosmos ||
        AppLook.hero =>
          VesperBackdrop(prefs!.vesperOn!,
              shootingStars: alive, dim: alive ? 0.35 : 0.5),
        AppLook.frost => FrostBackdrop(
            primary: prefs!.palette.primary,
            secondary: prefs.palette.secondary),
        AppLook.filament => FilamentBackdrop(prefs!.filamentOn!),
        // Dark enough for V-Musik's grey lines on every one of its deserts.
        AppLook.dunes =>
          DunesBackdrop(prefs!.dunesOn!, dim: alive ? 0.25 : 0.35),
        // OLED black is a look of its own: black. Else what stands behind
        // every page of the app: the wallpaper, or a glow in the theme colour.
        AppLook.standard => prefs == null || prefs.oledBlack
            ? const ColoredBox(color: Colors.black)
            : const SettingsBackdrop(),
      },
    );
    // Older Androids shade the status bar on a page without a top bar: a band
    // across the look, nothing on black.
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light
          .copyWith(statusBarColor: Colors.transparent),
      child: ground,
    );
  }
}

/// A page of V-Musik: black, or on the viewer's look with V-Musik settings >
/// Look > "Use VesperTV theme" on ([MusicLook.appTheme]).
class MusicScaffold extends StatelessWidget {
  const MusicScaffold(
      {super.key, required this.body, this.title, this.alive = false});

  final Widget body;

  /// A top bar with Back and this name.
  final String? title;

  /// See [MusicThemeGround.alive].
  final bool alive;

  /// Whether the page around [context] stands on the viewer's look.
  static bool themedOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_MusicGround>()?.themed ??
      false;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: MusicLook.instance,
        child: body,
        builder: (context, body) {
          final themed = MusicLook.instance.appTheme;
          final ground = themed ? Colors.transparent : MusicStyle.background;
          // One shape either way: the switch is on a page like this one, and
          // the pages under it keep their place and their remote focus.
          return _MusicGround(
            themed: themed,
            child: Stack(fit: StackFit.expand, children: [
              if (themed)
                MusicThemeGround(alive: alive)
              else
                const SizedBox.shrink(),
              Scaffold(
                key: const ValueKey('music-page'),
                backgroundColor: ground,
                appBar: title == null
                    ? null
                    : AppBar(
                        backgroundColor: ground,
                        foregroundColor: Colors.white,
                        // See-through, a scrolled page would tint it: a
                        // lighter band across the look.
                        surfaceTintColor: themed ? Colors.transparent : null,
                        scrolledUnderElevation: themed ? 0 : null,
                        title: Text(title!),
                      ),
                body: body,
              ),
            ]),
          );
        },
      );
}

class _MusicGround extends InheritedWidget {
  const _MusicGround({required this.themed, required super.child});

  final bool themed;

  @override
  bool updateShouldNotify(_MusicGround old) => themed != old.themed;
}

/// A panel on a V-Musik page, with its own Material (the rows' ink and focus
/// show on it). On the viewer's look it lets the ground through.
class MusicPanel extends StatelessWidget {
  const MusicPanel({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Material(
        color: MusicScaffold.themedOf(context)
            ? MusicStyle.cardOnLook
            : MusicStyle.card,
        borderRadius: BorderRadius.circular(24),
        child: child,
      );
}

/// An artist's photo across the top of the page, fading into the ground.
class MusicBannerFade extends StatelessWidget {
  const MusicBannerFade({super.key, required this.child});

  final Widget child;

  static const _stops = [0.35, 1.0];

  @override
  Widget build(BuildContext context) => MusicScaffold.themedOf(context)
      // The look isn't one colour to fade to: the photo itself thins out.
      ? ShaderMask(
          blendMode: BlendMode.dstIn,
          shaderCallback: (rect) => const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            stops: _stops,
            colors: [Colors.black, Colors.transparent],
          ).createShader(rect),
          child: child,
        )
      : Stack(fit: StackFit.expand, children: [
          child,
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: _stops,
                colors: [Colors.transparent, MusicStyle.background],
              ),
            ),
          ),
        ]);
}
