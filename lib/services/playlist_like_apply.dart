// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

part of 'playlist_manager.dart';

/// Why Organize like another playlist can't run.
enum LikeProblem {
  /// A Kids profile: its groups follow the parent's allowlist.
  kids,

  /// One of the two is turned off for this profile (or it is the same one).
  off,

  /// One of the two has no channels, movies or shows here.
  empty,
}

class LikeException implements Exception {
  const LikeException(this.problem);
  final LikeProblem problem;

  @override
  String toString() => 'LikeException(${problem.name})';
}

/// What Organize like another playlist would do to [target], worked out
/// from [model] and not saved yet ([PlaylistManager.applyLike]).
class LikePreview {
  const LikePreview._({
    required this.model,
    required this.target,
    required this.viewer,
    required this.pairs,
    required this.marks,
    this.live,
    this.movies,
    this.shows,
  });

  /// Playlist ids.
  final String model;
  final String target;
  final String viewer;
  final Map<String, String> pairs;
  final (int, int) marks;

  /// Null = that tab was left out, or a playlist has nothing on it.
  final ({LikePlan clean, LikePlan keep})? live;
  final ({LikeCategoryPlan clean, LikeCategoryPlan keep})? movies;
  final ({LikeCategoryPlan clean, LikeCategoryPlan keep})? shows;

  /// Without the tabs left out.
  LikePreview only({bool live = true, bool movies = true, bool shows = true}) =>
      LikePreview._(
        model: model,
        target: target,
        viewer: viewer,
        pairs: pairs,
        marks: marks,
        live: live ? this.live : null,
        movies: movies ? this.movies : null,
        shows: shows ? this.shows : null,
      );

  bool get isEmpty => live == null && movies == null && shows == null;

  /// What the page and an AI app show of it, at most [names] per list.
  /// [page]: which [names] of the channels not found. [nameHere]: a
  /// target's channel by its rawId, to say what those might be.
  Map<String, Object?> toJson(
      {required bool hideRest,
      int names = 200,
      int page = 1,
      String Function(String id)? nameHere}) {
    final l = livePlan(hideRest);
    final from = (page - 1) * names;
    Map<String, Object?>? categories(LikeCategoryPlan? p) => p == null
        ? null
        : {
            'found': p.found,
            'of': p.wanted,
            'hides': p.hidden,
            'not_found': p.missing.take(names).toList(),
            'only_here': p.left.take(names).toList(),
          };
    return {
      if (l != null)
        'live': {
          'found': l.found,
          'of': l.wanted,
          'groups': l.groupOrder.length,
          'renames': l.names.length,
          'hides': l.hidden,
          if (l.poor) 'poor': true,
          if (l.slots > 0) 'slots': '${l.slotsFound} of ${l.slots}',
          if (l.missingSlots.isNotEmpty) 'slots_not_found': l.missingSlots,
          'not_found': [
            for (final m in l.missing.skip(from).take(names))
              {
                'id': m.id,
                'name': m.name,
                'group': m.group,
                if (nameHere != null)
                  if (l.maybe[m.id] case final ids?)
                    'maybe': {for (final id in ids) id: nameHere(id)},
              }
          ],
          if (l.missing.length > names) 'not_found_total': l.missing.length,
          if (page == 1)
            'check': [
              for (final p in l.loose.take(names)) {'like': p.a, 'here': p.b}
            ],
          'only_here': [
            // An AI app has them all from [likeGroupLists].
            for (final g
                in l.leftGroups.entries.take(nameHere == null ? names : 20))
              {'group': g.key, 'channels': g.value}
          ],
        },
      if (categories(moviePlan(hideRest)) case final m?) 'movies': m,
      if (categories(showPlan(hideRest)) case final s?) 'shows': s,
    };
  }

  LikePlan? livePlan(bool hideRest) => hideRest ? live?.clean : live?.keep;
  LikeCategoryPlan? moviePlan(bool hideRest) =>
      hideRest ? movies?.clean : movies?.keep;
  LikeCategoryPlan? showPlan(bool hideRest) =>
      hideRest ? shows?.clean : shows?.keep;
}

/// What somebody who can tell (an AI app) said about two playlists: kept, so
/// it counts again the next time one is organized like the other.
class LikeHints {
  const LikeHints(
      {this.pairs = const {},
      this.groups = const {},
      this.movies = const {},
      this.shows = const {}});

  /// The model's rawId -> the target's, and the names both had then: a line
  /// number can be another channel after an update.
  final Map<String, ({String to, String like, String here})> pairs;

  /// The model's group as the TV shows it -> the target's provider groups.
  final Map<String, List<String>> groups;

  /// The target's category -> the model's, by provider title.
  final Map<String, String> movies;
  final Map<String, String> shows;

  bool get isEmpty =>
      pairs.isEmpty && groups.isEmpty && movies.isEmpty && shows.isEmpty;

  /// With [more] on top: what it says about a channel, group or category
  /// replaces what was said before.
  LikeHints plus(LikeHints more) {
    final taken = {for (final p in more.pairs.values) p.to};
    return LikeHints(
      pairs: {
        for (final e in pairs.entries)
          if (!taken.contains(e.value.to)) e.key: e.value,
        ...more.pairs,
      },
      groups: {...groups, ...more.groups},
      movies: _over(movies, more.movies),
      shows: _over(shows, more.shows),
    );
  }

  static Map<String, String> _over(
      Map<String, String> old, Map<String, String> next) {
    final said = next.values.toSet();
    return {
      for (final e in old.entries)
        if (!said.contains(e.value)) e.key: e.value,
      ...next,
    };
  }

  Map<String, Object?> toJson() => {
        'v': 1,
        'pairs': {
          for (final e in pairs.entries)
            e.key: [e.value.to, e.value.like, e.value.here]
        },
        'groups': groups,
        'movies': movies,
        'shows': shows,
      };

