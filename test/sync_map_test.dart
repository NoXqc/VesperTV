// The sync map (owner, 2026-12-23): which profiles each device shows and
// which playlists each profile uses, as a picture; nothing changes until
// Save, and Save keeps every rule the sync's own pages have.
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/viewer_profile.dart';
import 'package:nox_iptv/services/sync_map.dart';
import 'package:nox_iptv/services/sync_map_cursor.dart';

ViewerProfile _viewer(String id, {bool kids = false}) => ViewerProfile(
    id: id,
    name: id,
    colorIndex: 1,
    isRestricted: kids,
    createdAt: DateTime(2026));

/// Living room (here, the mother ship), bedroom, phone; Main, Sam, Kids;
/// three household playlists and one of Sam's own.
SyncMapData _data({
  bool mother = true,
  bool locked = false,
  bool phoneKnown = true,
  bool bedroomOwnLists = false,
  Map<String, Set<String>>? shown,
  Map<String, Set<String>>? uses,
}) =>
    SyncMapData(
      devices: [
        SyncMapDevice(
            slot: 'here',
            name: 'Living room',
            you: true,
            mother: mother,
            editable: !locked,
            locked: locked),
        SyncMapDevice(
            slot: 'bed',
            name: 'Bedroom',
            editable: mother,
            ownLists: bedroomOwnLists),
        SyncMapDevice(
            slot: 'phone', name: '', editable: mother, known: phoneKnown),
      ],
      profiles: [_viewer('Main'), _viewer('Sam'), _viewer('Kids', kids: true)],
      lists: const [
        SyncMapList(id: 'home', name: 'Home'),
        SyncMapList(id: 'sport', name: 'Sport'),
        SyncMapList(id: 'toons', name: 'Cartoons'),
        SyncMapList(id: 'sams', name: 'Sam only', owner: 'Sam'),
        SyncMapList(id: 'file', name: 'A file', hereOnly: true),
      ],
      shown: shown ??
          {
            'here': {'Main', 'Sam', 'Kids'},
            'bed': {'Main', 'Kids'},
            'phone': {'Main'},
          },
      uses: uses ??
          {
            'Main': {'home', 'sport', 'file'},
            'Sam': {'home', 'sams'},
            'Kids': {'toons'},
          },
      activeId: 'Main',
    );

class _Writer implements SyncMapWriter {
  final calls = <String>[];
  bool fail = false;

  @override
  Future<void> setListProfiles(String listId, Set<String> profiles) async {
    if (fail) throw StateError('no');
    calls.add('$listId=${(profiles.toList()..sort()).join('+')}');
  }

  @override
  Future<void> setShown(
          SyncMapDevice device, Map<String, bool> profiles) async =>
      calls.add('${device.slot}:$profiles');
}

