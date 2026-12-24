// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

/// The sync drawn as a map (owner, 2026-12-23: "a cool way to organize sync
/// for people that are visual like me"): which profiles each device shows
/// and which playlists each profile uses. Two looks of the same page
/// ([SyncMapLook]); this file is what both draw from: the picture of the
/// sync ([SyncMapData]) and the changes not saved yet ([SyncMapDraft]).
/// Nothing here is a new setting of the sync: Save goes through the same
/// calls as Profiles on this device, a device's page and a playlist's
/// Profiles row, with their rules.
library;

import 'package:flutter/foundation.dart';

import '../models/viewer_profile.dart';
import 'cloud_sync.dart' show SyncDeviceSlot;
import 'cloud_sync_service.dart';
import 'local_playlist_files.dart';
import 'playlist_manager.dart';
import 'sync_device_choice.dart';
import 'sync_parts.dart';
import 'viewer_profile_service.dart';

/// How the map is drawn (owner: "they can choose what they want: orbit or
/// constellation").
enum SyncMapLook {
  /// The device is the sun, its profiles the planets, their playlists moons
  /// ([SyncMapStart.profiles]: the profile is the sun, its devices planets).
  orbit('orbit'),

  /// Three columns joined by lines of light.
  constellation('constellation');

  const SyncMapLook(this.id);
  final String id;

  static SyncMapLook? byId(String? id) =>
      values.where((l) => l.id == id).firstOrNull;

  /// Nothing chosen yet: Orbit, unless there is more than its orbits show at
  /// once ([orbitPlanets], [orbitLists]).
  static SyncMapLook automatic(SyncMapTree tree) =>
      tree.branches > orbitPlanets || tree.data.lists.length > orbitLists
          ? constellation
          : orbit;

  static const orbitPlanets = 6;
  static const orbitLists = 7;
}

/// What the map starts from (owner, 2026-12-24: "Some people prefer to
/// organize their sync per profiles").
enum SyncMapStart {
  /// A device, the profiles it shows, the playlists those use.
  devices('devices'),

  /// A profile, the devices that show it, the playlists it uses.
  profiles('profiles');

  const SyncMapStart(this.id);
  final String id;

  static SyncMapStart byId(String? id) =>
      values.where((s) => s.id == id).firstOrNull ?? devices;
}

@immutable
class SyncMapDevice {
  const SyncMapDevice({
    required this.slot,
    required this.name,
    this.kind = 'other',
    this.seen,
    this.you = false,
    this.mother = false,
    this.editable = false,
    this.locked = false,
    this.known = true,
    this.ownLists = false,
    this.ownListsFor = const {},
  });

  /// Its place on the sync.
  final String slot;

  /// '' = it sends no name yet.
  final String name;

  /// 'tv', 'phone', 'computer' or 'other' (`SyncDeviceLabel.kind`).
  final String kind;
  final DateTime? seen;

  /// The device in hand.
  final bool you;
  final bool mother;

  /// This device may change it (`CloudSyncService.canEdit`).
  final bool editable;
  final bool locked;

  /// False: it hasn't said yet which profiles it hides.
  final bool known;

  /// It keeps its own playlists (Playlists & guide off), for every profile
  /// or for [ownListsFor].
  final bool ownLists;
  final Set<String> ownListsFor;

  bool keepsLists(String profileId) =>
      ownLists || ownListsFor.contains(profileId);
}

@immutable
class SyncMapList {
  const SyncMapList(
      {required this.id,
      required this.name,
      this.owner,
      this.hereOnly = false});
  final String id;
  final String name;

  /// The one profile it belongs to; null = everyone's.
  final String? owner;

  /// A file playlist: only this device has it.
  final bool hereOnly;
}

class SyncMapData {
  SyncMapData({
    required this.devices,
    required this.profiles,
    required this.lists,
    required this.shown,
    required this.uses,
    this.activeId,
    this.guests = const {},
  });

  final List<SyncMapDevice> devices;
  final List<ViewerProfile> profiles;
  final List<SyncMapList> lists;

  /// Device slot -> the profiles it shows.
  final Map<String, Set<String>> shown;

  /// Profile id -> the playlists it uses.
  final Map<String, Set<String>> uses;

