// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../l10n/l10n.dart';
import '../../../services/app_preferences.dart';
import '../../../services/playlist_manager.dart';
import '../../../utils/desktop_platform.dart';
import '../../settings/group_management_screen.dart';
import '../walkthrough_card.dart';
import '../walkthrough_coach.dart';
import '../walkthrough_step.dart';
import 'playlist_steps.dart';

/// The playlist Group Management opens on: the one added in the
/// walkthrough, else the newest one.
String? walkthroughGroupsPlaylist(BuildContext context, WalkthroughAnswers a) {
  final ids =
      context.read<PlaylistManager?>()?.profiles.map((p) => p.id).toList() ??
          const <String>[];
  final added = a[walkthroughPlaylistId];
  if (added is String && ids.contains(added)) return added;
  return ids.isEmpty ? null : ids.last;
}

/// A playlist to manage, and its groups not picked already while it was
/// added (Choose Groups First / Choose on your phone).
bool _groupsPagesShown(BuildContext context, WalkthroughAnswers answers) =>
    answers[walkthroughGroupsChosen] != true &&
    walkthroughGroupsPlaylist(context, answers) != null;

/// Answers key: Group Management was opened once (Back onto its page shows
/// the card instead of opening it again).
const _groupsOpened = 'groupsOpened';

/// Why Group Management, and when not to bother.
class GroupsWhyStep extends WalkthroughStep {
  const GroupsWhyStep();

  @override
  String get id => 'groups_why';

  @override
  String get section => 'groups';

  @override
  bool available(BuildContext context, WalkthroughAnswers answers) =>
      _groupsPagesShown(context, answers);

  @override
  Widget build(BuildContext context, WalkthroughHost host) => WalkthroughCard(
        picture: Icon(Icons.checklist,
            size: 64, color: Theme.of(context).colorScheme.primary),
        title: tr('Tidy up your groups'),
        body: tr(
            'Most providers send hundreds of groups: countries, languages, sports, adult. Group Management hides the ones you never watch, so the guide is shorter, easier to browse and faster on small boxes. Nothing is deleted: you can show them again any time.\n\nA small playlist with a few groups? You can skip this.'),
        actions: [
          WalkthroughAction(tr('Open Group Management'), host.next,
              primary: true),
          WalkthroughAction(tr('Skip this part'), host.skipSection),
          WalkthroughAction(tr('Back'), host.back),
        ],
      );
}

/// Group Management itself with a coach line; when it closes, the next page.
class GroupsStep extends WalkthroughStep {
  const GroupsStep({this.screenRoute});

  /// Group Management's route for a playlist (tests give their own).
  final Route<bool> Function(String playlistId)? screenRoute;

  @override
  String get id => 'groups';

  @override
  String get section => 'groups';

  @override
  bool available(BuildContext context, WalkthroughAnswers answers) =>
      _groupsPagesShown(context, answers);

  @override
  Widget build(BuildContext context, WalkthroughHost host) =>
      _GroupsPage(host: host, screenRoute: screenRoute);
}

class _GroupsPage extends StatefulWidget {
  const _GroupsPage({required this.host, this.screenRoute});
  final WalkthroughHost host;
  final Route<bool> Function(String playlistId)? screenRoute;

  @override
  State<_GroupsPage> createState() => _GroupsPageState();
}

class _GroupsPageState extends State<_GroupsPage> {
  bool _open = false;

  @override
  void initState() {
    super.initState();
    if (widget.host.answers[_groupsOpened] != true) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _openScreen();
      });
    }
  }

  String _coach() {
    final remote = (context.read<AppPreferences?>()?.isTelevision ?? false) ||
        isDesktopTarget;
    return remote
        ? withWalkthroughLanHint(tr(
            'Want to use your phone? Go all the way right on the top bar and pick Use your phone. Done when you are finished.'))
        : tr('Untick the groups you never watch, then Done.');
  }

  Future<void> _openScreen() async {
    final id = walkthroughGroupsPlaylist(context, widget.host.answers);
    if (_open || id == null) return;
    _open = true;
    widget.host.answers[_groupsOpened] = true;
    await widget.host.openScreen<bool>(
        widget.screenRoute?.call(id) ??
            MaterialPageRoute<bool>(
                builder: (_) => GroupManagementScreen(playlistId: id)),
        coach: _coach());
    _open = false;
    if (mounted) widget.host.next();
  }

  @override
  Widget build(BuildContext context) {
    final host = widget.host;
    return WalkthroughCard(
      picture: Icon(Icons.checklist,
          size: 64, color: Theme.of(context).colorScheme.primary),
      title: tr('Group Management'),
      body: tr(
          'Hide the groups you never watch. Later: Settings > Playlist Manager > your playlist > Group Management.'),
      actions: [
        WalkthroughAction(tr('Next'), host.next, primary: true),
        WalkthroughAction(tr('Open Group Management'), _openScreen),
        WalkthroughAction(tr('Back'), host.back),
      ],
    );
  }
}