  factory LikeHints.fromJson(Map<String, dynamic> json) {
    Map<String, String> flat(Object? v) => {
          for (final e in (v as Map? ?? const {}).entries)
            '${e.key}': '${e.value}'
        };
    return LikeHints(
      pairs: {
        for (final e in (json['pairs'] as Map? ?? const {}).entries)
          if (e.value case [final to, final like, final here])
            '${e.key}': (to: '$to', like: '$like', here: '$here')
      },
      groups: {
        for (final e in (json['groups'] as Map? ?? const {}).entries)
          '${e.key}': [for (final t in e.value as List) '$t']
      },
      movies: flat(json['movies']),
      shows: flat(json['shows']),
    );
  }
}

/// The last Organize like another playlist on a playlist, still possible to
/// take back on this device.
class LikeUndo {
  const LikeUndo({required this.model, required this.at});

  /// The name of the playlist it was organized like.
  final String model;
  final DateTime at;
}

/// Organize like another playlist: reads the two playlists for [planLike],
/// saves what it worked out and takes it back. All of it is the viewer's
/// own layer (names, groups, order, hides, placements); the provider's
/// lists are never touched. dev-notes/organize-like.md.
extension PlaylistManagerLike on PlaylistManager {
  /// Tests: where the undo files go.
  static Directory? debugUndoDir;

  /// The playlists [target] can be organized like: on for the viewer in
  /// use, in the tab's order.
  List<PlaylistProfile> likeModels(String target) =>
      _activeViewerRestricted || !isPlaylistEnabled(target)
          ? const []
          : [
              for (final s in _enabledSessionsSortedFor('tv'))
                if (s.profile.id != target) s.profile
            ];

  (PlaylistSession, PlaylistSession) _likeSessions(
      String model, String target) {
    if (_activeViewerRestricted) throw const LikeException(LikeProblem.kids);
    final a = _sessionFor(model), b = _sessionFor(target);
    if (a == null || b == null || a == b || !_shown(a) || !_shown(b)) {
      throw const LikeException(LikeProblem.off);
    }
    return (a, b);
  }

  static (int, int) _likeMarks(PlaylistSession a, PlaylistSession b) => (
        identityHashCode(a.allLiveChannels),
        identityHashCode(b.allLiveChannels)
      );

