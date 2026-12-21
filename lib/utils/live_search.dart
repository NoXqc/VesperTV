// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import '../models/channel.dart';
import '../models/epg_program.dart';
import '../services/channel_name_events.dart';
import '../services/epg_service.dart';
import 'title_search.dart';

/// Which result set Live TV Search is showing under the live preview.
enum LiveSearchMode { channels, programmes }

/// Ranks Live TV channels and maps EPG programme matches to the viewer's
/// visible channels for in-guide Live TV Search.
///
/// Folded channel titles live in a per-instance [Expando] so large playlists
/// (tens of thousands of channels) fold once per session without leaking
/// memory after the screen is disposed.
class LiveSearchMatcher {
  static const int defaultLimit = 150;

  final _folded = Expando<(String, FoldedTitle, bool)>('live search names');

  (String, FoldedTitle, bool) _named(Channel c) {
    final name = c.name;
    final hit = _folded[c];
    if (hit != null && identical(hit.$1, name)) return hit;
    final entry =
        (name, TitleSearch.prepare(name), c.isLive && isEventSlotName(name));
    _folded[c] = entry;
    return entry;
  }

  /// Channels matching [query], best match first, event slots last unless
  /// [query] names an event slot (same order as Global Search).
  List<Channel> rankChannels(
    List<Channel> searchable,
    String query, {
    int limit = defaultLimit,
  }) {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];
    final search = TitleSearch(trimmed);
    if (search.isEmpty) return const [];
    final slotsLast = !queryNamesEventSlot(trimmed);
    final ranked = <(int, int, int, Channel)>[];
    for (var i = 0; i < searchable.length; i++) {
      final c = searchable[i];
      final (_, folded, slot) = _named(c);
      final rank = search.rankFolded(folded);
      if (rank != null) {
        ranked.add((slotsLast && slot ? 1 : 0, rank, i, c));
      }
    }
    ranked.sort((a, b) => a.$1 != b.$1
        ? a.$1 - b.$1
        : a.$2 != b.$2
            ? a.$2 - b.$2
            : a.$3 - b.$3);
    if (ranked.length <= limit) return [for (final r in ranked) r.$4];
    return [for (var i = 0; i < limit; i++) ranked[i].$4];
  }

  /// Pairs EPG programme hits with the first searchable channel carrying each
  /// guide channel, preserving [found]'s order (soonest first) and respecting
  /// hidden / PIN-locked / profile visibility rules.
  List<(EpgProgram, Channel)> matchProgrammes(
    List<EpgProgram> found,
    List<Channel> searchable, {
    int limit = defaultLimit,
  }) {
    if (found.isEmpty || searchable.isEmpty) return const [];
    final byEpg = <String, Channel>{};
    for (final c in searchable) {
      byEpg.putIfAbsent(normalizeEpgId(c.epgId), () => c);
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
