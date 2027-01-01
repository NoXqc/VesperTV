import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/epg_program.dart';
import 'package:nox_iptv/models/m3u_group.dart';
import 'package:nox_iptv/screens/tv_home_screen.dart';
import 'package:nox_iptv/screens/settings/check_updates_screen.dart';
import 'package:nox_iptv/screens/settings/release_notes_screen.dart';
import 'package:nox_iptv/screens/settings/settings_menu_screen.dart';
import 'package:nox_iptv/services/app_update_service.dart';
import 'package:nox_iptv/services/launch_update.dart';
import 'package:nox_iptv/services/update_reminder.dart';
import 'package:nox_iptv/widgets/mode_button.dart';
import 'package:nox_iptv/widgets/setting_row.dart';
import 'package:nox_iptv/widgets/settings_scaffold.dart';
import 'package:nox_iptv/widgets/update_dot.dart';
import 'package:nox_iptv/widgets/update_prompt.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/viewer_profile_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:nox_iptv/utils/route_observer.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

/// Settings > When an update is out (Reddit, 2026-12-31: "is there a
/// way to stop the update pop-up from showing? ... They get stuck when they
/// see any pop-up"): Just a gold dot = no window at launch, a dot on every
/// way into Settings and the version waiting in Check for Updates.
UpdateInfo _release(String notes) => UpdateInfo(
    version: '9.9.9',
    releaseNotes: notes,
    downloadUrl: 'https://example.test/a.apk',
    apkSizeBytes: 1);
final _update = _release('');

/// Counts the checks; a new version is out.
class _Updater extends AppUpdateService {
  _Updater({this.notes = ''});
  final String notes;
  int checks = 0;

  /// A TV box, whatever the tests run on.
  @override
  bool get downloadInBrowser => false;

  @override
  Future<UpdateInfo?> checkForUpdate(
      {UpdateChannel channel = UpdateChannel.stable}) async {
    checks++;
    return _release(notes);
  }
}

final _full = Channel(
    id: 'p::full.ca',
    rawId: 'full.ca',
    playlistId: 'p',
    name: 'Full channel',
    group: 'Sports',
    url: 'http://host:80/live/u/pw/21.ts');
final _event = Channel(
    id: 'p::event.ca',
    rawId: 'event.ca',
    playlistId: 'p',
    name: 'Event channel 4K',
    group: 'Sports',
    url: 'http://host:80/live/u/pw/22.ts');

class _Playlist extends PlaylistManager {
  _Playlist(StorageService storage) : super(storage, CatalogDatabase());
  @override
  List<Channel> get channels => [_full, _event];
  @override
  List<M3uGroup> get tvGroups => [
        M3uGroup(title: 'Sports', playlistId: 'p', channels: [_full, _event])
      ];
  @override
  List<Channel> visibleChannels(
          {String? playlistId, String? groupTitle, required String category}) =>
      [_full, _event];
  @override
  bool isPlaylistEnabled(String playlistId) => true;
  @override
  List<Channel> catchupLiveChannels() => const [];
}

/// Half-hour programmes around the clock on the full channel; the event
/// channel has one game, 3 to 4 h from now.
class _Epg extends EpgService {
  _Epg(super.storage);
  final Map<String, List<EpgProgram>> _rows = {};

  @override
  List<EpgProgram> getPrograms(String channelId) =>
      _rows.putIfAbsent(channelId, () {
        final now = DateTime.now();
        final hour = DateTime(now.year, now.month, now.day, now.hour);
        if (channelId == 'event.ca') {
          return [
            EpgProgram(
                channelId: channelId,
                title: 'The big game',
                start: hour.add(const Duration(hours: 3)),
                stop: hour.add(const Duration(hours: 4))),
          ];
        }
        final base = hour.subtract(const Duration(hours: 6));
        return [
          for (var i = 0; i < 36; i++)
            EpgProgram(
                channelId: channelId,
                title: 'Show #$i',
                start: base.add(Duration(minutes: 30 * i)),
                stop: base.add(Duration(minutes: 30 * (i + 1)))),
        ];
      });
}

