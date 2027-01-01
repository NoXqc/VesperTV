// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

/// Which titles of the viewer's playlists are the well-known films and shows
/// of a public list ([OnDemandLists]). Whole lists against a whole catalog
/// (277k movies on some playlists), so it goes in two steps, both off the UI
/// isolate: [roughMatches] reads every title's folded name as plain text and
/// keeps the few that could be one of them, [exactMatches] decides on those
/// by TMDB id, else by title and year.
library;

import '../utils/adult_groups.dart';
import '../utils/group_regions.dart';
import '../utils/title_search.dart';
import 'search_title_groups.dart';

/// A film or show of a public list, as the matching needs it.
typedef WantedTitle = ({
  String title,
  String? original,
  int? year,
  String? tmdb,
});

/// A catalog title that could be one of them.
typedef CatalogTitle = ({
  String id,
  String playlistId,
  String group,
  String name,
  String? tmdb,
  int? year,
});

/// A playlist's copy of a title: enough to know whether the viewer in use
/// may see it without reading the database.
class OnDemandCopy {
  const OnDemandCopy(this.id, this.playlistId, this.group);
  final String id, playlistId, group;

  List<String> toJson() => [id, playlistId, group];
  static OnDemandCopy? fromJson(Object? j) => j is List && j.length == 3
      ? OnDemandCopy('${j[0]}', '${j[1]}', '${j[2]}')
      : null;
}

/// The folded names a title of the list can have, and its TMDB ids.
class WantedNames {
  WantedNames(Iterable<WantedTitle> titles) {
    for (final t in titles) {
      for (final name in {t.title, t.original ?? ''}) {
        final key = TitleSearch.key(name);
        if (key.isEmpty) continue;
        keys.add(key);
        if (key.length >= 3) tails.add(key.substring(key.length - 3));
      }
      if (t.tmdb case final id? when id.isNotEmpty) tmdb.add(id);
    }
  }

  final Set<String> keys = {};
  final Set<String> tails = {};
  final Set<String> tmdb = {};
}

/// Letters a provider writes in front of a title, folded: "4K-EN-HDR - ".
const _maxPrefix = 14;

/// In front of a title this short ("It", "Up", "Nope") only a language or a
/// quality fits, not the rest of another title ("Legit", "Backup").
const _shortKey = 5, _maxShortPrefix = 7;

/// Where a year starts, also inside another number: "film202020" is Film 20
/// of 2020.
final _year = RegExp(r'(?=(?:19|20)\d{2})');
const _endTags = [
  'multisub', 'multi', 'vostfr', 'subs', 'sub', 'dub', 'hevc', 'hdr', //
  'uhd', 'fhd', '4k', '8k', 'hd', 'cam', 'imax', 'extended',
];

String _withoutTags(String s) {
  for (var again = true; again;) {
    again = false;
    for (final tag in _endTags) {
      if (s.length > tag.length + 2 && s.endsWith(tag)) {
        s = s.substring(0, s.length - tag.length);
        again = true;
      }
    }
  }
  return s;
}

/// Whether the folded catalog name [name] ("enduneparttwo2024") ends on one
/// of the wanted titles, once its year and what follows are cut off.
bool mayBeWanted(String name, WantedNames wanted) {
  bool ends(String body) {
    final n = body.length;
    if (n == 0) return false;
    if (n >= 3 && wanted.tails.contains(body.substring(n - 3))) {
      for (var from = 0; from <= _maxPrefix && n - from >= 3; from++) {
        if (n - from <= _shortKey && from > _maxShortPrefix) break;
        if (wanted.keys.contains(body.substring(from))) return true;
      }
    }
    for (var length = 1; length <= 2 && length <= n; length++) {
      if (n - length > _maxShortPrefix) continue;
      if (wanted.keys.contains(body.substring(n - length))) return true;
    }
    return false;
  }

  if (ends(_withoutTags(name))) return true;
  for (final m in _year.allMatches(name)) {
    if (m.start > 0 && ends(_withoutTags(name.substring(0, m.start)))) {
      return true;
    }
  }
  return false;
}