void main() {
  group('the playlists\' order', () {
    const lists = [
      SyncMapList(id: 'a', name: 'A'),
      SyncMapList(id: 'b', name: 'B'),
      SyncMapList(id: 'c', name: 'C'),
      SyncMapList(id: 'd', name: 'D'),
    ];
    List<String> ids(Iterable<SyncMapList> l) => [for (final x in l) x.id];

    test('used ones first, each part in its own order', () {
      expect(
          ids(SyncMapData.usedFirst(lists, {
            'Main': {'d'},
            'Kids': {'b', 'd'},
          })),
          ['b', 'd', 'a', 'c']);
    });

    test('stays while the page is open; a new playlist comes last', () {
      SyncMapData data(List<SyncMapList> lists, Set<String> main) =>
          SyncMapData(
              devices: const [SyncMapDevice(slot: 'here', name: '', you: true)],
              profiles: [_viewer('Main')],
              lists: SyncMapData.usedFirst(lists, {'Main': main}),
              shown: {
                'here': {'Main'}
              },
              uses: {'Main': main},
              activeId: 'Main');
      final d = SyncMapDraft(data(lists.sublist(0, 3), {'c'}));
      expect(ids(d.data.lists), ['c', 'a', 'b']);
      d.update(data(lists, {'b', 'd'}));
      expect(ids(d.data.lists), ['c', 'a', 'b', 'd']);
      expect(d.isUsed('Main', 'b'), isTrue);
      d.update(data(lists.sublist(1), {'b', 'd'}));
      expect(ids(d.data.lists), ['c', 'b', 'd']);
    });
  });

  group('changes', () {
    test('a change asked back is no change; undo drops them all', () {
      final d = SyncMapDraft(_data());
      expect(d.hasChanges, isFalse);
      expect(d.toggleProfile('bed', 'Sam'), isNull);
      expect(d.isOn('bed', 'Sam'), isTrue);
      expect(d.hasChanges, isTrue);
      expect(d.toggleProfile('bed', 'Sam'), isNull);
      expect(d.hasChanges, isFalse);
      d.toggleList('Kids', 'home');
      d.toggleProfile('bed', 'Kids');
      expect(d.changeCount, 2);
      d.undo();
      expect(d.hasChanges, isFalse);
      expect(d.isUsed('Kids', 'home'), isFalse);
      expect(d.isOn('bed', 'Kids'), isTrue);
    });

    test('what Save changes, in the order of the map', () {
      final d = SyncMapDraft(_data());
      d.toggleProfile('bed', 'Sam');
      d.toggleProfile('bed', 'Kids');
      d.toggleList('Kids', 'home');
      final c = d.changes;
      expect(c, hasLength(3));
      expect(c[0].device!.slot, 'bed');
      expect(c[0].names, ['Kids']);
      expect(c[0].added, isFalse);
      expect(c[1].names, ['Sam']);
      expect(c[1].added, isTrue);
      expect(c[2].profile!.id, 'Kids');
      // Kids leaves the bedroom: only the living room is left.
      expect(c[2].devices, 1);
    });

    test('a playlist change counts the devices it reaches', () {
      int reached(SyncMapDraft d, String list) {
        d.toggleList('Main', list);
        final n = d.changes.single.devices;
        d.undo();
        return n;
      }

      expect(reached(SyncMapDraft(_data()), 'sport'), 3);
      expect(reached(SyncMapDraft(_data()), 'file'), 1);
      expect(reached(SyncMapDraft(_data(bedroomOwnLists: true)), 'sport'), 2);
    });

    test('a sync that arrives keeps the changes and drops what came true', () {
      final d = SyncMapDraft(_data());
      var told = 0;
      d.addListener(() => told++);
      d.toggleProfile('bed', 'Sam');
      d.toggleProfile('phone', 'Kids');
      expect(told, 2);
      // The same facts again: nothing to draw.
      d.update(_data());
      expect(told, 2);
      // Another device put Sam in the bedroom meanwhile.
      d.update(_data(shown: {
        'here': {'Main', 'Sam', 'Kids'},
        'bed': {'Main', 'Kids', 'Sam'},
        'phone': {'Main'},
      }));
      expect(told, 3);
      expect(d.isOn('bed', 'Sam'), isTrue);
      expect(d.changeCount, 1);
      expect(d.isOn('phone', 'Kids'), isTrue);
    });
  });

  group('rules', () {
    test('the profile in use and the last one stay', () {
      final d = SyncMapDraft(_data());
      expect(d.toggleProfile('here', 'Main'), SyncMapRefusal.inUse);
      expect(d.toggleProfile('phone', 'Main'), SyncMapRefusal.lastProfile);
      expect(d.toggleProfile('phone', 'Sam'), isNull);
      expect(d.toggleProfile('phone', 'Main'), isNull);
      expect(d.toggleProfile('phone', 'Sam'), SyncMapRefusal.lastProfile);
    });

    test('only the mother ship changes another device', () {
      final d = SyncMapDraft(_data(mother: false));
      expect(d.toggleProfile('bed', 'Sam'), SyncMapRefusal.notMother);
      expect(d.toggleProfile('here', 'Sam'), isNull);
    });

    test('a locked device, one not known yet', () {
      expect(
          SyncMapDraft(_data(mother: false, locked: true))
              .toggleProfile('here', 'Sam'),
          SyncMapRefusal.locked);
      expect(
          SyncMapDraft(_data(phoneKnown: false)).toggleProfile('phone', 'Sam'),
          SyncMapRefusal.unknown);
    });

    test('somebody else\'s playlist, a device with its own playlists', () {
      final d = SyncMapDraft(_data(bedroomOwnLists: true));
      expect(d.toggleList('Main', 'sams'), SyncMapRefusal.notTheirs);
      expect(d.toggleList('Sam', 'sams'), isNull);
      expect(d.toggleList('Main', 'toons', on: 'bed'), SyncMapRefusal.ownLists);
      expect(d.toggleList('Main', 'toons', on: 'here'), isNull);
    });

    test('a file playlist has a line on this device only', () {
      final d = SyncMapDraft(_data());
      final file = d.data.lists.last;
      expect(d.reaches(d.data.devices[0], 'Main', file), isTrue);
      expect(d.reaches(d.data.devices[1], 'Main', file), isFalse);
    });

    test('a Kids profile that gets a playlist needs a parent', () {
      final d = SyncMapDraft(_data());
      d.toggleList('Kids', 'toons');
      expect(d.givesKidsAList, isFalse);
      d.toggleList('Kids', 'home');
      expect(d.givesKidsAList, isTrue);
    });
  });

  group('save', () {
    test('playlists first, whole; then each device\'s changes', () async {
      final d = SyncMapDraft(_data());
      final w = _Writer();
      d.toggleProfile('bed', 'Sam');
      d.toggleProfile('here', 'Kids');
      d.toggleList('Kids', 'home');
      expect(await d.save(w), isTrue);
      expect(w.calls,
          ['home=Kids+Main+Sam', 'here:{Kids: false}', 'bed:{Sam: true}']);
      expect(d.hasChanges, isFalse);
    });

    test('a device locked meanwhile is left alone', () async {
      final d = SyncMapDraft(_data(mother: false));
      final w = _Writer();
      d.toggleProfile('here', 'Sam');
      d.toggleList('Main', 'toons');
      d.update(_data(mother: false, locked: true));
      expect(await d.save(w), isFalse);
      expect(w.calls, ['toons=Kids+Main']);
    });

    test('a failure keeps the changes', () async {
      final d = SyncMapDraft(_data());
      final w = _Writer()..fail = true;
      d.toggleList('Kids', 'home');
      await expectLater(d.save(w), throwsStateError);
      expect(d.hasChanges, isTrue);
    });
  });

  group('the remote', () {
    const n = SyncMapCounts(devices: 3, profiles: 4, lists: 5, bar: true);
    const quiet = SyncMapCounts(devices: 3, profiles: 4, lists: 5, bar: false);
    SyncMapCursor go(SyncMapCursor at, List<SyncMapKey> keys,
            {SyncMapCounts counts = n}) =>
        keys.fold(
            at,
            (at, k) => constellationMove(at, k, counts,
                firstProfile: 1, firstList: 2));

    test('right to the first connected one, left back', () {
      const start = SyncMapCursor();
      final p = go(start, [SyncMapKey.right]);
      expect((p.zone, p.profile), (SyncMapZone.profiles, 1));
      final l = go(p, [SyncMapKey.right]);
      expect((l.zone, l.profile, l.list), (SyncMapZone.lists, 1, 2));
      expect(go(l, [SyncMapKey.right]), l);
      expect(go(l, [SyncMapKey.left]).zone, SyncMapZone.profiles);
      final back = go(l, [SyncMapKey.left, SyncMapKey.left]);
      expect((back.zone, back.profile), (SyncMapZone.devices, null));
      expect(go(back, [SyncMapKey.left]), back);
    });

    test('up from the top = the page\'s bar, down from the end = Save', () {
      expect(go(const SyncMapCursor(), [SyncMapKey.up]).zone, SyncMapZone.top);
      const last = SyncMapCursor(device: 2);
      final bar = go(last, [SyncMapKey.down]);
      expect((bar.zone, bar.bar), (SyncMapZone.bar, 1));
      expect(go(bar, [SyncMapKey.left]).bar, 0);
      expect(go(bar, [SyncMapKey.up]).zone, SyncMapZone.devices);
      expect(go(last, [SyncMapKey.down], counts: quiet), last);
    });

    test('lands on something there is after a playlist or device went', () {
      const at = SyncMapCursor(
          zone: SyncMapZone.lists, device: 2, profile: 3, list: 4);
      final now = at.within(
          const SyncMapCounts(devices: 1, profiles: 2, lists: 0, bar: false));
      expect((now.zone, now.device, now.profile, now.list),
          (SyncMapZone.profiles, 0, 1, 0));
    });
  });

  test('Orbit unless there is more than its orbits show', () {
    expect(SyncMapLook.automatic(_data()), SyncMapLook.orbit);
    final many = SyncMapData(
        devices: _data().devices,
        profiles: [for (var i = 0; i < 9; i++) _viewer('$i')],
        lists: const [],
        shown: const {},
        uses: const {});
    expect(SyncMapLook.automatic(many), SyncMapLook.constellation);
    expect(SyncMapLook.byId('orbit'), SyncMapLook.orbit);
    expect(SyncMapLook.byId('something newer'), isNull);
  });
}
