// The Sync page in Playlist Manager's look (owner, 2026-12-18): tabs along
// the top, glass cards under them, and How sync works.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/l10n/l10n.dart';
import 'package:nox_iptv/models/viewer_profile.dart';
import 'package:nox_iptv/screens/manage/manage_profile_screen.dart';
import 'package:nox_iptv/screens/settings/settings_menu_screen.dart';
import 'package:nox_iptv/screens/settings/sync/map/constellation_view.dart';
import 'package:nox_iptv/screens/settings/sync/map/orbit_view.dart';
import 'package:nox_iptv/screens/settings/sync/map/sync_map_list.dart';
import 'package:nox_iptv/screens/settings/sync/map/sync_map_preview.dart';
import 'package:nox_iptv/screens/settings/sync/map/sync_map_screen.dart';
import 'package:nox_iptv/screens/settings/sync/profile_sync_screens.dart';
import 'package:nox_iptv/screens/settings/sync/sync_how_it_works.dart';
import 'package:nox_iptv/screens/settings/sync_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/cloud_sync.dart';
import 'package:nox_iptv/services/cloud_sync_service.dart';
import 'package:nox_iptv/services/manage/managing.dart';
import 'package:nox_iptv/services/parental_pin.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/profile_sync.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/sync_device_choice.dart';
import 'package:nox_iptv/services/sync_map.dart';
import 'package:nox_iptv/services/sync_parts.dart';
import 'package:nox_iptv/services/viewer_profile_service.dart';
import 'package:nox_iptv/widgets/glass_filter_chip.dart';
import 'package:nox_iptv/widgets/mode_button.dart';
import 'package:nox_iptv/widgets/setting_row.dart';
import 'package:nox_iptv/widgets/tv_app_bar_button.dart';
import 'package:nox_iptv/services/web_manage/web_manage_host.dart';
import 'package:nox_iptv/services/web_manage/web_manage_relay.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'sync_rows.dart';

class _Sync extends CloudSyncService {
  _Sync(super.storage);
  SyncStatus state = SyncStatus.on;
  final removed = <String>[];

  @override
  SyncStatus get status => state;

  @override
  DateTime? get lastSync => DateTime.now().subtract(const Duration(minutes: 2));

  @override
  Future<SyncDeviceSlots> devices() async => SyncDeviceSlots(4, [
        SyncDeviceSlot(
            id: 'box',
            seen: DateTime(2026, 12, 18, 9),
            label: const SyncDeviceLabel(
                name: 'Den box', kind: 'tv', app: '1.0.70')),
        SyncDeviceSlot(
            id: 'me',
            seen: DateTime(2026, 12, 18, 10),
            you: true,
            label: const SyncDeviceLabel(
                name: 'Living room TV',
                kind: 'tv',
                app: '1.0.78',
                syncFeatures: [kProfileSyncFeature])),
        if (!removed.contains('phone'))
          SyncDeviceSlot(
              id: 'phone',
              seen: DateTime(2026, 12, 18, 8),
              label: const SyncDeviceLabel(
                  name: 'Pixel',
                  kind: 'phone',
                  app: '1.0.78',
                  syncFeatures: [kProfileSyncFeature])),
      ]);

  @override
  Future<void> removeDevice(String slot) async {
    removed.add(slot);
    notifyListeners();
  }
}

/// Its files in memory: a widget test has no time for real ones.
class _MemoryStorage extends StorageService {
  final files = <String, String>{};
  @override
  Future<String?> readCacheFile(String name) async => files[name];
  @override
  Future<void> writeCacheFile(String name, String content) async =>
      files[name] = content;
}

/// The owner's real sync at box 1348: this device is the mother ship, the
/// den box keeps Appearance to itself, versions as test builds name them.
class _OwnersSync extends _Sync {
  _OwnersSync(super.storage);

  @override
  String? get ownSlot => 'me';

  @override
  SyncMothership? get mothership => const SyncMothership('me', 1);

  @override
  SyncDeviceChoice choiceOf(String slot) => slot == 'box'
      ? const SyncDeviceChoice(off: {SyncPart.appearance})
      : const SyncDeviceChoice();

