// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../models/archive_models.dart';
import '../models/channel.dart';
import '../models/sports.dart';
import '../utils/app_store.dart';
import 'archive_playback_sources.dart';
import 'archive_service.dart';
import 'epg_service.dart';
import 'sports_channel_matcher.dart';
import 'storage_service.dart';

/// Settings > Sports Trak > Games from TV add-ons (owner, 2026-12-27; off by
/// default): a game's streams in the viewer's own TV add-ons
/// ([ArchiveSource.isLiveTv], Media Hub > Live TV), listed after the
/// playlists' channels in the game's menu and in the player's This game tab.
///
/// A playlist has one entry per channel; a TV add-on can have one entry per
/// GAME (both teams in its name, the start in `released`), and that entry's
/// streams are the channels. So: find the game's entries in the add-on's
/// lists ([gameEntries], Sports Trak's own matcher), then ask for their
/// streams. An add-on of plain channels works too, by the network the
/// schedule lists.
///
/// Nothing is asked before a picker opens for a game that is on (or starts
/// within the hour): the cards, V-Pulse, Multiview and recordings never use
/// these streams. No add-on is known by name. Not on iPhone / Apple TV: their
/// builds have no add-ons.
class AddonGames {
  AddonGames._();

  static final AddonGames instance = AddonGames._();

  /// Lists asked at once, and at most for one game of one add-on.
  static const _wave = 6;
  static const _mostCatalogs = 18;

  /// Entries whose streams are asked for: the game's own, then plain
  /// channels of its network.
  static const _mostEntries = 4;
  static const _mostNetworks = 3;
  static const _mostStreams = 30;

  static const _listTimeout = Duration(seconds: 12);
  static const _streamTimeout = Duration(seconds: 20);

  /// A finished lookup is shown again this long.
  static const _keep = Duration(seconds: 90);

  /// Links older than this are asked for again when picked.
  static const _linkAge = Duration(minutes: 2);

  static bool enabled(ArchiveService? hub, StorageService storage) =>
      hub != null &&
      !kAppStoreBinary &&
      !appStoreBuild &&
      storage.getSportsAddonGames() &&
      hub.hasLiveTv;

  /// Whether [game]'s pickers list add-on streams now.
  static bool offered(
          ArchiveService? hub, StorageService storage, SportsGame game) =>
      enabled(hub, storage) && isNear(game, DateTime.now());

  static bool isNear(SportsGame game, DateTime now) => switch (game.state) {
        GameState.live => true,
        GameState.post => false,
        GameState.pre => game.start.difference(now) <= const Duration(hours: 1),
      };

  final Map<String, AddonGameLookup> _lookups = {};
  final Map<String, (DateTime, Future<List<ArchiveMeta>>)> _lists = {};

  /// The game each add-on stream was opened for, by channel id.
  final Map<String, String> _gameOf = {};

  /// [game]'s streams, found once and kept for a short while. [again] asks
  /// the add-ons anew.
  AddonGameLookup lookup(
    SportsGame game, {
    required ArchiveService hub,
    required EpgService epg,
    required StorageService storage,
    bool again = false,
  }) {
    final sources = hub.liveTvSources;
    final key = [
      storage.viewerGeneration,
      SportsChannelPicks.eventKey(game),
      for (final s in sources) s.key,
    ].join('|');
    final now = DateTime.now();
    final kept = _lookups.remove(key);
    if (kept != null &&
        (kept.looking || (!again && now.difference(kept.at) < _keep))) {
      return _lookups[key] = kept;
    }
    if (again) _lists.clear();
    final lookup = AddonGameLookup._(game, now);
    _lookups[key] = lookup;
    while (_lookups.length > 6) {
      _lookups.remove(_lookups.keys.first);
    }
    unawaited(_run(lookup, sources, hub, epg, storage));
    return lookup;
  }

