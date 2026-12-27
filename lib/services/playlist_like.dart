// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:math' as math;

import '../utils/like_key.dart';
import '../utils/like_slot.dart';
import '../utils/title_search.dart';

// Organize like another playlist (owner, 2026-12-27: "Can I have playlist
// A and B ... organize it the way playlist [A] is. With groups, channels,
// vod and tv show"): playlist B takes A's group names, channel names, their
// order and what A hides. This file only works out what to do, on plain
// data, so it runs on a background isolate; `playlist_like_apply.dart`
// reads the two playlists, saves the result and takes it back. The rules:
// dev-notes/organize-like.md.

/// A live channel of either playlist, reduced to what the pairing needs.
class LikeChannel {
  const LikeChannel({
    required this.id,
    required this.name,
    String? source,
    required this.group,
    this.own = false,
    this.stream,
    this.guide,
    this.hidden = false,
    this.event = false,
    this.separator = false,
    this.keep = false,
    this.quiet = false,
  }) : source = source ?? name;

  /// `Channel.rawId`.
  final String id;

  /// The name the TV shows, and the provider's.
  final String name;
  final String source;

  /// A: the group the TV lists it in. B: the provider's group title.
  final String group;

  /// [group] is one of the viewer's own groups (A only).
  final bool own;

  /// The provider's stream number, when the address has one.
  final String? stream;

  /// The provider's guide id.
  final String? guide;

  /// Not shown now (hidden itself, or its group is).
  final bool hidden;

  /// An event slot, renamed by the provider every day: paired by its slot
  /// and never renamed here.
  final bool event;

  /// A `##### SPORTS #####` divider row.
  final bool separator;

  /// B: starred, or in one of the viewer's own groups: never hidden here.
  final bool keep;

  /// A: in a group locked with the PIN: left out of what the preview says.
  final bool quiet;
}

/// A live group: A's as the TV shows it, B's under the provider's title.
class LikeGroup {
  const LikeGroup(this.title, {String? shown, this.hidden = false})
      : shown = shown ?? title;

  final String title;

  /// B only: the name it shows under now.
  final String shown;
  final bool hidden;
}

/// What [planLike] works on (sendable to an isolate).
class LikeInput {
  const LikeInput({
    required this.a,
    required this.b,
    required this.aGroups,
    required this.bGroups,
    this.pairs = const {},
    this.groups = const {},
    this.suggest = false,
  });

  /// A's live channels, group by group in the TV's order.
  final List<LikeChannel> a;

  /// B's live channels in the provider's order, without those in a group
  /// locked with the PIN.
  final List<LikeChannel> b;
  final List<LikeGroup> aGroups;
  final List<LikeGroup> bGroups;

  /// Pairs picked by hand (an AI app): A's id -> B's id.
  final Map<String, String> pairs;

  /// The same for groups: A's group -> B's groups that are it, whatever
  /// they are called and whichever country they say.
  final Map<String, List<String>> groups;

  /// Also look for what each channel that wasn't found might be
  /// ([LikePlan.maybe]).
  final bool suggest;
}

/// A channel of A with nothing like it in B.
typedef LikeMissing = ({String id, String name, String group});

/// A pair whose names aren't quite the same.
typedef LikeLoose = ({String a, String b});

/// What to do to B's live TV.
class LikePlan {
  LikePlan({required this.hideRest});

  final bool hideRest;

  /// A's id -> B's id.
  final Map<String, String> pairs = {};

  /// B's id -> its new name.
  final Map<String, String> names = {};

  /// B's provider group -> the A group it becomes. Two with the same title
  /// are one group on the TV.
  final Map<String, String> groupNames = {};

  /// Every provider group of B -> the title it shows under afterwards.
  final Map<String, String> titles = {};

  /// B's ids A says where to put (their copies too).
  final Set<String> placed = {};

  /// B's id -> the group of B (by its new title) it moves to.
  final Map<String, String> moves = {};

  /// B's id -> the viewer's own group it joins.
  final Map<String, String> ownMoves = {};

  /// B's id -> A's other groups that list the same channel once more.
  final Map<String, List<String>> copies = {};

  /// A group's new title -> B's ids in A's order (the rest follow).
  final Map<String, List<String>> order = {};

  /// The groups' titles in A's order; B's others follow.
  final List<String> groupOrder = [];

  /// B's ids to hide / to make sure they show.
  final Set<String> hide = {};
  final Set<String> show = {};

  /// Group titles (as B shows them afterwards) to hide / show.
  final Set<String> hideGroups = {};
  final Set<String> showGroups = {};

  /// B's id -> its other copies, tried when it fails: under its new name
  /// the app couldn't find them by name any more.
  final Map<String, List<String>> backups = {};

  final List<LikeMissing> missing = [];

  /// A's group -> its event slots B has none for.
  final Map<String, int> missingSlots = {};

  /// A's id of a [missing] channel -> B's ids it might be, the best first
  /// ([LikeInput.suggest]).
  final Map<String, List<String>> maybe = {};

  /// A's group -> how many of its channels and slots were found, of how
  /// many, and which of B's groups they are in (with [LikeInput.suggest]).
  final Map<String, ({int found, int of, Map<String, int> from})> groups = {};
  final List<LikeLoose> loose = [];

  /// B's groups with nothing A has: title -> channels.
  final Map<String, int> leftGroups = {};

  /// Channels A shows, and how many of them B has: event slots, which are
  /// about today's games, are counted apart.
  int wanted = 0;
  int found = 0;
  int slots = 0;
  int slotsFound = 0;

  /// B's channels shown now and hidden by this plan.
  int hidden = 0;

  /// So little of A was found in B that they are probably different
  /// lineups.
  bool get poor => wanted > 0 && found * 100 < wanted * 25;
}

/// Both ways of doing it: with what A doesn't have hidden, and left after
/// A's. Top-level: runs through `compute`.
({LikePlan clean, LikePlan keep}) planLike(LikeInput input) {
  final m = _LikeMatch(input)..run();
  return (clean: m.layout(hideRest: true), keep: m.layout(hideRest: false));
}

class _LikeMatch {
  _LikeMatch(this.input);

  final LikeInput input;

  /// The names, A's as the TV shows them and B's as its provider writes
  /// them.
  late final List<LikeKey> _a, _b;