  @override
  Future<SyncDeviceSlots> devices() async => SyncDeviceSlots(4, [
        for (final d in (await super.devices()).devices)
          SyncDeviceSlot(
              id: d.id,
              seen: d.seen,
              you: d.you,
              label: SyncDeviceLabel(
                  name: d.label!.name,
                  kind: d.label!.kind,
                  app: '1.0.77-dev.1346',
                  syncFeatures: d.label!.syncFeatures)),
      ]);
}

class _Ship extends _Sync {
  _Ship(super.storage);
  @override
  bool get isMothership => true;
}

class _NoHandler implements WebManageHandler {
  @override
  Future<String> shipName() async => 'Living room TV';
  @override
  Future<Map<String, Object?>> handle(String m, Map<String, Object?> p) async =>
      const {};
}

class _QuietRelay implements WebRelay {
  _QuietRelay(this.secret);
  @override
  final String secret;
  @override
  Future<({String code, Duration life})> code() => throw UnimplementedError();
  @override
  Future<void> dropCode() async {}
  @override
  Future<({String id, String message})?> poll() =>
      Completer<({String id, String message})?>().future;
  @override
  Future<void> reply(String id, String message) async {}
  @override
  void close() {}
}

void main() {
  late _Sync sync;
  late ViewerProfileService viewers;
  late AppPreferences prefs;

  Future<void> pump(WidgetTester tester,
      {Size size = const Size(960, 540),
      SyncTab tab = SyncTab.overview,
      SyncStatus state = SyncStatus.on}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    L10n.code = 'en';
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService();
    await storage.init();
    prefs = AppPreferences(storage)..isTelevision = size.width > 700;
    await prefs.init();
    final playlists = PlaylistManager(storage, CatalogDatabase());
    viewers = ViewerProfileService(
        storage, playlists, PlaybackService(storage, playlists));
    await viewers.createProfile(
        name: 'Bella', colorIndex: 2, isRestricted: false);
    sync = _Sync(storage)..state = state;
    addTearDown(sync.dispose);
    await tester.pumpWidget(MultiProvider(
      providers: [
        Provider.value(value: storage),
        ChangeNotifierProvider.value(value: prefs),
        ChangeNotifierProvider<CloudSyncService>.value(value: sync),
        ChangeNotifierProvider.value(value: viewers),
        ChangeNotifierProvider.value(value: playlists),
        Provider.value(value: ParentalPin(storage)),
      ],
      // Opened over another page, as from Settings: Back is there.
      child: MaterialApp(theme: ThemeData.dark(), home: const Scaffold()),
    ));
    final nav = tester.state<NavigatorState>(find.byType(Navigator));
    // ignore: unawaited_futures
    nav.push(MaterialPageRoute<void>(builder: (_) => SyncScreen(tab: tab)));
    await tester.pumpAndSettle();
  }

  Future<void> key(WidgetTester tester, LogicalKeyboardKey k) async {
    await tester.sendKeyEvent(k);
    await tester.pumpAndSettle();
  }

  FocusNode tabNode(WidgetTester tester, String name) => tester
      .widget<GlassFilterChip>(find.byKey(ValueKey('sync-tab-$name')))
      .focusNode;

  Finder tile(String title) => syncRow(title);

  bool focusIn(Finder f) {
    final ctx = FocusManager.instance.primaryFocus?.context;
    if (ctx == null) return false;
    final el = f.evaluate().single;
    var found = false;
    ctx.visitAncestorElements((a) {
      if (identical(a, el)) found = true;
      return !found;
    });
    return found || identical(ctx, el);
  }

  bool focused(WidgetTester tester, String title) =>
      syncRowNode(tester, title, first: true).hasFocus;

  for (final phone in [false, true]) {
    final size = phone ? const Size(390, 844) : const Size(960, 540);
    final where = phone ? 'phone' : '960x540';

    testWidgets('Devices tab ($where): this device first, then each card',
        (tester) async {
      await pump(tester, size: size, tab: SyncTab.devices);
      expect(tabNode(tester, 'devices').hasFocus, isTrue);
      // This device leads.
      final mine =
          tester.getTopLeft(find.byKey(const ValueKey('sync-device-card-me')));
      final box =
          tester.getTopLeft(find.byKey(const ValueKey('sync-device-card-box')));
      expect(mine.dy < box.dy || mine.dx < box.dx, isTrue);
      // One line each: kind · version (· when it last synced).
      expect(find.text('TV · 1.0.78'), findsOneWidget);
      expect(find.textContaining('TV · 1.0.70 · '), findsOneWidget);
      expect(find.textContaining('Phone · 1.0.78 · '), findsOneWidget);
      expect(find.text('Den box'), findsOneWidget);
      // The box without profile syncs says so; the phone doesn't.
      expect(find.text('Needs the newer VesperTV for profile syncs'),
          findsOneWidget);
      expect(
          find.text('3 of 4 places used. A device unused for 30 days frees '
              'its place on its own.'),
          findsOneWidget);
      // Small icon actions, not list rows: This device has no Remove.
      expect(find.byKey(const ValueKey('sync-dev-me-remove')), findsNothing);
      expect(find.byKey(const ValueKey('sync-dev-phone-remove')), findsOne);
      // Down into the cards (the first card's action), Up back to the tab.
      await key(tester, LogicalKeyboardKey.arrowDown);
      expect(focusIn(find.byKey(const ValueKey('sync-dev-me'))), isTrue);
      await key(tester, LogicalKeyboardKey.arrowUp);
      expect(tabNode(tester, 'devices').hasPrimaryFocus, isTrue);
      // Remove asks first, then frees the place.
      final remove = find.descendant(
          of: find.byKey(const ValueKey('sync-dev-phone-remove')),
          matching: find.byType(TvAppBarButton));
      await tester.ensureVisible(remove);
      await tester.pumpAndSettle();
      await tester.tap(remove);
      await tester.pumpAndSettle();
      expect(find.text('Remove Pixel'), findsWidgets);
      await tester.tap(tile('Remove Pixel').last);
      await tester.pumpAndSettle();
      expect(sync.removed, ['phone']);
      expect(
          find.byKey(const ValueKey('sync-device-card-phone')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Profiles tab ($where): a card per profile', (tester) async {
      await pump(tester, size: size, tab: SyncTab.profiles);
      expect(find.text('Main'), findsOneWidget);
      expect(find.text('Bella'), findsOneWidget);
      expect(find.text('With the household'), findsNWidgets(2));
      // The den box has an older VesperTV: one line says what waits.
      expect(
          find.text('Sharing and their own sync wait for: Den box (needs the '
              'newer VesperTV). Update it or remove it in Devices.'),
          findsOneWidget);
      expect(find.text('On this device, Den box, Pixel'), findsNWidgets(2));
      expect(tile('Add a profile from another home'), findsOneWidget);
      await tester.tap(find.byTooltip('Change how Bella syncs'));
      await tester.pumpAndSettle();
      expect(find.byType(SyncProfileScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Overview + Advanced ($where)', (tester) async {
      await pump(tester, size: size);
      expect(find.text('In sync · 2 min ago'), findsWidgets);
      expect(find.text('3 devices · 2 profiles'), findsOneWidget);
      expect(focused(tester, 'Sync now'), isTrue);
      await key(tester, LogicalKeyboardKey.arrowUp);
      expect(tabNode(tester, 'overview').hasPrimaryFocus, isTrue);
      // Up from the tabs = Back; Down from Back = the tab again.
      await key(tester, LogicalKeyboardKey.arrowUp);
      expect(tabNode(tester, 'overview').hasFocus, isFalse);
      await key(tester, LogicalKeyboardKey.arrowDown);
      expect(tabNode(tester, 'overview').hasPrimaryFocus, isTrue);
      // Left on the first tab stays; Right walks the tabs.
      await key(tester, LogicalKeyboardKey.arrowLeft);
      expect(tabNode(tester, 'overview').hasPrimaryFocus, isTrue);
      for (final t in ['map', 'devices', 'profiles', 'advanced']) {
        await key(tester, LogicalKeyboardKey.arrowRight);
        expect(tabNode(tester, t).hasPrimaryFocus, isTrue, reason: t);
      }
      expect(find.text("Where it's kept"), findsOneWidget);
      expect(find.text('Recovery'), findsOneWidget);
      expect(tile('Stop syncing on this device'), findsOneWidget);
      await tester.ensureVisible(tile('How sync works'));
      await tester.tap(tile('How sync works'));
      await tester.pumpAndSettle();
      expect(find.byType(SyncHowItWorksScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Sync off ($where): only the first question', (tester) async {
      await pump(tester, size: size, state: SyncStatus.off);
      expect(find.byType(GlassFilterChip), findsNothing);
      expect(find.text('Who uses VesperTV on this device?'), findsOneWidget);
      expect(focused(tester, 'Just me'), isTrue);
      expect(tile('I have a code from another device'), findsOneWidget);
      await tester.ensureVisible(tile('New to sync? See how it works'));
      await tester.tap(tile('New to sync? See how it works'));
      await tester.pumpAndSettle();
      expect(find.byType(SyncHowItWorksScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('How sync works ($where): Left / Right, OK, Done, Back',
        (tester) async {
      await pump(tester, size: size);
      final ctx = tester.element(find.byType(SyncScreen));
      // ignore: unawaited_futures
      openSyncHowItWorks(ctx);
      await tester.pumpAndSettle();
      final next = find.byKey(const ValueKey('sync-how-next'));
      Finder slide(int i) => find.byKey(ValueKey('sync-how-slide-$i'));
      expect(slide(0), findsOneWidget);
      expect(find.text('One setup on every device'), findsOneWidget);
      expect(tester.widget<ModeButton>(next).label, 'Next');
      // Right / Left move; Left on the first stays.
      await key(tester, LogicalKeyboardKey.arrowLeft);
      expect(find.text('One setup on every device'), findsOneWidget);
      await key(tester, LogicalKeyboardKey.arrowRight);
      expect(find.text('Adding a device'), findsOneWidget);
      await key(tester, LogicalKeyboardKey.arrowLeft);
      expect(find.text('One setup on every device'), findsOneWidget);
      if (phone) {
        // A swipe.
        await tester.fling(slide(0), const Offset(-300, 0), 1000);
        await tester.pumpAndSettle();
        expect(find.text('Adding a device'), findsOneWidget);
        await key(tester, LogicalKeyboardKey.arrowLeft);
      }
      // OK = Next, four times to the last; it says Done.
      for (var i = 0; i < 4; i++) {
        await key(tester, LogicalKeyboardKey.select);
      }
      expect(find.text('Private'), findsOneWidget);
      expect(tester.widget<ModeButton>(next).label, 'Done');
      await key(tester, LogicalKeyboardKey.arrowRight);
      expect(find.text('Private'), findsOneWidget);
      await key(tester, LogicalKeyboardKey.select);
      expect(find.byType(SyncHowItWorksScreen), findsNothing);
      // Back closes it too.
      // ignore: unawaited_futures
      openSyncHowItWorks(ctx);
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(SyncHowItWorksScreen), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  // Owner, 2026-12-24: "move Sync Map to the top of the sync panel with
  // overview devices profiles", started from the devices or the profiles.
  testWidgets('Sync map tab: a still picture; OK opens the map',
      (tester) async {
    await pump(tester);
    expect(tile('Sync map'), findsNothing, reason: 'no row in Overview');
    await key(tester, LogicalKeyboardKey.arrowUp);
    await key(tester, LogicalKeyboardKey.arrowRight);
    expect(tabNode(tester, 'map').hasPrimaryFocus, isTrue);
    expect(find.text('OK: open the map'), findsOneWidget);
    expect(find.byType(SyncMapPreview), findsOneWidget);
    expect(find.byType(OrbitView), findsOneWidget);
    // Down: Open the map, then what it starts from. The picture follows.
    FocusNode chip(String id) => tester
        .widget<GlassFilterChip>(find.byKey(ValueKey('sync-$id')))
        .focusNode;
    await key(tester, LogicalKeyboardKey.arrowDown);
    expect(chip('map').hasPrimaryFocus, isTrue);
    await key(tester, LogicalKeyboardKey.arrowRight);
    expect(chip('map-from-devices').hasPrimaryFocus, isTrue);
    await key(tester, LogicalKeyboardKey.arrowRight);
    expect(chip('map-from-profiles').hasPrimaryFocus, isTrue);
    await key(tester, LogicalKeyboardKey.select);
    expect(prefs.syncMapStart, SyncMapStart.profiles);
    expect(tester.widget<OrbitView>(find.byType(OrbitView)).view.start,
        SyncMapStart.profiles);
    expect(chip('map-from-profiles').hasPrimaryFocus, isTrue);
    // Nothing in the picture takes the remote.
    await key(tester, LogicalKeyboardKey.arrowDown);
    expect(chip('map-from-profiles').hasPrimaryFocus, isTrue);
    prefs.setSyncMapLook(SyncMapLook.constellation);
    await tester.pumpAndSettle();
    expect(find.byType(ConstellationView), findsOneWidget);
    // OK on the tab opens the page; Back comes back to the tab.
    await key(tester, LogicalKeyboardKey.arrowUp);
    expect(tabNode(tester, 'map').hasPrimaryFocus, isTrue);
    await key(tester, LogicalKeyboardKey.select);
    expect(find.byType(SyncMapScreen), findsOneWidget);
    expect(find.text('Start from devices'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(SyncMapScreen), findsNothing);
    expect(tabNode(tester, 'map').hasPrimaryFocus, isTrue);
    // So does Open the map, and a click on the picture.
    await key(tester, LogicalKeyboardKey.arrowDown);
    await key(tester, LogicalKeyboardKey.select);
    expect(find.byType(SyncMapScreen), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(chip('map').hasPrimaryFocus, isTrue);
    await tester.tap(find.byKey(const ValueKey('sync-map-preview')));
    await tester.pumpAndSettle();
    expect(find.byType(SyncMapScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Sync map on a phone: a tap opens the cards at once',
      (tester) async {
    await pump(tester, size: const Size(390, 844));
    await tester.tap(find.byKey(const ValueKey('sync-tab-map')));
    await tester.pumpAndSettle();
    expect(find.byType(SyncMapCards), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('3 devices · 2 profiles'), findsOneWidget,
        reason: 'Overview still shows');
    expect(tester.takeException(), isNull);
  });

  testWidgets('On the web: Down goes to New code, not to a browser\'s bin',
      (tester) async {
    final before = WebManage.instance;
    final web = WebManage.forTest(
        newRelay: _QuietRelay.new, clock: DateTime.now, passwordIterations: 10);
    WebManage.instance = web;
    addTearDown(() {
      WebManage.instance = before;
      web.dispose();
    });
    await pump(tester);
    final storage =
        tester.element(find.byType(SyncScreen)).read<StorageService>();
    String bytes(int n) =>
        base64Url.encode(List.filled(n, 7)).replaceAll('=', '');
    await storage.setWebManage(jsonEncode({
      'p': {'salt': bytes(16), 'it': 10, 'v': bytes(256)},
      'room': 'A' * 43,
      'b': [
        {'i': 'a', 'k': 'k', 'n': 'Chrome, Windows', 'a': 1, 'l': 1}
      ],
    }));
    web.attach(storage: storage, sync: _Ship(storage), handler: _NoHandler());
    // The page again, now with its tab.
    final nav = tester.state<NavigatorState>(find.byType(Navigator))..pop();
    await tester.pumpAndSettle();
    // ignore: unawaited_futures
    nav.push(MaterialPageRoute<void>(
        builder: (_) => const SyncScreen(tab: SyncTab.web)));
    await tester.pumpAndSettle();
    tabNode(tester, 'web').requestFocus();
    await tester.pump();
    expect(find.byTooltip('Remove Chrome, Windows'), findsOneWidget);
    await key(tester, LogicalKeyboardKey.arrowDown);
    expect(focused(tester, 'New code'), isTrue);
    await key(tester, LogicalKeyboardKey.arrowRight);
    expect(focused(tester, 'Turn off'), isTrue);
    await key(tester, LogicalKeyboardKey.arrowUp);
    expect(focusIn(find.byTooltip('Remove Chrome, Windows')), isTrue);
    await key(tester, LogicalKeyboardKey.arrowUp);
    expect(tabNode(tester, 'web').hasPrimaryFocus, isTrue);
  });

  testWidgets('longer names: the tab the remote is on comes into view',
      (tester) async {
    await pump(tester, size: const Size(420, 844));
    await key(tester, LogicalKeyboardKey.arrowUp);
    for (final t in ['map', 'devices', 'profiles', 'advanced']) {
      await key(tester, LogicalKeyboardKey.arrowRight);
      expect(tabNode(tester, t).hasPrimaryFocus, isTrue, reason: t);
      final box = tester.getRect(find.byKey(ValueKey('sync-tab-$t')));
      expect(box.left >= 0 && box.right <= 420, isTrue, reason: '$t $box');
    }
    expect(tester.takeException(), isNull);
  });

  // Box 1348 (owner: "the content is way too big"): in Settings' right pane
  // at 960x540 each tab fits whole with his real counts, 3 devices and 4
  // profiles.
  testWidgets('Settings pane 960x540: every tab fits without scrolling',
      (tester) async {
    tester.view.physicalSize = const Size(960, 540);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    L10n.code = 'en';
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
            'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
            (_) async => const StandardMessageCodec().encodeMessage([null]));
    final storage = _MemoryStorage();
    await storage.init();
    final prefs = AppPreferences(storage)..isTelevision = true;
    await prefs.init();
    final playlists = PlaylistManager(storage, CatalogDatabase());
    final viewers = ViewerProfileService(
        storage, playlists, PlaybackService(storage, playlists));
    for (final name in ['Bella', 'Sam', 'Kids room']) {
      // Ids are the clock's microseconds: Windows' clock can repeat one.
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 3)));
      await viewers.createProfile(
          name: name, colorIndex: 2, isRestricted: false);
    }
    expect(viewers.profiles.length, 4);
    final sync = _OwnersSync(storage);
    addTearDown(sync.dispose);
    // The mother ship has the On the web tab (its full height with a password
    // and browsers: web_manage_tab_test.dart).
    WebManage.instance
        .attach(storage: storage, sync: sync, handler: _NoHandler());
    await tester.pumpWidget(MultiProvider(
      providers: [
        Provider.value(value: storage),
        ChangeNotifierProvider.value(value: prefs),
        ChangeNotifierProvider<CloudSyncService>.value(value: sync),
        ChangeNotifierProvider.value(value: viewers),
        ChangeNotifierProvider.value(value: playlists),
        Provider.value(value: ParentalPin(storage)),
      ],
      child: MaterialApp(
          theme: ThemeData.dark(), home: const SettingsMenuScreen()),
    ));
    await tester.pumpAndSettle();
    tester
        .widget<SettingRow>(find.widgetWithText(SettingRow, 'Sync').first)
        .focusNode!
        .requestFocus();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();
    expect(find.byType(SyncScreen), findsOneWidget);
    await key(tester, LogicalKeyboardKey.arrowRight);
    final extents = <String, double>{};
    for (final t in SyncTab.values) {
      if (t != SyncTab.overview) {
        await key(tester, LogicalKeyboardKey.arrowRight);
      }
      expect(tabNode(tester, t.name).hasPrimaryFocus, isTrue, reason: t.name);
      final scroll = tester.state<ScrollableState>(find.descendant(
          of: find.byKey(ValueKey('sync-tab-body-${t.name}')),
          matching: find.byType(Scrollable)));
      extents[t.name] = scroll.position.maxScrollExtent;
      if (t == SyncTab.devices) {
        expect(find.text('Mother ship'), findsOneWidget);
        expect(find.text('Keeps its own: Appearance'), findsOneWidget);
      }
    }
    expect(extents, {for (final t in SyncTab.values) t.name: 0.0});
    expect(find.byKey(const ValueKey('sync-device-card-box')), findsNothing);
    expect(tester.takeException(), isNull);

    // Manage a profile from its card (owner, 2026-12-26: "not manage
    // profile"): the others' only, then back on the same button.
    Managing.instance.attach(
        storage: storage, sync: sync, playlist: playlists, viewers: viewers);
    addTearDown(() => Managing.instance.debugSet(null));
    await key(tester, LogicalKeyboardKey.arrowLeft);
    expect(tabNode(tester, 'web').hasPrimaryFocus, isTrue);
    await key(tester, LogicalKeyboardKey.arrowLeft);
    expect(tabNode(tester, 'profiles').hasPrimaryFocus, isTrue);
    expect(find.byTooltip('Manage Main'), findsNothing);
    expect(find.byTooltip('Manage Sam'), findsOneWidget);
    expect(find.byTooltip('Manage Kids room'), findsOneWidget);
    await tester.tap(find.byTooltip('Manage Bella'));
    await tester.pumpAndSettle();
    expect(find.text('Managing Bella'), findsOneWidget);
    expect(viewers.active.name, 'Bella');
    expect(Managing.instance.now!.devices.values, contains('Pixel'));
    await tester.tap(find.text('Done'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.byType(ManageProfileScreen), findsNothing);
    expect(viewers.active.id, ViewerProfile.mainId);
    expect(find.byTooltip('Manage Bella'), findsOneWidget);
    final at = FocusManager.instance.primaryFocus!.context!;
    expect(
        find.ancestor(
            of: find.byElementPredicate((e) => identical(e, at)),
            matching: find.byTooltip('Manage Bella')),
        findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