  Future<void> _run(AddonGameLookup lookup, List<ArchiveSource> sources,
      ArchiveService hub, EpgService epg, StorageService storage) async {
    final watch = Stopwatch()..start();
    final picks = SportsChannelPicks.load(storage);
    await Future.wait([
      for (final source in sources)
        () async {
          try {
            await _ask(lookup, source, hub, epg, picks);
          } catch (e) {
            debugPrint('AddonGames: source=${source.key} failed '
                '${e.runtimeType}');
          }
        }(),
    ]);
    lookup._finish();
    debugPrint('AddonGames: ${SportsChannelPicks.eventKey(lookup.game)} '
        'sources=${sources.length} entries=${lookup._entries} '
        'streams=${lookup.streams.length} ms=${watch.elapsedMilliseconds}');
  }

  Future<void> _ask(AddonGameLookup lookup, ArchiveSource source,
      ArchiveService hub, EpgService epg, SportsChannelPicks picks) async {
    final game = lookup.game;
    final plan =
        gameCatalogs(source.catalogs, game).take(_mostCatalogs).toList();
    final metas = <String, ArchiveMeta>{};
    var found = const <(ArchiveMeta, ChannelMatch)>[];
    for (var at = 0; at < plan.length; at += _wave) {
      final lists = await Future.wait([
        for (final c in plan.skip(at).take(_wave)) _list(hub, source, c),
      ]);
      for (final list in lists) {
        for (final m in list) {
          metas[m.id] ??= m;
        }
      }
      found = await gameEntries(metas.values, game, epg, picks);
      if (found.any((f) => f.$2.gameEvidence)) break;
    }
    final entries = [
      ...found.where((f) => f.$2.gameEvidence).take(_mostEntries),
      ...found.where((f) => !f.$2.gameEvidence).take(_mostNetworks),
    ];
    if (entries.isEmpty) return;
    lookup._entries += entries.length;
    final answers = await Future.wait([
      for (final (meta, _) in entries)
        hub
            .liveStreamsOf(source, meta)
            .timeout(_streamTimeout)
            .catchError((Object e) {
          debugPrint('AddonGames: streams failed ${e.runtimeType}');
          return const <ArchiveStreamOption>[];
        }),
    ]);
    final own = entries.where((e) => e.$2.gameEvidence).length;
    final rows = <AddonGameStream>[];
    for (final (i, options) in answers.indexed) {
      final (meta, match) = entries[i];
      final titles = streamTitles([for (final o in options) o.stream]);
      final entryName = cleanText(meta.name);
      final seen = <String, int>{};
      for (final (n, option) in options.indexed) {
        if (rows.length >= _mostStreams) break;
        final title = titles[n].isEmpty ? entryName : titles[n];
        final label = '${option.stream.name}|${option.stream.title}';
        final copy = seen[label] = (seen[label] ?? 0) + 1;
        rows.add(AddonGameStream(
          source: source,
          meta: meta,
          option: option,
          at: DateTime.now(),
          title: title,
          subtitle: [
            source.name.trim(),
            // Which channel it is, or which of several entries.
            if ((!match.gameEvidence || own > 1) && entryName != title)
              entryName,
            ...archiveStreamFormats(option)
                .where((f) => !title.toLowerCase().contains(f.toLowerCase())),
          ].where((s) => s.isNotEmpty).join(' · '),
          channel: hub.liveStreamChannel(source, meta,
              name: title, group: source.name.trim(), variant: '$label|$copy'),
        ));
      }
    }
    lookup._add(rows);
  }

  /// One list of an add-on, shared by the games looked up around the same
  /// time. Empty when the add-on doesn't answer.
  Future<List<ArchiveMeta>> _list(
      ArchiveService hub, ArchiveSource source, ArchiveCatalog catalog) {
    final now = DateTime.now();
    _lists.removeWhere((_, v) => now.difference(v.$1) >= _keep);
    return (_lists['${source.key}|${catalog.wire}|${catalog.slug}'] ??= (
      now,
      hub
          .liveCatalog(source, catalog)
          .timeout(_listTimeout)
          .catchError((Object e) {
        debugPrint('AddonGames: list failed ${e.runtimeType}');
        return const <ArchiveMeta>[];
      })
    ))
        .$2;
  }