  /// Every reading of a name that can pair it ([LikeKey.all]). A's: first as
  /// its provider writes it, when the viewer gave another (it says more: tag,
  /// quality). B's: also as the TV shows it now (the viewer's own renames,
  /// and A's names on a second run).
  late final List<List<LikeKey>> _aKeys, _bKeys;
  late final Map<String, LikeKey> _aGroup, _bGroup;
  late final List<LikeSlot?> _aSlot, _bSlot;

  /// Codes A tags channels with that B has nothing of and that are no
  /// country seen in lists: they say nothing (`(MG)`, meant for Montenegro).
  late final Set<String> _unknown;

  /// [LikeInput.groups], as sets.
  late final Map<String, Set<String>> _groupsHere = {
    for (final e in input.groups.entries) e.key: e.value.toSet()
  };

  /// A's index -> the A channel it is a second listing of (paired already).
  final Map<int, int> _twin = {};

  late final List<int?> aTo = List.filled(input.a.length, null);
  late final List<int?> bTo = List.filled(input.b.length, null);
  final List<LikeLoose> loose = [];

  /// A group -> country -> pairs found there: which `ESPN` a group without
  /// a country means.
  final Map<String, Map<String, int>> _votes = {};

  void run() {
    final regions = <String, String?>{};
    String? regionOf(String g) =>
        regions.putIfAbsent(g, () => LikeKey.regionOf(g));
    LikeKey key(String name, String group) =>
        LikeKey.of(name, groupRegion: regionOf(group));
    LikeStyle styleOf(List<LikeChannel> list) => LikeStyle.of(
        [for (final c in list) (name: c.source, region: regionOf(c.group))]);
    final styleA = styleOf(input.a), styleB = styleOf(input.b);
    List<LikeKey> all(String name, String group, LikeStyle style) =>
        LikeKey.all(name, groupRegion: regionOf(group), style: style);
    _a = [for (final c in input.a) key(c.name, c.group)];
    _aKeys = [
      for (final c in input.a)
        [
          if (c.name != c.source) ...all(c.source, c.group, styleA),
          ...all(c.name, c.group, styleA),
        ]
    ];
    _bKeys = [
      for (final c in input.b)
        [
          ...all(c.source, c.group, styleB),
          if (c.name != c.source) ...all(c.name, c.group, styleB),
        ]
    ];
    _b = [for (final k in _bKeys) k.first];
    _aSlot = [for (final c in input.a) c.event ? LikeSlot.of(c.source) : null];
    _bSlot = [for (final c in input.b) c.event ? LikeSlot.of(c.source) : null];
    final here = {
      for (final keys in _bKeys)
        for (final k in keys)
          if (k.region case final r?) r
    };
    _unknown = {
      for (final keys in _aKeys)
        for (final k in keys)
          if (k.region case final r?
              when !LikeKey.isNamed(r) && !here.contains(r))
            r
    };
    _aGroup = {for (final g in input.aGroups) g.title: LikeKey.of(g.title)};
    _bGroup = {for (final g in input.bGroups) g.title: LikeKey.of(g.title)};

    _picked();
    final sameProvider = _streamsAgree();
    // What A shows picks first; what it hides takes what is left.
    for (final hidden in [false, true]) {
      final list = [
        for (var i = 0; i < input.a.length; i++)
          if (input.a[i].hidden == hidden) i
      ];
      if (sameProvider != null) _byStream(list, sameProvider.numbers);
      _slots(list);
      _dividers(list);
      _pass(list, (k) => k.base, (a, b) => a.quality == b.quality);
      _pass(list, (k) => k.base, (a, b) => true);
      _byCallSign(list);
      _byGuide(list);
      _pass(list, (k) => k.loose, LikeKey.noiseFits, near: true);
      _pass(list, (k) => k.compact, LikeKey.noiseFits, near: true);
      _oneWordOff(list);
      _fromNextDoor(list);
      // A number still free on both sides, where the numbers are surely one
      // provider's: the same stream, whatever each list calls it.
      if (sameProvider != null && sameProvider.sure) {
        _byStream(list, sameProvider.numbers, anyName: true);
      }
    }
    _listedTwice();
  }

  List<LikeKey> _keysOf(int a) => _aKeys[a];

  /// The group of [b] is the group of [a], somebody said.
  bool _told(int a, int b) =>
      _groupsHere[input.a[a].group]?.contains(input.b[b].group) ?? false;

  String? _regionOfA(LikeKey k) =>
      _unknown.contains(k.region) ? null : k.region;

  bool _sameCountry(LikeKey ka, LikeKey kb, int a, int b) {
    if (_told(a, b)) return true;
    // A country in the name, for one without a tag: `NEWS 1 INDIA`.
    final x = _regionOfA(ka) ?? ka.hint, y = kb.region ?? kb.hint;
    return x == null || y == null || LikeKey.fits(x, y);
  }

  void _pair(int a, int b, {bool near = false}) {
    aTo[a] = b;
    bTo[b] = a;
    final region = _b[b].region;
    if (region != null) {
      final votes = _votes[input.a[a].group] ??= {};
      votes[region] = (votes[region] ?? 0) + 1;
    }
    if (near && !input.a[a].hidden && !input.a[a].quiet) {
      loose.add((a: input.a[a].name, b: input.b[b].source));
    }
  }

  void _picked() {
    if (input.pairs.isEmpty) return;
    final a = {for (var i = 0; i < input.a.length; i++) input.a[i].id: i};
    final b = {for (var i = 0; i < input.b.length; i++) input.b[i].id: i};
    for (final e in input.pairs.entries) {
      final x = a[e.key], y = b[e.value];
      if (x != null && y != null && aTo[x] == null && bTo[y] == null) {
        _pair(x, y);
      }
    }
  }

  bool _alike(int a, int b) =>
      (input.a[a].event && input.b[b].event) ||
      _keysOf(a).any((k) => k.base == _b[b].base || k.sharesWord(_b[b]));

  /// The two playlists number their streams alike (one provider, two
  /// accounts): B's channels by stream number. Null when streams with the
  /// same number are mostly different channels; [sure] = nearly none is.
  ({Map<String, int> numbers, bool sure})? _streamsAgree() {
    final byStream = <String, int>{};
    for (var i = 0; i < input.b.length; i++) {
      final s = input.b[i].stream;
      if (s != null) byStream.putIfAbsent(s, () => i);
    }
    if (byStream.isEmpty) return null;
    var both = 0, alike = 0;
    for (var i = 0; i < input.a.length; i++) {
      final b = byStream[input.a[i].stream];
      if (b == null || input.a[i].event || input.b[b].event) continue;
      both++;
      if (_alike(i, b)) alike++;
    }
    return both >= 10 && alike * 100 >= both * 80
        ? (numbers: byStream, sure: alike * 100 >= both * 90)
        : null;
  }

