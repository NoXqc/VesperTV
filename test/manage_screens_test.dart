// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

// Manage's pages: the device's page, its Manage page, and the question on
// the managed TV.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/utils/app_store.dart';
import 'package:nox_iptv/models/viewer_profile.dart';
import 'package:nox_iptv/screens/manage/manage_ask.dart';
import 'package:nox_iptv/screens/manage/manage_device_screen.dart';
import 'package:nox_iptv/screens/manage/manage_profile_screen.dart';
import 'package:nox_iptv/screens/remote_assist/assist_helper_screen.dart';
import 'package:nox_iptv/screens/settings/sync/profile_sync_screens.dart';
import 'package:nox_iptv/screens/settings/sync_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/cloud_sync.dart';
import 'package:nox_iptv/services/cloud_sync_service.dart';
import 'package:nox_iptv/services/manage/managing.dart';
import 'package:nox_iptv/services/parental_pin.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/remote_assist/assist_helper.dart';
import 'package:nox_iptv/services/remote_assist/assist_host.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/sync_device_choice.dart';
import 'package:nox_iptv/services/sync_parts.dart';
import 'package:nox_iptv/services/viewer_profile_service.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'assist_helper_screen_test.dart' show FakeRelay;
import 'wide_guide_back_test.dart' show GuidePlaylist;

class _MemoryStorage extends StorageService {
  final files = <String, String>{};
  @override
  Future<String?> readCacheFile(String name) async => files[name];
  @override
  Future<void> writeCacheFile(String name, String content) async =>
      files[name] = content;
}

class _Sync extends CloudSyncService {
  _Sync(super.storage);
  String? ship = 'me';
  List<SyncDeviceSlot> more = [];
  final choices = <String, SyncDeviceChoice>{};
  SyncDeviceLabel? label = const SyncDeviceLabel(
      name: "Mom's TV", kind: 'tv', playId: 'x', features: ['music', 'manage']);
  @override
  String? get ownSlot => 'me';
  @override
  SyncMothership? get mothership =>
      ship == null ? null : SyncMothership(ship!, 1);
  @override
  bool get isMothership => ship == 'me';
  @override
  SyncDeviceChoice choiceOf(String slot) =>
      choices[slot] ?? const SyncDeviceChoice();
  @override
  Future<SyncDeviceSlots> devices() async => SyncDeviceSlots(6, [
        SyncDeviceSlot(id: 'tv', seen: DateTime(2026), label: label),
        ...more,
      ]);
  @override
  Future<void> freshenProfile(String viewerId) async {}
  @override
  Future<void> noteManaged(Iterable<String> slots) async {}
  @override
  Future<int> syncNow({bool pushLocal = true}) async => 0;
}

