// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'news_match.dart';
import 'news_story.dart';

/// One event as the viewer's outlets tell it: a card of the Full picture
/// layout ("2 sources", "Also at CBS News").
class NewsGroup {
  const NewsGroup(this.lead, [this.others = const []]);

  /// The story the card shows: the newest one with a picture.
  final NewsStory lead;

  /// The same event at other outlets, one each, newest first.
  final List<NewsStory> others;

  int get sources => others.length + 1;

  List<NewsStory> get stories => [lead, ...others];

  /// The picture behind the page: the lead's, else another outlet's.
  String? get imageUrl {
    for (final s in stories) {
      if (s.imageUrl != null) return s.imageUrl;
    }
    return null;
  }
}

/// [stories] (newest first) with one card per event. First what
/// [pinned] holds (Breaking news), then the events of the last day that
/// several outlets carry (most outlets first), then the rest, newest first.
///
/// A second story of the same outlet keeps its own card. Google News
/// repeats the outlets' own stories: it never counts as another source.
/// Looked up through the words of each event's first story, so 150
/// headlines are never compared pair by pair.
List<NewsGroup> groupStories(List<NewsStory> stories,
    {required DateTime now,
    Set<String> pinned = const {},
    int from = 150,
    int max = 40}) {
  const day = Duration(hours: 24);
  final seeds = <(Set<String>, DateTime?)>[];
  final members = <List<NewsStory>>[];
  final byWord = <String, List<int>>{};
  for (final story in stories.take(from)) {
    final words = significantWords(story.title);
    final shared = <int, int>{};
    for (final w in words) {
      for (final g in byWord[w] ?? const <int>[]) {
        shared[g] = (shared[g] ?? 0) + 1;
      }
    }
    int? home;
    var best = 0;
    for (final MapEntry(key: g, value: n) in shared.entries) {
      if (n <= best) continue;
      final (seed, at) = seeds[g];
      if (members[g].any((m) => m.outletId == story.outletId)) continue;
      final own = story.published;
      if (at == null || own == null || at.difference(own).abs() > day) {
        continue;
      }
      if (!sameStory(seed, words)) continue;
      home = g;
      best = n;
    }
    if (home != null) {
      members[home].add(story);
      continue;
    }
    for (final w in words) {
      (byWord[w] ??= []).add(seeds.length);
    }
    seeds.add((words, story.published));
    members.add([story]);
  }

  final out = [for (final m in members) _card(m)];
  int rank(NewsGroup g) {
    if (g.stories.any((s) => pinned.contains(s.key))) return 0;
    final at = g.lead.published;
    return g.sources > 1 && at != null && now.difference(at) <= day ? 1 : 2;
  }

  final ranked = [for (final (i, g) in out.indexed) (i, rank(g), g)]
    ..sort((a, b) {
      if (a.$2 != b.$2) return a.$2 - b.$2;
      if (a.$2 == 1 && a.$3.sources != b.$3.sources) {
        return b.$3.sources - a.$3.sources;
      }
      return a.$1 - b.$1;
    });
  return [for (final (_, _, g) in ranked.take(max)) g];
}

NewsGroup _card(List<NewsStory> members) {
  var real = [
    for (final s in members)
      if (!s.outletId.startsWith('gnews-')) s
  ];
  if (real.isEmpty) real = members.take(1).toList();
  final lead =
      real.firstWhere((s) => s.imageUrl != null, orElse: () => real.first);
  return NewsGroup(lead, [
    for (final s in real)
      if (!identical(s, lead)) s
  ]);
}
