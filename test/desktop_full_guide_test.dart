import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/epg_program.dart';
import 'package:nox_iptv/models/m3u_group.dart';
import 'package:nox_iptv/screens/tv_home_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/desktop_mini_player.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/viewer_profile_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:nox_iptv/utils/route_observer.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

/// Computers: the full-screen video behind the Timeline guide, driven with a
/// mouse (owner, 2026-12-22: "windows doesn't have this", "Yes add it with
/// program details in the guide").
final _channels = [
  for (var i = 0; i < 6; i++)
    Channel(
        id: 'p::ch$i.ca',
        rawId: 'ch$i.ca',
        playlistId: 'p',
        name: 'Channel $i',
        group: 'News',
        url: 'http://host:80/live/u/pw/${10 + i}.ts'),
];

class _Playlist extends PlaylistManager {
  _Playlist(StorageService storage) : super(storage, CatalogDatabase());
  @override
  List<Channel> get channels => _channels;
  @override
  List<M3uGroup> get tvGroups =>
      [M3uGroup(title: 'News', playlistId: 'p', channels: _channels)];
  @override
  List<Channel> visibleChannels(
          {String? playlistId, String? groupTitle, required String category}) =>
      _channels;
  @override
  bool isPlaylistEnabled(String playlistId) => true;
}

/// Half-hour programmes from 2 h ago to 6 h ahead, with descriptions.
class _Epg extends EpgService {
  _Epg(super.storage);
  final Map<String, List<EpgProgram>> _rows = {};

  @override
  Future<String?> programmeImage(String channelId, DateTime start) async =>
      null;