/// The row ids of [lines] ("<rowid> <tmdb id> <folded name>", one per line:
/// `CatalogDatabase.titleLines`) that could be a wanted title.
List<int> roughMatches((String lines, WantedNames wanted) work) {
  final (lines, wanted) = work;
  final out = <int>[];
  var at = 0;
  while (at < lines.length) {
    var end = lines.indexOf('\n', at);
    if (end < 0) end = lines.length;
    final first = lines.indexOf(' ', at);
    final second = first < 0 ? -1 : lines.indexOf(' ', first + 1);
    if (second > 0 && second < end) {
      final hit = (second > first + 1 &&
              wanted.tmdb.contains(lines.substring(first + 1, second))) ||
          mayBeWanted(lines.substring(second + 1, end), wanted);
      if (hit) {
        if (int.tryParse(lines.substring(at, first)) case final id?) {
          out.add(id);
        }
      }
    }
    at = end + 1;
  }
  return out;
}

/// Rank from which a copy only shares the title's name (no year, no id).
const _unsure = 1000;

/// Copies kept per title and playlist.
const maxCopies = 6;

/// For each wanted title (same order) the catalog's copies of it, the one to
/// open first: certain ones before a copy without a year, the viewer's
/// language ([language], `L10n.code`) before others, then a plain copy before
/// a 4K one. A plain copy plays on every device; the title's page lists the
/// other versions.
List<List<OnDemandCopy>> exactMatches(
    (List<WantedTitle> wanted, List<CatalogTitle> rows, String language) work) {
  final (wanted, rows, language) = work;
  final byKey = <String, List<int>>{};
  final byTmdb = <String, List<int>>{};
  for (final (i, t) in wanted.indexed) {
    for (final key in {
      TitleSearch.key(t.title),
      TitleSearch.key(t.original ?? ''),
    }) {
      if (key.isNotEmpty) (byKey[key] ??= []).add(i);
    }
    if (t.tmdb case final id? when id.isNotEmpty) (byTmdb[id] ??= []).add(i);
  }
  final found =
      List.generate(wanted.length, (_) => <(int, int, OnDemandCopy)>[]);
  // Wanted titles another film of the catalog shares its name with ("War"
  // 1983 and 2026): a copy without a year could be either.
  final shared = <int>{};
  for (final (place, row) in rows.indexed) {
    if (isAdultGroupName(row.group)) continue;
    final tmdb = row.tmdb?.trim() ?? '';
    final known = tmdb.isNotEmpty && tmdb != '0';
    var hits = known ? byTmdb[tmdb] ?? const <int>[] : const <int>[];
    var sure = true;
    if (hits.isEmpty) {
      var (:key, :year) = _titleOf(row.name, row.year);
      if (!byKey.containsKey(key)) {
        // A tag the app doesn't know ("4KDV-EN - "): the name after it.
        final after = _anyLead.firstMatch(row.name)?.end;
        if (after == null) continue;
        (:key, :year) = _titleOf(row.name.substring(after), row.year);
      }
      sure = year != null;
      hits = [
        for (final i in byKey[key] ?? const <int>[])
          if ((known && (wanted[i].tmdb ?? '').isNotEmpty) ||
              (year != null &&
                  wanted[i].year != null &&
                  (wanted[i].year! - year).abs() > 1))
            ...() {
              shared.add(i);
              return const <int>[];
            }()
          else
            i
      ];
    }
    if (hits.isEmpty) continue;
    final rank = (sure ? 0 : _unsure) + copyRank(row.name, row.group, language);
    final copy = OnDemandCopy(row.id, row.playlistId, row.group);
    for (final i in hits) {
      found[i].add((rank, place, copy));
    }
  }
  return [
    for (final (i, copies) in found.indexed)
      () {
        if (shared.contains(i)) copies.removeWhere((c) => c.$1 >= _unsure);
        copies.sort((a, b) => a.$1 != b.$1 ? a.$1 - b.$1 : a.$2 - b.$2);
        final per = <String, int>{};
        return [
          for (final (_, _, copy) in copies)
            if ((per[copy.playlistId] = (per[copy.playlistId] ?? 0) + 1) <=
                maxCopies)
              copy
        ];
      }(),
  ];
}

