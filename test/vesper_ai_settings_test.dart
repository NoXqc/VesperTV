import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nox_iptv/l10n/l10n.dart';
import 'package:nox_iptv/screens/settings/settings_menu_screen.dart';
import 'package:nox_iptv/screens/settings/vesper_ai_pages.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/device_memory_service.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/vesper_ai/mcp_bridge.dart';
import 'package:nox_iptv/services/vesper_ai/voice_key.dart';
import 'package:nox_iptv/utils/tv_theme.dart';
import 'package:nox_iptv/utils/typing_pause.dart';
import 'package:nox_iptv/widgets/setting_row.dart';
import 'package:nox_iptv/widgets/settings_scaffold.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'family_photos_fakes.dart' show loadShotFonts, shot;

// Made when first asked for: its HTTP client needs a running test.
McpBridge get bridge => McpBridge.instance;

/// Settings > Vesper AI (owner, 2026-12-27: "It's messy and it's very hard
/// to find how and where to connect a MCP connector"): connecting an AI app
/// is the first row, and its page says how and whether it worked.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(loadShotFonts);

  late StorageService storage;
  late AppPreferences prefs;

  Future<void> prepare([Map<String, Object> saved = const {}]) async {
    SharedPreferences.setMockInitialValues(saved);
    storage = StorageService();
    await storage.init();
    prefs = AppPreferences(storage);
    await prefs.init();
    // Never the real relay: a poll that stays open.
    bridge.client = MockClient((_) => Completer<http.Response>().future);
    bridge.lastContact.value = null;
    bridge.activity.value = const [];
    bridge.attach(storage);
    bridge.stop();
  }

  /// The open poll runs into its own time limit.
  Future<void> endPoll(WidgetTester tester) async {
    bridge.stop();
    await tester.pump(const Duration(seconds: 41));
    await tester.pump(const Duration(minutes: 1));
  }

  Future<void> pump(WidgetTester tester, Widget home,
      {Size size = const Size(960, 540), bool tv = true}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    DeviceTypeService.television = tv;
    addTearDown(() => DeviceTypeService.television = false);
    await tester.pumpWidget(MultiProvider(
      providers: [
        Provider.value(value: storage),
        ChangeNotifierProvider.value(value: prefs),
      ],
      child: RepaintBoundary(
        key: const ValueKey('shot'),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: tvThemeFor(prefs.palette, prefs.refinedFinish,
              quiet: prefs.quietFocus),
          home: home,
        ),
      ),
    ));
    await tester.pumpAndSettle();
  }

  Future<void> key(WidgetTester tester, LogicalKeyboardKey k) async {
    await tester.sendKeyEvent(k);
    await tester.pumpAndSettle();
  }

  String? focusedTitle() {
    final row = FocusManager.instance.primaryFocus?.context
        ?.findAncestorWidgetOfExactType<SettingRow>();
    return row?.title;
  }

  testWidgets('connecting an AI app is the first row, one press away',
      (tester) async {
    await prepare();
    await pump(tester, const SettingsMenuScreen());
    await tester.tap(find.widgetWithText(SettingRow, 'Vesper AI'));
    await tester.pumpAndSettle();
    // Nothing folded, and no second "Vesper AI" row with the rest behind it.
    expect(find.widgetWithText(SettingRow, 'Vesper AI'), findsOneWidget);
    expect(find.text('TALK TO VESPER'), findsOneWidget);
    expect(find.text('Talk to Vesper now'), findsOneWidget);

    await key(tester, LogicalKeyboardKey.arrowRight);
    expect(focusedTitle(), 'Connect an AI app (MCP)');
    await shot(tester, 'ai-menu');
    await key(tester, LogicalKeyboardKey.arrowDown);
    expect(focusedTitle(), 'Your AI key');
    await key(tester, LogicalKeyboardKey.arrowUp);
    await key(tester, LogicalKeyboardKey.select);
    expect(find.byType(ConnectAiAppScreen), findsOneWidget);

    // Off: only the switch, with the remote on it.
    expect(find.byType(QrImageView), findsNothing);
    await key(tester, LogicalKeyboardKey.select);
    expect(storage.getAiLinkEnabled(), isTrue);
    expect(find.byType(QrImageView), findsOneWidget);
    expect(find.text(bridge.connectorUrl!), findsOneWidget);
    expect(find.textContaining('Add custom connector'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await endPoll(tester);
  });

  for (final word in ['mcp', 'chatgpt', 'connector']) {
    testWidgets('Settings search finds it by "$word"', (tester) async {
      await prepare();
      await pump(tester, const SettingsMenuScreen());
      await tester.tap(find.widgetWithText(SettingRow, 'Search settings'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), word);
      await tester.pump(TypingWait.defaultTextWait);
      await tester.pumpAndSettle();
      expect(find.widgetWithText(SettingRow, 'Connect an AI app (MCP)'),
          findsOneWidget);
    });
  }

  testWidgets('the page says when an AI app has used the address',
      (tester) async {
    await prepare({
      'vesper_ai_dev_link_on': true,
      'vesper_ai_dev_link_secret': McpBridge.newSecret(),
    });
    await pump(tester, const ConnectAiAppScreen());
    expect(find.text('Connecting to the relay...'), findsOneWidget);
    // The relay answers before any app has the address: not "connected".
    bridge.lastContact.value = DateTime.now();
    await tester.pumpAndSettle();
    expect(find.text('Ready: waiting for your AI app'), findsOneWidget);

    await bridge.handle({'method': 'tools/list'});
    await tester.pumpAndSettle();
    expect(find.text('Your AI app is connected. Last request: just now'),
        findsOneWidget);
    expect(storage.getAiLinkLastApp(), isNotNull);

    // A new address: nothing uses it yet. Asked first (Cancel is focused).
    final before = bridge.connectorUrl;
    await tester.ensureVisible(find.text('Reset the address'));
    await tester.tap(find.text('Reset the address'));
    await tester.pumpAndSettle();
    await key(tester, LogicalKeyboardKey.select);
    expect(bridge.connectorUrl, before);
    await tester.tap(find.text('Reset the address'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reset'));
    await tester.pumpAndSettle();
    bridge.stop();
    expect(bridge.connectorUrl, isNot(before));
    expect(storage.getAiLinkLastApp(), isNull);
    expect(find.text('Ready: waiting for your AI app'), findsOneWidget);
    await endPoll(tester);
  });

  testWidgets('a working address shows at once, not after a quiet poll',
      (tester) async {
    await prepare();
    // As the relay: the poll stays open, a ping is answered.
    final pings = <String>[];
    bridge.client = MockClient((request) {
      if (request.method != 'POST') return Completer<http.Response>().future;
      pings.add('${request.url} ${request.body}');
      return Future.value(http.Response('{}', 200));
    });
    await pump(tester, const ConnectAiAppScreen());
    expect(pings, isEmpty, reason: 'nothing leaves the TV while it is off');
    await key(tester, LogicalKeyboardKey.select);
    expect(pings.single, startsWith('${bridge.connectorUrl} '));
    expect(pings.single, contains('"ping"'));
    expect(find.text('Ready: waiting for your AI app'), findsOneWidget);
    await endPoll(tester);
  });

  testWidgets('a phone copies the address instead of scanning itself',
      (tester) async {
    await prepare({
      'vesper_ai_dev_link_on': true,
      'vesper_ai_dev_link_secret': McpBridge.newSecret(),
    });
    String? copied;
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String;
      }
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));
    await pump(tester, const ConnectAiAppScreen(),
        size: const Size(390, 844), tv: false);
    expect(find.byType(QrImageView), findsNothing);
    await shot(tester, 'ai-connect-phone');
    await tester.tap(find.text('Copy URL'));
    await tester.pumpAndSettle();
    expect(copied, bridge.connectorUrl);
    expect(tester.takeException(), isNull);
    await endPoll(tester);
  });

  for (final code in ['en', 'fr', 'es', 'it', 'el', 'de', 'pl', 'uk', 'pt']) {
    testWidgets('$code: every step is on a TV screen without scrolling',
        (tester) async {
      await prepare({
        'vesper_ai_dev_link_on': true,
        'vesper_ai_dev_link_secret': McpBridge.newSecret(),
      });
      L10n.code = code;
      addTearDown(() => L10n.code = 'en');
      await pump(tester, const ConnectAiAppScreen());
      bridge.lastContact.value = DateTime.now();
      await tester.pumpAndSettle();
      await shot(tester, 'ai-connect-$code');
      final last = find.text(tr('Ask it something, like "what\'s on TSN 1?"'));
      expect(last, findsOneWidget);
      expect(tester.getRect(last).bottom, lessThan(524));
      expect(tester.takeException(), isNull);

      // Its rows open these as floating panels (settings_catalog.dart).
      Future<void> floating(Widget page, String name) async {
        await tester.pumpWidget(const SizedBox());
        await pump(
            tester,
            Builder(
                builder: (context) => Scaffold(
                    body: TextButton(
                        onPressed: () => openSettingsPage<void>(
                            context, (_) => page,
                            floating: true),
                        child: const Text('open')))));
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        await shot(tester, 'ai-$name-$code');
        expect(tester.takeException(), isNull);
      }

      await floating(const VesperExamplesScreen(), 'examples');
      final page = tester.widget<Scrollable>(find.byType(Scrollable).last);
      expect(page.controller?.position.maxScrollExtent ?? 0, 0);
      await storage.setAiConfig(
          provider: 'openai', model: '', apiKey: '', baseUrl: '');
      await floating(const AiKeyScreen(), 'key');
      await endPoll(tester);
    });
  }

  testWidgets('teaching the voice button: arrows move, any other key is kept',
      (tester) async {
    await prepare({'vesper_ai_dev_learned_key': 0x11000000e7});
    await pump(
        tester,
        Builder(
            builder: (context) => Scaffold(
                  body: TextButton(
                      onPressed: () => showLearnVoiceButton(context),
                      child: const Text('open')),
                )));
    Future<void> open() async {
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    KeyDownEvent press(LogicalKeyboardKey k) => KeyDownEvent(
        logicalKey: k,
        physicalKey: PhysicalKeyboardKey.f1,
        timeStamp: Duration.zero);

    await open();
    expect(VoiceKey.learning!(press(LogicalKeyboardKey.arrowLeft)), isFalse);
    expect(VoiceKey.learning!(press(LogicalKeyboardKey.select)), isFalse);
    expect(VoiceKey.learning, isNotNull, reason: 'still waiting');
    await tester.tap(find.text('Forget the learned button'));
    await tester.pumpAndSettle();
    expect(storage.getAiLearnedKey(), isNull);
    expect(VoiceKey.learning, isNull);

    await open();
    expect(VoiceKey.learning!(press(LogicalKeyboardKey.f5)), isTrue);
    await tester.pumpAndSettle();
    expect(storage.getAiLearnedKey(), LogicalKeyboardKey.f5.keyId);
    expect(storage.getAiVoiceButton(), isTrue);
    expect(find.byType(AlertDialog), findsNothing);
    expect(VoiceKey.learning, isNull);
  });
}
