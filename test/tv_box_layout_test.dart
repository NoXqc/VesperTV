import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/screens/settings/settings_catalog.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/device_memory_service.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:nox_iptv/utils/system_bars.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Layout > TV on a box that says it is no TV (Madmatoster's A95X MAX,
/// LOG-AE4QF6, 2026-12-28).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.nox.nox_iptv/device_type');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  /// What the native side answers: Android's word and the app's.
  Future<bool> ask({required bool android, required bool tv}) {
    messenger.setMockMethodCallHandler(
        channel,
        (call) async => switch (call.method) {
              'isTelevision' => tv,
              'androidSaysTv' => android,
              _ => null,
            });
    return DeviceTypeService.isTelevision();
  }

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    DeviceTypeService.television = false;
    DeviceTypeService.byChoice = false;
    DeviceTypeService.canChoose = false;
    SettingsCatalog.debugRestart = null;
  });

  Future<(StorageService, AppPreferences)> setUpPrefs(
      Map<String, Object> saved) async {
    SharedPreferences.setMockInitialValues(saved);
    final storage = StorageService();
    await storage.init();
    final prefs = AppPreferences(storage);
    await prefs.init();
    prefs.isTelevision = DeviceTypeService.television;
    addTearDown(prefs.dispose);
    return (storage, prefs);
  }

  test('the native answers: a TV, a phone, a box made a TV by choice',
      () async {
    expect(await ask(android: true, tv: true), isTrue);
    expect(DeviceTypeService.canChoose, isFalse);
    expect(DeviceTypeService.byChoice, isFalse);

    expect(await ask(android: false, tv: false), isFalse);
    expect(DeviceTypeService.canChoose, isTrue);
    expect(DeviceTypeService.byChoice, isFalse);

    expect(await ask(android: false, tv: true), isTrue);
    expect(DeviceTypeService.byChoice, isTrue);
  });

  test('no second answer: Android\'s word stands', () async {
    messenger.setMockMethodCallHandler(
        channel,
        (call) async => call.method == 'isTelevision'
            ? true
            : throw PlatformException(code: 'none'));
    expect(await DeviceTypeService.isTelevision(), isTrue);
    expect(DeviceTypeService.canChoose, isFalse);
  });

  test('a box made a TV keeps its picture drawn as before', () async {
    await ask(android: false, tv: true);
    final (_, chosen) = await setUpPrefs({});
    expect(chosen.isTelevision, isTrue);
    expect(chosen.nativeVideoSurface, isFalse);

    await ask(android: true, tv: true);
    final (_, real) = await setUpPrefs({});
    expect(real.nativeVideoSurface, isTrue);
  });

  test('a box made a TV hides Android\'s bars, no other device does', () async {
    final modes = <Object?>[];
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'SystemChrome.setEnabledSystemUIMode') {
        modes.add(call.arguments);
      }
      return null;
    });
    addTearDown(() =>
        messenger.setMockMethodCallHandler(SystemChannels.platform, null));
    for (final (android, tv) in [(true, true), (false, false)]) {
      await ask(android: android, tv: tv);
      await SystemBars.atLaunch();
      expect(modes, isEmpty);
      expect(SystemBars.usual, SystemUiMode.edgeToEdge);
    }
    await ask(android: false, tv: true);
    await SystemBars.atLaunch();
    expect(modes, ['SystemUiMode.immersiveSticky']);
    expect(SystemBars.usual, SystemUiMode.immersiveSticky);
  });

  test('the choice stays on this device', () async {
    final (storage, _) = await setUpPrefs({});
    await storage.setTvBox(true);
    expect(storage.getTvBox(), isTrue);
    expect(storage.exportForTransfer().containsKey(AppConstants.keyTvBox),
        isFalse);
    expect(
        storage.exportForBackup().containsKey(AppConstants.keyTvBox), isFalse);
    await storage.setTvBox(false);
    expect(storage.getTvBox(), isFalse);
  });

  group('Settings > Layout', () {
    late List<SettingsCategory> categories;

    Future<void> pump(WidgetTester tester, AppPreferences prefs) =>
        tester.pumpWidget(MultiProvider(
          providers: [
            Provider.value(value: prefs.storage),
            ChangeNotifierProvider.value(value: prefs),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Builder(builder: (context) {
                context.watch<AppPreferences>();
                categories =
                    SettingsCatalog(context, refresh: () {}).build().toList();
                return const SizedBox();
              }),
            ),
          ),
        ));

    SettingsChoice row() => categories
        .expand((c) => c.items)
        .whereType<SettingsChoice>()
        .firstWhere((i) => i.id == 'layout');

    testWidgets('TV on such a box: asked, then the app starts again as a TV',
        (tester) async {
      await ask(android: false, tv: false);
      final (storage, prefs) = await setUpPrefs({});
      var restarts = 0;
      SettingsCatalog.debugRestart = () async => restarts++;
      await pump(tester, prefs);
      expect(row().options[1].subtitle, isNotNull);

      row().onPick('tv');
      await tester.pumpAndSettle();
      expect(find.textContaining('made for a remote'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(
          (storage.getTvBox(), prefs.layoutMode, restarts), (false, 'auto', 0));

      row().onPick('tv');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Restart now'));
      await tester.pumpAndSettle();
      expect((storage.getTvBox(), prefs.layoutMode, restarts), (true, 'tv', 1));
    });

    testWidgets('leaving TV asks too and undoes it', (tester) async {
      await ask(android: false, tv: true);
      final (storage, prefs) = await setUpPrefs(
          {AppConstants.keyTvBox: true, AppConstants.keyLayoutMode: 'tv'});
      var restarts = 0;
      SettingsCatalog.debugRestart = () async => restarts++;
      await pump(tester, prefs);
      expect(row().selected, 'tv');
      row().onPick('auto');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Restart now'));
      await tester.pumpAndSettle();
      expect(
          (storage.getTvBox(), prefs.layoutMode, restarts), (false, 'auto', 1));
    });

    testWidgets('a TV picked before this version changes nothing by itself',
        (tester) async {
      await ask(android: false, tv: false);
      final (storage, prefs) =
          await setUpPrefs({AppConstants.keyLayoutMode: 'tv'});
      SettingsCatalog.debugRestart = () async {};
      await pump(tester, prefs);
      expect(storage.getTvBox(), isFalse);
      expect(prefs.isTelevision, isFalse);
      // Shown as TV, and TV can be picked again (a marked row can't).
      expect(row().valueLabel, 'TV');
      expect(row().selected, isNot('tv'));
      row().onPick('tv');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Restart now'));
      await tester.pumpAndSettle();
      expect(storage.getTvBox(), isTrue);
    });

    testWidgets('a real TV, a phone picking Phone: no restart', (tester) async {
      await ask(android: true, tv: true);
      final (storage, prefs) = await setUpPrefs({});
      SettingsCatalog.debugRestart = () async => fail('restarted');
      await pump(tester, prefs);
      row().onPick('tv');
      await tester.pumpAndSettle();
      expect(prefs.layoutMode, 'tv');
      expect(storage.getTvBox(), isFalse);

      await ask(android: false, tv: false);
      row().onPick('phone_tall');
      await tester.pumpAndSettle();
      expect(prefs.layoutMode, 'phone_tall');
    });
  });
}