  void _byStream(List<int> list, Map<String, int> byStream,
      {bool anyName = false}) {
    for (final i in list) {
      if (aTo[i] != null) continue;
      final b = byStream[input.a[i].stream];
      if (b != null && bTo[b] == null && (anyName || _alike(i, b))) {
        _pair(i, b, near: anyName);
      }
    }
  }

  static final _slotEnd = RegExp(r'[:|@]');

  /// `NBA 01: Nuggets vs. Pacers @ …` -> `1 nba`.
  static String _slotOf(String name) {
    final cut = name.indexOf(_slotEnd);
    return LikeKey.of(cut > 0 ? name.substring(0, cut) : name).base;
  }

  /// Event slots by service and number ([LikeSlot]). A group's slots of one
  /// service come from one group of B as long as it has the number: ESPN+
  /// can be there twice, written two ways.
  void _slots(List<int> list) {
    final here = <String, Map<String, Map<int, List<int>>>>{};
    final inGroup = <String, Map<int, List<int>>>{};
    String serviceOf(LikeSlot slot, String group) =>
        slot.service.isEmpty ? LikeSlot.serviceOf(group) : slot.service;
    for (var i = 0; i < input.b.length; i++) {
      final slot = _bSlot[i];
      if (slot == null || bTo[i] != null) continue;
      final group = input.b[i].group;
      ((here[serviceOf(slot, group)] ??= {})[group] ??= {})
          .putIfAbsent(slot.number, () => [])
          .add(i);
      (inGroup[group] ??= {}).putIfAbsent(slot.number, () => []).add(i);
    }
    final wants = <(String, String), List<int>>{};
    for (final i in list) {
      final slot = _aSlot[i];
      if (slot == null || aTo[i] != null) continue;
      final group = input.a[i].group;
      (wants[(group, serviceOf(slot, group))] ??= []).add(i);
    }
    String? landOf(LikeSlot slot, String group) =>
        slot.region ?? LikeKey.regionOf(group);
    for (final MapEntry(key: (group, service), value: slots) in wants.entries) {
      final told = _groupsHere[group] ?? const <String>{};
      final from = {
        ...?here[service],
        for (final t in told)
          if (inGroup[t] case final numbers?) t: numbers,
      };
      int? pick(int i, String title) {
        final land = landOf(_aSlot[i]!, group);
        for (final b in from[title]![_aSlot[i]!.number] ?? const <int>[]) {
          if (bTo[b] != null) continue;
          final other = landOf(_bSlot[b]!, title);
          if (told.contains(title) ||
              land == null ||
              other == null ||
              LikeKey.fits(land, other)) {
            return b;
          }
        }
        return null;
      }

      final scores = <String, int>{};
      for (final title in from.keys) {
        var score = 0;
        for (final i in slots) {
          final b = pick(i, title);
          if (b == null) continue;
          score += _bSlot[b]!.form == _aSlot[i]!.form ? 4 : 2;
          final land = _aSlot[i]!.region;
          if (land != null && land == landOf(_bSlot[b]!, title)) score++;
        }
        if (score == 0) continue;
        scores[title] = told.contains(title) ? score + (1 << 20) : score;
      }
      final titles = scores.keys.toList()
        ..sort((x, y) => scores[y]!.compareTo(scores[x]!));
      for (final title in titles) {
        for (final i in slots) {
          if (aTo[i] != null) continue;
          if (pick(i, title) case final b?) _pair(i, b);
        }
      }
    }
    _special(list, (c) => c.event, _slotOf);
  }

  void _dividers(List<int> list) =>
      _special(list, (c) => c.separator, TitleSearch.fold);

  void _special(List<int> list, bool Function(LikeChannel) picks,
      String Function(String) keyOf) {
    final by = <String, List<int>>{};
    for (var i = 0; i < input.b.length; i++) {
      if (bTo[i] == null && picks(input.b[i])) {
        (by[keyOf(input.b[i].source)] ??= []).add(i);
      }
    }
    if (by.isEmpty) return;
    for (final i in list) {
      if (aTo[i] != null || !picks(input.a[i])) continue;
      final key = keyOf(input.a[i].source);
      if (key.isEmpty) continue;
      for (final b in by[key] ?? const <int>[]) {
        if (bTo[b] == null && _sameCountry(_keysOf(i).first, _b[b], i, b)) {
          _pair(i, b);
          break;
        }
      }
    }
  }

  bool _plainA(int i) =>
      aTo[i] == null && !input.a[i].event && !input.a[i].separator;
  bool _plainB(int i) =>
      bTo[i] == null && !input.b[i].event && !input.b[i].separator;

  bool _sameGroup(int a, int b) {
    final x = _aGroup[input.a[a].group], y = _bGroup[input.b[b].group];
    return x != null &&
        y != null &&
        x.base.isNotEmpty &&
        x.base == y.base &&
        LikeKey.sameCountry(x, y);
  }

  int _score(int a, int b, LikeKey ka, LikeKey kb) {
    var s = 0;
    if (_told(a, b)) s += 300;
    if (ka.region != null && ka.region == kb.region) s += 80;
    if (_sameGroup(a, b)) s += 40;
    if (ka.quality == kb.quality) {
      s += 30;
    } else if (ka.quality.isEmpty) {
      // A's name doesn't say: the best copy.
      s += kb.rank * 4;
    } else {
      // The nearest picture size, the better one when two are as near.
      s -= (ka.rank - kb.rank).abs() * 4;
      if (kb.rank > ka.rank) s += 1;
    }
    final guide = input.a[a].guide;
    if (guide != null && guide == input.b[b].guide) s += 10;
    if (ka.hint != null && kb.region != null && ka.hint != kb.region) s -= 12;
    if (kb.hint != null && ka.region != null && kb.hint != ka.region) s -= 12;
    if (_regionOfA(ka) == null && kb.region != null) {
      final votes = _votes[input.a[a].group];
      if (votes != null) s += math.min(60, (votes[kb.region] ?? 0) * 4);
    }
    return s;
  }

