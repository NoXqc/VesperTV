// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import '../models/channel.dart';
import '../models/epg_program.dart';
import '../services/channel_name_events.dart';
import '../services/epg_service.dart';
import 'channel_names.dart';
import 'title_search.dart';

/// Which result set Live TV Search is showing under the live preview.
enum LiveSearchMode { channels, programmes }

/// Ranks Live TV channels and maps EPG programme matches to the viewer's
/// visible channels for in-guide Live TV Search.
///
/// Folded channel titles live in a per-instance [ChannelNames] so large
/// playlists (tens of thousands of channels) fold once per session without
/// leaking memory after the screen is disposed.
class LiveSearchMatcher {
  static const int defaultLimit = 150;

  final _names = ChannelNames();

  /// Folds the names before the first search ([ChannelNames.prepare]).
  Future<void> prepare(List<Channel> searchable) => _names.prepare(searchable);

  /// Channels matching [query], best match first, event slots last unless
  /// [query] names an event slot (same order as Global Search).
  List<Channel> rankChannels(
    List<Channel> searchable,
    String query, {
    int limit = defaultLimit,
  }) {
    final search = TitleSearch(query.trim());
    if (search.isEmpty) return const [];
    return _names.rankNow(searchable, search,
        slotsLast: !queryNamesEventSlot(query), limit: limit);
  }

  /// [rankChannels] in slices, for a list longer than [ChannelNames.atOnce];
  /// null once [stale].
  Future<List<Channel>?> rankLater(
    List<Channel> searchable,
    String query, {
    int limit = defaultLimit,
    required bool Function() stale,
  }) async {
    final search = TitleSearch(query.trim());
    if (search.isEmpty) return const [];
    return _names.rank(searchable, search,
        slotsLast: !queryNamesEventSlot(query), limit: limit, stale: stale);
  }

  /// Pairs EPG programme hits with the first searchable channel carrying each
  /// guide channel, preserving [found]'s order (soonest first) and respecting
  /// hidden / PIN-locked / profile visibility rules. In slices; null once
  /// [stale].
  static Future<List<(EpgProgram, Channel)>?> matchProgrammes(
    List<EpgProgram> found,
    List<Channel> searchable, {
    int limit = defaultLimit,
    bool Function()? stale,
  }) async {
    if (found.isEmpty || searchable.isEmpty) return const [];
    final wanted = {for (final p in found) normalizeEpgId(p.channelId)};
    final byEpg = <String, Channel>{};
    final breather = Breather();
    for (final c in searchable) {
      final id = normalizeEpgId(c.epgId);
      if (wanted.contains(id)) {
        byEpg.putIfAbsent(id, () => c);
        if (byEpg.length == wanted.length) break;
      }
      if (breather.due) {
        await breather.rest();
        if (stale?.call() ?? false) return null;
      }
    }
    final out = <(EpgProgram, Channel)>[];
    for (final p in found) {
      final ch = byEpg[normalizeEpgId(p.channelId)];
      if (ch == null) continue;
      out.add((p, ch));
      if (out.length >= limit) break;
    }
    return out;
  }
}
