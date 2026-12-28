import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/widgets/live_source_drawer.dart';
import 'package:nox_iptv/widgets/merge_copies.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Merge copies (owner, 2026-12-27) with the remote: the page that ticks
/// the copies, and hold OK in the player's Sources drawer.
Channel _ch(String id, String name) => Channel(
    id: 'p::$id',
    rawId: id,
    playlistId: 'p',
    name: name,
    group: 'Sports',
    url: 'http://host/live/u/p/$id.ts');

class _Manager extends PlaylistManager {
  _Manager(StorageService storage) : super(storage, CatalogDatabase());
  final hd = _ch('1', 'ESPN HD');
  final fhd = _ch('2', 'ESPN FHD');
  final sd = _ch('3', 'ESPN SD');
  final odd = _ch('4', 'Sports Zone');
  Channel? into;
  List<String>? merged;

  @override
  Future<void> ensureLiveChannelsLoaded() async {}
  @override
  String playlistNameFor(String playlistId) => 'Home';
  @override
  bool canMergeCopies(Channel channel) => true;
  @override
  List<Channel> visibleChannels(
          {String? playlistId, String? groupTitle, required String category}) =>
      [hd, fhd, sd, odd];
  @override
  List<({Channel channel, bool ticked})> mergeCandidatesFor(Channel channel) =>
      [(channel: fhd, ticked: true), (channel: sd, ticked: true)];
  @override
  Future<int> mergeCopies(Channel into, Iterable<Channel> copies) async {
    this.into = into;
    merged = [for (final c in copies) c.name];
    return merged!.length;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late BuildContext page;
  Future<_Manager> pumpPage(WidgetTester tester) async {
    tester.view.physicalSize = const Size(960, 540);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService();
    await storage.init();
    final manager = _Manager(storage);
    addTearDown(manager.dispose);
    final prefs = AppPreferences(storage);
    await prefs.init();
    addTearDown(prefs.dispose);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<PlaylistManager>.value(value: manager),
        ChangeNotifierProvider<AppPreferences>.value(value: prefs),
      ],
      child: MaterialApp(
        home: Builder(builder: (context) {
          page = context;
          return const Scaffold(body: SizedBox.expand());
        }),
      ),
    ));
    return manager;
  }

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pumpAndSettle();
  }

  Future<void> hold(WidgetTester tester) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.select);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.select);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
  }

  testWidgets('the copies found are ticked; untick, then Right and OK merge',
      (tester) async {
    final manager = await pumpPage(tester);
    String? said;
    showMergeCopies(page, manager.hd).then((v) => said = v);
    await tester.pumpAndSettle();
    expect(find.text('Copies of ESPN HD'), findsOneWidget);
    expect(find.text('Merge 2 into this channel'), findsOneWidget);
    expect(find.textContaining('Home · Sports'), findsNWidgets(2));

    // Down to ESPN SD, untick it, to the button.
    await press(tester, LogicalKeyboardKey.arrowDown);
    await press(tester, LogicalKeyboardKey.select);
    expect(find.text('Merge 1 into this channel'), findsOneWidget);
    await press(tester, LogicalKeyboardKey.arrowRight);
    await press(tester, LogicalKeyboardKey.select);
    expect(manager.into?.name, 'ESPN HD');
    expect(manager.merged, ['ESPN FHD']);
    expect(said, contains('1 merged into ESPN HD'));
  });

  testWidgets('Add another channel… finds one the app missed, ticked',
      (tester) async {
    final manager = await pumpPage(tester);
    showMergeCopies(page, manager.hd);
    await tester.pumpAndSettle();
    await press(tester, LogicalKeyboardKey.arrowDown);
    await press(tester, LogicalKeyboardKey.arrowDown);
    await press(tester, LogicalKeyboardKey.select);
    // The channel search the player's Sources uses; what's listed already
    // (and the channel itself) isn't offered.
    final search = find.byType(TextField);
    expect(search, findsOneWidget);
    await tester.enterText(search, 'zone');
    // Results follow once typing pauses (TypingWait).
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sports Zone').last);
    await tester.pumpAndSettle();
    expect(find.text('Merge 3 into this channel'), findsOneWidget);
    await press(tester, LogicalKeyboardKey.arrowRight);
    await press(tester, LogicalKeyboardKey.select);
    expect(manager.merged, ['ESPN FHD', 'ESPN SD', 'Sports Zone']);
  });

  testWidgets('Back leaves everything as it was', (tester) async {
    final manager = await pumpPage(tester);
    String? said = 'nothing yet';
    showMergeCopies(page, manager.hd).then((v) => said = v);
    await tester.pumpAndSettle();
    await press(tester, LogicalKeyboardKey.escape);
    expect(said, isNull);
    expect(manager.merged, isNull);
  });

  testWidgets('Select…: which one stays, the others go into it',
      (tester) async {
    final manager = await pumpPage(tester);
    mergeTickedChannels(page, [manager.fhd, manager.odd, manager.hd]);
    await tester.pumpAndSettle();
    expect(find.text('Which one stays in the list?'), findsOneWidget);
    await press(tester, LogicalKeyboardKey.arrowDown);
    await press(tester, LogicalKeyboardKey.select);
    expect(manager.into?.name, 'Sports Zone');
    expect(manager.merged, ['ESPN FHD', 'ESPN HD']);
  });

  group('Sources drawer', () {
    final a = _ch('1', 'ESPN HD');
    final b = _ch('2', 'ESPN FHD');
    int? picked;
    int? main;

    Future<void> open(WidgetTester tester) async {
      picked = -9;
      main = null;
      showLiveSourceDrawer(page,
          entries: [
            LiveSourceEntry(
                channel: a, playlist: 'Home', current: true, main: true),
            LiveSourceEntry(
                channel: b, playlist: 'Home', current: false, mainId: 'p::2'),
          ],
          onMakeMain: (i) => main = i).then((v) => picked = v);
      await tester.pumpAndSettle();
    }

    final drawer = find.byKey(const ValueKey('live-source-drawer'));

    testWidgets('a press switches, on its release', (tester) async {
      await pumpPage(tester);
      await open(tester);
      expect(find.text('MAIN'), findsOneWidget);
      expect(
          find.textContaining('Hold OK: make it the main one'), findsOneWidget);
      // The rest of the press that opened the drawer picks nothing.
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.select);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(drawer, findsOneWidget);
      await press(tester, LogicalKeyboardKey.arrowDown);
      await press(tester, LogicalKeyboardKey.select);
      expect(drawer, findsNothing);
      expect((picked, main), (1, null));
    });

    testWidgets('hold OK: Make this the main one', (tester) async {
      await pumpPage(tester);
      await open(tester);
      await press(tester, LogicalKeyboardKey.arrowDown);
      await hold(tester);
      expect(find.text('Make this the main one'), findsOneWidget);
      expect(drawer, findsOneWidget);
      // Cancel goes back to the list, on the same source.
      await press(tester, LogicalKeyboardKey.arrowDown);
      await press(tester, LogicalKeyboardKey.select);
      expect(find.text('Make this the main one'), findsNothing);
      expect((picked, main), (-9, null));
      await hold(tester);
      await press(tester, LogicalKeyboardKey.select);
      expect(drawer, findsNothing);
      expect((picked, main), (null, 1));
    });

    testWidgets('hold OK on the main one does nothing', (tester) async {
      await pumpPage(tester);
      await open(tester);
      await hold(tester);
      expect(find.text('Make this the main one'), findsNothing);
      expect(drawer, findsOneWidget);
      expect((picked, main), (-9, null));
    });

    testWidgets('touch: a long press offers it too', (tester) async {
      await pumpPage(tester);
      await open(tester);
      await tester.longPress(find.text('ESPN FHD'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Make this the main one'));
      await tester.pumpAndSettle();
      expect((picked, main), (null, 1));
    });
  });
}
