import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/epg_program.dart';
import 'package:nox_iptv/models/m3u_group.dart';
import 'package:nox_iptv/screens/tv_home_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/device_memory_service.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/viewer_profile_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Owner, 2026-12-10: History in the TV tab's groups column opens in the
/// list / guide like Favourites (it was a popup of 10 names).

class _Storage extends StorageService {
  @override
  Future<void> writeCacheFile(String name, String content) async {}
}

class _Live extends PlaylistManager {
  _Live(StorageService storage) : super(storage, CatalogDatabase());

  static Channel ch(String id) => Channel(
      id: 'p::$id',
      rawId: id,
      playlistId: 'p',
      name: 'Liga $id',
      group: 'Liga',
      url: 'https://example.com/$id');

  final all = [for (var i = 1; i <= 5; i++) ch('$i')];

  @override
  List<Channel> get channels => all;

  @override
  List<M3uGroup> get tvGroups =>
      [M3uGroup(title: 'Liga', playlistId: 'p', channels: all)];

  @override
  List<Channel> visibleChannels(
          {String? playlistId, String? groupTitle, required String category}) =>
      [
        for (final c in all)
          if (groupTitle == null || c.group == groupTitle) c
      ];
}

class _NoGuide extends EpgService {
  _NoGuide(super.storage);

  @override
  List<EpgProgram> getPrograms(String channelId) => [];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    DeviceTypeService.television = true;
    addTearDown(() => DeviceTypeService.television = false);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
            'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
            (_) async => const StandardMessageCodec().encodeMessage([null]));
  });

  Future<(_Live, PlaybackService, AppPreferences)> pumpHome(
      WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({AppConstants.keyShowClock: false});
    final storage = _Storage();
    await storage.init();
    final prefs = AppPreferences(storage);
    await prefs.init();
    prefs.isTelevision = true;
    prefs.guideViewMode = 'live';
    prefs.keepGroupsOpen = true;
    final playlist = _Live(storage);
    final playback = PlaybackService(storage, playlist);
    // Watched: 1, then 3, then 2 (newest first: 2, 3, 1).
    for (final id in ['1', '3', '2']) {
      await playback.recordWatched(_Live.ch(id));
    }
    final epg = _NoGuide(storage);
    final viewers = ViewerProfileService(storage, playlist, playback);
    await tester.pumpWidget(MultiProvider(providers: [
      Provider<StorageService>.value(value: storage),
      ChangeNotifierProvider.value(value: prefs),
      ChangeNotifierProvider<PlaylistManager>.value(value: playlist),
      ChangeNotifierProvider.value(value: playback),
      ChangeNotifierProvider<EpgService>.value(value: epg),
      ChangeNotifierProvider.value(value: viewers),
    ], child: const MaterialApp(home: TvHomeScreen())));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 16));
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      playback.dispose();
      viewers.dispose();
      playlist.dispose();
      prefs.dispose();
      epg.dispose();
      await tester.pump();
    });
    return (playlist, playback, prefs);
  }

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pumpAndSettle();
  }

  Finder row(String label) => find.descendant(
      of: find.byWidgetPredicate(
          (w) => w.runtimeType.toString() == '_SelectableRow'),
      matching: find.text(label));

  Finder groupRow(String label) => find.descendant(
      of: find
          .byWidgetPredicate((w) => w.runtimeType.toString() == '_GroupRow'),
      matching: find.text(label));

  Future<void> open(WidgetTester tester, Finder f) async {
    Focus.of(tester.element(f.first)).requestFocus();
    await settle(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await settle(tester);
  }

  /// The channel rows shown, top to bottom.
  List<String> shown(WidgetTester tester) {
    final rows = find
        .descendant(
            of: find.byWidgetPredicate(
                (w) => w.runtimeType.toString() == '_SelectableRow'),
            matching: find.byWidgetPredicate(
                (w) => w is Text && (w.data?.startsWith('Liga ') ?? false)))
        .evaluate()
        .map((e) => (e.widget as Text).data!)
        .where((t) => t != 'Liga')
        .toList();
    return rows;
  }

  testWidgets('OK on History lists the watched channels, newest first',
      (tester) async {
    await pumpHome(tester);
    await open(tester, row('History'));
    expect(shown(tester), ['Liga 2', 'Liga 3', 'Liga 1']);
    expect(find.text('No channels watched yet.'), findsNothing);
  });

  testWidgets(
      'the order holds while History is open, and is read again when it '
      'opens again', (tester) async {
    final (_, playback, _) = await pumpHome(tester);
    await open(tester, row('History'));
    await playback.recordWatched(_Live.ch('1'));
    await settle(tester);
    expect(shown(tester), ['Liga 2', 'Liga 3', 'Liga 1'],
        reason: 'nothing jumps under the remote');

    await open(tester, groupRow('Liga'));
    await open(tester, row('History'));
    expect(shown(tester), ['Liga 1', 'Liga 2', 'Liga 3']);
  });

  testWidgets('hold OK on a channel in History > Remove from History',
      (tester) async {
    final (_, playback, _) = await pumpHome(tester);
    await open(tester, row('History'));
    Focus.of(tester.element(row('Liga 3').first)).requestFocus();
    await settle(tester);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.select);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.select);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
    await settle(tester);
    final remove = find.text('Remove from History');
    expect(remove, findsOneWidget);
    await tester.ensureVisible(remove);
    await tester.tap(remove);
    await settle(tester);
    expect(shown(tester), ['Liga 2', 'Liga 1']);
    var onRow = false;
    FocusManager.instance.primaryFocus?.context?.visitAncestorElements((e) {
      if (e.widget.runtimeType.toString() == '_SelectableRow') {
        onRow = true;
        return false;
      }
      return true;
    });
    expect(onRow, isTrue, reason: 'the remote stays on the list');
    expect(
        playback.recentLiveChannels(limit: 30).map((c) => c.rawId), ['2', '1']);
  });

  testWidgets('an empty History says so', (tester) async {
    final (_, playback, _) = await pumpHome(tester);
    await playback.clearRecentlyPlayed(live: true);
    await open(tester, row('History'));
    expect(find.text('No channels watched yet.'), findsOneWidget);
  });

  testWidgets('hiding the History group while it is open shows another group',
      (tester) async {
    final (_, _, prefs) = await pumpHome(tester);
    await open(tester, row('History'));
    prefs.setHideHistoryGroup(true);
    await settle(tester);
    expect(row('History'), findsNothing);
    expect(shown(tester), containsAll(['Liga 4', 'Liga 5']));
  });
}
