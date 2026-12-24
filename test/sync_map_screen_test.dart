// Settings > Sync > Sync map with the app's own services: walked with the
// remote on a TV, touched on a phone, saved through the sync's own calls.
// SYNC_MAP_SHOTS=<folder> also saves pictures of it.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/l10n/l10n.dart';
import 'package:nox_iptv/models/playlist_profile.dart';
import 'package:nox_iptv/screens/settings/sync/map/constellation_view.dart';
import 'package:nox_iptv/screens/settings/sync/map/orbit_view.dart';
import 'package:nox_iptv/screens/settings/sync/map/sync_map_list.dart';
import 'package:nox_iptv/screens/settings/sync/map/sync_map_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/cloud_sync.dart';
import 'package:nox_iptv/services/cloud_sync_service.dart';
import 'package:nox_iptv/services/parental_pin.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/sync_device_choice.dart';
import 'package:nox_iptv/services/sync_map.dart';
import 'package:nox_iptv/services/sync_map_cursor.dart';
import 'package:nox_iptv/services/sync_parts.dart';
import 'package:nox_iptv/services/viewer_profile_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:nox_iptv/utils/tv_theme.dart';
import 'package:nox_iptv/widgets/top_notice_overlay.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Sync extends CloudSyncService {
  _Sync(super.storage);
  bool offline = false;
  bool ship = true;
  final choices = <String, SyncDeviceChoice>{
    'bed': const SyncDeviceChoice(profilesHidden: {}),
    'phone':
        const SyncDeviceChoice(profilesHidden: {}, off: {SyncPart.playlists}),
  };
  final saved = <String, Set<String>>{};

  @override
  SyncStatus get status => SyncStatus.on;
  @override
  String? get ownSlot => 'here';
  @override
  SyncMothership? get mothership => SyncMothership(ship ? 'here' : 'bed', 1);
  @override
  bool get isMothership => ship;
  @override
  bool canEdit(String slot) => ship || slot == 'here';
  @override
  SyncDeviceChoice choiceOf(String slot) =>
      choices[slot] ?? const SyncDeviceChoice();
  @override
  Future<void> setProfilesHiddenOn(String slot, Set<String> ids) async {
    saved[slot] = ids;
    choices[slot] =
        SyncDeviceChoice(profilesHidden: ids, off: choiceOf(slot).off);
    notifyListeners();
  }

  @override
  Future<SyncDeviceSlots> devices() async {
    if (offline) throw const SocketException('offline');
    SyncDeviceSlot slot(String id, String name, String kind) => SyncDeviceSlot(
        id: id,
        seen: DateTime(2026, 12, 23, 9),
        you: id == 'here',
        label: SyncDeviceLabel(name: name, kind: kind, app: '1.0.78'));
    return SyncDeviceSlots(6, [
      slot('bed', 'Bedroom', 'tv'),
      slot('here', 'Living room TV', 'tv'),
      slot('phone', 'Pixel', 'phone'),
    ]);
  }
}