  /// Pairs the channels of [list] with B's of the same key that [ok] and
  /// the countries allow, the best first. A name several countries have
  /// waits for a second look, when its group's other channels have told
  /// which country it is about.
  void _pass(List<int> list, String Function(LikeKey) keyOf,
      bool Function(LikeKey a, LikeKey b) ok,
      {bool near = false}) {
    final by = <String, List<(int, LikeKey)>>{};
    for (var i = 0; i < input.b.length; i++) {
      if (!_plainB(i)) continue;
      for (final k in _bKeys[i]) {
        final key = keyOf(k);
        if (key.isNotEmpty) (by[key] ??= []).add((i, k));
      }
    }
    for (final second in [false, true]) {
      for (final i in list) {
        if (!_plainA(i)) continue;
        for (final ka in _keysOf(i)) {
          final key = keyOf(ka);
          final all = key.isEmpty ? null : by[key];
          if (all == null) continue;
          var fits = [
            for (final (b, k) in all)
              if (bTo[b] == null && _sameCountry(ka, k, i, b) && ok(ka, k))
                (b, k)
          ];
          if (fits.isEmpty) continue;
          final told = [
            for (final f in fits)
              if (_told(i, f.$1)) f
          ];
          if (told.isNotEmpty) fits = told;
          if (!second &&
              _regionOfA(ka) == null &&
              {for (final (_, k) in fits) k.region}.length > 1) {
            continue;
          }
          // Loosely alike: only when it can't be two different channels, and
          // from a country the group is known to have.
          if (near) {
            final votes = _votes[input.a[i].group];
            if (_regionOfA(ka) == null &&
                votes != null &&
                votes.values.fold<int>(0, (n, v) => n + v) >= 20) {
              fits = [
                for (final f in fits)
                  if (f.$2.region == null || (votes[f.$2.region] ?? 0) > 1) f
              ];
            }
            final meant = {
              for (final (b, _) in fits)
                if (_bKeys[b].last case final k) '${k.region}|${k.base}'
            };
            if (meant.length != 1) continue;
          }
          var best = fits.first.$1, bestScore = -1 << 30;
          for (final (b, k) in fits) {
            final s = _score(i, b, ka, k);
            if (s > bestScore) {
              best = b;
              bestScore = s;
            }
          }
          _pair(i, best, near: near);
          break;
        }
      }
    }
  }

  static final _digits = RegExp(r'^\d+$');
  static String _numbers(LikeKey k) =>
      k.base.split(' ').where(_digits.hasMatch).join(' ');

  /// The same guide id on both sides, when few channels carry it (event
  /// slots share one by the dozen) and no number in the names disagrees.
  void _byGuide(List<int> list) {
    final carried = <String, int>{};
    for (final c in input.a) {
      if (c.guide case final g?) carried[g] = (carried[g] ?? 0) + 1;
    }
    final by = <String, List<int>>{};
    for (var i = 0; i < input.b.length; i++) {
      if (input.b[i].guide case final g?) (by[g] ??= []).add(i);
    }
    for (final i in list) {
      final g = input.a[i].guide;
      if (g == null || !_plainA(i) || carried[g]! > 8) continue;
      final all = by[g];
      if (all == null || all.length > 8) continue;
      final ka = _keysOf(i).first;
      var best = -1, bestScore = -1 << 30;
      for (final b in all) {
        if (!_plainB(b) ||
            !_sameCountry(ka, _b[b], i, b) ||
            _numbers(ka) != _numbers(_b[b])) {
          continue;
        }
        final s = _score(i, b, ka, _b[b]) + (ka.sharesWord(_b[b]) ? 50 : 0);
        if (s > bestScore) {
          best = b;
          bestScore = s;
        }
      }
      if (best >= 0) _pair(i, best, near: ka.base != _b[best].base);
    }
  }

  static final _signed = RegExp(r'[(\[/]\s*([KW][A-Z]{2,3}|C[BFHIJK][A-Z]{2})'
      r'(?:[-\s]?(?:TV|DT|CD|LD|LP|D)\d*)?\s*[)\](/]');
  static final _bareSign =
      RegExp(r'\b([KW][A-Z]{3})\s+(?:ABC|CBS|NBC|FOX|CW|PBS)\b');
  static final _network = RegExp(
      r'\b(ABC|CBS|NBC|FOX|CW|PBS|ION|MYTV|MY|TELEMUNDO|UNIVISION|UNIMAS|'
      r'CBC|CTV|CITY|GLOBAL)\b');

  static String? _signOf(String name) {
    final sign = (_signed.firstMatch(name) ?? _bareSign.firstMatch(name))?[1];
    return sign == 'WEST' ? null : sign;
  }

  static Set<String> _networksOf(String name) =>
      {for (final m in _network.allMatches(name)) m[1]!};

  /// US and Canadian stations by call sign: `BALTIMORE NBC 11 (WBAL)` is
  /// `US: NBC 11 (WBAL) BALTIMORE`. One station can carry two networks: the
  /// names must agree on one.
  void _byCallSign(List<int> list) {
    bool here(String? region) =>
        region == null || region == 'US' || region == 'CA';
    final by = <String, List<int>>{};
    for (var i = 0; i < input.b.length; i++) {
      if (!_plainB(i) || !here(_b[i].region)) continue;
      if (_signOf(input.b[i].source) case final s?) (by[s] ??= []).add(i);
    }
    if (by.isEmpty) return;
    for (final i in list) {
      if (!_plainA(i)) continue;
      final ka = _keysOf(i).first;
      final all = here(ka.region) ? by[_signOf(input.a[i].source)] : null;
      if (all == null) continue;
      final networks = _networksOf(input.a[i].source);
      final mine = ka.base.split(' ').toSet();
      var best = -1, bestScore = -1 << 30;
      for (final b in all) {
        if (!_plainB(b)) continue;
        final theirs = _networksOf(input.b[b].source);
        if (networks.isNotEmpty &&
            theirs.isNotEmpty &&
            networks.intersection(theirs).isEmpty) {
          continue;
        }
        final both = _b[b].base.split(' ').where(mine.contains).length;
        final s = _score(i, b, ka, _b[b]) + both * 20;
        if (s > bestScore) {
          best = b;
          bestScore = s;
        }
      }
      if (best >= 0) _pair(i, best);
    }
  }