  /// Works out how [target] would look organized like [model]; nothing is
  /// saved. [pairs]: channels paired by hand, [model]'s rawId -> [target]'s.
  /// What [rememberLike] kept about the two counts too. [suggest]: also say
  /// what the channels it doesn't find might be.
  Future<LikePreview> previewLike(String model, String target,
      {bool live = true,
      bool movies = true,
      bool shows = true,
      Map<String, String> pairs = const {},
      bool suggest = false}) async {
    final (a, b) = _likeSessions(model, target);
    if (live) {
      await a.ensureLiveChannelsLoaded();
      await b.ensureLiveChannelsLoaded();
    }
    final sw = Stopwatch()..start();
    final marks = _likeMarks(a, b);
    final hints = await likeHints(model, target);
    // Organized before: what that hid counts again, not as hidden already.
    final again = await likeUndoOf(target) != null;
    ({LikePlan clean, LikePlan keep})? livePlan;
    if (live && a.allLiveChannels.isNotEmpty && b.allLiveChannels.isNotEmpty) {
      final input = _likeInput(a, b, {..._likeSaidPairs(a, b, hints), ...pairs},
          groups: hints.groups, suggest: suggest, again: again);
      if (input.a.isNotEmpty && input.b.isNotEmpty) {
        livePlan = await compute(planLike, input);
      }
    }
    final moviePlan = movies
        ? await _planLikeCategories(a, b, 'vod', hints.movies, again)
        : null;
    final showPlan = shows
        ? await _planLikeCategories(a, b, 'series', hints.shows, again)
        : null;
    if (livePlan == null && moviePlan == null && showPlan == null) {
      throw const LikeException(LikeProblem.empty);
    }
    debugPrint('PlaylistLike: $target like $model in '
        '${sw.elapsedMilliseconds}ms: '
        '${hints.isEmpty ? '' : 'told ${hints.groups.length} groups, ${hints.pairs.length} channels, ${hints.movies.length + hints.shows.length} categories, '}'
        '${livePlan == null ? 'no live' : 'live ${livePlan.clean.found}/${livePlan.clean.wanted}'
            ' + ${livePlan.clean.slotsFound}/${livePlan.clean.slots} slots'
            ' of ${a.allLiveChannels.length}+${b.allLiveChannels.length},'
            ' groups ${livePlan.clean.groupNames.length},'
            ' moves ${livePlan.clean.moves.length},'
            ' loose ${livePlan.clean.loose.length},'
            ' hides ${livePlan.clean.hidden}'}'
        '${moviePlan == null ? '' : ', movies ${moviePlan.clean.found}/${moviePlan.clean.wanted}'}'
        '${showPlan == null ? '' : ', shows ${showPlan.clean.found}/${showPlan.clean.wanted}'}');
    return LikePreview._(
      model: model,
      target: target,
      viewer: _storage.getActiveViewerId(),
      pairs: pairs,
      marks: marks,
      live: livePlan,
      movies: moviePlan,
      shows: showPlan,
    );
  }

  /// What [rememberLike] kept about organizing [target] like [model], for
  /// the profile in use on this device.
  Future<LikeHints> likeHints(String model, String target) async {
    try {
      final file = await _likeHintsFile(model, target);
      if (!await file.exists()) return const LikeHints();
      return LikeHints.fromJson(
          jsonDecode(await file.readAsString()) as Map<String, dynamic>);
    } catch (e) {
      debugPrint('PlaylistLike: hints not read: $e');
      return const LikeHints();
    }
  }

  /// Keeps [hints], on top of what was kept before.
  Future<void> rememberLike(
      String model, String target, LikeHints hints) async {
    if (hints.isEmpty) return;
    final file = await _likeHintsFile(model, target);
    final all = (await likeHints(model, target)).plus(hints);
    await file.writeAsString(jsonEncode(all.toJson()), flush: true);
  }

  Future<void> forgetLike(String model, String target) async {
    final file = await _likeHintsFile(model, target);
    if (await file.exists()) await file.delete();
  }

  Future<File> _likeHintsFile(String model, String target) async {
    final base = debugUndoDir ?? await getApplicationSupportDirectory();
    final dir = Directory('${base.path}/like_hints');
    if (!await dir.exists()) await dir.create(recursive: true);
    return File(
        '${dir.path}/${_storage.getActiveViewerId()}_${model}_$target.json');
  }

  static Map<String, String> _likeSaidPairs(
      PlaylistSession a, PlaylistSession b, LikeHints hints) {
    if (hints.pairs.isEmpty) return const {};
    final from = {for (final c in a.allLiveChannels) c.rawId: c.sourceName};
    final to = {for (final c in b.allLiveChannels) c.rawId: c.sourceName};
    return {
      for (final e in hints.pairs.entries)
        if (from[e.key] == e.value.like && to[e.value.to] == e.value.here)
          e.key: e.value.to
    };
  }

  /// The provider's guide id of [c]; null when its id is a stream or line
  /// number.
  static String? _likeGuide(Channel c) {
    final id = c.epgId;
    if (id.startsWith('xt_live_') || SavedLiveKey.isLineId(id)) return null;
    return normalizeEpgId(id);
  }

  static final _likeStream = RegExp(r'/(\d+)(?:\.\w+)?(?:\?.*)?$');

  static LikeChannel _likeChannel(Channel c, String group,
          {bool own = false,
          bool hidden = false,
          bool keep = false,
          bool quiet = false}) =>
      LikeChannel(
        id: c.rawId,
        name: c.name,
        source: c.sourceName,
        group: group,
        own: own,
        stream: c.streamId ?? _likeStream.firstMatch(c.url)?[1],
        guide: _likeGuide(c),
        hidden: hidden,
        event: _likeEvent(c.sourceName),
        separator: PlaylistEdits.isSeparator(c),
        keep: keep,
        quiet: quiet,
      );

  /// `24/7: Friends` isn't one: it plays the same thing every day.
  static bool _likeEvent(String name) =>
      !name.trimLeft().startsWith('24/7') &&
      (isEventChannelName(name) ||
          isEventSlotName(name) ||
          LikeSlot.of(name) != null);

  LikeInput _likeInput(
      PlaylistSession a, PlaylistSession b, Map<String, String> pairs,
      {Map<String, List<String>> groups = const {},
      bool suggest = false,
      bool again = false}) {
    // A, group by group as the TV lists it. A channel it moved to another
    // playlist's group counts as in its own.
    final titles = {for (final g in a.tvGroups) g.title};
    final own = _myGroups.groups.toSet();
    final byGroup = <String, List<Channel>>{};
    for (final c in a.allLiveChannels) {
      var g = a.liveGroupOf(c);
      if (!titles.contains(g) && !own.contains(g)) {
        g = a.edits.groupTitle(c.group);
        if (!titles.contains(g)) continue;
      }
      (byGroup[g] ??= []).add(c);
    }
    final channels = <LikeChannel>[];
    for (final title in [...titles, ...own.where((t) => !titles.contains(t))]) {
      final mine = byGroup[title];
      if (mine == null) continue;
      final inOwn = !titles.contains(title);
      final ref = GroupRef.provider(a.profile.id, title);
      final order = inOwn
          ? _myGroups.order[title]
          : _myGroups.porder[ref.encode()] ??
              [
                for (final raw in a.channelOrder[title] ?? const <String>[])
                  '${a.profile.id}::$raw'
              ];
      final byId = {for (final c in mine) c.id: c};
      final hidden = !inOwn && a.isSavedHiddenIn('tv', title);
      final quiet = a.isGroupLockedNow(title);
      for (final c in [
        for (final id in order ?? const <String>[])
          if (byId.remove(id) case final c?) c,
        ...mine.where((c) => byId.containsKey(c.id)),
      ]) {
        channels.add(_likeChannel(c, title,
            own: inOwn,
            hidden: hidden || a.isOwnHidden(c.rawId),
            quiet: quiet || a.isChannelLockedNow(c)));
      }
    }

    // B, as the provider lists it. What the PIN locks stays as it is.
    final favorites = _favoriteIds;
    return LikeInput(
      a: channels,
      b: [
        for (final c in b.allLiveChannels)
          if (!b.isChannelUnderLock(c))
            _likeChannel(c, c.group,
                hidden: !again &&
                    (b.isOwnHidden(c.rawId) ||
                        b.isSavedHiddenIn('tv', b.liveGroupOf(c))),
                keep: favorites.contains(c.id) ||
                    _myGroups.groupOf(c.id) != null ||
                    _myGroups.copiesOf(c.id).any((r) => r.isOwn))
      ],
      aGroups: [
        for (final t in titles) LikeGroup(t, hidden: a.isSavedHiddenIn('tv', t))
      ],
      bGroups: [
        for (final t in b.sourceTvGroupTitles.toSet())
          if (!b.hasGroupLock(b.edits.groupTitle(t)))
            LikeGroup(t,
                shown: b.edits.groupTitle(t),
                hidden:
                    !again && b.isSavedHiddenIn('tv', b.edits.groupTitle(t)))
      ],
      pairs: pairs,
      groups: groups,
      suggest: suggest,
    );
  }

  // --- Movies / TV Shows ---------------------------------------------------

  Future<({LikeCategoryPlan clean, LikeCategoryPlan keep})?>
      _planLikeCategories(PlaylistSession a, PlaylistSession b, String type,
          Map<String, String> said, bool again) async {
    final from = _likeCategories(a, type, locked: true);
    final to = _likeCategories(b, type, locked: false, again: again);
    if (from.isEmpty || to.isEmpty) return null;
    final same = {...await _sameCategoryContent(a, b, type, to), ...said};
    final plan = planLikeCategories(from, to, same: same);
    final locked = {
      for (final c in from)
        if (a.isGroupLockedNow(c.title)) c.shown
    };
    for (final p in [plan.clean, plan.keep]) {
      p.missing.removeWhere(locked.contains);
    }
    return plan;
  }

  static List<LikeCategory> _likeCategories(PlaylistSession s, String type,
      {required bool locked, bool again = false}) {
    final seen = <String>{};
    return [
      for (final g in type == 'vod' ? s.vodGroups : s.seriesGroups)
        if ((locked || !s.hasGroupLock(g.title)) && seen.add(g.title))
          LikeCategory(g.title,
              shown: g.shownTitle,
              hidden: !again && s.isSavedHiddenIn(type, g.title))
    ];
  }

  /// The names an AI app decides about: the groups and categories of both
  /// playlists, and how far each group of the model was found by itself
  /// ([preview] made with `suggest`). What the PIN locks is left out. Two
  /// playlists of 1,750 groups and categories: every name once, the target's
  /// without decoration ([LikeKey.bare]) and those that differ in nothing
  /// else as one ([readLikeHints] takes them all).
  Map<String, Object?> likeGroupLists(LikePreview preview) {
    final (a, b) = _likeSessions(preview.model, preview.target);
    final live = preview.live?.clean;
    final lost = <String, List<String>>{};
    for (final m in live?.missing ?? const <LikeMissing>[]) {
      final names = lost[m.group] ??= [];
      if (names.length < 4) names.add(m.name);
    }
    final counts = <String, int>{};
    if (live != null) {
      for (final c in b.allLiveChannels) {
        counts[c.group] = (counts[c.group] ?? 0) + 1;
      }
    }
    final here = <String, int>{};
    if (live != null) {
      for (final t in b.sourceTvGroupTitles.toSet()) {
        if (b.hasGroupLock(b.edits.groupTitle(t))) continue;
        final name = LikeKey.bare(t);
        here[name] = (here[name] ?? 0) + (counts[t] ?? 0);
      }
    }
    Map<String, Object?> categories(String type, LikeCategoryPlan plan) {
      final missing = plan.missing.toSet();
      return {
        'found': [
          for (final c in _likeCategories(a, type, locked: false))
            if (!c.hidden && !missing.contains(c.shown)) c.shown
        ],
        'not_found': plan.missing,
        'here': {
          for (final c in _likeCategories(b, type, locked: false))
            LikeKey.bare(c.title)
        }.toList(),
      };
    }

    return {
      if (live != null) ...{
        'like_groups': [
          for (final e in live.groups.entries)
            {
              'group': e.key,
              'found': '${e.value.found} of ${e.value.of}',
              if (e.value.from.isNotEmpty)
                'found_in': [
                  for (final f in (e.value.from.entries.toList()
                        ..sort((x, y) => y.value.compareTo(x.value)))
                      .take(3))
                    '${LikeKey.bare(f.key)} (${f.value})'
                ],
              if (lost[e.key] case final names?) 'not_found': names,
            }
        ],
        'here_groups': [for (final e in here.entries) '${e.key} (${e.value})'],
      },
      if (preview.movies?.clean case final m?) 'movies': categories('vod', m),
      if (preview.shows?.clean case final s?) 'shows': categories('series', s),
    };
  }

  /// [groups], [movies] and [shows] as somebody named them (the model's
  /// name -> the target's) as [LikeHints]. Names neither playlist has come
  /// back in `unknown`.
  ({LikeHints hints, List<String> unknown}) readLikeHints(
      String model, String target,
      {Map<String, List<String>> groups = const {},
      Map<String, List<String>> movies = const {},
      Map<String, List<String>> shows = const {},
      Map<String, String> pairs = const {}}) {
    final (a, b) = _likeSessions(model, target);
    final unknown = <String>[];
    // Every group a name stands for: one without decoration is all that
    // differ in nothing else.
    List<String> all(Iterable<(String, String)> names, String name) {
      final exact = [
        for (final (title, shown) in names)
          if (title == name || shown == name) title
      ];
      if (exact.isNotEmpty && LikeKey.bare(name) != name) return exact;
      final key = TitleSearch.fold(LikeKey.bare(name));
      final found = [
        for (final (title, shown) in names)
          if (TitleSearch.fold(LikeKey.bare(title)) == key ||
              TitleSearch.fold(LikeKey.bare(shown)) == key)
            title
      ];
      if (found.isEmpty && exact.isEmpty) unknown.add(name);
      return found.isEmpty ? exact : found;
    }

    String? one(List<(String, String)> names, String name) {
      for (final (title, shown) in names) {
        if (title == name || shown == name) return title;
      }
      return all(names, name).firstOrNull;
    }

    final own = _myGroups.groups;
    final aGroups = [
      for (final g in a.tvGroups) (g.title, g.title),
      for (final t in own) (t, t),
    ];
    final bGroups = [
      for (final t in b.sourceTvGroupTitles.toSet()) (t, b.edits.groupTitle(t))
    ];
    final saidGroups = <String, List<String>>{};
    for (final e in groups.entries) {
      final from = one(aGroups, e.key);
      final to = {for (final t in e.value) ...all(bGroups, t)}.toList();
      if (from != null) saidGroups[from] = to;
    }
    Map<String, String> categories(
        String type, Map<String, List<String>> said) {
      if (said.isEmpty) return const {};
      List<(String, String)> names(PlaylistSession s) => [
            for (final c in _likeCategories(s, type, locked: true))
              (c.title, c.shown)
          ];
      final from = names(a), to = names(b);
      return {
        for (final e in said.entries)
          if (one(from, e.key) case final like?)
            for (final t in e.value)
              for (final here in all(to, t)) here: like
      };
    }

    final aNames = {
      if (pairs.isNotEmpty)
        for (final c in a.allLiveChannels) c.rawId: c.sourceName
    };
    final bNames = {
      if (pairs.isNotEmpty)
        for (final c in b.allLiveChannels) c.rawId: c.sourceName
    };
    return (
      hints: LikeHints(
        pairs: {
          for (final e in pairs.entries)
            if ((aNames[e.key], bNames[e.value]) case (final x?, final y?))
              e.key: (to: e.value, like: x, here: y)
        },
        groups: saidGroups,
        movies: categories('vod', movies),
        shows: categories('series', shows),
      ),
      unknown: unknown,
    );
  }

  static const _likeSample = 40;

  /// One provider, two accounts: a title has the same number on both, so
  /// the category of A that holds B's titles is the one it is like,
  /// whatever the two are called.
  Future<Map<String, String>> _sameCategoryContent(PlaylistSession a,
      PlaylistSession b, String type, List<LikeCategory> to) async {
    if (!a.catalogInDb || !b.catalogInDb) return const {};
    final out = <String, String>{};
    var looked = 0, met = 0, alike = 0;
    try {
      for (final c in to) {
        final mine = await _catalogDb.titleSample(
            b.profile.id, c.title, _likeSample,
            series: type == 'series');
        if (mine.isEmpty) continue;
        final prefix = '${b.profile.id}::';
        final names = {
          for (final (id, name) in mine)
            if (id.startsWith(prefix))
              '${a.profile.id}::${id.substring(prefix.length)}': name
        };
        final there = await _catalogDb.categoriesOf(names.keys.toList(),
            series: type == 'series');
        final counts = <String, int>{};
        var hits = 0;
        for (final (id, name, category) in there) {
          met++;
          if (!_likeTitles(names[id]!, name)) continue;
          alike++;
          hits++;
          counts[category] = (counts[category] ?? 0) + 1;
        }
        looked++;
        // Another provider: its numbers mean other titles.
        if (looked >= 8 && (met == 0 || alike * 100 < met * 60)) {
          return const {};
        }
        if (hits < 3 || hits * 4 < mine.length) continue;
        final top = counts.entries.reduce((x, y) => y.value > x.value ? y : x);
        if (top.value * 2 >= hits) out[c.title] = top.key;
      }
    } catch (e) {
      debugPrint('PlaylistLike: categories compared by name only: $e');
      return const {};
    }
    return met == 0 || alike * 100 < met * 60 ? const {} : out;
  }

  static bool _likeTitles(String a, String b) {
    if (a == b) return true;
    final x = {
      for (final w in TitleSearch.fold(a).split(' '))
        if (w.length > 1) w
    };
    final y = [
      for (final w in TitleSearch.fold(b).split(' '))
        if (w.length > 1) w
    ];
    final both = y.where(x.contains).length;
    return both * 2 >= math.min(x.length, y.length) && both > 0;
  }

  // --- saving it -----------------------------------------------------------

  /// Saves [preview]: `hideRest` also hides what [LikePreview.model]
  /// doesn't have, else that follows after it. [undoLike] takes it back.
  Future<void> applyLike(LikePreview preview, {required bool hideRest}) async {
    final (a, b) = _likeSessions(preview.model, preview.target);
    var p = preview;
    // Run again with nothing changed by hand since: from how it was before
    // the first run (hidden then, only sorted now), and that is what undo
    // goes back to.
    final again = await _likeUntouched(b) && await undoLike(b.profile.id);
    if (again ||
        p.viewer != _storage.getActiveViewerId() ||
        (p.live != null && p.marks != _likeMarks(a, b))) {
      // Or an update came in between: what it saw may be other lines now.
      p = await previewLike(p.model, p.target,
          live: p.live != null,
          movies: p.movies != null,
          shows: p.shows != null,
          pairs: p.pairs);
    }
    await _saveLikeUndo(a, b);
    if (p.livePlan(hideRest) case final plan?) await _applyLikeLive(a, b, plan);
    if (p.moviePlan(hideRest) case final plan?) {
      await _applyLikeCategories(a, b, 'vod', plan);
    }
    if (p.showPlan(hideRest) case final plan?) {
      await _applyLikeCategories(a, b, 'series', plan);
    }
    debugPrint('PlaylistLike: ${b.profile.id} organized like ${a.profile.id}'
        '${hideRest ? ', the rest hidden' : ''}');
    await _saveLikeUndo(a, b, done: true);
    notifyListeners();
  }

  Future<void> _applyLikeLive(
      PlaylistSession a, PlaylistSession b, LikePlan plan) async {
    final pid = b.profile.id;
    String full(String raw) => '$pid::$raw';
    GroupRef ref(String title) => GroupRef.provider(pid, title);
    final channels = {for (final c in b.allLiveChannels) c.rawId: c};

    // The groups' titles before and after.
    final before = {for (final g in plan.titles.keys) g: b.edits.groupTitle(g)};
    final into = <String, Set<String>>{};
    for (final e in plan.titles.entries) {
      (into[before[e.key]!] ??= {}).add(e.value);
    }
    final renamed = {
      for (final e in into.entries)
        if (e.value.length == 1 && e.value.first != e.key) e.key: e.value.first
    };
    final oldOrder = b.groupTitlesInOrder('tv');
    final wasHidden = {...b.savedHiddenGroups};

    // Own groups A's channels are in: B's go right after them.
    final ownOrders = <String, List<String>>{
      for (final t in plan.ownMoves.values.toSet())
        if (_myGroups.contains(t))
          t: [
            for (final c in visibleChannels(groupTitle: t, category: 'tv')) c.id
          ]
    };

    // Where each channel lives.
    _myGroups.pmoves.removeWhere((id, to) {
      if (!id.startsWith('$pid::')) return false;
      final raw = id.substring(pid.length + 2);
      return plan.placed.contains(raw) ||
          (plan.hideRest && GroupRef.decode(to)?.playlistId == pid);
    });
    for (final e in renamed.entries) {
      _myGroups.renameRef(ref(e.key), ref(e.value));
    }
    for (final t in {...plan.groupOrder, ...plan.groupNames.values}) {
      _myGroups.porder.remove(ref(t).encode());
    }
    for (final e in plan.moves.entries) {
      final id = full(e.key);
      // In a group of the viewer's own already: it stays there.
      if (_myGroups.groupOf(id) == null) {
        _myGroups.moveToProvider(id, ref(e.value));
      }
    }
    for (final e in plan.ownMoves.entries) {
      if (_myGroups.contains(e.value)) _myGroups.move(full(e.key), e.value);
    }
    // Channels A lists in two groups.
    for (final raw in plan.placed) {
      for (final r in _myGroups.copiesOf(full(raw))) {
        if (r.playlistId == pid && plan.groupOrder.contains(r.title)) {
          _myGroups.removeCopy(full(raw), r);
        }
      }
    }
    for (final e in plan.copies.entries) {
      for (final t in e.value) {
        _myGroups.addCopy(full(e.key), ref(t));
      }
    }
    final after = plan.titles.values.toSet()..addAll(plan.groupOrder);
    for (final e in plan.pairs.entries) {
      for (final r in _myGroups.copiesOf('${a.profile.id}::${e.key}')) {
        if (r.isOwn) {
          if (_myGroups.groupOf(full(e.value)) != r.title) {
            _myGroups.addCopy(full(e.value), r);
          }
        } else if (r.playlistId == a.profile.id && after.contains(r.title)) {
          _myGroups.addCopy(full(e.value), ref(r.title));
        }
      }
    }
    if (ownOrders.isNotEmpty) {
      final next = <String, List<String>>{};
      for (final e in plan.pairs.entries) {
        if (plan.ownMoves[e.value] case final t?) {
          (next['$t\u0000${a.profile.id}::${e.key}'] ??= []).add(full(e.value));
        }
      }
      for (final e in ownOrders.entries) {
        final list = <String>{
          for (final id in e.value) ...[
            id,
            ...?next['${e.key}\u0000$id'],
          ]
        }.toList();
        _myGroups.order[e.key] = list;
      }
    }

    // The order inside each group: kept with the playlist, or with the
    // placements when channels from elsewhere are in it.
    final order = <String, List<String>>{
      for (final e in b.channelOrder.entries)
        if (!before.containsValue(e.key) || after.contains(e.key))
          e.key: e.value
    };
    for (final e in renamed.entries) {
      if (b.channelOrder[e.key] case final ids?) order[e.value] = ids;
    }
    final placedInto = {
      for (final r in _myGroups.pmoves.values) r,
      for (final list in _myGroups.copies.values) ...list,
    };
    final natural = <String, List<String>>{};
    for (final c in channels.values) {
      final t = plan.titles[c.group];
      if (t != null) (natural[t] ??= []).add(c.rawId);
    }
    for (final t in plan.groupOrder) {
      order.remove(t);
      final ids = plan.order[t];
      if (ids == null) continue;
      if (placedInto.contains(ref(t).encode())) {
        _myGroups.porder[ref(t).encode()] = [for (final id in ids) full(id)];
      } else if (!_startsWith(natural[t] ?? const [], ids)) {
        order[t] = ids;
      }
    }
    await _storage.setMyGroups(_myGroups.toJson());
    b.channelOrder = order;
    b.channelOrderVersion++;
    await _storage.setChannelOrder(pid, order);

    // Hidden groups, their order, stars and colours.
    final hidden = {...wasHidden}..removeAll(before.values);
    for (final e in plan.titles.entries) {
      if (wasHidden.contains(before[e.key])) hidden.add(e.value);
    }
    hidden
      ..addAll(plan.hideGroups)
      ..removeAll(plan.showGroups);
    b.hiddenGroups = hidden;
    await _storage.setHiddenGroups(pid, GroupHides.forSaving(hidden));

    final groupOrder = <String>{
      ...plan.groupOrder,
      for (final t in oldOrder) ...(into[t] ?? {t}),
      ...plan.titles.values,
    }.toList();
    b.groupOrder['tv'] = groupOrder;
    await _storage.setGroupOrder(pid, 'tv', groupOrder);

    if (renamed.keys.any(b.favoritedGroups.contains)) {
      b.favoritedGroups = {for (final t in b.favoritedGroups) renamed[t] ?? t};
      await _storage.setFavoritedGroups(pid, b.favoritedGroups);
    }
    final colors = {
      for (final e in b.groupColors.entries) renamed[e.key] ?? e.key: e.value
    };
    for (final t in plan.groupOrder) {
      if (a.groupColors[t] case final color?) {
        colors.putIfAbsent(t, () => color);
      }
    }
    if (!mapEquals(colors, b.groupColors)) {
      b.groupColors = colors;
      await _storage.setGroupColors(pid, colors);
    }

    if (b.hiddenChannels.any(plan.show.contains)) {
      b.hiddenChannels = b.hiddenChannels.difference(plan.show);
      await _storage.setHiddenChannels(pid, b.hiddenChannels);
    }

    // Names, group titles, hides, logos, numbers, backups.
    final next = PlaylistEdits.fromJson(b.edits.toJson());
    for (final e in plan.names.entries) {
      final c = channels[e.key];
      if (c == null) continue;
      if (next.ruleName(c) == e.value) {
        next.names.remove(e.key);
      } else {
        next.names[e.key] = e.value;
      }
    }
    for (final e in plan.titles.entries) {
      if (next.ruleGroupTitle(e.key) == e.value) {
        next.groupNames.remove(e.key);
      } else {
        next.groupNames[e.key] = e.value;
      }
    }
    for (final e in plan.pairs.entries) {
      if (a.edits.logos[e.key] case final logo?) next.logos[e.value] = logo;
      if (a.edits.numbers[e.key] case final n?) next.numbers[e.value] = n;
    }
    next.hidden
      ..removeAll(plan.show)
      ..addAll(plan.hide);
    next.shown.removeAll(plan.hide);
    if (plan.backups.length <= _likeMaxBackups) {
      for (final e in plan.backups.entries) {
        next.fallbacks
            .putIfAbsent(e.key, () => [for (final id in e.value) full(id)]);
      }
    }
    await b.saveEdits(next);
    // Still hidden by a rule or as a lower-quality copy: A shows it.
    final stillHidden = plan.show.intersection(b.editHidden);
    if (stillHidden.isNotEmpty) {
      await b.saveEdits(
          PlaylistEdits.fromJson(next.toJson())..shown.addAll(stillHidden));
    }

    // A group locked with the PIN on A is locked here too.
    for (final t in plan.groupOrder) {
      if (a.hasGroupLock(t) && !b.hasGroupLock(t)) {
        await b.setGroupLocked(t, true);
      }
    }

    // Mix playlists in groups: B's group right under A's of that name.
    for (final e in renamed.entries) {
      await _storage.renameMixedGroup(pid, e.key, e.value);
    }
    if (mixGroupPlaylists) {
      final mine = {
        for (final t in plan.groupOrder)
          PlaylistManager.mixedGroupKey(a.profile.id, t):
              PlaylistManager.mixedGroupKey(pid, t)
      };
      final moved = mine.values.toSet();
      notifyListeners();
      await setMixedGroupOrder([
        for (final g in mixedTvGroups)
          if (PlaylistManager.mixedGroupKey(g.playlistId, g.title)
              case final key when !moved.contains(key)) ...[
            key,
            if (mine[key] case final k?) k,
          ]
      ]);
    }

    _recordTouched([
      for (final ids in order.values)
        for (final id in ids) full(id),
      for (final id in plan.placed) full(id),
      for (final id in plan.show) full(id),
    ]);
    _rememberSavedLive([
      for (final id in {...plan.moves.keys, ...plan.ownMoves.keys})
        if (channels[id] case final c?) c
    ]);
    notifyListeners();
  }

  /// More explicit backups than this is a playlist of thousands of copies:
  /// the saved layer stays small, the automatic copies still help.
  static const _likeMaxBackups = 3000;

  static bool _startsWith(List<String> all, List<String> first) {
    if (first.length > all.length) return false;
    for (var i = 0; i < first.length; i++) {
      if (all[i] != first[i]) return false;
    }
    return true;
  }

  Future<void> _applyLikeCategories(PlaylistSession a, PlaylistSession b,
      String type, LikeCategoryPlan plan) async {
    await b.setCategoryNames(
        type, {...?b.edits.categoryNames(type), ...plan.names});
    final all = b.groupTitlesInOrder(type);
    final placed = plan.order.toSet();
    final order = [
      ...plan.order,
      for (final t in all)
        if (!placed.contains(t)) t
    ];
    final hidden = {
      for (final t in all)
        if (plan.hide.contains(t) ||
            (b.isSavedHiddenIn(type, t) && !plan.show.contains(t)))
          t
    };
    await b.setGroupLayout(type, order: order, hidden: hidden);
    // The viewer's own groups and the categories in one order: B's change
    // places among themselves.
    if (hasVodDisplayOrder(type)) {
      final slots = [
        for (final t in order) VodGroupList.categoryOrderRef(b.profile.id, t)
      ];
      final mine = slots.toSet();
      final current = vodDisplayOrder(type);
      final there = current.where(mine.contains).toSet();
      final queue = slots.where(there.contains).iterator;
      await setVodDisplayOrder(type, [
        for (final ref in current)
          if (mine.contains(ref)) (queue..moveNext()).current else ref
      ]);
    }
    final locked = {
      for (final g in type == 'vod' ? a.vodGroups : a.seriesGroups)
        if (a.hasGroupLock(g.title)) g.shownTitle
    };
    if (locked.isEmpty) return;
    for (final e in plan.names.entries) {
      if (locked.contains(e.value) && !b.hasGroupLock(e.key)) {
        await b.setGroupLocked(e.key, true, tab: type);
      }
    }
  }

  // --- taking it back ------------------------------------------------------

  Future<File> _likeUndoFile(String playlistId) async {
    final base = debugUndoDir ?? await getApplicationSupportDirectory();
    final dir = Directory('${base.path}/like_undo');
    if (!await dir.exists()) await dir.create(recursive: true);
    return File('${dir.path}/${_storage.getActiveViewerId()}_$playlistId.json');
  }

  Future<Map<String, dynamic>?> _readLikeUndo(String playlistId) async {
    try {
      final file = await _likeUndoFile(playlistId);
      if (!await file.exists()) return null;
      final json = jsonDecode(await file.readAsString());
      return json is Map<String, dynamic> && json['v'] == 1 ? json : null;
    } catch (e) {
      debugPrint('PlaylistLike: undo not read: $e');
      return null;
    }
  }

  /// What [undoLike] would take back on [playlistId], for the profile in
  /// use on this device; null = nothing.
  Future<LikeUndo?> likeUndoOf(String playlistId) async {
    final json = await _readLikeUndo(playlistId);
    if (json == null) return null;
    return LikeUndo(
        model: '${json['name'] ?? ''}',
        at: DateTime.fromMillisecondsSinceEpoch((json['at'] as int?) ?? 0));
  }

  /// Everything [applyLike] can change on [b], as it is now.
  Map<String, Object?> _likeState(PlaylistSession b) {
    final pid = b.profile.id;
    bool mine(String id, Iterable<String> refs) =>
        id.startsWith('$pid::') ||
        refs.any((r) => GroupRef.decode(r)?.playlistId == pid);
    return {
      'edits': b.edits.toJson()..remove('probes'),
      'hiddenGroups': GroupHides.forSaving(b.savedHiddenGroups).toList(),
      'hiddenChannels': b.hiddenChannels.toList(),
      'groupOrder': b.groupOrder,
      'channelOrder': b.channelOrder,
      'stars': b.favoritedGroups.toList(),
      'colors': b.groupColors,
      'moves': {
        for (final e in _myGroups.moves.entries)
          if (mine(e.key, const [])) e.key: e.value
      },
      'pmoves': {
        for (final e in _myGroups.pmoves.entries)
          if (mine(e.key, [e.value])) e.key: e.value
      },
      'copies': {
        for (final e in _myGroups.copies.entries)
          if (mine(e.key, e.value)) e.key: e.value
      },
      'porder': {
        for (final e in _myGroups.porder.entries)
          if (GroupRef.decode(e.key)?.playlistId == pid) e.key: e.value
      },
    };
  }

  static String _likeStamp(Map<String, Object?> state) =>
      sha1.convert(utf8.encode(jsonEncode(state))).toString();

  /// The orders across playlists, which more than [applyLike] changes.
  Map<String, List<String>> _likeOrders() => {
        'mixed': _storage.getMixedGroupOrder(),
        'vod': vodDisplayOrder('vod'),
        'series': vodDisplayOrder('series'),
      };

  /// Before the first change; [done]: after the last, how it left [b] is
  /// noted beside it.
  Future<void> _saveLikeUndo(PlaylistSession a, PlaylistSession b,
      {bool done = false}) async {
    final pid = b.profile.id;
    final state = _likeState(b);
    final json = done
        ? (await _readLikeUndo(pid)
          ?..['after'] = _likeStamp(state)
          ..['ordersAfter'] = _likeOrders())
        : {
            'v': 1,
            'at': DateTime.now().millisecondsSinceEpoch,
            'name': a.profile.name,
            'gen': _storage.getLiveListGen(pid),
            'state': state,
            'ownOrder': _myGroups.order,
            'orders': _likeOrders(),
          };
    if (json == null) return;
    final file = await _likeUndoFile(pid);
    final part = File('${file.path}.part');
    await part.writeAsString(jsonEncode(json), flush: true);
    await part.rename(file.path);
  }

  /// [b] is just as the last [applyLike] left it.
  Future<bool> _likeUntouched(PlaylistSession b) async {
    final after = (await _readLikeUndo(b.profile.id))?['after'];
    return after != null && after == _likeStamp(_likeState(b));
  }

  /// Puts [playlistId] back as it was before the last [applyLike]: what was
  /// changed on it since then goes too. Locks stay. False = nothing to take
  /// back.
  Future<bool> undoLike(String playlistId) async {
    final b = _sessionFor(playlistId);
    final file = await _readLikeUndo(playlistId);
    final json = file?['state'];
    if (b == null || file == null || json is! Map || _activeViewerRestricted) {
      return false;
    }
    final pid = b.profile.id;
    // An M3U list downloaded since: a channel known by its line may be
    // another one now ([_checkSavedLive]), what was saved on it is dropped.
    final sameList = file['gen'] == _storage.getLiveListGen(pid);
    bool good(String id) {
      if (sameList) return true;
      final at = id.indexOf('::');
      return !SavedLiveKey.isFollowedId(at < 0 ? id : id.substring(at + 2));
    }

    List<String> strings(Object? v) => [
          if (v is List)
            for (final x in v)
              if (x is String && good(x)) x
        ];
    Map<String, String> pairs(Object? v) => {
          if (v is Map)
            for (final e in v.entries)
              if (good('${e.key}')) '${e.key}': '${e.value}'
        };
    Map<String, List<String>> lists(Object? v) => {
          if (v is Map)
            for (final e in v.entries) '${e.key}': strings(e.value)
        };

    final edits = PlaylistEdits.fromJson(json['edits']);
    for (final m in [edits.names, edits.logos, edits.numbers]) {
      m.removeWhere((id, _) => !good(id));
    }
    edits.fallbacks.removeWhere((id, _) => !good(id));
    edits.hidden.removeWhere((id) => !good(id));
    edits.shown.removeWhere((id) => !good(id));
    edits.probes.addAll(b.edits.probes);

    bool touches(String id, Iterable<String> refs) =>
        id.startsWith('$pid::') ||
        refs.any((r) => GroupRef.decode(r)?.playlistId == pid);
    final moves = pairs(json['moves'])
      ..removeWhere((_, t) => !_myGroups.contains(t));
    _myGroups.moves
      ..removeWhere((id, _) => touches(id, const []))
      ..addAll(moves);
    _myGroups.pmoves
      ..removeWhere((id, r) => touches(id, [r]))
      ..addAll(pairs(json['pmoves']));
    _myGroups.copies
      ..removeWhere((id, refs) => touches(id, refs))
      ..addAll({
        for (final e in lists(json['copies']).entries)
          if (good(e.key)) e.key: e.value
      });
    final ownOrder = lists(file['ownOrder']);
    for (final e in _myGroups.order.entries.toList()) {
      final old = ownOrder[e.key]?.toSet() ?? const <String>{};
      _myGroups.order[e.key] = [
        for (final id in e.value)
          if (!id.startsWith('$pid::') ||
              old.contains(id) ||
              _myGroups.moves[id] == e.key)
            id
      ];
    }
    _myGroups.porder
      ..removeWhere((r, _) => GroupRef.decode(r)?.playlistId == pid)
      ..addAll(lists(json['porder']));
    await _storage.setMyGroups(_myGroups.toJson());

    await _storage.setPlaylistEditsJson(pid, edits.encode());
    await _storage.setHiddenGroups(pid, strings(json['hiddenGroups']).toSet());
    await _storage.setHiddenChannels(
        pid, strings(json['hiddenChannels']).toSet());
    final orders = lists(json['groupOrder']);
    for (final type in const ['tv', 'vod', 'series']) {
      await _storage.setGroupOrder(pid, type, orders[type] ?? const []);
    }
    await _storage.setChannelOrder(pid, lists(json['channelOrder']));
    await _storage.setFavoritedGroups(pid, strings(json['stars']).toSet());
    await _storage.setGroupColors(pid, pairs(json['colors']));
    // The orders across playlists: only when nothing else moved since.
    final was = lists(file['orders']), then = lists(file['ordersAfter']);
    for (final e in _likeOrders().entries) {
      final old = was[e.key] ?? const <String>[];
      if (listEquals(old, e.value) || !listEquals(then[e.key], e.value)) {
        continue;
      }
      if (e.key == 'mixed') {
        await _storage.setMixedGroupOrder(old);
      } else {
        await setVodDisplayOrder(e.key, old);
      }
    }
    final hiddenBefore = {
      for (final type in const ['vod', 'series'])
        type: b.savedHiddenTitlesOn(type).toSet()
    };
    b.reloadViewerState();
    notifyListeners();
    for (final e in hiddenBefore.entries) {
      final again = [
        for (final t in e.value)
          if (!b.isSavedHiddenIn(e.key, t)) t
      ];
      if (again.isNotEmpty && b.isXtream) {
        unawaited(b.ensureCategoriesLoaded(again, e.key, gentle: true));
      }
    }
    await dropLikeUndo(pid);
    debugPrint('PlaylistLike: $pid put back as it was');
    return true;
  }

  /// [everyProfile]: the playlist was removed.
  Future<void> dropLikeUndo(String playlistId,
      {bool everyProfile = false}) async {
    try {
      final file = await _likeUndoFile(playlistId);
      if (await file.exists()) await file.delete();
      if (!everyProfile) return;
      await for (final f in file.parent.list()) {
        if (f is File && f.path.endsWith('_$playlistId.json')) await f.delete();
      }
    } catch (_) {}
  }
}
