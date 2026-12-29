// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../models/channel.dart';
import '../services/channel_name_events.dart';
import 'title_search.dart';

/// Leaves the event loop to frames and the remote's keys between slices of a
/// long job.
class Breather {
  final Stopwatch _watch = Stopwatch()..start();

  /// This slice took its 8 ms.
  bool get due => _watch.elapsedMilliseconds >= 8;

  Future<void> rest() async {
    await Future<void>.delayed(Duration.zero);
    _watch.reset();
  }
}

/// [names] folded for search, each with "is it an event slot"
/// ([isEventSlotName]): a background isolate's job.
List<(FoldedTitle, bool)> foldChannelNames(List<String> names) =>
    [for (final n in names) (TitleSearch.prepare(n), isEventSlotName(n))];

/// Channel names folded once for a search over every channel (Live TV
/// search, the Search page), kept with each channel object; an editor rename
/// is folded again.
///
/// Owner's Homatics, 2026-12-29: Live TV search with Search in hidden groups
/// on folded every channel of every playlist at the first word, on the
/// thread the remote's keys arrive on: over 10 s, "VesperTV isn't
/// responding", closed. A list longer than [atOnce] goes through [prepare]
/// (another isolate) and [rank] (slices).
class ChannelNames {
  /// Up to this many channels are folded and ranked where they're asked for.
  static const atOnce = 2000;
  static const _batch = 10000;

  final _names = Expando<(String, FoldedTitle, bool)>('search names');

  (String, FoldedTitle, bool)? _known(Channel c) {
    final hit = _names[c];
    return hit != null && identical(hit.$1, c.name) ? hit : null;
  }

  /// [c]'s folded name and whether it is a live event slot, folded now if
  /// need be.
  (FoldedTitle, bool) of(Channel c) {
    final known = _known(c) ??
        (_names[c] = (
          c.name,
          TitleSearch.prepare(c.name),
          c.isLive && isEventSlotName(c.name),
        ));
    return (known.$2, known.$3);
  }

  Future<void> _running = Future<void>.value();

  /// Folds the names of [all] not folded yet, off the UI isolate when they
  /// are many. One at a time: a call during another finds its names done.
  Future<void> prepare(List<Channel> all) =>
      _running = _running
          .then((_) => _prepare(all))
          .catchError((Object e) => debugPrint('SearchNames: $e'));

  Future<void> _prepare(List<Channel> all) async {
    final breather = Breather();
    final missing = <Channel>[];
    for (final c in all) {
      if (_known(c) == null) missing.add(c);
      if (breather.due) await breather.rest();
    }
    if (missing.isEmpty) return;
    if (missing.length > atOnce) {
      final watch = Stopwatch()..start();
      try {
        // In batches: handing 90,000 names over at once held the thread too.
        for (var at = 0; at < missing.length; at += _batch) {
          final some = missing.sublist(at, min(at + _batch, missing.length));
          final names = [for (final c in some) c.name];
          final folded = await compute(foldChannelNames, names);
          for (var i = 0; i < some.length; i++) {
            _names[some[i]] =
                (names[i], folded[i].$1, some[i].isLive && folded[i].$2);
            if (breather.due) await breather.rest();
          }
        }
        debugPrint('SearchNames: ${missing.length} of ${all.length} channel '
            'names ready in ${watch.elapsedMilliseconds} ms');
        return;
      } catch (e) {
        debugPrint('SearchNames: no background worker ($e)');
      }
    }
    for (final c in missing) {
      of(c);
      if (breather.due) await breather.rest();
    }
  }

  /// Channels of [all] matching [search]: best match first, the list's order
  /// within one; with [slotsLast], event slots after every other match.
  List<Channel> rankNow(List<Channel> all, TitleSearch search,
      {required bool slotsLast, int? limit}) {
    final found = _Ranked(search, slotsLast);
    for (final c in all) {
      found.add(c, of(c));
    }
    return found.list(limit);
  }

  /// [rankNow] in slices, the names [prepare]d first. Null once [stale] (the
  /// viewer typed on, or left).
  Future<List<Channel>?> rank(List<Channel> all, TitleSearch search,
      {required bool slotsLast,
      int? limit,
      required bool Function() stale}) async {
    await prepare(all);
    final breather = Breather();
    final found = _Ranked(search, slotsLast);
    for (final c in all) {
      found.add(c, of(c));
      if (breather.due) {
        await breather.rest();
        if (stale()) return null;
      }
    }
    return stale() ? null : found.list(limit);
  }
}

/// Matches by rank ([TitleSearch.rankFolded]'s 0-3, the event slots' own
/// four after them): each keeps the list's order, nothing to sort.
class _Ranked {
  _Ranked(this.search, this.slotsLast);
  final TitleSearch search;
  final bool slotsLast;
  final _found = List.generate(8, (_) => <Channel>[]);

  void add(Channel c, (FoldedTitle, bool) name) {
    final rank = search.rankFolded(name.$1);
    if (rank != null) _found[slotsLast && name.$2 ? rank + 4 : rank].add(c);
  }

  List<Channel> list(int? limit) {
    final all = _found.expand((l) => l);
    return (limit == null ? all : all.take(limit)).toList();
  }
}