({String key, int? year}) _titleOf(String name, int? known) {
  final parts = searchTitleParts(name);
  final year = parts.year ?? known;
  var title = parts.title;
  // A bare year at the end is one only when the catalog says so ("The
  // Odyssey 2026"); "Blade Runner 2049" keeps its number.
  if (year != null && title.endsWith(' $year')) {
    title = title.substring(0, title.length - 5);
  }
  return (key: TitleSearch.key(title), year: year);
}

final _anyLead = RegExp(r'^[\s|\[(]*[A-Z0-9+]{2,6}(?:[-_+ ][A-Z0-9+]{2,6})*'
    r'\s*[\])|]*\s*[-–•|:]\s+');

/// Newest: [files] (the last added first), each film or show once, from
/// [since] on; older ones only when there are few. Copies in other qualities
/// or languages come in together: the card is the one to open first (a
/// Spanish 4K copy stood for an English film; owner, 2026-12-27).
List<T> newestOncePerTitle<T>(
    List<({T item, String name, String group, int? year})> files,
    {required String language,
    required int since,
    required int limit}) {
  // Title -> its place, and how well the copy there fits.
  final seen = <String, (List<T>, int, int)>{};
  final recent = <T>[], older = <T>[];
  for (final (:item, :name, :group, :year) in files) {
    final of = searchTitleYear(name) ?? year;
    final key = '${searchTitleKey(name)}|$of';
    final rank = copyRank(name, group, language);
    if (seen[key] case (final list, final at, final best)?) {
      if (rank < best) {
        list[at] = item;
        seen[key] = (list, at, rank);
      }
      continue;
    }
    final list = of == null || of >= since ? recent : older;
    seen[key] = (list, list.length, rank);
    list.add(item);
  }
  return (recent.length >= 12 ? recent : [...recent, ...older])
      .take(limit)
      .toList();
}

/// The copy to open first has the lowest: the language, then the quality.
int copyRank(String name, String group, String language) =>
    languageRank(name, group, language) * 100 + _qualityRank(name, group);

/// 0 = a plain copy, 1 = 4K, 2 = HDR or Dolby Vision, 3 = filmed in a
/// cinema.
int _qualityRank(String name, String group) {
  if (_filmed.hasMatch(name)) return 3;
  return switch (titleQualityOf('$name $group')) {
    TitleQuality.dv || TitleQuality.hdr || TitleQuality.uhdHdr => 2,
    TitleQuality.uhd => 1,
    _ => 0,
  };
}

final _filmed = RegExp(r'\b(?:HD-?CAM|CAM|HDTS|TELESYNC)\b');

const _languages = {
  'en': {'EN', 'ENG', 'US', 'UK', 'CA', 'AU', 'IE', 'NZ'},
  'fr': {'FR', 'QC', 'VF', 'VFF', 'VFQ', 'BE', 'CH'},
  'es': {'ES', 'LATAM', 'MX', 'CO', 'CL', 'PE'},
  'it': {'IT'},
  'el': {'GR', 'EL'},
  'de': {'DE', 'AT', 'CH'},
  'pl': {'PL'},
  'uk': {'UA'},
  'pt': {'PT', 'BR'},
};

/// How well a copy fits [language] by the tag its name, else its category,
/// starts with: 0 that language, 1 no tag (the playlist's own language), 2
/// English, 3 another one.
int languageRank(String name, String group, String language) {
  final tag = _tagOf(name) ?? _tagOf(group);
  if (tag == null) return 1;
  if (_languages[language]?.contains(tag) ?? false) return 0;
  return _languages['en']!.contains(tag) ? 2 : 3;
}

String? _tagOf(String text) {
  final key = GroupRegions.keyOf(text);
  if (key != null && key.country) return key.key;
  // "4K-EN - Title", "4K-FR-HDR - Title": keyOf stops at the first word.
  final lead = _lead.firstMatch(text)?.group(1);
  if (lead == null) return null;
  for (final word in lead.split(RegExp(r'[-_+ ]'))) {
    if (GroupRegions.countryTagWords.contains(word)) {
      return GroupRegions.keyOf('$word: x')?.key ?? word;
    }
  }
  return null;
}

final _lead = RegExp(r'^[\s|\[(]*([A-Z0-9]{2,6}(?:[-_+ ][A-Z0-9]{2,6})+)\s*'
    r'(?:[|\])]|\s[-–•])');
