// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import '../models/playlist_profile.dart';
import 'storage_service.dart';

/// The parts of an Xtream playlist an update reads: Live TV (categories and
/// channels), Movies and TV Shows (categories and every category's titles).
/// Settings > Playlist Manager > a playlist > Updates > What an update reads
/// picks them ([PlaylistProfile.updateLive] ...), and Live TV may have its
/// own interval ([PlaylistProfile.liveSyncHours]).
class UpdateParts {
  const UpdateParts({this.live = true, this.vod = true, this.series = true});

  static const all = UpdateParts();
  static const none = UpdateParts(live: false, vod: false, series: false);

  final bool live;
  final bool vod;
  final bool series;

  bool get any => live || vod || series;

  /// Movies or TV Shows: what the catalog's rows are made of.
  bool get catalog => vod || series;

  bool get isAll => live && vod && series;

  /// Send log: `live+movies+shows`.
  String describe() {
    final names = [
      if (live) 'live',
      if (vod) 'movies',
      if (series) 'shows',
    ];
    return names.isEmpty ? 'nothing' : names.join('+');
  }

  @override
  bool operator ==(Object other) =>
      other is UpdateParts &&
      other.live == live &&
      other.vod == vod &&
      other.series == series;

  @override
  int get hashCode => Object.hash(live, vod, series);

  @override
  String toString() => 'UpdateParts(${describe()})';
}

/// When each part of an Xtream playlist is next due, from the saved times
/// alone (no catalog loaded).
///
/// Movies and TV Shows are one pass with one time
/// (`StorageService.getLastFullSyncAt`); Live TV has its own
/// (`getLastLiveSyncAt`, falling back to the first for a playlist from
/// before). With no setting changed every update reads all three, as it
/// always did.
class UpdateSchedule {
  UpdateSchedule._();

  /// Never done: due now.
  static final overdue = DateTime.fromMillisecondsSinceEpoch(0);

  /// The parts the playlist's switches allow.
  static UpdateParts enabled(PlaylistProfile p) =>
      UpdateParts(live: p.updateLive, vod: p.updateVod, series: p.updateSeries);

  /// Live TV's interval: its own, else the playlist's.
  static Duration liveInterval(PlaylistProfile p) => p.liveSyncHours != null
      ? Duration(hours: p.liveSyncHours!)
      : p.syncInterval;

  /// When Live TV was last read: its own time, else the whole update's
  /// (every update before Live TV had one read it too).
  static DateTime? lastLive(StorageService storage, PlaylistProfile p) =>
      storage.getLastLiveSyncAt(p.id) ?? storage.getLastFullSyncAt(p.id);

  /// When Live TV is next due; null = switched off. [early] gives how much
  /// sooner than its interval (the closed-app job runs ahead of the launch).
  static DateTime? liveDue(StorageService storage, PlaylistProfile p,
      {Duration Function(Duration interval)? early}) {
    if (!p.updateLive) return null;
    final last = lastLive(storage, p);
    if (last == null) return overdue;
    final interval = liveInterval(p);
    return last.add(interval - (early?.call(interval) ?? Duration.zero));
  }

  /// When Movies and TV Shows are next due; null = both switched off.
  static DateTime? catalogDue(StorageService storage, PlaylistProfile p,
      {Duration Function(Duration interval)? early}) {
    if (!p.updateVod && !p.updateSeries) return null;
    final last = storage.getLastFullSyncAt(p.id);
    if (last == null) return overdue;
    final interval = p.syncInterval;
    return last.add(interval - (early?.call(interval) ?? Duration.zero));
  }

  /// The earlier of the two; null when every part is off.
  static DateTime? nextDue(StorageService storage, PlaylistProfile p,
      {Duration Function(Duration interval)? early}) {
    final live = liveDue(storage, p, early: early);
    final catalog = catalogDue(storage, p, early: early);
    if (live == null) return catalog;
    if (catalog == null) return live;
    return live.isBefore(catalog) ? live : catalog;
  }

  /// What an update reads at [now]. A playlist whose settings were never
  /// touched reads all three whenever one is due, as before; otherwise only
  /// what is due.
  static UpdateParts due(StorageService storage, PlaylistProfile p,
      {DateTime? now, Duration Function(Duration interval)? early}) {
    final at = now ?? DateTime.now();
    bool dueNow(DateTime? when) => when != null && !when.isAfter(at);
    final live = dueNow(liveDue(storage, p, early: early));
    final catalog = dueNow(catalogDue(storage, p, early: early));
    if (!p.customUpdateParts) {
      return live || catalog ? UpdateParts.all : UpdateParts.none;
    }
    return UpdateParts(
      live: live,
      vod: catalog && p.updateVod,
      series: catalog && p.updateSeries,
    );
  }
}
