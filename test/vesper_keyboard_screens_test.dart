import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_test/flutter_test.dart' as ft show setUp;
import 'package:nox_iptv/screens/settings/add_playlist_screen.dart';
import 'package:nox_iptv/screens/settings/settings_menu_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/widgets/setting_row.dart';
import 'package:nox_iptv/widgets/tv_text_field_gate.dart';
import 'package:nox_iptv/widgets/vesper_keyboard.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'wide_guide_back_test.dart' show GuidePlaylist, GuideEpg;

/// VesperTV's keyboard on real screens: Back closes only the keyboard and
/// the remote is never stuck afterwards (owner, 2026-12-10).
const _back = PhysicalKeyboardKey.escape;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppPreferences prefs;
  late StorageService storage;
  // Apple TV (2026-12-11): the same screens with no input connection at all.
  var apple = false;

  Future<void> setUp(WidgetTester tester) async {
    TvTextFieldGate.debugFullScreenKeyboard = apple ? true : null;
    addTearDown(() => TvTextFieldGate.debugFullScreenKeyboard = null);
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    storage = StorageService();
    await storage.init();
    prefs = AppPreferences(storage);
    await prefs.init();
    prefs.isTelevision = true;
    prefs.setTvKeyboard(true);
  }

  Future<void> key(WidgetTester tester, LogicalKeyboardKey k) async {
    await tester.sendKeyEvent(k);
    await tester.pumpAndSettle();
  }

  Future<void> back(WidgetTester tester) async {
    await tester.sendKeyEvent(LogicalKeyboardKey.goBack, physicalKey: _back);
    await tester.pumpAndSettle();
    // The keyboard's route waits for Android 16's popRoute of that press.
    await tester.pump(const Duration(seconds: 1));
  }

  Future<void> type(WidgetTester tester, String text) async {
    for (final c in text.split('')) {
      expect(VesperKeyboard.current!.debugFocus(c), isTrue, reason: c);
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pump();
    }
  }

  void expectFocusOk() {
    final now = FocusManager.instance.primaryFocus;
    expect(now, isNotNull);
    expect(now, isNot(isA<FocusScopeNode>()));
    expect(now!.context?.mounted, isTrue);
  }

  TextField fieldOf(FocusNode? node) =>
      node!.context!.findAncestorWidgetOfExactType<TextField>()!;

  for (final onAppleTv in [false, true]) {
    group(onAppleTv ? 'Apple TV' : 'Android TV', () {
      ft.setUp(() => apple = onAppleTv);

      testWidgets('Add Playlist (pushed): name, password, Back closes only it',
          (tester) async {
        await setUp(tester);
        final playlist = GuidePlaylist(storage);
        await tester.pumpWidget(MultiProvider(
          providers: [
            Provider.value(value: storage),
            ChangeNotifierProvider.value(value: prefs),
            ChangeNotifierProvider<PlaylistManager>.value(value: playlist),
            ChangeNotifierProvider.value(
                value: PlaybackService(storage, playlist)),
            ChangeNotifierProvider<EpgService>.value(value: GuideEpg(storage)),
          ],
          child: MaterialApp(
              home: Builder(
                  builder: (context) => Scaffold(
                      body: TextButton(
                          onPressed: () => Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                  builder: (_) => const AddPlaylistScreen())),
                          child: const Text('open'))))),
        ));
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        // Xtream Codes, Right into Name.
        await key(tester, LogicalKeyboardKey.arrowDown);
        await key(tester, LogicalKeyboardKey.select);
        await key(tester, LogicalKeyboardKey.arrowRight);
        final name = FocusManager.instance.primaryFocus;
        await key(tester, LogicalKeyboardKey.select);
        expect(VesperKeyboard.isOpen, isTrue);
        await type(tester, 'home');
        expect(fieldOf(name).controller!.text, 'home');
        await back(tester);
        expect(VesperKeyboard.isOpen, isFalse);
        expect(find.byType(AddPlaylistScreen), findsOneWidget,
            reason: 'Back closed only the keyboard');
        expect(FocusManager.instance.primaryFocus, same(name));
        expectFocusOk();
        // Down moves on to the next field at once.
        await key(tester, LogicalKeyboardKey.arrowDown);
        expect(FocusManager.instance.primaryFocus, isNot(same(name)));
        expectFocusOk();
        // Down to the password (shown in clear on purpose: owner, 1.0.0).
        String? label() => FocusManager.instance.primaryFocus?.context
            ?.findAncestorWidgetOfExactType<TextField>()
            ?.decoration
            ?.labelText;
        for (var i = 0; i < 6 && label() != 'Password'; i++) {
          await key(tester, LogicalKeyboardKey.arrowDown);
        }
        final password = FocusManager.instance.primaryFocus;
        expect(label(), 'Password');
        await key(tester, LogicalKeyboardKey.select);
        await type(tester, 'pw9');
        expect(VesperKeyboard.current!.debugShownText,
            fieldOf(password).obscureText ? '•••' : 'pw9');
        expect(fieldOf(password).controller!.text, 'pw9');
        // A held Back: the keyboard closes, the repeats do nothing more.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.goBack,
            physicalKey: _back);
        for (var i = 0; i < 4; i++) {
          await tester.sendKeyRepeatEvent(LogicalKeyboardKey.goBack,
              physicalKey: _back);
        }
        await tester.sendKeyUpEvent(LogicalKeyboardKey.goBack,
            physicalKey: _back);
        await tester.pumpAndSettle();
        await tester.pump(const Duration(seconds: 1));
        expect(VesperKeyboard.isOpen, isFalse);
        expect(find.byType(AddPlaylistScreen), findsOneWidget);
        expect(FocusManager.instance.primaryFocus, same(password));
        expectFocusOk();
        // Up leaves it at once.
        await key(tester, LogicalKeyboardKey.arrowUp);
        expect(FocusManager.instance.primaryFocus, isNot(same(password)));
        expectFocusOk();
        // Now Back (Android's popRoute after an unhandled Back key) is the
        // page's: Add Playlist walks back from its form, then closes.
        for (var i = 0; i < 4 && find.text('open').evaluate().isEmpty; i++) {
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
        }
        expect(find.text('open'), findsOneWidget, reason: 'the page went back');
      });

      testWidgets('Settings search: type, Search key, Back, clear X reachable',
          (tester) async {
        await setUp(tester);
        await tester.pumpWidget(MultiProvider(
          providers: [
            Provider.value(value: storage),
            ChangeNotifierProvider.value(value: prefs),
          ],
          child: const MaterialApp(home: SettingsMenuScreen()),
        ));
        await tester.pumpAndSettle();
        await key(tester, LogicalKeyboardKey.arrowUp); // Search settings
        await key(tester, LogicalKeyboardKey.arrowRight); // the text box
        await key(tester, LogicalKeyboardKey.select);
        expect(VesperKeyboard.isOpen, isTrue);
        await type(tester, 'tmdb');
        await back(tester);
        expect(VesperKeyboard.isOpen, isFalse);
        expect(find.byType(SettingsMenuScreen), findsOneWidget);
        expect(
            FocusManager.instance.primaryFocus?.debugLabel, 'settings-search');
        expectFocusOk();
        // Right = the clear X, Down = the results.
        await key(tester, LogicalKeyboardKey.arrowRight);
        await key(tester, LogicalKeyboardKey.arrowDown);
        expectFocusOk();
        final ctx = FocusManager.instance.primaryFocus!.context!;
        expect(ctx.findAncestorWidgetOfExactType<SettingRow>(), isNotNull,
            reason: 'on a result');
        // Up to the field again, OK, Search key (Done) goes to the results.
        await key(tester, LogicalKeyboardKey.arrowUp);
        expect(
            FocusManager.instance.primaryFocus?.debugLabel, 'settings-search');
        await key(tester, LogicalKeyboardKey.select);
        expect(VesperKeyboard.isOpen, isTrue);
        expect(VesperKeyboard.current!.debugFocus('done'), isTrue);
        await key(tester, LogicalKeyboardKey.select);
        expect(VesperKeyboard.isOpen, isFalse);
        expectFocusOk();
        expect(
            FocusManager.instance.primaryFocus!.context!
                .findAncestorWidgetOfExactType<SettingRow>(),
            isNotNull);
      });

      testWidgets('a dialog field: Back closes the keyboard, then the dialog',
          (tester) async {
        await setUp(tester);
        final opener = FocusNode(debugLabel: 'opener');
        addTearDown(opener.dispose);
        String? result;
        await tester.pumpWidget(ChangeNotifierProvider.value(
          value: prefs,
          child: MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  focusNode: opener,
                  autofocus: true,
                  onPressed: () async {
                    result = await showDialog<String>(
                      context: context,
                      builder: (_) => AlertDialog(
                        content: FocusNodeOwner(
                          builder: (_, node) => TvTextFieldGate(
                            focusNode: node,
                            builder: (_, readOnly) => TextField(
                                focusNode: node,
                                readOnly: readOnly,
                                autofocus: true),
                          ),
                        ),
                      ),
                    );
                  },
                  child: const Text('User agent'),
                ),
              ),
            ),
          ),
        ));
        await tester.pumpAndSettle();
        await key(tester, LogicalKeyboardKey.select); // opens the dialog
        expect(find.byType(AlertDialog), findsOneWidget);
        await key(tester, LogicalKeyboardKey.select); // the field: our keyboard
        expect(VesperKeyboard.isOpen, isTrue);
        await type(tester, 'vlc');
        await back(tester);
        expect(VesperKeyboard.isOpen, isFalse);
        expect(find.byType(AlertDialog), findsOneWidget,
            reason: 'only the keyboard closed');
        expectFocusOk();
        // The next Back (Android's popRoute): the dialog.
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsNothing);
        expect(result, isNull);
        expect(opener.hasPrimaryFocus, isTrue,
            reason: 'focus back on the button that opened it');
      });
    });
  }
}