  /// The profile in use on this device: it stays here.
  final String? activeId;

  /// Profiles shared from another home: on this device only.
  final Set<String> guests;

  /// What the services hold now, [slots] as the sync listed them.
  factory SyncMapData.read({
    required CloudSyncService sync,
    required ViewerProfileService viewers,
    required PlaylistManager playlists,
    required List<SyncDeviceSlot> slots,
  }) {
    final profiles = viewers.profiles;
    final guests = {
      for (final p in profiles)
        if (sync.isSharedHere(p.id)) p.id
    };
    final ship = sync.mothership?.slot;
    final shown = <String, Set<String>>{};
    final devices = <SyncMapDevice>[];
    for (final d in [
      ...slots.where((d) => d.you),
      ...slots.where((d) => !d.you)
    ]) {
      final choice = sync.choiceOf(d.id);
      final hidden = choice.profilesHidden ?? const <String>{};
      devices.add(SyncMapDevice(
        slot: d.id,
        name: d.label?.name ?? choice.name,
        kind: d.label?.kind ?? 'other',
        seen: d.seen,
        you: d.you,
        mother: d.id == ship,
        editable: sync.canEdit(d.id),
        locked: choice.locked,
        known: d.you || choice.profilesHidden != null,
        ownLists: choice.off.contains(SyncPart.playlists),
        ownListsFor: _ownListsFor(choice),
      ));
      shown[d.id] = {
        for (final p in profiles)
          if (d.you
              ? !viewers.isHiddenHere(p.id) || p.id == viewers.active.id
              : !hidden.contains(p.id) && !guests.contains(p.id))
            p.id
      };
    }
    final uses = {for (final p in profiles) p.id: <String>{}};
    final lists = <SyncMapList>[];
    for (final l in playlists.profiles) {
      lists.add(SyncMapList(
          id: l.id,
          name: l.name,
          owner: l.owner,
          hereOnly: LocalPlaylistFiles.isFilePlaylist(l)));
      for (final v in playlists.playlistViewers(l.id)) {
        uses[v]?.add(l.id);
      }
    }
    return SyncMapData(
        devices: devices,
        profiles: profiles,
        lists: usedFirst(lists, uses),
        shown: shown,
        uses: uses,
        activeId: viewers.active.id,
        guests: guests);
  }

  /// The playlists somebody uses before the ones nobody does, each in the
  /// Playlist Manager's order: a TV shows a few at a time, and a long tail of
  /// unused ones hid a used one below the edge.
  static List<SyncMapList> usedFirst(
      List<SyncMapList> lists, Map<String, Set<String>> uses) {
    bool used(SyncMapList l) => uses.values.any((ids) => ids.contains(l.id));
    return [...lists.where(used), ...lists.where((l) => !used(l))];
  }

  /// These facts with the playlists where [before] had them, new ones last:
  /// the remote's place is a number, so a tick that is saved (or a sync that
  /// arrives) must not move the row it is on.
  SyncMapData inOrderOf(SyncMapData before) {
    final place = {for (final (i, l) in before.lists.indexed) l.id: i};
    return SyncMapData(
        devices: devices,
        profiles: profiles,
        lists: [
          ...lists.where((l) => place.containsKey(l.id)).toList()
            ..sort((a, b) => place[a.id]!.compareTo(place[b.id]!)),
          ...lists.where((l) => !place.containsKey(l.id)),
        ],
        shown: shown,
        uses: uses,
        activeId: activeId,
        guests: guests);
  }

  static Set<String> _ownListsFor(SyncDeviceChoice choice) => {
        for (final e in choice.offFor.entries)
          if (e.value.contains(SyncPart.playlists)) e.key
      };

  /// Whether what [profileId] watches on [device] is known here: not when
  /// that device, or this one, keeps its own playlists.
  bool listsKnown(SyncMapDevice device, String profileId) =>
      device.you ||
      !(device.keepsLists(profileId) ||
          devices.any((d) => d.you && d.keepsLists(profileId)));