/// A host whose state the test sets.
class _Host extends ChangeNotifier implements AssistHost {
  AssistHostState now = AssistHostState.asking;
  @override
  AssistHostState get state => now;
  void to(AssistHostState s) {
    now = s;
    notifyListeners();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Sync sync;
  late ViewerProfileService viewers;
  tearDown(() => Managing.instance.debugSet(null));

  Future<void> pump(WidgetTester tester, Widget page,
      {Size size = const Size(960, 540)}) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
            'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
            (_) async => const StandardMessageCodec().encodeMessage([null]));
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final storage = _MemoryStorage();
    await storage.init();
    await storage.setViewerProfiles([
      ViewerProfile.main(),
      for (final (id, name) in [('vpmom', 'Mom'), ('vpdad', 'Dad')])
        ViewerProfile(
            id: id,
            name: name,
            colorIndex: 1,
            isRestricted: false,
            createdAt: DateTime(2026)),
    ]);
    final prefs = AppPreferences(storage)..isTelevision = size.width > 600;
    await prefs.init();
    final playlist = GuidePlaylist(storage);
    viewers = ViewerProfileService(
        storage, playlist, PlaybackService(storage, playlist));
    sync = _Sync(storage);
    Managing.instance.attach(
        storage: storage, sync: sync, playlist: playlist, viewers: viewers);
    addTearDown(sync.dispose);
    addTearDown(prefs.dispose);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<CloudSyncService>.value(value: sync),
        ChangeNotifierProvider.value(value: prefs),
        ChangeNotifierProvider.value(value: viewers),
        ChangeNotifierProvider<ViewerProfileService?>.value(value: viewers),
        Provider<StorageService>.value(value: storage),
        Provider.value(value: ParentalPin(storage)),
      ],
      child: MaterialApp(theme: ThemeData.dark(), home: page),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('the device\'s page: Manage first, for the mother ship only',
      (tester) async {
    await pump(tester, const SyncDeviceScreen(slot: 'tv', name: "Mom's TV"));
    expect(find.byKey(const ValueKey('sync-manage')), findsOneWidget);
    sync.ship = 'other';
    sync.notifyListeners();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('sync-manage')), findsNothing);
    await pump(tester, const SyncDeviceScreen(slot: 'me', name: 'This device'));
    expect(find.byKey(const ValueKey('sync-manage')), findsNothing);
  });

  testWidgets(
      'the profiles that device shows, what stays separate, and OK '
      'opens one', (tester) async {
    await pump(tester, const ManageDeviceScreen(slot: 'tv', name: "Mom's TV"));
    sync.choices['tv'] = const SyncDeviceChoice(
        profilesHidden: {'vpdad'}, off: {SyncPart.appearance});
    sync.notifyListeners();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('manage-vpmom')), findsOneWidget);
    expect(find.byKey(const ValueKey('manage-vpdad')), findsNothing);
    expect(find.textContaining("changes won't arrive: Appearance"),
        findsOneWidget);
    expect(
        find.textContaining('Main is the profile open here'), findsOneWidget);
    expect(find.textContaining('someone there says yes'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(Managing.instance.now!.viewerId, 'vpmom');
    expect(find.text('Managing Mom'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(Managing.on, isFalse);
    expect(find.byKey(const ValueKey('manage-vpmom')), findsOneWidget);
  });

  testWidgets(
      'a profile\'s page: Manage first, and it opens for every device '
      'that shows it', (tester) async {
    await pump(tester, const SizedBox());
    sync.choices['phone'] = const SyncDeviceChoice(profilesHidden: {'vpmom'});
    sync.more = [
      SyncDeviceSlot(
          id: 'phone',
          seen: DateTime(2026),
          label: const SyncDeviceLabel(name: 'Pixel', kind: 'phone')),
      SyncDeviceSlot(
          id: 'den',
          seen: DateTime(2026),
          label: const SyncDeviceLabel(name: 'Den', kind: 'tv')),
    ];
    final nav = tester.state<NavigatorState>(find.byType(Navigator));
    unawaited(nav.push(MaterialPageRoute<void>(
        builder: (_) => const SyncProfileScreen(viewerId: 'vpmom'))));
    await tester.pumpAndSettle();
    final tile = find.byKey(const ValueKey('sync-profile-manage'));
    expect(tile, findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(Managing.instance.now!.viewerId, 'vpmom');
    expect(Managing.instance.now!.devices, {'tv': "Mom's TV", 'den': 'Den'},
        reason: 'the phone hides her profile');
    expect(viewers.active.id, 'vpmom');
    expect(find.text('Managing Mom'), findsOneWidget);
    expect(
        find.textContaining('goes to every device that shows it.\n'
            "On Mom's TV, Den"),
        findsOneWidget);

    // Done: back on her page, the remote on Manage.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(Managing.on, isFalse);
    expect(viewers.active.id, ViewerProfile.mainId);
    expect(find.byType(ManageProfileScreen), findsNothing);
    expect(tile, findsOneWidget);
    expect(
        find.descendant(
            of: tile,
            matching: find.byWidgetPredicate(
                (w) => w is Focus && (w.focusNode?.hasFocus ?? false))),
        findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('no Manage for the profile open here, nor off the mother ship',
      (tester) async {
    final tile = find.byKey(const ValueKey('sync-profile-manage'));
    await pump(tester, const SyncProfileScreen(viewerId: ViewerProfile.mainId));
    expect(tile, findsNothing);
    await tester.pumpWidget(const SizedBox());
    await pump(tester, const SyncProfileScreen(viewerId: 'vpmom'));
    expect(tile, findsOneWidget);
    sync.ship = 'other';
    sync.notifyListeners();
    await tester.pumpAndSettle();
    expect(tile, findsNothing);
  });

  testWidgets('why a device can\'t be seen from here', (tester) async {
    await pump(tester, const ManageDeviceScreen(slot: 'tv', name: 'X'),
        size: const Size(420, 900));
    Future<void> with_(SyncDeviceLabel l) async {
      await tester.pumpWidget(const SizedBox());
      await pump(tester, const SizedBox());
      sync.label = l;
      final nav = tester.state<NavigatorState>(find.byType(Navigator));
      unawaited(nav.push(MaterialPageRoute<void>(
          builder: (_) => const ManageDeviceScreen(slot: 'tv', name: 'X'))));
      await tester.pumpAndSettle();
    }

    // Joined moments ago: nothing listed yet, asking tells.
    await with_(const SyncDeviceLabel(name: 'X', kind: 'tv'));
    expect(find.textContaining('The first time, someone there says yes'),
        findsOneWidget);
    await with_(const SyncDeviceLabel(
        name: 'X', kind: 'tv', playId: 'x', features: ['music']));
    expect(find.textContaining('It needs this version'), findsOneWidget);
    await with_(const SyncDeviceLabel(name: 'X', kind: 'phone'));
    expect(find.byKey(const ValueKey('manage-control')), findsNothing);
    expect(find.textContaining('For Android TV boxes and Fire TV only'),
        findsOneWidget);

    // On an iPhone: no other platform's name (App Review 2.3.10).
    debugAppStoreBuild = true;
    addTearDown(() => debugAppStoreBuild = null);
    await with_(const SyncDeviceLabel(name: 'X', kind: 'phone'));
    expect(
        find.textContaining(
            "This kind of device can't be controlled from here."),
        findsOneWidget);
    await with_(const SyncDeviceLabel(
        name: 'X', kind: 'tv', playId: 'x', features: ['music']));
    expect(find.textContaining('It needs this version of VesperTV there.'),
        findsOneWidget);
    expect(find.textContaining('Android'), findsNothing);
  });

  testWidgets('See and control: no code, the first yes, then their screen',
      (tester) async {
    final relay = FakeRelay();
    final kept = <String>[];
    var tries = 0;
    await pump(
        tester,
        AssistHelperScreen(
          myName: "Dom's box",
          remote: true,
          newSession: () => AssistHelperSession(relay: relay),
          manage: AssistManage(
              device: "Mom's TV",
              keep: kept.add,
              invite: (_) async {
                if (tries++ == 0) {
                  return const AssistInvite.no(AssistEndReason.notOpen);
                }
                return const AssistInvite.no(AssistEndReason.unreachable);
              }),
        ));
    expect(find.text("See and control Mom's TV"), findsOneWidget);
    expect(
        find.textContaining("VesperTV isn't open on Mom's TV"), findsOneWidget);
    expect(find.textContaining('Enter the code'), findsNothing);
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.textContaining("Couldn't reach Mom's TV. Try again"),
        findsOneWidget);
    expect(kept, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  group('the question on the TV', () {
    late _Host host;
    late Future<bool?> answer;
    Future<void> ask(WidgetTester tester) async {
      host = _Host();
      await tester.pumpWidget(MaterialApp(
          theme: ThemeData.dark(),
          home: Builder(
              builder: (c) => TextButton(
                  autofocus: true,
                  onPressed: () =>
                      answer = showManageAsk(c, "Dom's box", host: host),
                  child: const Text('go')))));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text("Let Dom's box manage this TV?"), findsOneWidget);
    }

    testWidgets('an OK already on its way is not a yes', (tester) async {
      await ask(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('Yes'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 1300));
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(await answer, isTrue);
    });

    testWidgets('No is no', (tester) async {
      await ask(tester);
      await tester.pump(const Duration(milliseconds: 1300));
      await tester.tap(find.text('No'));
      await tester.pumpAndSettle();
      expect(await answer, isFalse);
    });

    testWidgets('the mother ship gone, or nobody there: no answer',
        (tester) async {
      await ask(tester);
      host.to(AssistHostState.ended);
      await tester.pumpAndSettle();
      expect(await answer, isNull);
      expect(find.text('Yes'), findsNothing);
      await ask(tester);
      await tester.pump(const Duration(seconds: 91));
      await tester.pumpAndSettle();
      expect(await answer, isNull);
    });
  });
}
