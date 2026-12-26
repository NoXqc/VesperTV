// Family photos' settings (owner, 2026-12-23: "And a toggle : turn family
// photo off"): one switch for all of it, what follows it, who can send.
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/screens/family_photos/family_add_screen.dart';
import 'package:nox_iptv/screens/family_photos/family_album_screen.dart';
import 'package:nox_iptv/screens/family_photos/family_photo_settings_screen.dart';
import 'package:nox_iptv/screens/family_photos/family_photos_open.dart';
import 'package:nox_iptv/screens/play_on_tv/play_on_tv_allow.dart';
import 'package:nox_iptv/screens/settings/settings_menu_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/family_photos/family_album.dart';
import 'package:nox_iptv/services/family_photos/family_photo_settings.dart';
import 'package:nox_iptv/services/family_photos/family_post.dart';
import 'package:nox_iptv/services/home_rows.dart';
import 'package:nox_iptv/services/screen_saver_settings.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/viewer_profile_service.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Door extends ChangeNotifier implements FamilyPhotoDoor {
  final calls = <String>[];
  @override
  List<FamilySender> senders = [
    FamilySender(key: 'a', name: 'My phone', own: true, since: DateTime(2026)),
    FamilySender(key: 'b', name: 'Grandpa', since: DateTime(2026)),
  ];
  @override
  final ValueNotifier<FamilyInvite?> invite = ValueNotifier(null);
  @override
  Future<void> remove(String key) async {
    calls.add('remove $key');
    senders = [...senders.where((s) => s.key != key)];
    notifyListeners();
  }

  @override
  Future<void> openInvite() async {
    calls.add('open');
    invite.value =
        const FamilyInvite(FamilyInviteStage.waiting, code: '482913');
  }

  @override
  Future<void> answerInvite(bool allow) async {
    calls.add('answer $allow');
    invite.value = allow
        ? const FamilyInvite(FamilyInviteStage.done, name: 'Aunt Sue')
        : const FamilyInvite(FamilyInviteStage.over);
  }

  @override
  void closeInvite() {
    calls.add('close');
    invite.value = null;
  }

  @override
  final ValueNotifier<FamilyVisit?> visit = ValueNotifier(null);
  @override
  Future<void> openVisit() async => calls.add('open visit');
  @override
  void visitRoomChanged() => calls.add('visit room');
  @override
  void closeVisit() => calls.add('close visit');
}

