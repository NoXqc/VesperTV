// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import '../../models/channel.dart';
import '../../models/m3u_group.dart';
import '../../models/viewer_profile.dart';
import '../../utils/adult_groups.dart';
import '../playlist_edits.dart';
import '../playlist_manager.dart';
import '../playlist_session.dart';
import '../storage_service.dart';
import '../user_groups.dart';

/// One live group of a playlist, as one profile sees it.
typedef LayerGroup = ({String title, List<String> provider, bool hidden});

/// What one profile sees of one playlist's live channels, to read and to
/// change without opening that profile here (Manage on the web).
///
/// The profile in use: its own session, so the screen follows as it does
/// after a change with the remote. Another one: a [PlaylistSession] over
/// that profile's own saved settings that borrows the loaded channels and
/// never writes on them (names, logos and hides are stamped on the shared
/// `Channel`s: those stay as the profile in use has them).
class ViewerLayer {
  ViewerLayer._(
      this._playlists, this.viewer, this.live, this.session, this._storage,
      {required this.active});

  final PlaylistManager _playlists;

  final ViewerProfile viewer;

  /// Where the channels come from.
  final PlaylistSession live;

  /// Whose names and hides these are; [live] itself for the profile in use.
  final PlaylistSession session;
  final StorageService _storage;
  final bool active;

  static Future<ViewerLayer?> open(
      {required PlaylistManager playlists,
      required String playlistId,
      required ViewerProfile viewer,
      required String activeViewerId}) async {
    final live = playlists.editorSession(playlistId);
    if (live == null) return null;
    if (viewer.id == activeViewerId) {
      return ViewerLayer._(playlists, viewer, live, live, live.storage,
          active: true);
    }
    final storage = StorageService();
    await storage.init(viewerId: viewer.id, migrate: false);
    final session = _BorrowedSession(live, storage, viewer)
      ..reloadViewerState();
    return ViewerLayer._(playlists, viewer, live, session, storage,
        active: false);
  }

  PlaylistEdits get edits => session.edits;

  /// The title [c] is listed under.
  String groupOf(Channel c) =>
      active ? live.liveGroupOf(c) : edits.groupTitle(c.group);

  /// Its live groups in that profile's order, the provider's titles behind
  /// each (a merged one has several).
  List<LayerGroup> groups() {
    final provider = <String, List<String>>{};
    for (final t in live.sourceTvGroupTitles) {
      final list = provider[edits.groupTitle(t)] ??= [];
      if (!list.contains(t)) list.add(t);
    }
    final order = session.groupOrder['tv'] ?? const <String>[];
    return [
      for (final t in {
        ...order.where(provider.containsKey),
        ...provider.keys,
      })
        (
          title: t,
          provider: provider[t]!,
          hidden: session.isSavedHiddenIn('tv', t),
        )
    ];
  }

  /// How many channels each group has, under [groups]' titles.
  Map<String, int> counts() {
    final out = <String, int>{};
    // Most lists have hundreds of channels per group: each title once.
    final shown = <String, String>{};
    for (final c in live.allLiveChannels) {
      final t = active
          ? live.liveGroupOf(c)
          : shown[c.group] ??= edits.groupTitle(c.group);
      out[t] = (out[t] ?? 0) + 1;
    }
    return out;
  }

  /// The channels of [group], in the playlist's order (that profile's own
  /// order first when it made one).
  List<Channel> channelsOf(String group) {
    final list = [
      for (final c in live.allLiveChannels)
        if (groupOf(c) == group) c
    ];
    final order = session.channelOrder[group];
    if (order == null || order.isEmpty) return list;
    final byId = {for (final c in list) c.rawId: c};
    return [
      for (final id in order)
        if (byId.remove(id) case final c?) c,
      ...byId.values,
    ];
  }

  Set<String>? _stars;

  /// [c] is one of that profile's favourites. The star on a loaded channel
  /// is the profile in use's, never another one's.
  bool isFavorite(Channel c) => active
      ? _playlists.isChannelFavorited(c.id)
      : (_stars ??= _storage.getFavorites()).contains(c.id);

  /// Its starred channels here, in the order its Favourites have.
  List<Channel> favorites() {
    final byId = {
      for (final c in live.allLiveChannels)
        if (isFavorite(c)) c.id: c
    };
    return [
      for (final id in _storage.getFavoriteLiveOrder())
        if (byId.remove(id) case final c?) c,
      ...byId.values,
    ];
  }

  /// The channels with these rawIds into or out of its favourites.
  Future<void> setFavorites(Set<String> rawIds, bool favorite) async {
    if (rawIds.isEmpty) return;
    final channels = [
      for (final c in live.allLiveChannels)
        if (rawIds.contains(c.rawId) && isFavorite(c) != favorite) c
    ];
    if (channels.isEmpty) return;
    if (active) {
      await _playlists.setLiveFavorites(channels, favorite);
      return;
    }
    // Read again: movies and other playlists' stars are in the same list.
    final all = _storage.getFavorites();
    final ids = {for (final c in channels) c.id};
    favorite ? all.addAll(ids) : all.removeAll(ids);
    if (favorite) _playlists.rememberSavedLiveOf(viewer.id, channels);
    await _storage.setFavorites(all);
    _stars = all;
  }

  /// The name that profile sees.
  String nameOf(Channel c) => edits.names[c.rawId] ?? edits.ruleName(c);