  /// Everything the page draws, as text: a service that announces a change
  /// that isn't one of these (a catalog loading) redraws nothing.
  late final String signature = [
    for (final d in devices)
      '${d.slot}|${d.name}|${d.kind}|${d.seen?.millisecondsSinceEpoch}|'
          '${d.you}${d.mother}${d.editable}${d.locked}${d.known}${d.ownLists}'
          '|${d.ownListsFor.toList()..sort()}|${shown[d.slot]?.toList()?..sort()}',
    for (final p in profiles)
      '${p.id}|${p.name}|${p.colorIndex}|${p.photoVersion}|${p.isRestricted}'
          '${p.isLocked}|${uses[p.id]?.toList()?..sort()}',
    for (final l in lists) '${l.id}|${l.name}|${l.owner}|${l.hereOnly}',
    activeId,
    guests.toList()..sort(),
  ].join('\n');
}

/// The map read from one end: the roots are what it starts from, and every
/// one of the other kind is a branch of each root, connected or not. The
/// looks and the page ask here for the device and the profile a place on the
/// map stands for, so nothing is written twice for the two starts.
@immutable
class SyncMapTree {
  const SyncMapTree(this.draft, this.start);

  final SyncMapDraft draft;
  final SyncMapStart start;

  SyncMapData get data => draft.data;
  bool get byProfile => start == SyncMapStart.profiles;

  int get roots => byProfile ? data.profiles.length : data.devices.length;
  int get branches => byProfile ? data.devices.length : data.profiles.length;

  SyncMapDevice device(int root, int branch) =>
      data.devices[byProfile ? branch : root];
  ViewerProfile profile(int root, int branch) =>
      data.profiles[byProfile ? root : branch];

  /// Which device or profile [root] is, whatever its place.
  String rootId(int root) =>
      byProfile ? data.profiles[root].id : data.devices[root].slot;

  /// The device shows the profile.
  bool isOn(int root, int branch) =>
      draft.isOn(device(root, branch).slot, profile(root, branch).id);

  bool listsKnown(int root, int branch) =>
      data.listsKnown(device(root, branch), profile(root, branch).id);

  bool reaches(int root, int branch, SyncMapList list) =>
      draft.reaches(device(root, branch), profile(root, branch).id, list);

  /// The first branch connected to [root]; the first of all when none is.
  int firstBranch(int root) {
    if (roots == 0) return 0;
    for (var i = 0; i < branches; i++) {
      if (isOn(root, i)) return i;
    }
    return 0;
  }

  /// The root the map opens on: this device, or the profile in use.
  int get home {
    if (!byProfile) return 0;
    final i = data.profiles.indexWhere((p) => p.id == data.activeId);
    return i < 0 ? 0 : i;
  }
}

/// Why a connection can't be changed.
enum SyncMapRefusal {
  /// Another device's: only the mother ship changes it.
  notMother,

  /// The mother ship locked this device's choices.
  locked,

  /// That device hasn't said yet which profiles it hides.
  unknown,

  /// The profile in use on this device.
  inUse,

  /// A device keeps one profile.
  lastProfile,

  /// A profile shared from another home is on this device only.
  shared,

  /// The playlist belongs to another profile.
  notTheirs,

  /// The device keeps its own playlists: nobody else knows or changes them.
  ownLists,
}

/// One line of "what Save changes": [device] or [profile] gains [added] or
/// loses [removed] (profile names or playlist names).
@immutable
class SyncMapChange {
  const SyncMapChange(
      {this.device,
      this.profile,
      this.names = const [],
      required this.added,
      this.devices = 0});
  final SyncMapDevice? device;
  final ViewerProfile? profile;
  final List<String> names;
  final bool added;

  /// [profile]: how many devices show it, so how many this reaches.
  final int devices;
}

/// Where Save writes (the services; a fake in tests).
abstract class SyncMapWriter {
  /// [profiles] use [listId], nobody else.
  Future<void> setListProfiles(String listId, Set<String> profiles);

  /// [slot] shows / hides these profiles.
  Future<void> setShown(SyncMapDevice device, Map<String, bool> profiles);
}

/// The map with the changes made on it, not saved yet. A change is kept as
/// what was asked ("Kids off the bedroom TV"), so a sync that arrives while
/// the page is open updates everything else under it ([update]).
class SyncMapDraft extends ChangeNotifier {
  SyncMapDraft(this._data);