  /// One long word written a little differently (`BUNSLIGA`, `HIGHLIGHT`),
  /// everything else the same, and only one channel it can be.
  void _oneWordOff(List<int> list) {
    Iterable<(String, String)> holes(LikeKey k) sync* {
      final words = k.base.split(' ');
      for (var i = 0; i < words.length; i++) {
        if (words[i].length < 6) continue;
        yield (
          [...words.take(i), ...words.skip(i + 1), '*'].join(' '),
          words[i]
        );
      }
    }

    final wanted = <String>{
      for (final i in list)
        if (_plainA(i))
          for (final k in _keysOf(i))
            for (final (rest, _) in holes(k)) rest
    };
    final by = <String, List<(int, LikeKey, String)>>{};
    for (var b = 0; b < input.b.length; b++) {
      if (!_plainB(b)) continue;
      for (final k in _bKeys[b]) {
        for (final (rest, word) in holes(k)) {
          if (wanted.contains(rest)) (by[rest] ??= []).add((b, k, word));
        }
      }
    }
    for (final i in list) {
      if (!_plainA(i)) continue;
      for (final ka in _keysOf(i)) {
        var best = -1, bestScore = -1 << 30;
        final meant = <String>{};
        for (final (rest, word) in holes(ka)) {
          for (final (b, k, other)
              in by[rest] ?? const <(int, LikeKey, String)>[]) {
            if (!_plainB(b) || !_sameCountry(ka, k, i, b)) continue;
            // A single word has only itself to go by.
            final short = math.min(word.length, other.length);
            final far = rest != '*' ? short ~/ 4 : (short < 8 ? 0 : 1);
            if (!_within(word, other, math.min(far, 2))) continue;
            meant.add('${k.region}|${k.base}');
            final s = _score(i, b, ka, k);
            if (s > bestScore) {
              best = b;
              bestScore = s;
            }
          }
        }
        if (meant.length != 1) continue;
        _pair(i, best, near: true);
        break;
      }
    }
  }

