// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/on_demand_lists.dart';
import 'package:nox_iptv/services/on_demand_rows.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The order and hidden rows of Movies / TV Shows in the Full picture and
/// Slices looks (owner, 2026-12-30).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final usual = OnDemandRows.usualFor(['Netflix', 'Kids']);

  test('nothing saved: the order it always had', () {
    final rows = OnDemandRows(const [], usual);
    expect(rows.visible, usual);
    expect(rows.order.take(11), [
      'watchlist', 'continue', 'foryou', 'because', 'newest', 'trending', //
      'popular', 'new', 'favourites', 'own:Netflix', 'own:Kids'
    ]);
    expect(rows.order.length, 11 + OnDemandLists.genres.length);
    expect(rows.encoded, isEmpty);
  });

  test('moved, hidden, and back to the usual order', () {
    final rows = OnDemandRows(const [], usual)
      ..toTop('favourites')
      ..move('newest', 1)
      ..setHidden('popular', true);
    expect(rows.order.take(8), [
      'favourites', 'watchlist', 'continue', 'foryou', 'because', //
      'trending', 'newest', 'popular'
    ]);
    final back = OnDemandRows(rows.encoded, usual);
    expect(back.order, rows.order);
    expect(back.hidden, {'popular'});
    expect(back.visible, isNot(contains('popular')));
    // Not past the ends.
    back
      ..move('favourites', -1)
      ..move(back.order.last, 1);
    expect(back.order, rows.order);
    // By hand to where it was: nothing to save.
    back
      ..setHidden('popular', false)
      ..move('newest', -1)
      ..move('favourites', 8);
    expect(back.order, usual);
    expect(back.encoded, isEmpty);
    rows.reset();
    expect(rows.encoded, isEmpty);
  });

  test('a group made later goes under the row it usually follows', () {
    final saved = (OnDemandRows(const [], OnDemandRows.usualFor(['Netflix']))
          ..toTop('own:Netflix')
          ..toTop('favourites'))
        .encoded;
    final rows = OnDemandRows(saved, usual);
    expect(rows.order.take(4),
        ['favourites', 'own:Netflix', 'own:Kids', 'watchlist']);
    // Deleted groups, doubles from a sync and unknown ids are left out.
    final odd = OnDemandRows(
        ['own:Gone', 'favourites', '-favourites', 'x', 'continue', '-newest'],
        OnDemandRows.usualFor(const []));
    expect(odd.order.where((id) => !id.startsWith('genre:')).take(6),
        ['watchlist', 'favourites', 'continue', 'foryou', 'because', 'newest']);
    expect(odd.hidden, {'newest'});
    expect(odd.order.toSet().length, odd.order.length);
    // Saved before "Recommended for you": under Continue Watching, both.
    final before = OnDemandRows(
        ['continue', 'favourites', 'newest', '-trending'],
        OnDemandRows.usualFor(const []));
    expect(before.order.sublist(1, 5),
        ['continue', 'foryou', 'because', 'favourites']);
    expect(before.hidden, {'trending'});
  });

  test('a renamed group keeps its place, each profile its own rows', () async {
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService();
    await storage.init();
    final playlist = PlaylistManager(storage, CatalogDatabase());
    addTearDown(playlist.dispose);
    await playlist.addToVodGroup('vod', 'Netflix', const []);
    await storage.setOnDemandRows('vod', ['own:Netflix', 'favourites']);
    await storage.setOnDemandRows('series', ['-own:Netflix']);
    await playlist.renameVodGroup('vod', 'netflix', 'Films du soir');
    expect(storage.getOnDemandRows('vod'), ['own:Films du soir', 'favourites']);
    expect(storage.getOnDemandRows('series'), ['-own:Netflix'],
        reason: 'that is TV Shows\' own group');
    await storage.setActiveViewerId('kid');
    expect(storage.getOnDemandRows('vod'), isEmpty);
  });
}
