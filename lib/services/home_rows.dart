import 'package:flutter/foundation.dart';

import 'family_photos/family_photo_settings.dart';
import 'recording_service.dart';
import 'storage_service.dart';

/// The Home page's rows, in the order a new viewer gets them.
enum HomeRowKind {
  games('games', "Today's games"),

  /// The playlists' movies and episodes (and a followed show's new
  /// episode). Media Hub's own are [hubContinue] since 2026-12-06.
  continueWatching('continue', 'Continue Watching'),

  /// Media Hub's movies and episodes (add-ons, debrid, Jellyfin / Emby):
  /// their own row since 2026-12-06 (Critical, Discord: the playlists' and
  /// the Media Hub's in two rows, each one hidden or moved on its own).
  hubContinue('hub_continue', 'Continue Watching · Media Hub'),
  watchList('watchlist', 'Watch list'),

  /// Films and shows of the playlists picked from what this profile watched
  /// (`ForYouViewer`): "Recommended for you", and "Because you watched X"
  /// under it (Kal-el23, 2026-12-14 and 2027-01-01).
  forYou('for_you', 'Recommended for you'),
  recentChannels('recent', 'Recent channels'),

  /// This device's finished recordings, newest first (owner, 2026-12-12:
  /// "an option in the Home settings to show recent recordings"). Off by
  /// default for everyone, and only where VesperTV records (Android:
  /// [HomeRows.recordingsHere]).
  recordings('recordings', 'Recordings & downloads'),

  /// The photos family sent to this TV, newest first (owner, 2026-12-23:
  /// "have a row in home if wanted"): off to start, and only where an album
  /// is ([FamilyPhotos.takes]).
  familyPhotos('photos', 'Family photos'),
  favourites('favourites', 'Favourite channels'),
  newMovies('new_movies', 'New movies'),
  newShows('new_shows', 'New TV shows'),

  /// The Media Hub collections chosen for Home: one row per collection.
  collections('collections', 'Collections'),

  /// Media Hub rows chosen for Home (hold OK on a Media Hub row > Show on
  /// Home): one row each, in the order they were added.
  hubRows('hub_rows', 'Media Hub rows'),

  /// Movies / TV Shows categories chosen for Home (hold OK on one > Show on
  /// Home): one row each, newest titles first (Critical, Discord,
  /// 2026-12-16: a provider's "Recordings" series category on Home).
  iptvRows('iptv_rows', 'Your categories');

  const HomeRowKind(this.id, this.title);

  /// Stored id (never rename one: saved orders use it).
  final String id;

  /// Untranslated title (`tr()` at the display site).
  final String title;
}

/// Which Home rows the active viewer sees, in their order. Stored per viewer
/// as ids, a hidden row as `-id` (`StorageService.getHomeRows`). A row added
/// in a later version (not in the saved list) is appended, shown. The old
/// New episodes row (`new_episodes`) is dropped: a new episode is a NEW tag
/// on Continue Watching now (owner, 2026-11-25). The Media Hub's Continue
/// Watching, part of Continue Watching until 2026-12-06, comes in right under
/// it, hidden when Continue Watching was. Recordings & downloads comes in hidden
/// (off by default), after Recent channels; Family photos too, after it.
class HomeRows {
  HomeRows(this.order, this.hidden);

  final List<HomeRowKind> order;
  final Set<HomeRowKind> hidden;

  /// Bumped when the rows are changed away from Home (the setup
  /// walkthrough's page), so a Home still open underneath reads them again
  /// instead of keeping, and later saving, its old list.
  static final editedElsewhere = ValueNotifier<int>(0);

  /// Recordings or downloads are made here (Android, Windows), or Apple TV /
  /// iPhone has a network folder saved to watch another device's from
  /// ([RecordingService.homeFromNetwork]): else the Recordings & downloads
  /// row is never shown nor offered (its saved choice is kept).
  static bool get recordingsHere =>
      debugRecordingsHere ??
      (RecordingService.downloadsSupported ||
          (RecordingService.homeFromNetwork &&
              RecordingService.instance.networkFolderSet.value));

  /// Tests: [recordingsHere] on any host.
  @visibleForTesting
  static bool? debugRecordingsHere;

  /// The rows this device can show, shown or hidden (the row editors).
  List<HomeRowKind> get offered => [
        for (final k in order)
          if (switch (k) {
            HomeRowKind.recordings => recordingsHere,
            HomeRowKind.familyPhotos => FamilyPhotos.instance.takes,
            _ => true,
          })
            k
      ];