  /// [a] becomes [b] with at most [far] letters added, dropped or changed.
  static bool _within(String a, String b, int far) {
    if ((a.length - b.length).abs() > far) return false;
    var row = [for (var j = 0; j <= b.length; j++) j];
    for (var i = 1; i <= a.length; i++) {
      final next = [i];
      for (var j = 1; j <= b.length; j++) {
        next.add(math.min(math.min(row[j], next[j - 1]) + 1,
            row[j - 1] + (a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1) ? 0 : 1)));
      }
      row = next;
    }
    return row.last <= far;
  }

  /// A country's group with the neighbours' channels in it (`RAI 1` under
  /// Switzerland), and tags that mean a language (`BANDAMAX (ES)`, which is
  /// Mexican): the same name in another country, when B has none in A's.
  void _fromNextDoor(List<int> list) {
    final by = <String, List<(int, LikeKey)>>{};
    for (var b = 0; b < input.b.length; b++) {
      if (input.b[b].event || input.b[b].separator) continue;
      for (final k in _bKeys[b]) {
        if (k.region != null && k.base.length > 2) {
          (by[k.base] ??= []).add((b, k));
        }
      }
    }
    final seen = <String, Map<String, int>>{};
    for (final second in [false, true]) {
      for (final i in list) {
        if (!_plainA(i)) continue;
        for (final ka in _keysOf(i)) {
          final land = _regionOfA(ka);
          final all = by[ka.base];
          if (land == null ||
              all == null ||
              ka.noise.any((w) => w.startsWith('@')) ||
              all.any((e) => LikeKey.fits(land, e.$2.region!))) {
            continue;
          }
          final lands = <String, List<(int, LikeKey)>>{};
          for (final e in all) {
            if (!_plainB(e.$1)) continue;
            if (ka.tagged && !LikeKey.kin(land, e.$2.region!)) continue;
            (lands[e.$2.region!] ??= []).add(e);
          }
          if (lands.isEmpty) continue;
          final votes = seen[input.a[i].group] ??= {};
          var to = lands.keys.first;
          if (lands.length > 1) {
            if (!second) continue;
            final total = lands.values.fold<int>(0, (n, l) => n + l.length);
            final many = lands.keys
                .reduce((x, y) => lands[y]!.length > lands[x]!.length ? y : x);
            final known = lands.keys.toList()
              ..sort((x, y) => (votes[y] ?? 0).compareTo(votes[x] ?? 0));
            final first = votes[known[0]] ?? 0, next = votes[known[1]] ?? 0;
            if (first >= 3 && first * 2 >= next * 3) {
              to = known[0];
            } else if (lands[many]!.length * 100 >= total * 60) {
              to = many;
            } else {
              continue;
            }
          } else if (!ka.base.contains(' ') &&
              ka.base.length < 6 &&
              (votes[to] ?? 0) < 3) {
            // One short word (`FOX`): any country has one.
            continue;
          }
          var best = -1, bestScore = -1 << 30;
          for (final (b, k) in lands[to]!) {
            final s = _score(i, b, ka, k);
            if (s > bestScore) {
              best = b;
              bestScore = s;
            }
          }
          votes[to] = (votes[to] ?? 0) + 1;
          _pair(i, best, near: true);
          break;
        }
      }
    }
  }

  /// A lists a channel in two groups and B has it once: it goes in both.
  void _listedTwice() {
    final first = <String, int>{};
    // Without a country: the only one of that name, null when there are two.
    final only = <String, int?>{};
    void keep(String? region, String words, int i) {
      if (words.isEmpty) return;
      first.putIfAbsent('$region|$words', () => i);
      final was = only.putIfAbsent(words, () => i);
      if (was != null && _b[aTo[was]!].region != _b[aTo[i]!].region) {
        only[words] = null;
      }
    }

    int? find(String? region, String words) => words.isEmpty
        ? null
        : first['$region|$words'] ?? (region == null ? only[words] : null);

    for (var i = 0; i < input.a.length; i++) {
      if (aTo[i] == null || !_plain(input.a[i])) continue;
      // Its own country, and the one of the channel it turned out to be:
      // `TSN 1` under Sports is the `TSN 1` under Canada.
      for (final k in _keysOf(i)) {
        for (final r in {_regionOfA(k), _b[aTo[i]!].region}) {
          keep(r, k.base, i);
          keep(r, k.loose, i);
        }
      }
    }
    for (var i = 0; i < input.a.length; i++) {
      if (aTo[i] != null || !_plain(input.a[i])) continue;
      for (final k in _keysOf(i)) {
        final x = find(_regionOfA(k), k.base) ?? find(_regionOfA(k), k.loose);
        if (x == null || !LikeKey.noiseFits(k, _keysOf(x).first)) continue;
        _twin[i] = x;
        break;
      }
    }
  }

  static bool _plain(LikeChannel c) => !c.hidden && !c.event && !c.separator;

  /// What each channel that wasn't found might be, for somebody who can
  /// tell (an AI app): B's names that share its rarest words.
  Map<String, List<String>> _maybe(List<int> missing) {
    final by = <String, List<int>>{};
    for (var b = 0; b < input.b.length; b++) {
      if (!_plainB(b)) continue;
      for (final w in {for (final k in _bKeys[b]) ...k.base.split(' ')}) {
        if (w.length > 1) (by[w] ??= []).add(b);
      }
    }
    final out = <String, List<String>>{};
    for (final i in missing) {
      final ka = _keysOf(i).last;
      final mine = {
        for (final w in ka.base.split(' '))
          if (w.length > 1) w
      };
      final rare = [
        for (final w in mine)
          if (by[w] case final l? when l.length <= 400) l
      ]..sort((x, y) => x.length.compareTo(y.length));
      final scores = <int, int>{};
      for (final l in rare.take(3)) {
        for (final b in l) {
          if (scores.containsKey(b)) continue;
          final theirs = _bKeys[b].last.base.split(' ').toSet();
          final both = theirs.where(mine.contains).toList();
          // One word is enough when hardly anything else has it.
          if (both.length * 2 < mine.length && l.length > 20) continue;
          // The rarer the word they share, the more it says.
          final shared = both.fold<int>(0, (sum, w) {
            final n = by[w]?.length ?? 0;
            return sum +
                (n <= 5
                    ? 90
                    : n <= 40
                        ? 60
                        : 30);
          });
          scores[b] = shared -
              (theirs.length - both.length) * 10 +
              (_sameCountry(ka, _bKeys[b].last, i, b) ? 30 : 0) +
              (_told(i, b) ? 50 : 0);
        }
      }
      if (scores.isEmpty) continue;
      final best = scores.keys.toList()
        ..sort((x, y) => scores[y]!.compareTo(scores[x]!));
      final names = <String>{};
      out[input.a[i].id] = [
        for (final b in best.take(12))
          if (names.add(_bKeys[b].last.base)) input.b[b].id
      ].take(3).toList();
    }
    return out;
  }

  // --- what becomes of the groups ------------------------------------------

  LikePlan layout({required bool hideRest}) {
    final a = input.a, b = input.b;
    final plan = LikePlan(hideRest: hideRest)..loose.addAll(loose);
    final aHidden = {for (final g in input.aGroups) g.title: g.hidden};
    final copyOf = _copies();

    final lost = <int>[];
    for (var i = 0; i < a.length; i++) {
      if (a[i].hidden) continue;
      final to = aTo[i];
      if (to != null) plan.pairs[a[i].id] = b[to].id;
      if (a[i].event) {
        plan.slots++;
        if (to != null) {
          plan.slotsFound++;
        } else if (!a[i].quiet) {
          plan.missingSlots[a[i].group] =
              (plan.missingSlots[a[i].group] ?? 0) + 1;
        }
        continue;
      }
      if (a[i].separator && to == null) continue;
      plan.wanted++;
      if (to != null || _twin.containsKey(i)) {
        plan.found++;
      } else if (!a[i].quiet) {
        lost.add(i);
        plan.missing.add((id: a[i].id, name: a[i].name, group: a[i].group));
      }
    }
    if (input.suggest) {
      plan.maybe.addAll(_maybe(lost));
      for (var i = 0; i < a.length; i++) {
        if (a[i].hidden || a[i].quiet) continue;
        final to = aTo[i];
        final was = plan.groups[a[i].group];
        final from = was?.from ?? <String, int>{};
        if (to != null) from[b[to].group] = (from[b[to].group] ?? 0) + 1;
        plan.groups[a[i].group] = (
          found: (was?.found ?? 0) + (to != null || _twin[i] != null ? 1 : 0),
          of: (was?.of ?? 0) + 1,
          from: from,
        );
      }
    }

    final members = <String, List<int>>{};
    for (var i = 0; i < b.length; i++) {
      (members[b[i].group] ??= []).add(i);
    }
    final keepsRest = _nameGroups(plan, members, copyOf);

    // Every group of B under the name it has afterwards: its own when it
    // doesn't become one of A's.
    final homes = plan.titles
      ..addAll({
        for (final g in input.bGroups)
          g.title: plan.groupNames[g.title] ??
              (aHidden.containsKey(g.shown) ? g.title : g.shown)
      });
    String homeOf(int i) => homes[b[i].group] ?? b[i].group;

    final inGroup = <String, List<int>>{};
    final placed = List.filled(b.length, false);
    void put(int i, String title) {
      placed[i] = true;
      plan.placed.add(b[i].id);
      if (homeOf(i) != title) plan.moves[b[i].id] = title;
      (inGroup[title] ??= []).add(i);
    }

    final copies = <int, List<int>>{};
    for (var i = 0; i < b.length; i++) {
      if (copyOf[i] case final x?) (copies[x] ??= []).add(i);
    }
    final twice = <(int, String)>{};
    for (var x = 0; x < a.length; x++) {
      if (_twin[x] case final first?
          when !a[x].own && !(aHidden[a[x].group] ?? false)) {
        final b = aTo[first]!;
        if ((a[first].own || a[first].group != a[x].group) &&
            twice.add((b, a[x].group))) {
          (inGroup[a[x].group] ??= []).add(b);
        }
      }
      final to = aTo[x];
      if (to == null || (hideRest && a[x].hidden)) continue;
      final id = b[to].id;
      if (!a[x].own) {
        put(to, a[x].group);
      } else if (!a[x].hidden) {
        placed[to] = true;
        plan.placed.add(id);
        plan.ownMoves[id] = a[x].group;
      }
      if (a[x].hidden) {
        if (!(aHidden[a[x].group] ?? false)) plan.hide.add(id);
        continue;
      }
      plan.show.add(id);
      _rename(plan, x, to);
      final others = copies[x];
      if (others == null) continue;
      others.sort((m, n) => _b[n].rank.compareTo(_b[m].rank));
      if (plan.names.containsKey(id)) {
        plan.backups[id] = [for (final i in others.take(3)) b[i].id];
      }
      if (hideRest || a[x].own) continue;
      for (final i in others) {
        put(i, a[x].group);
      }
    }

    // What is left of each group.
    for (final g in input.bGroups) {
      final all = members[g.title] ?? const <int>[];
      final left = [
        for (final i in all)
          if (!placed[i]) i
      ];
      final to = plan.groupNames[g.title];
      if (to == null) {
        if (hideRest) plan.hideGroups.add(homes[g.title]!);
        if (!g.hidden && left.length == all.length) {
          plan.leftGroups[g.shown] =
              (plan.leftGroups[g.shown] ?? 0) + all.length;
        }
      } else if (hideRest &&
          !keepsRest.contains(g.title) &&
          !(aHidden[to] ?? false)) {
        plan.hide.addAll([
          for (final i in left)
            if (!b[i].keep) b[i].id
        ]);
      }
    }

    final becomes = plan.groupNames.values.toSet();
    for (final g in input.aGroups) {
      final list = inGroup[g.title];
      if (list == null && !becomes.contains(g.title)) continue;
      if (list != null) {
        final again = [
          for (final i in list)
            if (twice.contains((i, g.title))) i
        ];
        // Nothing of its own there: the group wouldn't exist.
        if (again.length == list.length && !becomes.contains(g.title)) continue;
        for (final i in again) {
          (plan.copies[b[i].id] ??= []).add(g.title);
        }
      }
      plan.groupOrder.add(g.title);
      (g.hidden ? plan.hideGroups : plan.showGroups).add(g.title);
      if (list != null && list.length > 1) {
        plan.order[g.title] = [for (final i in list) b[i].id];
      }
    }
    plan.hideGroups.removeAll(plan.showGroups);

    final wasHidden = {for (final g in input.bGroups) g.title: g.hidden};
    for (var i = 0; i < b.length; i++) {
      final id = b[i].id;
      if (b[i].hidden || plan.show.contains(id)) continue;
      final title = plan.moves[id] ?? homeOf(i);
      if (plan.hide.contains(id) ||
          plan.hideGroups.contains(title) ||
          ((wasHidden[b[i].group] ?? false) &&
              !plan.showGroups.contains(title))) {
        plan.hidden++;
      }
    }
    return plan;
  }

  /// B's channels without a pair that are another quality of one with a
  /// pair: they go where that one goes. Index -> A's index.
  List<int?> _copies() {
    final a = input.a, b = input.b;
    final family = <String, int>{};
    for (var i = 0; i < a.length; i++) {
      final to = aTo[i];
      if (to == null || a[i].hidden || a[i].event || a[i].separator) continue;
      if (_b[to].base.isEmpty) continue;
      family.putIfAbsent('${_b[to].region}|${_b[to].base}', () => i);
    }
    return [
      for (var i = 0; i < b.length; i++)
        _plainB(i) ? family['${_b[i].region}|${_b[i].base}'] : null
    ];
  }

  /// Which of B's groups become one of A's ([LikePlan.groupNames]): the one
  /// of the same name (or that somebody said it is), else the one that more
  /// than half of its channels belong in. When the others are hidden: a
  /// third, for both. The rest are emptied
  /// channel by channel ([LikePlan.moves]). Returns the groups named as (or
  /// said to be) one of A's that was hardly found: its channels are probably
  /// among those not recognized, so nothing in them is hidden, unless that
  /// leaves far more than A has.
  Set<String> _nameGroups(
      LikePlan plan, Map<String, List<int>> members, List<int?> copyOf) {
    final a = input.a, b = input.b;
    final brings = <String, Map<String, int>>{};
    for (final g in input.bGroups) {
      final counts = <String, int>{};
      for (final i in members[g.title] ?? const <int>[]) {
        final x = bTo[i] ?? copyOf[i];
        if (x == null || a[x].own || (plan.hideRest && a[x].hidden)) continue;
        counts[a[x].group] = (counts[a[x].group] ?? 0) + 1;
      }
      brings[g.title] = counts;
    }

    final named = _sameNames();
    // What somebody said comes first; said of two, the one more of its
    // channels are in.
    final said = <String, String>{};
    for (final e in _groupsHere.entries) {
      // The viewer's own groups take channels, no group becomes one.
      if (!_aGroup.containsKey(e.key)) continue;
      for (final t in e.value) {
        final counts = brings[t];
        if (counts == null) continue;
        final other = said[t];
        if (other == null || (counts[e.key] ?? 0) > (counts[other] ?? 0)) {
          said[t] = e.key;
        }
      }
    }
    named.addAll(said);
    final size = <String, int>{}, found = <String, int>{};
    for (var x = 0; x < a.length; x++) {
      if (a[x].own || a[x].hidden || a[x].separator) continue;
      size[a[x].group] = (size[a[x].group] ?? 0) + 1;
      if (aTo[x] != null || _twin.containsKey(x)) {
        found[a[x].group] = (found[a[x].group] ?? 0) + 1;
      }
    }
    final rest = <String, List<String>>{}, left = <String, int>{};
    for (final g in input.bGroups) {
      final all = members[g.title]?.length ?? 0;
      final counts = brings[g.title]!;
      var to = named[g.title];
      if (to != null) {
        if ((found[to] ?? 0) * 3 < (size[to] ?? 0)) {
          (rest[to] ??= []).add(g.title);
          left[to] = (left[to] ?? 0) +
              all -
              counts.values.fold<int>(0, (sum, n) => sum + n);
        }
      } else if (counts.isNotEmpty) {
        final top = counts.entries.reduce((x, y) => y.value > x.value ? y : x);
        // Where the rest stays it would sit in A's group: more than half.
        if (plan.hideRest ? top.value * 3 >= all : top.value * 2 > all) {
          to = top.key;
        }
      }
      if (to != null) plan.groupNames[g.title] = to;
    }
    final keepsRest = {
      for (final e in rest.entries)
        if (left[e.key]! <= size[e.key]! * 3) ...e.value
    };
    if (plan.hideRest) {
      // Mostly things A doesn't have: its few channels leave and the group
      // is hidden, not thousands of channels one by one.
      for (final g in input.bGroups) {
        final to = plan.groupNames[g.title];
        final all = members[g.title] ?? const <int>[];
        if (to == null ||
            to == g.title ||
            to == g.shown ||
            keepsRest.contains(g.title) ||
            (brings[g.title]![to] ?? 0) * 3 >= all.length ||
            all.any((i) => b[i].keep)) {
          continue;
        }
        plan.groupNames.remove(g.title);
      }
    }
    return keepsRest;
  }

  void _rename(LikePlan plan, int x, int to) {
    final a = input.a[x], b = input.b[to];
    if (a.event || b.event || a.separator) return;
    var name = a.name;
    // A's name says `4K`, B's copy is HD: it keeps its own quality.
    if (_a[x].quality.isNotEmpty && _a[x].quality != _b[to].quality) {
      name = LikeKey.nameWithQuality(name, _b[to].quality);
    }
    if (name != b.name) plan.names[b.id] = name;
  }

  /// B's groups named like one of A's: `US| SPORTS` / `US | Sports`. A name
  /// without a country fits only when a single group on each side can be
  /// meant.
  Map<String, String> _sameNames() {
    final out = <String, String>{};
    final taken = <String>{};
    // The very same title first (a second run, or a group nobody touched).
    final titles = {for (final g in input.aGroups) g.title};
    for (final g in input.bGroups) {
      if (titles.contains(g.title)) {
        out[g.title] = g.title;
        taken.add(g.title);
      }
    }
    void look(
        String Function(LikeKey) keyOf, bool Function(LikeKey, LikeKey) ok,
        {bool many = false}) {
      final by = <String, List<String>>{};
      for (final g in input.aGroups) {
        if (taken.contains(g.title)) continue;
        final key = keyOf(_aGroup[g.title]!);
        if (key.isNotEmpty) (by[key] ??= []).add(g.title);
      }
      final wants = <String, List<String>>{};
      for (final g in input.bGroups) {
        if (out.containsKey(g.title)) continue;
        final k = _bGroup[g.title]!;
        final fits = [
          for (final t in by[keyOf(k)] ?? const <String>[])
            if (ok(k, _aGroup[t]!)) t
        ];
        if (fits.length == 1) (wants[fits.single] ??= []).add(g.title);
      }
      for (final e in wants.entries) {
        if (!many && e.value.length > 1) continue;
        for (final t in e.value) {
          out[t] = e.key;
        }
        taken.add(e.key);
      }
    }

    look((k) => k.base, (x, y) => x.region != null && x.region == y.region,
        many: true);
    look((k) => k.base, LikeKey.sameCountry);
    look((k) => k.loose,
        (x, y) => LikeKey.sameCountry(x, y) && LikeKey.noiseFits(x, y));
    return out;
  }
}