void main() {
  late StorageService storage;
  late AppPreferences prefs;
  late Directory folder;
  late _Door door;
  final photos = FamilyPhotos.instance;
  final saver = ScreenSaverSettings.instance;

  setUp(() async {
    SharedPreferences.setMockInitialValues({'layout_mode': 'tv'});
    storage = StorageService();
    await storage.init();
    prefs = AppPreferences(storage);
    await prefs.init();
    FamilyPhotos.debugKeepsAlbum = true;
    debugDefaultTargetPlatformOverride = null;
    photos.attach(storage);
    saver.attach(storage);
    await photos.setOn(true);
    folder = await Directory.systemTemp.createTemp('family_settings');
    FamilyAlbum.instance = FamilyAlbum(directory: folder);
    await FamilyAlbum.instance.load();
    photos.door = door = _Door();
  });
  tearDown(() async {
    photos.door = null;
    FamilyPhotos.debugKeepsAlbum = null;
    prefs.dispose();
    await folder.delete(recursive: true);
  });

  Future<void> pump(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1920, 2400);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MultiProvider(providers: [
      Provider<StorageService>.value(value: storage),
      ChangeNotifierProvider<AppPreferences>.value(value: prefs),
    ], child: const MaterialApp(home: FamilyPhotoSettingsScreen())));
    await tester.pumpAndSettle();
  }

  Finder row(String id) =>
      find.byWidgetPredicate((w) => w is SettingsItemTile && w.item.id == id);
  Future<void> ok(WidgetTester tester) async {
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
  }

  test('off until somebody turns it on, on a TV and on a phone', () async {
    SharedPreferences.setMockInitialValues({});
    final fresh = StorageService();
    await fresh.init();
    for (final album in [true, false]) {
      FamilyPhotos.debugKeepsAlbum = album;
      final here = FamilyPhotos()..attach(fresh);
      expect((here.on, here.takes), (false, false));
    }
    await FamilyPhotos.instance.setOn(true);
    expect(FamilyPhotos.instance.on, isTrue);
  });

  testWidgets('the one switch comes first; off = the rest is gone, kept as set',
      (tester) async {
    await saver.setIdleMinutes(20);
    await pump(tester);
    expect(row('screen_saver'), findsOneWidget);
    expect(row('screen_saver_idle'), findsOneWidget);
    var told = 0;
    photos.onSwitched = () => told++;
    addTearDown(() => photos.onSwitched = null);
    await ok(tester); // the remote starts on it
    expect(photos.on, isFalse);
    expect(photos.takes, isFalse);
    expect(told, 1);
    expect(find.byType(SettingsItemTile), findsOneWidget);
    await ok(tester);
    expect(photos.on, isTrue);
    expect(saver.idleMinutes, 20);
    expect(row('family_photos_popup'), findsOneWidget);
  });

  testWidgets('turned off from the album\'s Settings: the album goes too',
      (tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MultiProvider(
        providers: [
          Provider<StorageService>.value(value: storage),
          ChangeNotifierProvider<AppPreferences>.value(value: prefs),
          Provider<ViewerProfileService?>.value(value: null),
        ],
        child: MaterialApp(
            home: Builder(
                builder: (context) => TextButton(
                    autofocus: true,
                    onPressed: () => openFamilyPhotos(context),
                    child: const Text('More'))))));
    await tester.pumpAndSettle();
    Future<void> settings() async {
      await ok(tester); // the album, empty: Add pictures, then Settings
      expect(find.byType(FamilyAlbumScreen), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await ok(tester);
      expect(find.byType(FamilyPhotoSettingsScreen), findsOneWidget);
    }

    Future<void> back() async {
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
    }

    await settings();
    await back();
    expect(find.byType(FamilyAlbumScreen), findsOneWidget); // still on: stays
    await back();
    await settings();
    await ok(tester); // the switch
    expect(photos.on, isFalse);
    await back();
    expect(find.byType(FamilyAlbumScreen), findsNothing);
    expect(find.text('More'), findsOneWidget);
  });

  testWidgets('Add pictures from phone opens its page; off = no way to it',
      (tester) async {
    await pump(tester);
    await tester.tap(row('family_photos_add'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(FamilyAddScreen), findsOneWidget);
    expect(door.calls, ['open visit']);
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(find.byType(FamilyAddScreen), findsNothing);
    expect(door.calls, ['open visit', 'close visit']);
    await photos.setOn(false);
    await tester.pump();
    expect(row('family_photos_add'), findsNothing);
    unawaited(openFamilyAdd(tester.element(find.byType(SettingsItemTile))));
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(FamilyAddScreen), findsNothing);
    await photos.setOn(true);
  });

  testWidgets('the row on Home is this profile\'s, off to start',
      (tester) async {
    await pump(tester);
    bool hidden() =>
        HomeRows.load(storage).hidden.contains(HomeRowKind.familyPhotos);
    expect(hidden(), isTrue);
    await tester.tap(row('family_photos_home'));
    await tester.pumpAndSettle();
    expect(hidden(), isFalse);
  });

  testWidgets('who can send: asked before a person is stopped', (tester) async {
    await pump(tester);
    await tester.tap(row('family_photos_sender_b'));
    await tester.pumpAndSettle();
    expect(find.text('Stop photos from Grandpa?'), findsOneWidget);
    await ok(tester); // Cancel
    expect(door.calls, isEmpty);
    await tester.tap(row('family_photos_sender_b'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Stop their photos'));
    await tester.pumpAndSettle();
    expect(door.calls, ['remove b']);
    expect(row('family_photos_sender_b'), findsNothing);
  });

  testWidgets('a code, the question, let in; closing ends the code',
      (tester) async {
    await pump(tester);
    await tester.tap(row('family_photos_invite'));
    await tester.pumpAndSettle();
    expect(find.text('482 913'), findsOneWidget);
    door.invite.value = const FamilyInvite(FamilyInviteStage.asking,
        name: 'Aunt Sue', check: '5107');
    await tester.pump();
    expect(find.text('Let Aunt Sue send photos to this TV?'), findsOneWidget);
    expect(find.text('5107'), findsOneWidget);
    // An OK that was on its way when the question came up.
    await ok(tester);
    expect(door.calls, ['open']);
    await tester.pump(const Duration(milliseconds: 1200));
    await ok(tester);
    expect(door.calls, ['open', 'answer true']);
    expect(find.text('Aunt Sue can send photos now'), findsOneWidget);
    await ok(tester);
    expect(find.text('Aunt Sue can send photos now'), findsNothing);
    expect(door.calls.last, 'close');
  });

  testWidgets('a new phone on the Wi-Fi: an OK on its way is not a yes',
      (tester) async {
    await pump(tester);
    final context = tester.element(find.byType(FamilyPhotoSettingsScreen));
    bool? answer;
    var over = false;
    void ask() => showPlayOnTvAllow(context, 'Aunt Sue', photos: true)
        .then((v) => (answer, over) = (v, true));
    ask();
    await tester.pumpAndSettle();
    expect(find.text('Let Aunt Sue send photos to this TV?'), findsOneWidget);
    await ok(tester);
    expect(over, isFalse);
    await tester.pump(const Duration(milliseconds: 1200));
    await ok(tester);
    expect((answer, over), (true, true));
    // Nobody there: it leaves by itself, before the TV stops waiting (75 s).
    over = false;
    ask();
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 60));
    await tester.pumpAndSettle();
    expect((answer, over), (null, true));
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('a phone: the switch, nothing of the album', (tester) async {
    FamilyPhotos.debugKeepsAlbum = false;
    photos.door = null;
    await pump(tester);
    expect(find.byType(SettingsItemTile), findsOneWidget);
    expect(photos.takes, isFalse);
  });

  test('a value from another version acts as the standard one', () async {
    await storage.setFamilyPhotosInt('idle', 7);
    expect(saver.idleMinutes, 10);
    expect(saver.afterSleepMinutes, 30);
    expect(photos.keep, FamilyAlbum.defaultKeep);
    expect(photos.popUp, isTrue);
  });
}
