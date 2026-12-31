// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/archive_models.dart';
import '../models/channel.dart';
import 'archive_playback_sources.dart';
import 'archive_service.dart';

/// One row of Media Hub > Live TV: a TV add-on catalog, or one genre of it.
class LiveTvRow {
  const LiveTvRow(this.source, this.title, this.metas);
  final ArchiveSource source;
  final String title;
  final List<ArchiveMeta> metas;
}

/// [catalog]'s channels as rows: one per genre the manifest offers (in its
/// order; a channel can sit in several), then all of them. A catalog
/// without genre options (or with one row's worth) stays a single row.
List<LiveTvRow> liveTvRowsFor(
    ArchiveSource source, ArchiveCatalog catalog, List<ArchiveMeta> metas) {
  if (metas.isEmpty) return const [];
  final all = LiveTvRow(source, catalog.name, metas);
  if (catalog.genres.isEmpty || metas.length <= 30) return [all];
  return [
    for (final genre in catalog.genres)
      if (metas.where((m) => m.genres.contains(genre)).toList() case final list
          when list.isNotEmpty)
        LiveTvRow(source, '${catalog.name} · $genre', list),
    all,
  ];
}

/// A [LiveTvRow] as a group of live channels, for a channel picker.
class HubLiveGroup {
  HubLiveGroup(this._hub, LiveTvRow row)
      : _row = row,
        key = keyOf(row.source, row.title);

  final ArchiveService _hub;
  final LiveTvRow _row;

  /// Stays the same when the add-on's list is read again.
  final String key;
  String get title => _row.title;

  /// The add-on it comes from.
  String get source => _row.source.name.trim();

  /// Made when the group opens: an add-on can list thousands.
  late final List<Channel> channels = [
    for (final m in _row.metas)
      _hub.liveChannelFor(_row.source, m, group: _row.title),
  ];

  static const prefix = 'hub::';
  static String keyOf(ArchiveSource source, String title) =>
      '$prefix${source.key}::$title';
}

/// The live channels of the viewer's own TV add-ons (Media Hub > Live TV) for
/// Multiview, beside the playlists' channels (Andrew12345, Discord
/// 2026-12-27: "select live TV channels from an addon alongside IPTV channels
/// from m3u and do multi view").
///
/// Such a channel has no address of its own: the add-on is asked for its
/// streams when it opens ([open]), and again on a reload (links run out).
class HubLiveChannels {
  HubLiveChannels._();

  static final HubLiveChannels instance = HubLiveChannels._();

  /// An add-on's lists are read again after this long.
  static const _keep = Duration(minutes: 10);
  static const _listTimeout = Duration(seconds: 25);
  static const _streamTimeout = Duration(seconds: 20);

  ({String key, DateTime at, List<LiveTvRow> rows})? _kept;
  (String, Future<List<LiveTvRow>>)? _loading;

  /// The stream each channel plays, by channel id: marked in its Stream
  /// sources, and taken again (with a new link) on a reload.
  final Map<String, ArchiveStreamOption> _picked = {};

  static String _keyOf(ArchiveService hub) => [
        identityHashCode(hub),
        for (final s in hub.liveTvSources) s.manifestUrl,
      ].join('|');

  /// Every row of the viewer's TV add-ons, in the Media Hub's order; an
  /// add-on that doesn't answer has none.
  Future<List<LiveTvRow>> rows(ArchiveService hub, {bool again = false}) {
    final key = _keyOf(hub);
    final kept = _kept;
    if (!again &&
        kept != null &&
        kept.key == key &&
        DateTime.now().difference(kept.at) < _keep) {
      return Future.value(kept.rows);
    }
    if (_loading case (final k, final running) when k == key) return running;
    final load = _load(hub).then((rows) {
      if (_loading?.$1 == key) _loading = null;
      // Nothing came back: asked again the next time, not in 10 minutes.
      if (rows.isNotEmpty) _kept = (key: key, at: DateTime.now(), rows: rows);
      return rows;
    });
    _loading = (key, load);
    return load;
  }

  Future<List<LiveTvRow>> _load(ArchiveService hub) async {
    final jobs = [
      for (final s in hub.liveTvSources)
        for (final c in s.catalogs)
          if (!c.searchOnly)
            hub
                .liveCatalog(s, c)
                .timeout(_listTimeout)
                .then((metas) => liveTvRowsFor(s, c, metas))
                .catchError((Object e) {
              debugPrint('HubLive: catalog failed ${e.runtimeType}');
              return const <LiveTvRow>[];
            }),
    ];
    return [for (final r in await Future.wait(jobs)) ...r];
  }

  /// [rows] as channel groups.
  Future<List<HubLiveGroup>> groups(ArchiveService hub,
          {bool again = false}) async =>
      _groups(hub, await rows(hub, again: again));

  /// The groups read a moment ago; null = [groups] has to ask.
  List<HubLiveGroup>? cachedGroups(ArchiveService hub) {
    final kept = _kept;
    if (kept == null ||
        kept.key != _keyOf(hub) ||
        DateTime.now().difference(kept.at) >= _keep) {
      return null;
    }
    return _groups(hub, kept.rows);
  }

  static List<HubLiveGroup> _groups(ArchiveService hub, List<LiveTvRow> rows) =>
      [for (final r in rows) HubLiveGroup(hub, r)];

  /// Every channel once (one can sit in several groups).
  static List<Channel> channelsOf(Iterable<HubLiveGroup> groups) {
    final seen = <String>{};
    return [
      for (final g in groups)
        for (final c in g.channels)
          if (seen.add(c.id)) c
    ];
  }

  /// [channel] is an add-on's and has no address yet: [open] it first.
  static bool needsLink(Channel channel) =>
      channel.url.isEmpty && Channel.isHubLiveId(channel.rawId);

  /// [channel] with a stream to play: the one picked before when the add-on
  /// still has it, else its first. Null when it has none, or doesn't answer.
  /// [again]: a reload, so never the links it gave a moment ago.
  Future<Channel?> open(ArchiveService hub, Channel channel,
      {bool again = false}) async {
    try {
      final options = await hub
          .liveStreams(channel.id, fresh: again)
          .timeout(_streamTimeout);
      if (options.isEmpty) return null;
      final before = archiveCurrentStreamIndex(options, _picked[channel.id]);
      final option = options[before < 0 ? 0 : before];
      final opened = await ArchiveService.withLiveStream(channel, option);
      if (opened.url.isEmpty) return null;
      _picked[channel.id] = option;
      return opened;
    } catch (e) {
      debugPrint('HubLive: open failed ${e.runtimeType}');
      return null;
    }
  }

  /// [channel]'s streams for the source drawer (Stream sources).
  ArchivePlaybackSources sourcesOf(ArchiveService hub, Channel channel) =>
      ArchivePlaybackSources(
        load: hub.liveStreams,
        current: (id) => _picked[id],
        select: (id, option) => ArchiveService.withLiveStream(channel, option),
        remember: (id, option) async => _picked[id] = option,
      );

  @visibleForTesting
  void debugReset() {
    _kept = null;
    _loading = null;
    _picked.clear();
  }
}
