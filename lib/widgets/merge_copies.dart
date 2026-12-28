// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../l10n/l10n.dart';
import '../models/channel.dart';
import '../services/playlist_manager.dart';
import '../utils/channel_name_matching.dart';
import 'glass_menu.dart';
import 'group_multi_pick.dart';
import 'live_source_drawer.dart';
import 'tv_dialog_option.dart';

/// Playlist · group · quality under a channel's name: what tells copies
/// apart. The quality is what it really played at once measured, else what
/// its name claims.
String _detail(PlaylistManager playlist, Channel c) => [
      playlist.playlistNameFor(c.playlistId).trim(),
      playlist.liveGroupOf(c),
      playlist.measuredOf(c.ownStream)?.label ?? liveSourceQuality(c),
    ].whereType<String>().where((s) => s.isNotEmpty).join(' · ');

/// Hold OK on a live channel > **Merge copies…** (owner, 2026-12-27: "all
/// copies end up in one channel with the copies available in the right
/// source drawer"): the copies the app found, ticked; the viewer unticks the
/// wrong ones, adds what it missed, and confirms. [channel] stays in the
/// list, the ticked ones become its sources. Returns the message to show,
/// null = cancelled.
Future<String?> showMergeCopies(BuildContext context, Channel channel) async {
  final playlist = context.read<PlaylistManager>();
  await playlist.ensureLiveChannelsLoaded();
  if (!context.mounted) return null;
  final found = playlist.mergeCandidatesFor(channel);
  final channels = [for (final f in found) f.channel];
  final picked = await showGroupMultiPick(
    context,
    title: tr('Copies of {channel}', {'channel': channel.name}),
    hint: tr('OK: tick · Right: merge them · Back: cancel'),
    action: (n) => tr('Merge {count} into this channel', {'count': n}),
    entries: [
      for (final f in found)
        GroupPickEntry(
            title: f.channel.sourceName,
            detail: _detail(playlist, f.channel),
            checked: f.ticked),
    ],
    addLabel: tr('Add another channel…'),
    onAdd: () async {
      final added = await showLiveSourceSearch(context,
          title: tr('Copies of {channel}', {'channel': channel.name}),
          channels: [
            for (final c in playlist.visibleChannels(category: 'tv'))
              if (c.id != channel.id &&
                  playlist.canMergeCopies(c) &&
                  !channels.any((known) => known.id == c.id))
                c
          ],
          suggest: channelCopyProbe(channelCopyKey(channel.name)),
          describe: (c) => _detail(playlist, c));
      if (added == null) return null;
      channels.add(added);
      return GroupPickEntry(
          title: added.sourceName, detail: _detail(playlist, added));
    },
  );
  if (picked == null) return null;
  final count = await playlist
      .mergeCopies(channel, [for (final i in picked) channels[i]]);
  return _mergedText(channel, count);
}

String _mergedText(Channel channel, int count) => tr(
    '{count} merged into {channel}. Pick the main one in Sources while you watch it.',
    {'count': count, 'channel': channel.name});

/// Select… > hold OK > **Merge into one channel…**: which of the ticked
/// [channels] stays in the list (its name, place, number and guide), then
/// the others are merged into it. Returns the message, null = cancelled.
Future<String?> mergeTickedChannels(
    BuildContext context, List<Channel> channels) async {
  final playlist = context.read<PlaylistManager>();
  final into = await showGlassMenu<Channel>(
    context: context,
    builder: (context) => GlassMenuDialog(
      maxWidth: 420,
      title: Text(tr('Which one stays in the list?')),
      children: [
        for (final (i, c) in channels.indexed)
          TvDialogOption(
            autofocus: i == 0,
            onPressed: () => Navigator.of(context).pop(c),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(c.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                Text(_detail(playlist, c),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style:
                        const TextStyle(fontSize: 12, color: Colors.white60)),
              ],
            ),
          ),
        TvDialogOption(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(tr('Cancel')),
        ),
      ],
    ),
  );
  if (into == null) return null;
  // What was merged into it before stays, and the copy that plays for it.
  final before = {
    ...playlist.mergedIdsOf(into),
    if (playlist.mainIdOf(into) case final main?) main,
  };
  final count = await playlist.mergeCopies(into, [
    for (final c in playlist.mergeCandidatesFor(into))
      if (before.contains(c.channel.id)) c.channel,
    for (final c in channels)
      if (c.id != into.id) c,
  ]);
  return _mergedText(into, count);
}