  late final _hideRules = [
    for (final r in edits.rules)
      if (r.enabled && r.type == 'hide' && r.pattern != null) r
  ];

  /// Hidden by a rule of the editor or as a separator line, unless kept.
  bool _ruleHides(Channel c) =>
      (edits.hideSeparators && PlaylistEdits.isSeparator(c)) ||
      _hideRules.any((r) => r.matches(c));

  /// [c] is hidden from that profile. The copies "Hide lower-quality copies"
  /// leaves out aren't counted ([hidesCopies]): ranking a whole big playlist
  /// takes a TV box seconds.
  bool isHidden(Channel c) {
    if (session.hiddenChannels.contains(c.rawId)) return true;
    if (edits.shown.contains(c.rawId)) return false;
    return edits.hidden.contains(c.rawId) || _ruleHides(c);
  }

  bool get hidesCopies => edits.hideLowerCopies;

  /// A Kids profile never gets these, whatever is asked.
  bool refuses(LayerGroup g) =>
      viewer.isRestricted &&
      (isAdultGroupName(g.title) || g.provider.any(isAdultGroupName));

  /// Names, hides and shows of channels, by rawId, saved at once. A name
  /// equal to the one it has without a rename (or empty) = the provider's.
  Future<void> saveChannels(
      {Map<String, String> names = const {},
      Set<String> hide = const {},
      Set<String> show = const {}}) async {
    final byId = <String, Channel>{};
    final wanted = {...names.keys, ...hide, ...show};
    for (final c in live.allLiveChannels) {
      if (wanted.contains(c.rawId)) byId[c.rawId] = c;
    }
    // A new object: who shows the edits compares them by identity.
    final next = PlaylistEdits.fromJson(edits.toJson());
    var changed = false;
    for (final e in names.entries) {
      final c = byId[e.key];
      if (c == null) continue;
      var name = e.value.trim();
      if (name.length > 120) name = name.substring(0, 120);
      final own = name.isEmpty || name == edits.ruleName(c);
      if (next.names[e.key] == (own ? null : name)) continue;
      changed = true;
      own ? next.names.remove(e.key) : next.names[e.key] = name;
    }
    for (final id in show) {
      final c = byId[id];
      if (c == null) continue;
      if (next.hidden.remove(id)) changed = true;
      if (_ruleHides(c) && next.shown.add(id)) changed = true;
    }
    if (changed) await session.saveEdits(next);
    // Hidden as the TV's Hide channel does it: Show there brings it back.
    await _setHidden([
      for (final id in show)
        if (session.hiddenChannels.contains(id))
          if (byId[id] case final c?) c
    ], false);
    await _setHidden([
      for (final id in hide)
        if (byId[id] case final c?) c
    ], true);
  }

  Future<void> _setHidden(List<Channel> channels, bool hidden) async {
    if (channels.isEmpty) return;
    active
        ? await _playlists.setChannelsHidden(channels, hidden)
        : await session.setChannelsHidden(channels.map((c) => c.rawId), hidden);
  }

  /// Hides or shows whole live groups.
  Future<void> setGroups(Iterable<LayerGroup> groups, {required bool hidden}) =>
      session.setGroupsHidden({
        for (final g in groups) ...[
          g.title,
          // A Kids profile's list may name it as the provider does.
          if (hidden && viewer.isRestricted) ...g.provider,
        ]
      }, hidden, loadImmediately: false);

  /// Renames live group [from]; '' = the provider's name again, another
  /// group's name = the two become one, as on the TV. Null: not possible.
  /// Never on a Kids profile: its list of groups goes by the shown name, so
  /// any group could come in under the name of an allowed one.
  Future<String?> renameGroup(String from, String name) async {
    if (viewer.isRestricted) return null;
    final id = live.profile.id;
    if (active) return _playlists.renameLiveGroup(id, from, name);
    final mine = UserGroups()..load(_storage.getMyGroups());
    // One of that profile's own groups has this name.
    if (mine.contains(name.trim())) return null;
    final to = await session.renameLiveGroup(from, name);
    if (to == null || to == from) return to;
    mine.renameRef(GroupRef.provider(id, from), GroupRef.provider(id, to));
    await _storage.setMyGroups(mine.toJson());
    return to;
  }
}

/// [PlaylistSession]'s saved state for a profile that isn't in use, over the
/// channels another session has loaded.
class _BorrowedSession extends PlaylistSession {
  _BorrowedSession(this._live, StorageService storage, ViewerProfile viewer)
      : super(
          profile: _live.profile,
          storage: storage,
          catalogDb: _live.catalogDb,
          favoriteIds: () => const {},
          favoriteSeriesIds: () => const {},
          isRestrictedViewer: () => viewer.isRestricted,
          onNotify: () {},
        );

  final PlaylistSession _live;

  /// Would stamp this profile's names and logos on the channels on screen.
  @override
  void applyEdits({Set<String>? hidden}) {}

  @override
  Iterable<Channel> get allLiveChannels => _live.allLiveChannels;

  @override
  List<String> get sourceTvGroupTitles => _live.sourceTvGroupTitles;

  @override
  List<M3uGroup> get tvGroups => [
        for (final t in {
          for (final t in sourceTvGroupTitles) edits.groupTitle(t)
        })
          M3uGroup(
              title: t,
              playlistId: profile.id,
              channels: const [],
              isHidden: isSavedHiddenIn('tv', t))
      ];
}
