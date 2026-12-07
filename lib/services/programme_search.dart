// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import '../models/epg_program.dart';
import '../utils/title_search.dart';

// Search's programmes (Discord suggestion "Program search": "The ability to
// search for programs when doing a search like on Tivimate"): the TV guide's
// titles are read once (each title once, not each airing), folded off the UI
// isolate, and matched in Dart like channel names (case, accents and any
// script: SQLite's LIKE only ignores the case of ASCII letters), then only
// the matching titles' airings are read (EpgService.searchProgrammes).

/// [titles] folded for [rankProgrammeTitles] (an isolate's job: a guide has
/// tens of thousands of titles).
List<(String, FoldedTitle)> prepareProgrammeTitles(List<String> titles) =>
    [for (final t in titles) (t, TitleSearch.prepare(t))];

/// The titles holding every word of [search], best first: its rank (the
/// title starts with the words, then has them together, then apart), then
/// the shorter title, then A-Z. At most [max].
List<String> rankProgrammeTitles(
    TitleSearch search, List<(String, FoldedTitle)> titles,
    {int max = 60}) {
  final hits = <(int, String)>[
    for (final (title, folded) in titles)
      if (search.rankFolded(folded) case final rank?) (rank, title)
  ]..sort((a, b) {
      if (a.$1 != b.$1) return a.$1 - b.$1;
      if (a.$2.length != b.$2.length) return a.$2.length - b.$2.length;
      return a.$2.compareTo(b.$2);
    });
  return [for (final h in hits.take(max)) h.$2];
}

/// Whether [p] is on at [now] (OK plays its channel; a later one opens the
/// guide's programme menu).
bool programmeOnNow(EpgProgram p, DateTime now) =>
    !p.start.isAfter(now) && p.stop.isAfter(now);
