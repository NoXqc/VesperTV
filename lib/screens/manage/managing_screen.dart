// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../../services/manage/managing.dart';
import '../../utils/tv_theme.dart';
import '../../widgets/keep_focus_here.dart';
import '../../widgets/settings_scaffold.dart';
import '../../widgets/tv_menu_tile.dart';
import '../settings/playlist_manager_screen.dart';
import '../settings/settings_menu_screen.dart';
import '../settings/sync_screen.dart' show SyncNavigation;

/// "Managing Mom" ([Managing]): where to change their profile from, and
/// Done. Back is Done. Opened by Manage, by Back at the app's root and by
/// the gold bar.
class ManagingScreen extends StatefulWidget {
  const ManagingScreen({super.key});

  /// This page is on screen (the gold bar steps aside).
  static final showing = ValueNotifier<bool>(false);

  static Future<void> open(NavigatorState nav) async {
    if (!Managing.on || showing.value) return;
    await nav
        .push(MaterialPageRoute<void>(builder: (_) => const ManagingScreen()));
  }

  @override
  State<ManagingScreen> createState() => _ManagingScreenState();
}

class _ManagingScreenState extends State<ManagingScreen> {
  final _back = FocusNode();
  final _nodes = List.generate(4, (_) => FocusNode());
  bool _leaving = false;
  late ManagedProfile? _was = Managing.instance.now;

  @override
  void initState() {
    super.initState();
    Managing.instance.addListener(_changed);
    _show(true);
  }

  // After the frame: the bar listening to it may be building now.
  void _show(bool on) => WidgetsBinding.instance
      .addPostFrameCallback((_) => ManagingScreen.showing.value = on);

  void _changed() {
    if (!mounted || _leaving) return;
    final now = Managing.instance.now;
    if (now != null) return setState(() => _was = now);
    // Another profile was opened meanwhile: nothing to manage here.
    final route = ModalRoute.of(context);
    if (route != null && route.isActive) route.navigator?.removeRoute(route);
  }

  @override
  void dispose() {
    Managing.instance.removeListener(_changed);
    _show(false);
    _back.dispose();
    for (final n in _nodes) {
      n.dispose();
    }
    super.dispose();
  }

  Future<void> _done() async {
    if (_leaving) return;
    setState(() => _leaving = true);
    final nav = Navigator.of(context);
    final ok = await Managing.instance.finish(context);
    if (!mounted) return;
    if (ok) {
      nav.pop();
    } else {
      setState(() => _leaving = false);
    }
  }

  /// The gold bar is back while a page is open over this one.
  Future<void> _open(Widget page) async {
    ManagingScreen.showing.value = false;
    await Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => page));
    if (mounted) ManagingScreen.showing.value = true;
  }

  @override
  Widget build(BuildContext context) {
    final was = _was;
    final name = was?.name ?? '', device = was?.device ?? '';
    final everywhere = was?.everywhere ?? false;
    const dim = TextStyle(color: Colors.white70);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) unawaited(_done());
      },
      child: withTvThemeIfNeeded(
        context,
        (context) => KeepFocusHere(
          first: _nodes[0],
          child: SyncNavigation(
            nodes: [_back, ..._nodes],
            child: SettingsScaffold(
              title: tr('Managing {name}', {'name': name}),
              backFocusNode: _back,
              onBack: () => unawaited(_done()),
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                        everywhere || device.isEmpty
                            ? [
                                tr("This device now shows {name}'s profile. What you change goes to every device that shows it.",
                                    {'name': name}),
                                if (device.isNotEmpty)
                                  tr('On {devices}', {'devices': device}),
                              ].join('\n')
                            : tr(
                                "This device now shows {name}'s profile, as on {device}. What you change goes there.",
                                {'name': name, 'device': device}),
                        style: dim),
                    const SizedBox(height: 12),
                    TvMenuTile(
                        key: const ValueKey('managing-playlists'),
                        focusNode: _nodes[0],
                        autofocus: true,
                        icon: Icons.playlist_play,
                        title: tr('Playlists'),
                        subtitle: tr(
                            'Which ones they see, their groups and logins. A login is shared by everyone in the sync who uses that playlist.'),
                        onTap: () =>
                            unawaited(_open(const PlaylistManagerScreen()))),
                    TvMenuTile(
                        key: const ValueKey('managing-settings'),
                        focusNode: _nodes[1],
                        icon: Icons.settings_outlined,
                        title: tr('Settings'),
                        subtitle: tr(
                            'The look, tabs, Home, guide and Sports Trak. What belongs to the TV itself (remote, DNS, video) is in See and control.'),
                        onTap: () =>
                            unawaited(_open(const SettingsMenuScreen()))),
                    TvMenuTile(
                        key: const ValueKey('managing-app'),
                        focusNode: _nodes[2],
                        icon: Icons.tv,
                        title: tr('Open VesperTV as {name}', {'name': name}),
                        subtitle: tr(
                            'Favourites, hidden groups and the order: hold OK on them, as usual. Nothing plays meanwhile.'),
                        onTap: () =>
                            Navigator.of(context).popUntil((r) => r.isFirst)),
                    TvMenuTile(
                        key: const ValueKey('managing-done'),
                        focusNode: _nodes[3],
                        icon: Icons.check,
                        title: tr('Done'),
                        subtitle: _leaving
                            ? tr('Sending the changes…')
                            : tr(
                                'Sends the changes and goes back to your profile'),
                        onTap: () => unawaited(_done())),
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
