// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import '../services/channel_name_events.dart' show isFillerProgrammeTitle;
import '../services/programme_art.dart';
import 'title_search.dart';

/// What to type in Search to find a guide programme's film or show.
/// [shorter]: the title without what may be an episode's name ("The Rookie:
/// Burn Rate" -> "The Rookie"), for when [query] finds no film or show; a
/// film keeps its colon that way ("Mission: Impossible - Fallout").
typedef ProgrammeSearch = ({String query, String? shorter});

final _season = RegExp(
    r'\s*[\-–,]?\s*\b(?:s(?:eason|aison)?\s*\d{1,3}\s*[,.\-]?\s*'
    r'(?:e(?:p(?:isode)?)?\.?\s*\d{1,4})|season\s*\d{1,3}|episode\s*\d{1,4}|'
    r'ep\.?\s*\d{1,4})\b',
    caseSensitive: false);
final _brackets = RegExp(r'\([^)]*\)|\[[^\]]*\]');

/// Small raised letters: the guide's own tags (`ᴺᵉʷ`, `ᴸᶦᵛᵉ`).
final _raised = RegExp(r'[ʰ-˿ᴬ-ᶿ⁰-ⁿ]{2,}');
final _kind = RegExp(
    r'^\s*(?:(?:feature |tv )?(?:movie|film)|t[eé]l[eé]film|cin[eé](?:ma)?|'
    r'pel[ií]cula|spielfilm|filme?|ταινία|фільм|s[eé]rie|serie)\s*[:|]\s+',
    caseSensitive: false);

/// [title]'s search, or null when it names nothing (an empty title, "No
/// information", "To be announced").
ProgrammeSearch? programmeSearch(String title) {
  if (isFillerProgrammeTitle(title)) return null;
  var t = title.replaceAll(_raised, ' ').trim();
  // "New:", "Live -", "(New)"; null for "News", "Movie" and games, which
  // are still worth a look in the guide.
  t = ProgrammeArt.lookupTitle(t) ?? t;
  t = _tidy(t.replaceFirst(_kind, ''));
  final whole = _tidy(t.replaceAll(_brackets, ' ').replaceFirst(_season, ' '));
  final query = whole.isEmpty ? t : whole;
  if (TitleSearch(query).isEmpty) return null;
  // The dash first: "Mission: Impossible - Fallout" is no "Mission".
  final cut = RegExp(r'\s[\-–—]\s').firstMatch(query) ??
      RegExp(r'[:|]\s').firstMatch(query);
  final shorter = cut == null ? null : _tidy(query.substring(0, cut.start));
  return (
    query: query,
    shorter: shorter == null ||
            TitleSearch.fold(shorter).length < 3 ||
            TitleSearch.fold(shorter) == TitleSearch.fold(query)
        ? null
        : shorter,
  );
}

String _tidy(String t) => t
    .replaceAll(RegExp(r'\s+'), ' ')
    .replaceAll(RegExp(r'^[\s:,\-–—|]+|[\s:,\-–—|]+$'), '');