  /// [stream]'s channel with its address, ready to play; null when it can't
  /// be opened.
  Future<Channel?> open(
      AddonGameStream stream, SportsGame game, ArchiveService hub) async {
    try {
      final option = DateTime.now().difference(stream.at) > _linkAge
          ? await _fresh(stream, hub)
          : stream.option;
      final channel =
          await ArchiveService.withLiveStream(stream.channel, option);
      if (channel.url.isEmpty) return null;
      _gameOf.remove(channel.id);
      _gameOf[channel.id] = SportsChannelPicks.eventKey(game);
      while (_gameOf.length > 32) {
        _gameOf.remove(_gameOf.keys.first);
      }
      return channel;
    } catch (e) {
      debugPrint('AddonGames: open failed ${e.runtimeType}');
      return null;
    }
  }

  /// [stream] with the link the add-on gives now; the one it had when it
  /// doesn't answer or no longer lists it.
  Future<ArchiveStreamOption> _fresh(
      AddonGameStream stream, ArchiveService hub) async {
    try {
      final options = await hub
          .liveStreamsOf(stream.source, stream.meta)
          .timeout(_streamTimeout);
      final i = archiveCurrentStreamIndex(options, stream.option);
      return i < 0 ? stream.option : options[i];
    } catch (e) {
      debugPrint('AddonGames: new link failed ${e.runtimeType}');
      return stream.option;
    }
  }

  /// The game on [channel]: the one an add-on stream was opened for, else
  /// [gameOnChannel]'s answer.
  ({SportsGame game, List<ChannelMatch> sources})? gameOn(Channel channel,
      Iterable<SportsGame> games, Map<String, List<ChannelMatch>> matches) {
    final key = _gameOf[channel.id];
    if (key == null) return gameOnChannel(channel, games, matches);
    for (final g in games) {
      if (isFor(channel, g)) {
        return (game: g, sources: matches[key] ?? const []);
      }
    }
    return null;
  }

  /// [channel] is a stream opened for [game].
  bool isFor(Channel channel, SportsGame game) =>
      _gameOf[channel.id] == SportsChannelPicks.eventKey(game);

  @visibleForTesting
  void debugReset() {
    _lookups.clear();
    _lists.clear();
    _gameOf.clear();
  }

  // ------------------------------------------------------------ the entries

  static const _sportWords = <String, List<String>>{
    'soccer': ['soccer', 'football', 'futbol'],
    'football': ['football', 'nfl', 'ncaa', 'ncaaf', 'college', 'cfl'],
    'basketball': ['basketball', 'nba', 'wnba', 'ncaa', 'college'],
    'baseball': ['baseball', 'mlb'],
    'hockey': ['hockey', 'nhl', 'pwhl'],
    'racing': ['racing', 'motorsport', 'motorsports', 'motor', 'f1', 'nascar'],
    'mma': ['mma', 'ufc', 'fight', 'fights', 'fighting', 'combat', 'ppv'],
    'boxing': ['boxing', 'fight', 'fights', 'fighting', 'combat', 'ppv'],
    'wrestling': ['wrestling', 'wwe', 'aew', 'fight', 'combat', 'ppv'],
    'rugby-league': ['rugby', 'nrl'],
    'australian-football': ['afl', 'football'],
  };

  static final _notLive = RegExp(' (?:replays?|highlights?|recaps?|vod|'
      'on demand|archives?|classics?|full (?:match|game)(?:e?s)?) ');
  static final _liveWords =
      RegExp(' (?:live|now|today|events?|games?|match(?:es)?|fixtures?) ');
  static final _soon = RegExp(' (?:upcoming|soon|next|later) ');

  /// The add-on's lists worth asking for [game], the likeliest first: its
  /// sport's and the live ones, then everything else. Never replays, nor a
  /// list that needs a search.
  @visibleForTesting
  static List<ArchiveCatalog> gameCatalogs(
      List<ArchiveCatalog> all, SportsGame game) {
    final sport = game.league.sport;
    final words = [
      for (final w in _sportWords[sport] ?? [sport]) ' $w ',
      sportsNormalize(game.league.shortName),
    ];
    int? rank(ArchiveCatalog c) {
      if (c.searchOnly || c.wireType == null) return null;
      final name = sportsNormalize('${c.id} ${c.name}');
      if (_notLive.hasMatch(name)) return null;
      if (c.homeHidden) return 4;
      if (words.any((w) => w.trim().isNotEmpty && name.contains(w))) return 0;
      if (_soon.hasMatch(name)) return game.state == GameState.live ? 2 : 1;
      if (_liveWords.hasMatch(name)) return 1;
      return 3;
    }

    final ranked = [
      for (final (i, c) in all.indexed)
        if (rank(c) case final r?) (r, i, c),
    ]..sort((a, b) => a.$1 != b.$1 ? a.$1 - b.$1 : a.$2 - b.$2);
    return [for (final r in ranked) r.$3];
  }

