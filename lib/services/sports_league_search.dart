// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import '../models/sports.dart';
import '../utils/title_search.dart';

/// The [leagues] a typed [query] finds, best first: by name, then by the
/// short label on the chips ("EPL"), by another name guides use, and last by
/// sport ([sportNames]: "hockey" lists every hockey league). Accents, case
/// and word order don't matter ([TitleSearch]); equals keep their order.
List<SportsLeague> searchSportsLeagues(
    String query, Iterable<SportsLeague> leagues,
    {Iterable<String> Function(SportsLeague league)? sportNames}) {
  final search = TitleSearch(query);
  if (search.isEmpty) return const [];

  int? rank(SportsLeague l) {
    if (search.rank(l.name) case final r?) return r;
    if (search.rank(l.shortName) case final r? when r < 2) return 4 + r;
    if (l.seriesPhrases.any(search.matches)) return 6;
    // The start of a word only: "ball" isn't every ball game.
    if (sportNames?.call(l).any((s) => (search.rank(s) ?? 9) < 2) ?? false) {
      return 7;
    }
    return null;
  }

  final hits = [
    for (final (i, l) in leagues.indexed)
      if (rank(l) case final r?) (r, i, l),
  ]..sort((a, b) => a.$1 != b.$1 ? a.$1 - b.$1 : a.$2 - b.$2);
  return [for (final (_, _, l) in hits) l];
}