void main() {
  late _Sync sync;
  late ViewerProfileService viewers;
  late PlaylistManager playlists;
  late AppPreferences prefs;
  late StorageService storage;
  final shots = Platform.environment['SYNC_MAP_SHOTS'];

  setUpAll(() async {
    if (shots == null) return;
    const fonts = 'C:/src/flutter/bin/cache/artifacts/material_fonts';
    for (final (family, files) in [
      ('Roboto', ['roboto-regular', 'roboto-medium', 'roboto-bold']),
      ('MaterialIcons', ['materialicons-regular']),
    ]) {
      final loader = FontLoader(family);
      for (final f in files) {
        final ext = family == 'Roboto' ? 'ttf' : 'otf';
        loader.addFont(Future.value(
            ByteData.sublistView(await File('$fonts/$f.$ext').readAsBytes())));
      }
      await loader.load();
    }
  });

  Future<void> shot(WidgetTester tester, String name) async {
    if (shots == null) return;
    final box = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(const ValueKey('shot')));
    await tester.runAsync(() async {
      final image = await box.toImage(pixelRatio: 1.5);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      await File('$shots/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
    });
  }

  Future<void> pump(WidgetTester tester,
      {Size size = const Size(960, 540),
      SyncMapLook? look = SyncMapLook.constellation,
      bool offline = false,
      bool ship = true,
      int more = 0}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    L10n.code = 'en';
    SharedPreferences.setMockInitialValues({});
    storage = StorageService();
    await storage.init();
    prefs = AppPreferences(storage)..isTelevision = size.width > 700;
    await prefs.init();
    if (look != null) prefs.setSyncMapLook(look);
    PlaylistProfile list(String id, String name, int i, {String? owner}) =>
        PlaylistProfile(
            id: id,
            name: name,
            mode: 'm3u',
            m3uUrl: 'http://x/$id.m3u',
            sortOrder: i,
            owner: owner,
            createdAt: DateTime(2026));
    playlists = PlaylistManager(storage, CatalogDatabase());
    for (final p in [
      list('home', 'Home', 0),
      list('sport', 'Sports', 1),
      list('toons', 'Cartoons', 2),
      for (var i = 0; i < more; i++)
        list('more$i', 'Another playlist with a long name $i', 3 + i),
    ]) {
      await tester.runAsync(() => playlists.addPlaylist(p));
    }
    viewers = ViewerProfileService(
        storage, playlists, PlaybackService(storage, playlists));
    for (final (i, name) in [
      'Bella',
      'Kids',
      for (var i = 0; i < more; i++) 'Somebody else $i'
    ].indexed) {
      // Ids are the clock's microseconds: Windows' clock can repeat one.
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 3)));
      await viewers.createProfile(
          name: name, colorIndex: i + 2, isRestricted: name == 'Kids');
    }
    sync = _Sync(storage)
      ..offline = offline
      ..ship = ship;
    addTearDown(sync.dispose);
    await tester.pumpWidget(RepaintBoundary(
      key: const ValueKey('shot'),
      child: MultiProvider(
        providers: [
          Provider.value(value: storage),
          ChangeNotifierProvider.value(value: prefs),
          ChangeNotifierProvider<CloudSyncService>.value(value: sync),
          ChangeNotifierProvider.value(value: viewers),
          ChangeNotifierProvider.value(value: playlists),
          Provider.value(value: ParentalPin(storage)),
        ],
        child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: tvThemeFor(
                AppConstants.cyberpunkPalettes
                    .firstWhere((p) => p.label == 'Dark / Gold'),
                false),
            builder: (_, child) =>
                Stack(children: [child!, const TopNoticeOverlay()]),
            home: const Scaffold()),
      ),
    ));
    final nav = tester.state<NavigatorState>(find.byType(Navigator));
    // ignore: unawaited_futures
    nav.push(MaterialPageRoute<void>(builder: (_) => const SyncMapScreen()));
    await tester.pumpAndSettle();
  }

  String id(String name) =>
      viewers.profiles.firstWhere((p) => p.displayName == name).id;
  String hint(WidgetTester tester) =>
      tester.widget<Text>(find.byKey(const ValueKey('map-hint'))).data!;
  Future<void> press(WidgetTester tester, List<LogicalKeyboardKey> keys) async {
    for (final k in keys) {
      await tester.sendKeyEvent(k);
      await tester.pumpAndSettle();
    }
  }

  const up = LogicalKeyboardKey.arrowUp, down = LogicalKeyboardKey.arrowDown;
  const left = LogicalKeyboardKey.arrowLeft;
  const right = LogicalKeyboardKey.arrowRight, ok = LogicalKeyboardKey.select;

  testWidgets('walked with the remote; saved only by Save', (tester) async {
    await pump(tester);
    // This device first, lit, the remote on it at once.
    expect(find.byType(ConstellationView), findsOneWidget);
    expect(find.text('Profiles on Living room TV'), findsOneWidget);
    expect(hint(tester), 'Up / Down: another device · Right: its profiles');
    await shot(tester, 'constellation-1');
    // The bedroom, its first profile, then Bella off it.
    await press(tester, [down, right, down]);
    expect(hint(tester), 'OK: take Bella off Bedroom · Right: its playlists');
    await press(tester, [ok]);
    expect(find.text('1 change to save'), findsOneWidget);
    expect(find.text('Bedroom: without Bella'), findsOneWidget);
    expect(sync.saved, isEmpty);
    // Home away from the kids, everywhere they are.
    await press(tester, [down, right]);
    expect(find.text('Playlists of Kids'), findsOneWidget);
    await press(tester, [ok]);
    expect(find.text('2 changes to save'), findsOneWidget);
    await shot(tester, 'constellation-2');
    // Down past the end of the column: Save.
    await press(tester, [down, down, down]);
    expect(hint(tester), 'OK: confirm · Up: back to the map');
    await press(tester, [ok]);
    expect(sync.saved, {
      'bed': {id('Bella')}
    });
    expect(find.text('Saved. Each device follows at its next sync.'),
        findsOneWidget);
    expect(find.text('2 changes to save'), findsNothing);
    // The kids lost what was asked, nobody else, and nothing else.
    expect(playlists.playlistViewers('home'),
        {AppConstants.mainViewerId, id('Bella')});
    expect(playlists.playlistViewers('sport'), hasLength(3));
    expect(tester.takeException(), isNull);
  });

  testWidgets('what can\'t change says why', (tester) async {
    await pump(tester, ship: false);
    // The profile in use stays on this device.
    await press(tester, [right]);
    expect(
        hint(tester),
        'The profile in use stays on this device. Switch to another one '
        'first. · Right: its playlists');
    await press(tester, [ok]);
    expect(find.byKey(const ValueKey('map-save')), findsNothing);
    // Another device is the mother ship's.
    await press(tester, [left, down, right, ok]);
    expect(hint(tester), startsWith('Only the mother ship can change'));
    expect(find.byKey(const ValueKey('map-save')), findsNothing);
    // The phone keeps its own playlists.
    await press(tester, [left, down]);
    expect(hint(tester), 'Pixel keeps its own playlists.');
    await press(tester, [right, right, ok]);
    expect(hint(tester), 'Pixel keeps its own playlists.');
    expect(find.byKey(const ValueKey('map-save')), findsNothing);
    await tester.pump(const Duration(seconds: 10));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Undo, and Back asks while something isn\'t saved',
      (tester) async {
    await pump(tester);
    await press(tester, [down, right, down, ok]);
    await press(tester, [down, down]);
    await press(tester, [left, ok]);
    expect(find.text('1 change to save'), findsNothing);
    await press(tester, [right, down, ok]);
    expect(find.text('1 change to save'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Save your changes?'), findsOneWidget);
    await press(tester, [down, ok]);
    expect(find.byType(SyncMapScreen), findsNothing);
    expect(sync.saved, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Orbit: walked with the remote; no moons, nowhere to go',
      (tester) async {
    await pump(tester, look: SyncMapLook.orbit);
    SyncMapCursor at() =>
        tester.widget<OrbitView>(find.byType(OrbitView)).view.cursor;
    await press(tester, [up, right]);
    expect(at().zone, SyncMapZone.profiles);
    await shot(tester, 'orbit-planet');
    await press(tester, [up]);
    expect(at().zone, SyncMapZone.lists);
    await press(tester, [ok]);
    expect(find.text('1 change to save'), findsOneWidget);
    await shot(tester, 'orbit-moon');
    // The phone keeps its own playlists: none are drawn, so Up from a planet
    // leaves the map instead of lighting nothing.
    await press(tester, [left, down, right, right]);
    expect(at().zone, SyncMapZone.devices);
    expect(at().device, 2);
    await shot(tester, 'orbit-phone');
    await press(tester, [up]);
    expect(at().zone, SyncMapZone.profiles);
    await press(tester, [up]);
    expect(at().zone, SyncMapZone.profiles);
    await press(tester, [down, ok]);
    expect(at().zone, isNot(SyncMapZone.lists));
    // From a moon to a device that has none: on its planet's level or lower.
    await press(tester, [down, left, up, up]);
    expect(at().zone, SyncMapZone.lists);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the other look is one press away and remembered',
      (tester) async {
    await pump(tester, look: null);
    // Three of each: Orbit by itself.
    expect(find.byType(OrbitView), findsOneWidget);
    await shot(tester, 'orbit-1');
    prefs.setSyncMapLook(SyncMapLook.constellation);
    await tester.pumpAndSettle();
    expect(find.byType(ConstellationView), findsOneWidget);
    expect(hint(tester), isNotEmpty);
    await press(tester, [up]);
    expect(hint(tester), isEmpty, reason: 'OK changes the look up here');
    await press(tester, [ok]);
    expect(find.byType(OrbitView), findsOneWidget);
    expect(prefs.syncMapLook, SyncMapLook.orbit);
    expect(storage.getSyncMapLook(), 'orbit');
    expect(tester.takeException(), isNull);
  });

  testWidgets('a long household: the part around the remote', (tester) async {
    await pump(tester, look: null, more: 9);
    expect(find.byType(ConstellationView), findsOneWidget);
    await shot(tester, 'constellation-long-1');
    await press(tester, [right, right, for (var i = 0; i < 9; i++) down]);
    await shot(tester, 'constellation-long-2');
    expect(find.text('Another playlist with a long name 6'), findsOneWidget);
    expect(find.text('Home'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a mouse: the first click goes there, the second changes',
      (tester) async {
    await pump(tester, size: const Size(1280, 720));
    await tester.tap(find.text('Bedroom'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bella'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('map-save')), findsNothing);
    await tester.tap(find.text('Bella'));
    await tester.pumpAndSettle();
    expect(find.text('Bedroom: without Bella'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('map-save')));
    await tester.pumpAndSettle();
    expect(sync.saved.keys, ['bed']);
    await shot(tester, 'constellation-1280');
    expect(tester.takeException(), isNull);
  });

  testWidgets('a phone: a card per device', (tester) async {
    await pump(tester, size: const Size(390, 844));
    expect(find.byType(SyncMapCards), findsOneWidget);
    await shot(tester, 'phone-1');
    await tester.tap(find.byKey(const ValueKey('map-device-bed')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('map-on-bed-${id('Bella')}')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('map-profile-bed-${id('Kids')}')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('map-list-${id('Kids')}-toons')));
    await tester.pumpAndSettle();
    expect(find.text('2 changes to save'), findsOneWidget);
    await shot(tester, 'phone-2');
    await tester.tap(find.byKey(const ValueKey('map-save')));
    await tester.pumpAndSettle();
    expect(sync.saved, {
      'bed': {id('Bella')}
    });
    expect(tester.takeException(), isNull);
  });

  testWidgets('no internet: says so, Try again loads it', (tester) async {
    await pump(tester, offline: true);
    expect(find.byType(ConstellationView), findsNothing);
    expect(find.text('Try again'), findsOneWidget);
    sync.offline = false;
    await press(tester, [ok]);
    expect(find.byType(ConstellationView), findsOneWidget);
    expect(hint(tester), startsWith('Up / Down'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('larger text still fits', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await pump(tester, more: 4);
    await press(tester, [down, right, down, ok]);
    await shot(tester, 'constellation-large-text');
    expect(tester.takeException(), isNull);
  });
}