// --- Movies / TV Shows categories ------------------------------------------

/// A Movies / TV Shows category: the provider's name, and the one shown.
class LikeCategory {
  const LikeCategory(this.title, {String? shown, this.hidden = false})
      : shown = shown ?? title;

  final String title;
  final String shown;
  final bool hidden;
}

/// What to do to B's categories of one tab.
class LikeCategoryPlan {
  LikeCategoryPlan({required this.hideRest});

  final bool hideRest;

  /// B's category -> the name shown.
  final Map<String, String> names = {};

  /// B's categories in A's order; its others follow.
  final List<String> order = [];
  final Set<String> hide = {};
  final Set<String> show = {};

  /// A's shown categories B has nothing like, and B's that A doesn't have.
  final List<String> missing = [];
  final List<String> left = [];
  int wanted = 0;
  int found = 0;

  /// B's categories shown now and hidden by this plan.
  int hidden = 0;
  bool get poor => wanted > 0 && found * 100 < wanted * 40;
}

/// [same]: for a category of B, the category of A that holds the same
/// titles (one provider, two accounts).
({LikeCategoryPlan clean, LikeCategoryPlan keep}) planLikeCategories(
    List<LikeCategory> a, List<LikeCategory> b,
    {Map<String, String> same = const {}}) {
  final ka = [for (final c in a) LikeKey.of(c.shown)];
  final kb = [for (final c in b) LikeKey.of(c.title)];
  final aTo = List<int?>.filled(a.length, null);
  final bTo = List<int?>.filled(b.length, null);
  final indexA = {for (var i = 0; i < a.length; i++) a[i].title: i};

  // The same titles inside say more than a name.
  for (var i = 0; i < b.length; i++) {
    final at = indexA[same[b[i].title]];
    if (at == null) continue;
    bTo[i] = at;
    aTo[at] ??= i;
  }
  void look(
      String Function(LikeKey) keyOf, bool Function(LikeKey, LikeKey) ok) {
    final by = <String, List<int>>{};
    for (var i = 0; i < b.length; i++) {
      if (bTo[i] == null) (by[keyOf(kb[i])] ??= []).add(i);
    }
    for (var x = 0; x < a.length; x++) {
      if (aTo[x] != null) continue;
      final key = keyOf(ka[x]);
      if (key.isEmpty) continue;
      final fits = [
        for (final i in by[key] ?? const <int>[])
          if (bTo[i] == null && ok(ka[x], kb[i])) i
      ];
      // Two countries' "Action": which one A means can't be told.
      if (fits.isEmpty || {for (final i in fits) kb[i].region}.length > 1) {
        continue;
      }
      aTo[x] = fits.first;
      bTo[fits.first] = x;
    }
  }

  look((k) => '${k.quality}|${k.base}',
      (x, y) => x.region == y.region && x.base.isNotEmpty);
  look((k) => k.base, (x, y) => x.region == y.region);
  look((k) => k.base, LikeKey.sameCountry);
  look((k) => k.loose,
      (x, y) => LikeKey.sameCountry(x, y) && LikeKey.noiseFits(x, y));
  look((k) => k.compact, LikeKey.sameCountry);

  LikeCategoryPlan layout(bool hideRest) {
    final plan = LikeCategoryPlan(hideRest: hideRest);
    final others = <int, List<int>>{};
    for (var i = 0; i < b.length; i++) {
      if (bTo[i] case final x?) (others[x] ??= []).add(i);
    }
    for (var x = 0; x < a.length; x++) {
      if (!a[x].hidden) plan.wanted++;
      final first = aTo[x];
      if (first == null) {
        if (!a[x].hidden) plan.missing.add(a[x].shown);
        continue;
      }
      if (!a[x].hidden) plan.found++;
      for (final i in {first, ...?others[x]}) {
        plan.order.add(b[i].title);
        (a[x].hidden ? plan.hide : plan.show).add(b[i].title);
      }
      // One name, one category: the others that hold its titles keep
      // theirs.
      plan.names[b[first].title] = a[x].shown;
    }
    for (var i = 0; i < b.length; i++) {
      if (bTo[i] == null) {
        if (!b[i].hidden) plan.left.add(b[i].shown);
        if (hideRest) plan.hide.add(b[i].title);
      }
      if (!b[i].hidden && plan.hide.contains(b[i].title)) plan.hidden++;
    }
    return plan;
  }

  return (clean: layout(true), keep: layout(false));
}