  List<HomeRowKind> get visible => [
        for (final k in offered)
          if (!hidden.contains(k)) k
      ];

  static HomeRows parse(List<String>? saved) {
    final byId = {for (final k in HomeRowKind.values) k.id: k};
    final order = <HomeRowKind>[];
    final hidden = <HomeRowKind>{};
    for (final raw in saved ?? const <String>[]) {
      final off = raw.startsWith('-');
      final kind = byId[off ? raw.substring(1) : raw];
      if (kind == null || order.contains(kind)) continue;
      order.add(kind);
      if (off) hidden.add(kind);
    }
    for (final k in HomeRowKind.values) {
      if (order.contains(k)) continue;
      final cw = order.indexOf(HomeRowKind.continueWatching);
      final hc = order.indexOf(HomeRowKind.hubContinue);
      if (k == HomeRowKind.recordings) {
        // Off by default (owner, 2026-12-12): in, hidden, after Recent
        // channels (else at the end).
        final rc = order.indexOf(HomeRowKind.recentChannels);
        rc >= 0 ? order.insert(rc + 1, k) : order.add(k);
        hidden.add(k);
      } else if (k == HomeRowKind.familyPhotos) {
        // Off to start: in, hidden, after the recordings (always there,
        // added just before).
        order.insert(order.indexOf(HomeRowKind.recordings) + 1, k);
        hidden.add(k);
      } else if (k == HomeRowKind.hubContinue && cw >= 0) {
        // Was part of Continue Watching: right under it, and hidden when
        // the viewer had hidden that row (it showed these titles too).
        order.insert(cw + 1, k);
        if (hidden.contains(HomeRowKind.continueWatching)) hidden.add(k);
      } else if (k == HomeRowKind.watchList && cw >= 0) {
        // Vesper AI's watch list: under Continue Watching (both rows).
        order.insert((hc == cw + 1 ? hc : cw) + 1, k);
      } else if (k == HomeRowKind.forYou &&
          (order.contains(HomeRowKind.watchList) || cw >= 0)) {
        // Under the watch list: what to watch next, after what is waiting.
        final wl = order.indexOf(HomeRowKind.watchList);
        var at = (wl >= 0 ? wl : cw) + 1;
        // Not between it and Continue Watching, where that one is under it.
        const waiting = {
          HomeRowKind.continueWatching,
          HomeRowKind.hubContinue,
          HomeRowKind.watchList,
        };
        while (at < order.length && waiting.contains(order[at])) {
          at++;
        }
        order.insert(at, k);
      } else if (k == HomeRowKind.hubRows &&
          order.contains(HomeRowKind.collections)) {
        // Chosen Media Hub rows: under the collections' tiles.
        order.insert(order.indexOf(HomeRowKind.collections) + 1, k);
      } else if (k == HomeRowKind.iptvRows &&
          order.contains(HomeRowKind.hubRows)) {
        // Chosen categories: under the chosen Media Hub rows.
        order.insert(order.indexOf(HomeRowKind.hubRows) + 1, k);
      } else if (k == HomeRowKind.collections && cw >= 0) {
        // Like Nuvio: the tiles under Continue Watching (and its rows).
        final wl = order.indexOf(HomeRowKind.watchList);
        final at = [cw, hc, wl].reduce((a, b) => a > b ? a : b) + 1;
        // And under Recommended for you, where it stands right below them.
        order.insert(
            at < order.length && order[at] == HomeRowKind.forYou ? at + 1 : at,
            k);
      } else {
        order.add(k);
      }
    }
    return HomeRows(order, hidden);
  }

  List<String> get encoded =>
      [for (final k in order) hidden.contains(k) ? '-${k.id}' : k.id];

  static HomeRows load(StorageService storage) => parse(storage.getHomeRows());

  Future<void> save(StorageService storage) => storage.setHomeRows(encoded);

  /// Moves [kind] one place up (-1) or down (+1) among the *visible* rows,
  /// so a hidden row in between doesn't swallow the press.
  void move(HomeRowKind kind, int by) {
    final shown = visible;
    final i = shown.indexOf(kind);
    final j = i + by;
    if (i < 0 || j < 0 || j >= shown.length) return;
    final other = shown[j];
    final a = order.indexOf(kind), b = order.indexOf(other);
    order[a] = other;
    order[b] = kind;
  }

  void setHidden(HomeRowKind kind, bool hide) =>
      hide ? hidden.add(kind) : hidden.remove(kind);
}