  /// The [metas] that are [game], or a channel of the network showing it,
  /// found by Sports Trak's matcher on their names (never the guide: they
  /// have none). An entry with a start time must be near the game's: the
  /// same two clubs' under-13s can play the same day.
  @visibleForTesting
  static Future<List<(ArchiveMeta, ChannelMatch)>> gameEntries(
      Iterable<ArchiveMeta> metas,
      SportsGame game,
      EpgService epg,
      SportsChannelPicks picks) async {
    final byId = {
      for (final m in metas)
        if (!_otherSquad(m, game)) m.id: m,
    };
    if (byId.isEmpty) return const [];
    final matcher = SportsChannelMatcher(epg);
    await matcher.prepare([
      for (final m in byId.values)
        Channel(
            id: m.id,
            rawId: 'hublive_${m.id}',
            playlistId: '',
            name: cleanText(m.name),
            group: '',
            url: ''),
    ]);
    final found =
        await matcher.matchDay([game], picks, limit: 24, guide: false);
    final fits = <(ArchiveMeta, ChannelMatch, _Start)>[
      for (final m
          in found[SportsChannelPicks.eventKey(game)] ?? const <ChannelMatch>[])
        if (byId[m.channel.id] case final meta?)
          (meta, m, m.gameEvidence ? _startOf(meta, game) : _Start.unknown),
    ]..removeWhere((f) => f.$3 == _Start.other);
    // One that says this very time beats those that only fit the day.
    final sure = fits.any((f) => f.$3 == _Start.same);
    return [
      for (final (meta, match, start) in fits)
        if (!sure || !match.gameEvidence || start == _Start.same) (meta, match),
    ];
  }

  static _Start _startOf(ArchiveMeta meta, SportsGame game) {
    final text = meta.released;
    final at = text == null ? null : DateTime.tryParse(text)?.toUtc();
    if (at == null) return _Start.unknown;
    final gap = at.difference(game.start).abs();
    final slack = game.league.kind == SportsKind.team
        ? const Duration(minutes: 90)
        : const Duration(hours: 6);
    final end = game.end;
    if (gap <= slack ||
        (end != null && at.isAfter(game.start) && at.isBefore(end))) {
      return _Start.same;
    }
    // A plain date, sent as one or as midnight.
    final dateOnly = !text!.contains(':') || (at.hour == 0 && at.minute == 0);
    // The time the add-on made its list, sent with every entry.
    final justNow = at.difference(DateTime.now()).abs().inMinutes < 5;
    return justNow || (dateOnly && gap < const Duration(hours: 26))
        ? _Start.unknown
        : _Start.other;
  }

  static final _youth = RegExp(
      r'\b(?:u|under)[ -]?(?:1[2-9]|2[0-3])s?\b|\byouth\b|\bprimavera\b|'
      r'\breserves?\b',
      caseSensitive: false);
  static final _womens = RegExp(
      r'\bwom[ae]n|\bladies\b|\bfemen|\bf[eé]minin|\bfrauen\b|\bwnba\b|'
      r'\bnwsl\b|\bpwhl\b|\(w\)|\bw\s+(?:vs?\b|@)',
      caseSensitive: false);
  static final _mens = RegExp(r"\bmen(?:'s|s)?\b", caseSensitive: false);

  /// The entry says it is the clubs' youth or women's side, and [game]
  /// isn't.
  static bool _otherSquad(ArchiveMeta meta, SportsGame game) {
    final about = meta.description ?? '';
    final text =
        '${meta.name} ${about.substring(0, math.min(about.length, 200))}';
    final league = game.league;
    final own = '${league.id} ${league.name} ${game.home.name}';
    bool only(RegExp side) => side.hasMatch(text) && !side.hasMatch(own);
    return only(_youth) || (only(_womens) && !_mens.hasMatch(text));
  }