  SyncMapData _data;
  SyncMapData get data => _data;

  /// (device slot, profile id) -> shown, where it differs from what's saved.
  final _shown = <(String, String), bool>{};

  /// (profile id, playlist id) -> used.
  final _uses = <(String, String), bool>{};

  bool isOn(String slot, String profileId) =>
      _shown[(slot, profileId)] ??
      _data.shown[slot]?.contains(profileId) ??
      false;

  bool isUsed(String profileId, String listId) =>
      _uses[(profileId, listId)] ??
      _data.uses[profileId]?.contains(listId) ??
      false;

  /// The profiles [slot] shows, in the map's order.
  List<ViewerProfile> profilesOn(String slot) => [
        for (final p in _data.profiles)
          if (isOn(slot, p.id)) p
      ];

  List<SyncMapList> listsOf(String profileId) => [
        for (final l in _data.lists)
          if (isUsed(profileId, l.id)) l
      ];

  /// Whether [device] plays [list] for [profileId]: a line on the map. Not
  /// a file playlist on another device, nor where the playlists aren't known.
  bool reaches(SyncMapDevice device, String profileId, SyncMapList list) =>
      isUsed(profileId, list.id) &&
      (device.you || !list.hereOnly) &&
      _data.listsKnown(device, profileId);

  /// How many devices show [profileId].
  int devicesWith(String profileId) =>
      _data.devices.where((d) => isOn(d.slot, profileId)).length;

  bool get hasChanges => _shown.isNotEmpty || _uses.isNotEmpty;

  /// Newer facts under the same changes; one that came true, or whose
  /// device / profile / playlist is gone, isn't a change any more.
  void update(SyncMapData data) {
    data = data.inOrderOf(_data);
    if (data.signature == _data.signature) return;
    _data = data;
    final slots = {for (final d in data.devices) d.slot};
    final profiles = {for (final p in data.profiles) p.id};
    final lists = {for (final l in data.lists) l.id};
    _shown.removeWhere((k, on) =>
        !slots.contains(k.$1) ||
        !profiles.contains(k.$2) ||
        (data.shown[k.$1]?.contains(k.$2) ?? false) == on);
    _uses.removeWhere((k, on) =>
        !profiles.contains(k.$1) ||
        !lists.contains(k.$2) ||
        (data.uses[k.$1]?.contains(k.$2) ?? false) == on);
    notifyListeners();
  }

  /// Why [profileId] can't be put on / taken off [slot]; null = it can.
  SyncMapRefusal? whyNotProfile(String slot, String profileId) {
    final d = _data.devices.where((d) => d.slot == slot).firstOrNull;
    if (d == null) return SyncMapRefusal.unknown;
    if (!d.editable) {
      return d.you ? SyncMapRefusal.locked : SyncMapRefusal.notMother;
    }
    if (!d.known) return SyncMapRefusal.unknown;
    if (!d.you && _data.guests.contains(profileId)) {
      return SyncMapRefusal.shared;
    }
    if (!isOn(slot, profileId)) return null;
    if (d.you && profileId == _data.activeId) return SyncMapRefusal.inUse;
    return profilesOn(slot).length < 2 ? SyncMapRefusal.lastProfile : null;
  }

  /// The same for a playlist; [on] = the device it is seen from.
  SyncMapRefusal? whyNotList(String profileId, String listId, {String? on}) {
    final d = _data.devices.where((d) => d.slot == on).firstOrNull;
    if (d != null && !_data.listsKnown(d, profileId)) {
      return SyncMapRefusal.ownLists;
    }
    final owner = _data.lists.where((l) => l.id == listId).firstOrNull?.owner;
    return owner != null && owner != profileId
        ? SyncMapRefusal.notTheirs
        : null;
  }

  /// Puts [profileId] on [slot] or takes it off; why not when it can't.
  SyncMapRefusal? toggleProfile(String slot, String profileId) {
    final why = whyNotProfile(slot, profileId);
    if (why != null) return why;
    _flip(_shown, (slot, profileId),
        saved: _data.shown[slot]?.contains(profileId) ?? false);
    return null;
  }

