// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../l10n/l10n.dart';
import '../../models/viewer_profile.dart';
import '../../services/cloud_sync.dart' show SyncDeviceLabel;
import '../../services/cloud_sync_service.dart';
import '../../services/desktop_mini_player.dart';
import '../../services/manage/manage_link.dart';
import '../../services/manage/managing.dart';
import '../../services/parental_pin.dart';
import '../../services/play_on_tv/play_on_tv.dart';
import '../../services/storage_service.dart';
import '../../services/sync_parts.dart';
import '../../services/viewer_profile_service.dart';
import '../../utils/desktop_platform.dart' show usesMediaKit;
import '../../utils/app_store.dart';
import '../../utils/tv_theme.dart';
import '../../widgets/keep_focus_here.dart';
import '../../widgets/pin_pad.dart';
import '../../widgets/settings_scaffold.dart';
import '../../widgets/tv_menu_tile.dart';
import '../remote_assist/assist_helper_screen.dart';
import '../settings/sync_screen.dart' show SyncNavigation, syncPartText;
import 'manage_profile_screen.dart';
import 'managing_screen.dart';

/// Settings > Sync > Devices > a device > **Manage** (the mother ship only;
/// owner, 2026-12-25): change that device's profile from here ([Managing],
/// works while it is off), or see its screen and press its buttons
/// (Remote assistance without a code: services/manage/manage_link.dart).
class ManageDeviceScreen extends StatefulWidget {
  const ManageDeviceScreen({super.key, required this.slot, required this.name});

  /// The device's place on the sync, and its name.
  final String slot, name;

  static Future<void> open(BuildContext context,
          {required String slot, required String name}) =>
      Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => ManageDeviceScreen(slot: slot, name: name)));

  @override
  State<ManageDeviceScreen> createState() => _ManageDeviceScreenState();
}

class _ManageDeviceScreenState extends State<ManageDeviceScreen> {
  final _back = FocusNode();
  final _nodes = <String, FocusNode>{};
  FocusNode _node(String id) => _nodes.putIfAbsent(id, FocusNode.new);

  /// The profile being opened.
  String? _opening;

  /// What that device says about itself on the sync; null until it is read.
  SyncDeviceLabel? _label;
  bool _checked = false;

  @override
  void initState() {
    super.initState();
    unawaited(_check());
  }

  Future<void> _check() async {
    try {
      final slots = await context.read<CloudSyncService>().devices();
      _label =
          slots.devices.where((d) => d.id == widget.slot).firstOrNull?.label;
      _checked = true;
    } catch (_) {
      // No connection: the row stays, and says so when it is pressed.
    }
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _back.dispose();
    for (final n in _nodes.values) {
      n.dispose();
    }
    super.dispose();
  }

  Future<void> _manage(ViewerProfile p) async {
    if (_opening != null) return;
    if (manageRefused(context, p)) return;
    // Its settings are the parents' to change (a locked one asks by itself).
    if (p.isRestricted &&
        ParentalPin(context.read<StorageService>()).isSet &&
        !await promptForPin(context)) {
      return;
    }
    if (!mounted) return;
    setState(() => _opening = p.id);
    if (usesMediaKit) DesktopMiniPlayer.instance.clear();
    final ok = await Managing.instance
        .start(context, viewerId: p.id, devices: {widget.slot: widget.name});
    if (!mounted) return;
    setState(() => _opening = null);
    if (ok) await ManagingScreen.open(Navigator.of(context));
  }