  // ------------------------------------------------------------- the titles

  /// Pictures and symbols add-ons put in their texts; flags stay (often the
  /// only word about the language).
  static final _symbols = RegExp(
      r'[\u{1F000}-\u{1F1E5}\u{1F200}-\u{1FAFF}\u{2300}-\u{23FF}'
      r'\u{2600}-\u{27BF}\u{2B00}-\u{2BFF}\u{FE0F}\u{200D}'
      r'\u{E0020}-\u{E007F}]',
      unicode: true);
  static final _edges = RegExp(r'^[\s\-–—:·•|]+|[\s\-–—:·•|]+$');

  static String cleanText(String text) =>
      archiveStreamLabel(text.replaceAll(_symbols, ' ')).replaceAll(_edges, '');

  static final _between = RegExp(r'\n|\s[·•]\s|\s*\|\s*');

  /// Says nothing about the channel by itself.
  static final _onlyQuality = RegExp(
      r'^(?:(?:\d{3,4}[pi]|4k|uhd|fhd|hd|sd|hevc|avc|[hx]\.?26[45]|hdr\d*\+?|'
      r'\d+(?:\.\d+)?\s?(?:fps|[km]bps)|(?:server|link|stream|source|feed)?'
      r'\s?#?\d{1,2})(?:[\s·,/-]+|$))+$',
      caseSensitive: false);

  /// What tells one entry's [streams] apart: their name and description
  /// without the parts they all share ("Direct Stream · Site | Sky Sports
  /// Main Event" is "Sky Sports Main Event"), unless a bare "1080p" is left.
  @visibleForTesting
  static List<String> streamTitles(List<ArchiveStream> streams) {
    final rows = [
      for (final s in streams)
        {
          for (final part
              in '${s.name ?? ''}\n${s.title ?? ''}'.split(_between))
            if (cleanText(part) case final p when p.isNotEmpty)
              p.toLowerCase(): p,
        },
    ];
    final whole = [for (final r in rows) r.values.join(' · ')];
    if (rows.length < 2) return whole;
    final shared =
        rows.map((r) => r.keys.toSet()).reduce((a, b) => a.intersection(b));
    final apart = [
      for (final (i, r) in rows.indexed)
        r.keys.every(shared.contains)
            ? whole[i]
            : [
                for (final e in r.entries)
                  if (!shared.contains(e.key)) e.value,
              ].join(' · '),
    ];
    return apart.any(_onlyQuality.hasMatch) ? whole : apart;
  }
}

/// What an entry's `released` says about the game's start.
enum _Start { same, unknown, other }

/// One stream a TV add-on has for a game.
class AddonGameStream {
  const AddonGameStream({
    required this.source,
    required this.meta,
    required this.option,
    required this.at,
    required this.title,
    required this.subtitle,
    required this.channel,
  });

  final ArchiveSource source;
  final ArchiveMeta meta;
  final ArchiveStreamOption option;

  /// When the add-on sent the link.
  final DateTime at;
  final String title;
  final String subtitle;

  /// Without an address: [AddonGames.open] gives the one to play. Its id
  /// stays the same when the add-on sends new links.
  final Channel channel;
}

/// The streams found for one game; notifies as each add-on answers.
class AddonGameLookup extends ChangeNotifier {
  AddonGameLookup._(this.game, this.at);

  final SportsGame game;
  final DateTime at;

  bool get looking => _looking;
  bool _looking = true;
  int _entries = 0;

  /// Each add-on's in its own order; an add-on that answers later goes after
  /// the others, so no row moves once it shows.
  List<AddonGameStream> get streams => _streams;
  List<AddonGameStream> _streams = const [];

  void _add(List<AddonGameStream> rows) {
    if (rows.isEmpty) return;
    _streams = List.unmodifiable([..._streams, ...rows]);
    notifyListeners();
  }

  void _finish() {
    _looking = false;
    notifyListeners();
  }
}