  @override
  List<EpgProgram> getPrograms(String channelId) =>
      _rows.putIfAbsent(channelId, () {
        final now = DateTime.now();
        final base = DateTime(now.year, now.month, now.day, now.hour)
            .subtract(const Duration(hours: 2));
        return [
          for (var i = 0; i < 16; i++)
            EpgProgram(
                channelId: channelId,
                title: '$channelId #$i',
                description: 'About $channelId #$i',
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

/// The programme on now, in the test EPG's numbering.
String _nowTitle(String channelId) {
  final now = DateTime.now();
  return '$channelId #${4 + (now.minute >= 30 ? 1 : 0)}';
}

void main() {
  setUp(() {
    final previousPlatform = VideoPlayerPlatform.instance;
    VideoPlayerPlatform.instance = _Platform();
    addTearDown(() => VideoPlayerPlatform.instance = previousPlatform);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
            'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
            (_) async => const StandardMessageCodec().encodeMessage([null]));
  });

  late AppPreferences prefs;
  late PlaybackService playback;

  Future<void> pumpHome(WidgetTester tester,
      {bool expanded = false,
      bool full = true,
      bool pill = false,
      Size size = const Size(1280, 720)}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({
      AppConstants.keyShowClock: false,
      AppConstants.keyHideCatchupGroup: true,
    });
    final storage = StorageService();
    await storage.init();
    prefs = AppPreferences(storage);
    await prefs.init();
    prefs.isTelevision = false;
    prefs.setMainTabs(pill ? 'pill' : 'column');
    prefs.guideViewMode = 'timeline';
    prefs.guideFullVideo = full;
    prefs.guideExpanded = expanded;
    prefs.guideRowDetails = true;
    final playlist = _Playlist(storage);
    playback = PlaybackService(storage, playlist);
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
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 16));
    await tester.pumpAndSettle();
    await tester.tap(find.text('News').first);
    await tester.pumpAndSettle();
    addTearDown(() async {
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

  final windows = TargetPlatformVariant.only(TargetPlatform.windows);

  Finder byType(String type) =>
      find.byWidgetPredicate((w) => w.runtimeType.toString() == type);
  Finder details() => byType('_GuideRowDetails');
  Finder guide() => byType('_TimelineGuide');
  Finder detailsText(String text) =>
      find.descendant(of: details(), matching: find.text(text));
  Finder block(int row) => find
      .descendant(of: guide(), matching: find.text(_nowTitle('ch$row.ca')))
      .first;

  /// Into the guide, as a click on a programme leaves it: columns away.
  Future<void> enterGuide(WidgetTester tester, [int row = 0]) async {
    Focus.of(tester.element(block(row))).requestFocus();
    await tester.pumpAndSettle();
  }

  Future<TestGesture> mouse(WidgetTester tester) async {
    final m = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await m.addPointer(location: const Offset(640, 60));
    addTearDown(m.removePointer);
    return m;
  }

  Future<void> rest(WidgetTester tester, int ms) async {
    await tester.pump(Duration(milliseconds: ms));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
  }

  void playing(Channel? channel) {
    DesktopMiniPlayer.instance.channel.value = channel;
    addTearDown(() => DesktopMiniPlayer.instance.channel.value = null);
  }

  testWidgets('off: the small preview over half the window, as before',
      (tester) async {
    playing(_channels[0]);
    await pumpHome(tester, full: false);
    await enterGuide(tester);
    expect(find.text('Click to resume'), findsOneWidget);
    expect(find.byIcon(Icons.stop), findsOneWidget);
    expect(tester.getSize(guide()).height, lessThan(360));
    expect(tester.takeException(), isNull);
  }, variant: windows);

  for (final pill in [false, true]) {
    testWidgets(
        'on: a 3-row guide at the bottom, Stop in the top bar'
        '${pill ? ' beside the pill' : ''}', (tester) async {
      playing(_channels[0]);
      await pumpHome(tester, pill: pill);
      await enterGuide(tester);
      expect(find.text('Click to resume'), findsNothing);
      final rect = tester.getRect(guide());
      expect(rect.bottom, greaterThan(700));
      expect(rect.height, inInclusiveRange(150, 280));
      expect(rect.left, lessThan(8), reason: 'the columns are away');
      // One Stop, above the guide; it empties the picture and goes.
      final stop = find.byIcon(Icons.stop);
      expect(stop, findsOneWidget);
      expect(tester.getRect(stop).bottom, lessThan(80));
      await tester.tap(stop);
      await tester.pump();
      expect(DesktopMiniPlayer.instance.channel.value, isNull);
      expect(find.byIcon(Icons.stop), findsNothing);
      expect(tester.takeException(), isNull);
    }, variant: windows);
  }

  testWidgets('Expand fills the window, Stop still above it', (tester) async {
    playing(_channels[0]);
    await pumpHome(tester, expanded: true);
    await enterGuide(tester);
    expect(tester.getSize(guide()).height, greaterThan(600));
    expect(tester.getRect(find.byIcon(Icons.stop)).bottom,
        lessThan(tester.getRect(guide()).top + 1));
    expect(tester.takeException(), isNull);
  }, variant: windows);

  testWidgets('a click on the picture above the guide reaches it (full screen)',
      (tester) async {
    playing(_channels[0]);
    await pumpHome(tester);
    await enterGuide(tester);
    final picture = find.byType(InkWell).evaluate().where(
        (e) => (e.renderObject! as RenderBox).size == const Size(1280, 720));
    expect(picture, hasLength(1));
    final hit = tester.hitTestOnBinding(const Offset(640, 250));
    final under = <RenderObject>{
      for (final e in hit.path)
        if (e.target is RenderObject) e.target as RenderObject
    };
    var reached = false;
    void look(Element e) {
      if (under.contains(e.renderObject)) reached = true;
      e.visitChildren(look);
    }

    look(picture.single);
    expect(reached, isTrue);
  }, variant: windows);

  testWidgets('the smallest window still fits', (tester) async {
    playing(_channels[0]);
    await pumpHome(tester, size: const Size(640, 400));
    // Tabs + groups + guide side by side never fit 640 px, this guide or not.
    tester.takeException();
    await enterGuide(tester);
    expect(tester.takeException(), isNull);
    prefs.setGuideExpanded(true);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }, variant: windows);

  testWidgets('the left edge brings tabs and groups back, the guide folds them',
      (tester) async {
    await pumpHome(tester);
    await enterGuide(tester);
    final m = await mouse(tester);
    double left() => tester.getRect(guide()).left;
    expect(left(), lessThan(8));
    // Across the edge on the way out: nothing.
    await m.moveTo(const Offset(5, 300));
    await tester.pump(const Duration(milliseconds: 60));
    await m.moveTo(const Offset(300, 300));
    await tester.pumpAndSettle();
    expect(left(), lessThan(8));
    // Resting there: both columns.
    await m.moveTo(const Offset(5, 300));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();
    expect(left(), greaterThan(400));
    // Over the columns they stay...
    await m.moveTo(const Offset(200, 320));
    await tester.pumpAndSettle();
    expect(left(), greaterThan(400));
    // ...and back over the guide they fold.
    await m.moveTo(Offset(900, tester.getRect(guide()).center.dy));
    await tester.pump();
    await tester.pumpAndSettle();
    expect(left(), lessThan(8));
    expect(tester.takeException(), isNull);
  }, variant: windows);

  testWidgets(
      'a group clicked from the edge: its channels, the columns away again',
      (tester) async {
    await pumpHome(tester);
    await enterGuide(tester);
    final m = await mouse(tester);
    await m.moveTo(const Offset(5, 300));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();
    await tester.tap(find.text('News').first);
    await tester.pumpAndSettle();
    expect(tester.getRect(guide()).left, lessThan(8));
    // The mouse, still over there, doesn't bring them back.
    await m.moveTo(Offset(1000, tester.getRect(guide()).center.dy));
    await tester.pumpAndSettle();
    expect(tester.getRect(guide()).left, lessThan(8));
    expect(tester.takeException(), isNull);
  }, variant: windows);

  for (final expanded in [false, true]) {
    final how = expanded ? 'Expand' : '3 rows';
    testWidgets('$how: the mouse resting 1 s opens the details, and they stay',
        (tester) async {
      await pumpHome(tester, expanded: expanded);
      await enterGuide(tester);
      // The focus's own first.
      await rest(tester, 1600);
      final m = await mouse(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(details(), findsNothing);
      await m.moveTo(tester.getCenter(block(2)));
      await rest(tester, 500);
      expect(details(), findsNothing, reason: 'not before 1 s');
      await rest(tester, 700);
      expect(details(), findsOneWidget);
      expect(detailsText('About ${_nowTitle('ch2.ca')}'), findsOneWidget);
      // The rows moved: the mouse is on its row or its card, never another
      // programme, so nothing changes while it rests or wobbles.
      for (var i = 0; i < 4; i++) {
        await m.moveBy(Offset(i.isEven ? 2 : -2, 0));
        await rest(tester, 1200);
        expect(detailsText('About ${_nowTitle('ch2.ca')}'), findsOneWidget);
      }
      // Another programme: the first card stays until the new one opens.
      await m.moveTo(tester.getCenter(block(0)));
      await rest(tester, 300);
      expect(detailsText('About ${_nowTitle('ch2.ca')}'), findsOneWidget);
      await rest(tester, 1000);
      expect(detailsText('About ${_nowTitle('ch0.ca')}'), findsOneWidget);
      expect(detailsText('About ${_nowTitle('ch2.ca')}'), findsNothing);
      // Out of the guide: closed.
      await m.moveTo(const Offset(640, 4));
      await tester.pump();
      await tester.pump();
      expect(details(), findsNothing);
      expect(tester.takeException(), isNull);
    }, variant: windows);
  }

  testWidgets('a click on the card is a click on its programme',
      (tester) async {
    // Playing it already: the click asks for full screen (no real player in
    // a test, so it stops there), after the list for channel up / down.
    playing(_channels[2]);
    await pumpHome(tester);
    await enterGuide(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    final m = await mouse(tester);
    await m.moveTo(tester.getCenter(block(2)));
    await rest(tester, 1100);
    expect(details(), findsOneWidget);
    playback.zapList = null;
    await tester.tapAt(tester.getCenter(details()));
    await tester.pump(const Duration(milliseconds: 100));
    expect(playback.zapList?.map((c) => c.name), contains('Channel 2'));
    expect(tester.takeException(), isNull);
  }, variant: windows);

  testWidgets('a parked mouse opens nothing while the keyboard moves',
      (tester) async {
    await pumpHome(tester, expanded: true);
    await enterGuide(tester);
    final m = await mouse(tester);
    await m.moveTo(tester.getCenter(block(4)));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    await m.moveTo(const Offset(640, 4));
    await tester.pump();
    await rest(tester, 1600);
    // The keyboard's own row, with its own details.
    expect(detailsText('About ${_nowTitle('ch1.ca')}'), findsOneWidget);
    expect(tester.takeException(), isNull);
  }, variant: windows);

  group('its own switch on computers', () {
    Future<AppPreferences> load(Map<String, Object> saved) async {
      SharedPreferences.setMockInitialValues(saved);
      final storage = StorageService();
      await storage.init();
      final prefs = AppPreferences(storage);
      await prefs.init();
      addTearDown(prefs.dispose);
      return prefs;
    }

    testWidgets('a TV box that has it on changes nothing here', (tester) async {
      final prefs = await load({AppConstants.keyGuideFullVideo: true});
      expect(prefs.guideFullVideo, isFalse);
      prefs.setGuideFullVideo(true);
      expect(prefs.storage.getGuideFullVideo(), isTrue);
    }, variant: windows);

    testWidgets('and the computer\'s changes nothing on the TV',
        (tester) async {
      final prefs = await load({AppConstants.keyGuideFullVideoPc: true});
      expect(prefs.guideFullVideo, isFalse);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('Minimalist puts back this computer\'s own', (tester) async {
      final prefs = await load({AppConstants.keyGuideFullVideoPc: true});
      expect(prefs.guideFullVideo, isTrue);
      await prefs.setMinimalist(true);
      expect(prefs.guideFullVideo, isFalse);
      await prefs.setMinimalist(false);
      expect(prefs.guideFullVideo, isTrue);
    }, variant: windows);
  });
}