  Future<void> _control() async {
    final sync = context.read<CloudSyncService>();
    final own = sync.ownSlot;
    if (own == null) return;
    await PlayOnTv.instance.ensureName();
    if (!mounted) return;
    final link = ManageLink(
        storage: context.read<StorageService>(),
        sender: PlayOnTv.instance.sender,
        ownSlot: own,
        slot: widget.slot);
    await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => AssistHelperScreen(
            manage: AssistManage(
                device: widget.name, invite: link.invite, keep: link.keep))));
    if (mounted) unawaited(_check());
  }

  /// Under See and control: what it does, or why it can't now.
  String get _controlText {
    final label = _label;
    if (_checked && label != null) {
      if (label.kind != 'tv') {
        // No other platform's name on Apple (App Review 2.3.10).
        return appStoreBuild
            ? tr("This kind of device can't be controlled from here.")
            : tr('For Android TV boxes and Fire TV only.');
      }
      // No list: just joined, or Play on TV is off there. Asking tells.
      final features = label.features;
      if (features != null && !features.contains(kManageFeature)) {
        return appStoreBuild
            ? tr('It needs this version of VesperTV there.')
            : tr(
                'It needs this version of VesperTV there, on an Android TV box or Fire TV.');
      }
    }
    return tr(
        'Its screen shows here and you press its buttons. VesperTV must be open there. The first time, someone there says yes.');
  }

  /// What stays separate on that device (or here) for [p]'s settings.
  String? _kept(CloudSyncService sync, ViewerProfile p) {
    final own = sync.ownSlot;
    final off = {
      ...sync.choiceOf(widget.slot).offForProfile(p.id),
      if (own != null) ...sync.choiceOf(own).offForProfile(p.id),
    };
    if (off.isEmpty) return null;
    return tr("Not synced with that device, changes won't arrive: {parts}", {
      'parts': [
        for (final part in SyncPart.values)
          if (off.contains(part)) syncPartText(part).$1
      ].join(', ')
    });
  }

  @override
  Widget build(BuildContext context) {
    final sync = context.watch<CloudSyncService>();
    final viewers = context.watch<ViewerProfileService>();
    final hidden =
        sync.choiceOf(widget.slot).profilesHidden ?? const <String>{};
    // Not the ones shared to this device from another home.
    final guests = context.read<StorageService>().getGuestProfileIds();
    final there = [
      for (final p in viewers.profiles)
        if (!hidden.contains(p.id) && !guests.contains(p.id)) p
    ];
    final others = [
      for (final p in there)
        if (p.id != viewers.active.id) p
    ];
    final phone = _checked && _label != null && _label!.kind != 'tv';
    const dim = TextStyle(color: Colors.white70);
    return withTvThemeIfNeeded(
      context,
      (context) => KeepFocusHere(
        first: others.isNotEmpty
            ? _node('p-${others.first.id}')
            : (phone ? _back : _node('control')),
        child: SyncNavigation(
          nodes: [
            _back,
            for (final p in others) _node('p-${p.id}'),
            if (!phone) _node('control'),
          ],
          child: SettingsScaffold(
            title: tr('Manage {name}', {'name': widget.name}),
            backFocusNode: _back,
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                      tr("Open that person's profile here and change it: their playlists, groups, favourites and settings. It works while their device is off."),
                      style: dim),
                  const SizedBox(height: 12),
                  for (final (i, p) in others.indexed)
                    TvMenuTile(
                        key: ValueKey('manage-${p.id}'),
                        focusNode: _node('p-${p.id}'),
                        autofocus: i == 0,
                        icon: p.isRestricted
                            ? Icons.child_care
                            : Icons.manage_accounts_outlined,
                        title: tr('Manage {name}', {'name': p.displayName}),
                        subtitle: _opening == p.id
                            ? tr('Getting the latest from the sync…')
                            : _kept(sync, p),
                        onTap: () => unawaited(_manage(p))),
                  if (there.any((p) => p.id == viewers.active.id))
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Text(
                          tr('{name} is the profile open here: what you change in it already goes there.',
                              {'name': viewers.active.displayName}),
                          style: dim),
                    ),
                  const SizedBox(height: 8),
                  if (phone)
                    Text(
                        '${tr('See and control {device}', {
                              'device': widget.name
                            })}: $_controlText',
                        style: dim)
                  else
                    TvMenuTile(
                        key: const ValueKey('manage-control'),
                        focusNode: _node('control'),
                        autofocus: others.isEmpty,
                        icon: Icons.support_agent,
                        title: tr('See and control {device}',
                            {'device': widget.name}),
                        subtitle: _controlText,
                        onTap: () => unawaited(_control())),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
