// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../l10n/l10n.dart';
import '../../models/viewer_profile.dart';
import '../../services/cloud_sync_service.dart';
import '../../services/desktop_mini_player.dart';
import '../../services/manage/managing.dart';
import '../../services/viewer_profile_service.dart';
import '../../utils/desktop_platform.dart' show usesMediaKit;
import '../../utils/tv_theme.dart';
import '../../widgets/keep_focus_here.dart';
import '../../widgets/settings_scaffold.dart';
import '../../widgets/top_notice_overlay.dart';
import 'managing_screen.dart';

/// Whether [p] can't be managed from here now (a notice says why).
bool manageRefused(BuildContext context, ViewerProfile p) {
  // This device left that sync when the profile was hidden: its copy here
  // is old.
  if (!context.read<CloudSyncService>().hasOwnSync(p.id) ||
      !context.read<ViewerProfileService>().isHiddenHere(p.id)) {
    return false;
  }
  TopNotice.show(
      tr('{name} has its own sync and is hidden on this device. Show it in Profiles on this device first.',
          {'name': p.displayName}),
      duration: const Duration(seconds: 8));
  return true;
}

/// Settings > Sync > Profiles > **Manage** offered for [p]: on the mother
/// ship, for the household's own profiles, but not the one open here (what
/// changes in it goes out already).
bool canManageProfile(
        CloudSyncService sync, ViewerProfileService viewers, String id) =>
    sync.isMothership && id != viewers.active.id && !sync.isSharedHere(id);

/// Settings > Sync > Profiles > a profile > **Manage** (owner, 2026-12-26:
/// "we added manage device from the Mothership but not manage profile"):
/// opens that profile here at once, for every device that shows it
/// ([Managing]). This page is only on screen while it opens and closes; the
/// profile switch builds the TV home again behind it ([KeepFocusHere]).
class ManageProfileScreen extends StatefulWidget {
  const ManageProfileScreen(
      {super.key, required this.profile, required this.unlocked});

  final ViewerProfile profile;

  /// Its PIN was asked already.
  final bool unlocked;

  static Future<void> open(BuildContext context, ViewerProfile p,
      {required bool unlocked}) async {
    if (manageRefused(context, p)) return;
    await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => ManageProfileScreen(profile: p, unlocked: unlocked)));
  }

  @override
  State<ManageProfileScreen> createState() => _ManageProfileScreenState();
}

class _ManageProfileScreenState extends State<ManageProfileScreen> {
  final _back = FocusNode();
  bool _leaving = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_go()));
  }

  @override
  void dispose() {
    _back.dispose();
    super.dispose();
  }

  /// The devices showing it, by their place on the sync.
  Future<Map<String, String>> _devices(CloudSyncService sync) async {
    try {
      final id = widget.profile.id;
      return {
        for (final d in (await sync.devices()).devices)
          if (!d.you &&
              !(sync.choiceOf(d.id).profilesHidden?.contains(id) ?? false))
            d.id: d.label?.name.isNotEmpty ?? false
                ? d.label!.name
                : tr('A device without a name'),
      };
    } catch (e) {
      debugPrint('Managing: devices not listed (${e.runtimeType})');
      return const {};
    }
  }

  Future<void> _go() async {
    if (!mounted) return;
    final nav = Navigator.of(context);
    final devices = await _devices(context.read<CloudSyncService>());
    if (!mounted) return;
    if (usesMediaKit) DesktopMiniPlayer.instance.clear();
    final ok = await Managing.instance.start(context,
        viewerId: widget.profile.id,
        devices: devices,
        everywhere: true,
        unlocked: widget.unlocked);
    if (!mounted) return;
    if (ok) {
      await ManagingScreen.open(nav);
      if (!mounted) return;
      setState(() => _leaving = true);
      // The new home behind has taken its turn at the remote by then.
      await Future<void>.delayed(const Duration(milliseconds: 1200));
    }
    final route = mounted ? ModalRoute.of(context) : null;
    if (route != null && route.isActive) nav.removeRoute(route);
  }

  @override
  Widget build(BuildContext context) => PopScope(
        // It closes by itself.
        canPop: false,
        child: withTvThemeIfNeeded(
          context,
          (context) => KeepFocusHere(
            first: _back,
            child: SettingsScaffold(
              title: tr('Manage {name}', {'name': widget.profile.displayName}),
              backFocusNode: _back,
              onBack: () {},
              body: Center(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  const CircularProgressIndicator(),
                  const SizedBox(height: 16),
                  Text(
                      _leaving
                          ? tr('Sending the changes…')
                          : tr('Getting the latest from the sync…'),
                      style: const TextStyle(color: Colors.white70)),
                ]),
              ),
            ),
          ),
        ),
      );
}