class _Platform extends VideoPlayerPlatform {
  @override
  Future<void> init() async {}
  @override
  Widget buildView(int id) => const SizedBox();
  @override
  Future<void> dispose(int id) async {}
}

void main() {
  setUp(() {
    LaunchUpdate.reset();
    addTearDown(() {
      LaunchUpdate.debugCheck = null;
      LaunchUpdate.reset();
    });
    PackageInfo.setMockInitialValues(
        appName: 'VesperTV',
        packageName: 'com.nox.nox_iptv',
        version: '1.0.80',
        buildNumber: '1',
        buildSignature: '');
    final previousPlatform = VideoPlayerPlatform.instance;
    VideoPlayerPlatform.instance = _Platform();
    addTearDown(() => VideoPlayerPlatform.instance = previousPlatform);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMessageHandler(
        'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
        (_) async => const StandardMessageCodec().encodeMessage([null]));
    messenger.setMockMethodCallHandler(
        const MethodChannel('vespertv/stats'), (_) async => null);
  });

  Future<void> pumpHome(WidgetTester tester, {required String tabs, required String reminder}) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({
      AppConstants.keyShowClock: false,
      AppConstants.keyUpdateReminder: reminder,
    });
    final storage = StorageService();
    await storage.init();
    final prefs = AppPreferences(storage);
    await prefs.init();
    prefs.isTelevision = true;
    prefs.guideViewMode = 'timeline';
    prefs.guideFullVideo = false;
    prefs.setMainTabs(tabs);
    final playlist = _Playlist(storage);
    final playback = PlaybackService(storage, playlist);
    final epg = _Epg(storage);
    final viewers = ViewerProfileService(storage, playlist, playback);
    await tester.pumpWidget(MultiProvider(
        providers: [
          Provider.value(value: storage),
          ChangeNotifierProvider.value(value: prefs),
          ChangeNotifierProvider<PlaylistManager>.value(value: playlist),
          ChangeNotifierProvider.value(value: playback),
          ChangeNotifierProvider<EpgService>.value(value: epg),
          ChangeNotifierProvider.value(value: viewers),
          ChangeNotifierProvider(create: (_) => ArchiveService(storage)),
        ],
        child: MaterialApp(
            navigatorObservers: [appRouteObserver],
            home: const TvHomeScreen())));
    await tester.pumpAndSettle();
    final tabFocus = Focus.of(tester.element(find.text('TV')));
    await tester.tap(find.text('Sports'));
    await tester.pumpAndSettle();
    tabFocus.requestFocus();
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 16));
    addTearDown(() async {
      await playback.stop();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 20));
      playback.dispose();
      viewers.dispose();
      playlist.dispose();
      prefs.dispose();
      epg.dispose();
      await tester.pump();
    });
  }

  final dot = find.byKey(const ValueKey('update-dot'));

  Future<StorageService> storageWith(Map<String, Object> saved) async {
    SharedPreferences.setMockInitialValues(saved);
    final storage = StorageService();
    await storage.init();
    return storage;
  }

  group('launch check', () {
    setUp(() => LaunchUpdate.debugCheck = () async => _update);

    test('Pop-up is the default: offered, nothing waits', () async {
      final storage = await storageWith({});
      expect((await LaunchUpdate.find(storage))?.version, '9.9.9');
      expect(WaitingUpdate.value, isNull);
    });

    test('gold dot only: not offered, it waits', () async {
      final storage =
          await storageWith({AppConstants.keyUpdateReminder: 'quiet'});
      expect(await LaunchUpdate.find(storage), isNull);
      expect(WaitingUpdate.value?.version, '9.9.9');
    });

    test('a skipped version neither pops up nor waits', () async {
      final storage = await storageWith({
        AppConstants.keyUpdateReminder: 'quiet',
        AppConstants.keySkippedUpdateVersion: '9.9.9',
      });
      expect(await LaunchUpdate.find(storage), isNull);
      expect(WaitingUpdate.value, isNull);
    });
  });

  for (final tabs in ['column', 'pill']) {
    testWidgets('$tabs: the dot and no window; Pop-up: the window and no dot',
        (tester) async {
      LaunchUpdate.debugCheck = () async => _update;
      await pumpHome(tester, tabs: tabs, reminder: 'quiet');
      expect(find.byType(UpdatePromptDialog), findsNothing);
      expect(dot, findsOneWidget);
      if (tabs == 'pill') {
        // On More, then on its Settings row.
        final more = find.byKey(const ValueKey('top-pill-more'));
        expect(find.descendant(of: more, matching: dot), findsOneWidget);
        await tester.tap(more);
        await tester.pumpAndSettle();
        expect(dot, findsNWidgets(2));
      } else {
        // On the Settings row's icon, which keeps its place.
        final icon = tester.getRect(find.byIcon(Icons.settings));
        expect(tester.getCenter(dot).dx, closeTo(icon.right, 3));
        expect(tester.getCenter(dot).dy, closeTo(icon.top, 3));
        WaitingUpdate.notifier.value = null;
        await tester.pump();
        expect(dot, findsNothing);
        expect(tester.getRect(find.byIcon(Icons.settings)), icon);
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('Pop-up: the window as before, no dot', (tester) async {
    LaunchUpdate.debugCheck = () async => _update;
    await pumpHome(tester, tabs: 'column', reminder: 'popup');
    expect(find.byType(UpdatePromptDialog), findsOneWidget);
    expect(dot, findsNothing);
    await tester.tap(find.text('Later'));
    await tester.pumpAndSettle();
    expect(dot, findsNothing);
  });

  Future<StorageService> pumpPage(WidgetTester tester, Widget page,
      {Map<String, Object> saved = const {}}) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final storage = await storageWith(saved);
    final prefs = AppPreferences(storage);
    await prefs.init();
    addTearDown(prefs.dispose);
    await tester.pumpWidget(MultiProvider(
        providers: [
          Provider<StorageService>.value(value: storage),
          ChangeNotifierProvider.value(value: prefs),
        ],
        child: MaterialApp(theme: ThemeData.dark(), home: page)));
    await tester.pumpAndSettle();
    return storage;
  }

  testWidgets('a row in Settings: saved, the dot follows it at once',
      (tester) async {
    LaunchUpdate.debugCheck = () async => _update;
    final storage = await pumpPage(tester, const SettingsMenuScreen());
    // Found at launch with Pop-up on: nothing waits.
    expect((await LaunchUpdate.find(storage))?.version, '9.9.9');
    expect(WaitingUpdate.value, isNull);
    await tester.tap(find.text('Backup & devices'));
    await tester.pumpAndSettle();
    final row = find.widgetWithText(SettingRow, 'When an update is out');
    expect(find.descendant(of: row, matching: find.text('Pop-up')),
        findsOneWidget);

    Future<void> pick(String label) async {
      await tester.tap(row);
      await tester.pumpAndSettle();
      await tester.tap(find.text(label).last);
      await tester.pumpAndSettle();
      expect(find.descendant(of: row, matching: find.text(label)),
          findsOneWidget);
    }

    await pick('Just a gold dot');
    expect(storage.getUpdateReminder(), 'quiet');
    expect(WaitingUpdate.value?.version, '9.9.9');
    expect(find.text('1 update'), findsOneWidget);
    await pick('Pop-up');
    expect(storage.getUpdateReminder(), 'popup');
    expect(WaitingUpdate.value, isNull);
    expect(find.text('1 update'), findsNothing);
  });

  testWidgets('behind the dot: the version is there without another check',
      (tester) async {
    WaitingUpdate.notifier.value = _update;
    final updater = _Updater();
    await pumpPage(tester, CheckUpdatesScreen(updateService: updater),
        saved: {AppConstants.keyUpdateReminder: 'quiet'});
    expect(find.text('Version 9.9.9 is available'), findsOneWidget);
    expect(updater.checks, 0);
  });

  // Owner, 2026-12-31: "Everything should be in the same window not scroll
  // down ... Side by side options instead of list type".
  for (final (size, where) in const [
    (Size(960, 540), 'TV'),
    (Size(390, 844), 'phone')
  ]) {
    testWidgets('$where: side by side in one window, nothing to scroll',
        (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final storage =
          await storageWith({AppConstants.keyUpdateReminder: 'quiet'});
      final prefs = AppPreferences(storage);
      await prefs.init();
      prefs.isTelevision = where == 'TV';
      addTearDown(prefs.dispose);
      final updater = _Updater(notes: '## New\n${'- A long line\n' * 80}');
      await tester.pumpWidget(MultiProvider(
          providers: [
            Provider<StorageService>.value(value: storage),
            ChangeNotifierProvider.value(value: prefs),
          ],
          child: MaterialApp(
              theme: ThemeData.dark(),
              home: Builder(
                  builder: (context) => TextButton(
                      onPressed: () => openSettingsPage<void>(
                          context,
                          (_) => CheckUpdatesScreen(updateService: updater),
                          floating: true),
                      child: const Text('open'))))));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      double top(String label) =>
          tester.getTopLeft(find.widgetWithText(ModeButton, label)).dy;
      void fits(String step) {
        expect(top('Stable'), top('Test builds'), reason: step);
        final page = find.descendant(
            of: find.byType(CheckUpdatesScreen),
            matching: find.byType(Scrollable));
        expect(
            tester.state<ScrollableState>(page.first).position.maxScrollExtent,
            0,
            reason: step);
      }

      fits('before the check');
      final button =
          find.widgetWithText(ModeButton, 'Check for Updates');
      await tester.tap(button);
      await tester.pumpAndSettle();
      fits('a version is out');
      expect(top('Download & Install'), top('Release notes'));
      // The notes: a page of their own, Back to the same place.
      await tester.tap(find.text('Release notes'));
      await tester.pumpAndSettle();
      expect(find.byType(ReleaseNoteScreen), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Download & Install'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('the remote stays on the button from check to download',
      (tester) async {
    await pumpPage(tester, CheckUpdatesScreen(updateService: _Updater()));
    bool on(String label) => Focus.of(tester.element(find.descendant(
            of: find.byType(ModeButton), matching: find.text(label))))
        .hasFocus;
    expect(on('Check for Updates'), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(on('Download & Install'), isTrue);
  });

  testWidgets('Settings says where: Backup & devices, then the version',
      (tester) async {
    WaitingUpdate.notifier.value = _update;
    await pumpPage(tester, const SettingsMenuScreen());
    expect(find.text('1 update'), findsOneWidget);
    await tester.tap(find.text('Backup & devices'));
    await tester.pumpAndSettle();
    expect(find.text('Version 9.9.9 is available', skipOffstage: false),
        findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('this device only: never in a transfer, a sync or a backup',
      (tester) async {
    final storage = await storageWith({
      AppConstants.keyUpdateReminder: 'quiet',
      AppConstants.keyTime24h: false,
    });
    for (final out in [
      storage.exportForTransfer(),
      storage.exportForSync(),
    ]) {
      expect(out.toString(), isNot(contains(AppConstants.keyUpdateReminder)));
    }
  });

  testWidgets('WithUpdateDot off = its child alone', (tester) async {
    WaitingUpdate.notifier.value = _update;
    await tester.pumpWidget(const MaterialApp(
        home: Center(child: WithUpdateDot(on: false, child: Text('x')))));
    expect(dot, findsNothing);
  });
}
