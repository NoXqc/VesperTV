import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/screens/home_screen.dart';
import 'package:nox_iptv/screens/music/music_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/app_update_service.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/home_rows.dart';
import 'package:nox_iptv/services/music/music_library.dart';
import 'package:nox_iptv/services/music/music_player.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/update_reminder.dart';
import 'package:nox_iptv/services/viewer_profile_service.dart';
import 'package:nox_iptv/widgets/profile_card.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'native_live_zap_test.dart' show ZapStorage;
import 'wide_guide_back_test.dart' show GuidePlaylist;

/// Owner, 2026-11-25: "At the left of the first profile. Can we have a
/// little gear icon for a setting shortcut. Focus should always land on the
/// first profile but going left should show the setting icon."
/// Owner, 2026-12-11: "Home should have a VMusik shortcut somewhere ...
/// Maybe beside the setting shortcut to the left".
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<void Function()> cleanups;
  setUp(() => cleanups = []);
  tearDown(() {
    for (final c in cleanups.reversed) {
      c();
    }
    MusicLibrary.instance = null;
    MusicPlayer.storageHook = null;
    MusicPlayer.instance.debugReset();
  });

  /// Home opened over a button, one profile, one recent channel.
  Future<void> openHome(WidgetTester tester, {bool hideMusic = false}) async {
    SharedPreferences.setMockInitialValues({});
    final storage = ZapStorage();
    await storage.init();
    MusicLibrary.instance = MusicLibrary(storage);
    MusicPlayer.storageHook = storage;
    await storage.setHomeRows([
      for (final kind in HomeRowKind.values)
        kind == HomeRowKind.recentChannels ? kind.id : '-${kind.id}',
    ]);
    final playlist = GuidePlaylist(storage);
    final playback = PlaybackService(storage, playlist);
    final prefs = AppPreferences(storage);
    await prefs.init();
    if (hideMusic) prefs.setHideMusic(true);
    final viewers = ViewerProfileService(storage, playlist, playback);
    final epg = EpgService(storage);
    final archive = ArchiveService(storage);
    await playback.recordWatched(playlist.live);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
            'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
            (_) async => const StandardMessageCodec().encodeMessage([null]));
    cleanups.add(() {
      viewers.dispose();
      playback.dispose();
      playlist.dispose();
      epg.dispose();
      archive.dispose();
      prefs.dispose();
    });
    await tester.pumpWidget(MultiProvider(
        providers: [
          Provider<StorageService>.value(value: storage),
          ChangeNotifierProvider<PlaylistManager>.value(value: playlist),
          ChangeNotifierProvider<PlaybackService>.value(value: playback),
          ChangeNotifierProvider<AppPreferences>.value(value: prefs),
          ChangeNotifierProvider<ViewerProfileService>.value(value: viewers),
          ChangeNotifierProvider<EpgService>.value(value: epg),
          ChangeNotifierProvider<ArchiveService>.value(value: archive),
        ],
        child: MaterialApp(
            home: Builder(
                builder: (context) => Scaffold(
                    body: TextButton(
                        onPressed: () => Navigator.of(context).push(
                            MaterialPageRoute<void>(
                                builder: (_) => const HomeScreen())),
                        child: const Text('Open Home')))))));
    await tester.tap(find.text('Open Home'));
    await tester.pumpAndSettle();
  }

  String? focused() => FocusManager.instance.primaryFocus?.debugLabel;
  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pumpAndSettle();
  }

  // The width of a slim tab / opened button holding [icon].
  double tabWidth(WidgetTester tester, IconData icon) => tester
      .getSize(find
          .ancestor(
              of: find.byIcon(icon, skipOffstage: false),
              matching: find.byType(AnimatedContainer))
          .first)
      .width;

  testWidgets(
      'Left from the first profile = the gear, V-Musik, then out of Home',
      (tester) async {
    await openHome(tester);
    const gear = Icons.settings_outlined;
    const music = Icons.graphic_eq;
    expect(find.byIcon(gear), findsOneWidget);
    expect(find.byIcon(music), findsOneWidget);
    // Owner, 2026-11-26: "kind of hidden to the left with a small
    // indicator": a slim tab until Left reaches it. Two now, V-Musik's left
    // of the gear.
    expect(tabWidth(tester, gear), lessThan(10));
    expect(tabWidth(tester, music), lessThan(10));
    expect(tester.getTopLeft(find.byIcon(music, skipOffstage: false)).dx,
        lessThan(tester.getTopLeft(find.byIcon(gear, skipOffstage: false)).dx),
        reason: 'V-Musik sits left of the gear');
    bool onProfile() =>
        FocusManager.instance.primaryFocus?.context
            ?.findAncestorWidgetOfExactType<ProfileCard>() !=
        null;

    // Up from the rows lands on the profile, never on a shortcut.
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(onProfile(), isTrue);
    expect(focused(), 'home profile 0');
    expect(tabWidth(tester, gear), lessThan(10));

    await press(tester, LogicalKeyboardKey.arrowLeft);
    expect(focused(), 'home settings');
    expect(tabWidth(tester, gear), greaterThan(40));
    expect(tabWidth(tester, music), lessThan(10));
    // Still the full-size row while a shortcut has the remote.
    expect(
        tester
            .widgetList<ProfileCard>(find.byType(ProfileCard))
            .every((c) => !c.compact),
        isTrue);

    await press(tester, LogicalKeyboardKey.arrowLeft);
    expect(focused(), 'home music');
    expect(tabWidth(tester, music), greaterThan(40));
    expect(tabWidth(tester, gear), lessThan(10));

    // Right walks back.
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(focused(), 'home settings');
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(focused(), 'home profile 0');
    expect(tabWidth(tester, gear), lessThan(10));

    // Down then Up again: back on the profile, not a shortcut.
    await press(tester, LogicalKeyboardKey.arrowLeft);
    await press(tester, LogicalKeyboardKey.arrowLeft);
    expect(focused(), 'home music');
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(onProfile(), isFalse);
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(focused(), 'home profile 0');

    // Left three times: the gear, V-Musik, then out of Home as before.
    await press(tester, LogicalKeyboardKey.arrowLeft);
    await press(tester, LogicalKeyboardKey.arrowLeft);
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(focused(), 'home music');
    await press(tester, LogicalKeyboardKey.arrowLeft);
    expect(find.byType(HomeScreen), findsNothing);
    expect(find.text('Open Home'), findsOneWidget);
  });

  testWidgets('OK on V-Musik opens it over Home, Back lands on the button',
      (tester) async {
    await openHome(tester);
    await press(tester, LogicalKeyboardKey.arrowUp);
    await press(tester, LogicalKeyboardKey.arrowLeft);
    await press(tester, LogicalKeyboardKey.arrowLeft);
    expect(focused(), 'home music');
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(MusicScreen), findsOneWidget);
    // Back from V-Musik: Home again, the remote on the button.
    final nav = Navigator.of(tester.element(find.byType(MusicScreen)));
    nav.pop();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(MusicScreen), findsNothing);
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(focused(), 'home music');
  });

  testWidgets('V-Musik hidden: the gear alone, exactly as before',
      (tester) async {
    await openHome(tester, hideMusic: true);
    expect(find.byIcon(Icons.graphic_eq), findsNothing);
    expect(find.byIcon(Icons.settings_outlined), findsOneWidget);
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(focused(), 'home profile 0');
    await press(tester, LogicalKeyboardKey.arrowLeft);
    expect(focused(), 'home settings');
    expect(tabWidth(tester, Icons.settings_outlined), greaterThan(40));
    // Left again leaves Home: there is no V-Musik button to land on.
    await press(tester, LogicalKeyboardKey.arrowLeft);
    expect(find.byType(HomeScreen), findsNothing);
  });

  testWidgets('an update waits (Just a gold dot): a dot on the gear alone',
      (tester) async {
    await openHome(tester);
    final dot = find.byKey(const ValueKey('update-dot'));
    expect(dot, findsNothing);
    WaitingUpdate.notifier.value = const UpdateInfo(
        version: '9.9.9',
        releaseNotes: '',
        downloadUrl: 'https://example.test/a.apk',
        apkSizeBytes: 1);
    addTearDown(() => WaitingUpdate.notifier.value = null);
    await tester.pumpAndSettle();
    expect(dot, findsOneWidget);
    expect(tabWidth(tester, Icons.settings_outlined), lessThan(10));
    await press(tester, LogicalKeyboardKey.arrowUp);
    await press(tester, LogicalKeyboardKey.arrowLeft);
    expect(focused(), 'home settings');
    expect(tabWidth(tester, Icons.settings_outlined), greaterThan(40));
    expect(dot, findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
