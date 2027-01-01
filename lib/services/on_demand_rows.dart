// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'on_demand_lists.dart';

/// The rows of Movies / TV Shows in the Full picture and Slices looks, in the
/// viewer's order (owner, 2026-12-30: the Favourites row stood in one place
/// and "we can't edit then as we do in media hub"). Saved per viewer and tab
/// as ids, a hidden row as `-id`, like Home's rows; nothing saved = the usual
/// order. All stays last: its titles are read once the remote comes near.
class OnDemandRows {
  /// [saved] with every row of [usual] in it: a row that came later (a new
  /// own group) goes under the one it usually follows. Ids nothing has any
  /// more are dropped.
  OnDemandRows(List<String> saved, List<String> usual) : _usual = usual {
    for (final raw in saved) {
      final off = raw.startsWith('-');
      final id = off ? raw.substring(1) : raw;
      if (!usual.contains(id) || order.contains(id)) continue;
      order.add(id);
      if (off) hidden.add(id);
    }
    for (final (i, id) in usual.indexed) {
      if (order.contains(id)) continue;
      order.insert(i == 0 ? 0 : order.indexOf(usual[i - 1]) + 1, id);
    }
  }

  static const watchListId = 'watchlist';
  static const continueId = 'continue';
  static const forYouId = 'foryou';
  static const becauseId = 'because';
  static const newestId = 'newest';
  static const favouritesId = 'favourites';

  /// An own group's row: this and its name.
  static const ownId = 'own:';

  /// A genre's row: this and Trakt's word for it.
  static const genreId = 'genre:';

  /// Every row but All, as they stand until the viewer moves one.
  static List<String> usualFor(Iterable<String> ownGroups) => [
        // First of all (owner, 2026-12-30).
        watchListId,
        continueId,
        // The viewer's own before everybody's (`ForYou`).
        forYouId,
        becauseId,
        newestId,
        OnDemandLists.trending,
        OnDemandLists.popular,
        OnDemandLists.newReleases,
        // The viewer's own come before the many genres.
        favouritesId,
        for (final name in ownGroups) '$ownId$name',
        for (final (slug, _) in OnDemandLists.genres) '$genreId$slug',
      ];

  final List<String> _usual;
  final order = <String>[];
  final hidden = <String>{};

  Iterable<String> get visible => order.where((id) => !hidden.contains(id));

  /// What is saved; empty when nothing differs from the usual order.
  List<String> get encoded {
    final all = [for (final id in order) hidden.contains(id) ? '-$id' : id];
    final same = hidden.isEmpty &&
        Iterable<int>.generate(all.length).every((i) => all[i] == _usual[i]);
    return same ? const [] : all;
  }

  /// [by] places down (up when negative), not past the ends.
  void move(String id, int by) {
    final from = order.indexOf(id);
    if (from < 0) return;
    final to = (from + by).clamp(0, order.length - 1);
    order.insert(to, order.removeAt(from));
  }

  void toTop(String id) => move(id, -order.length);

  void setHidden(String id, bool hide) =>
      hide ? hidden.add(id) : hidden.remove(id);

  void reset() {
    hidden.clear();
    order
      ..clear()
      ..addAll(_usual);
  }
}