  SyncMapRefusal? toggleList(String profileId, String listId, {String? on}) {
    final why = whyNotList(profileId, listId, on: on);
    if (why != null) return why;
    _flip(_uses, (profileId, listId),
        saved: _data.uses[profileId]?.contains(listId) ?? false);
    return null;
  }

  void _flip(Map<(String, String), bool> changes, (String, String) key,
      {required bool saved}) {
    // Asked back to what is saved: no change left.
    if (changes.remove(key) == null) changes[key] = !saved;
    notifyListeners();
  }

  void undo() {
    if (!hasChanges) return;
    _shown.clear();
    _uses.clear();
    notifyListeners();
  }

  /// A Kids profile gets a playlist it didn't have: a parent's word (as
  /// `SourceProfiles.pick` asks it).
  bool get givesKidsAList => _data.profiles.any((p) =>
      p.isRestricted && _uses.entries.any((e) => e.key.$1 == p.id && e.value));

  /// The devices a playlist change of [profileId] reaches.
  int _reached(String profileId, Iterable<SyncMapList> lists) => _data.devices
      .where((d) =>
          isOn(d.slot, profileId) &&
          _data.listsKnown(d, profileId) &&
          (d.you || lists.any((l) => !l.hereOnly)))
      .length;

  /// How many connections Save changes.
  int get changeCount => _shown.length + _uses.length;

  /// What Save changes, one line per device and per profile.
  List<SyncMapChange> get changes => [
        for (final d in _data.devices)
          for (final added in const [false, true])
            if ([
              for (final p in _data.profiles)
                if (_shown[(d.slot, p.id)] == added) p.displayName
            ]
                case final names when names.isNotEmpty)
              SyncMapChange(device: d, names: names, added: added),
        for (final p in _data.profiles)
          for (final added in const [false, true])
            if ([
              for (final l in _data.lists)
                if (_uses[(p.id, l.id)] == added) l
            ]
                case final lists when lists.isNotEmpty)
              SyncMapChange(
                  profile: p,
                  names: [for (final l in lists) l.name],
                  added: added,
                  devices: _reached(p.id, lists)),
      ];

  /// Writes the changes: playlists first, then the devices. The rules are
  /// asked again (a sync may have locked this device meanwhile). False when
  /// something was refused by then; the rest is saved.
  Future<bool> save(SyncMapWriter writer) async {
    var all = true;
    final lists = {for (final k in _uses.keys) k.$2};
    for (final id in lists) {
      await writer.setListProfiles(id, {
        for (final p in _data.profiles)
          if (isUsed(p.id, id)) p.id
      });
    }
    _uses.clear();
    final slots = {for (final k in _shown.keys) k.$1};
    for (final d in _data.devices.toList()) {
      if (!slots.contains(d.slot)) continue;
      if (!d.editable || !d.known) {
        all = false;
        continue;
      }
      await writer.setShown(d, {
        for (final e in _shown.entries.toList())
          if (e.key.$1 == d.slot) e.key.$2: e.value
      });
    }
    _shown.clear();
    notifyListeners();
    return all;
  }
}

/// Save through the app's own services.
class SyncMapServices implements SyncMapWriter {
  SyncMapServices(this.sync, this.viewers, this.playlists);
  final CloudSyncService sync;
  final ViewerProfileService viewers;
  final PlaylistManager playlists;

  @override
  Future<void> setListProfiles(String listId, Set<String> profiles) =>
      playlists.setPlaylistProfiles(listId, profiles);

  @override
  Future<void> setShown(
      SyncMapDevice device, Map<String, bool> profiles) async {
    if (!sync.canEdit(device.slot)) return;
    if (device.you) {
      // Shown first: the last one here can't be hidden.
      for (final on in const [true, false]) {
        for (final e in profiles.entries) {
          if (e.value == on) await viewers.setShownHere(e.key, on);
        }
      }
      return;
    }
    final hidden = {...?sync.choiceOf(device.slot).profilesHidden};
    for (final e in profiles.entries) {
      e.value ? hidden.remove(e.key) : hidden.add(e.key);
    }
    await sync.setProfilesHiddenOn(device.slot, hidden);
  }
}
