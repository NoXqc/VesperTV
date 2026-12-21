import 'package:flutter/gestures.dart';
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
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/viewer_profile_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:nox_iptv/utils/route_observer.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player_hdr/video_player_hdr.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

List<Channel> _make(int count) => [
      for (var i = 0; i < count; i++)
        Channel(
            id: 'p::c$i',
            rawId: 'c$i',
            playlistId: 'p',
            name: 'Channel $i',
            group: 'News',
            url: 'http://host:80/live/u/pw/$i.ts'),
    ];

var _channels = _make(60);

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

class _Epg extends EpgService {
  _Epg(super.storage);
  final Map<String, List<EpgProgram>> _rows = {};

  @override
  List<EpgProgram> getPrograms(String channelId) =>
      _rows.putIfAbsent(channelId, () {
        final now = DateTime.now();
        final base = DateTime(now.year, now.month, now.day, now.hour,
            now.minute - now.minute % 30);
        return [
          EpgProgram(
            channelId: channelId,
            title: 'Show $channelId',
            start: base.subtract(const Duration(minutes: 30)),
            stop: base.add(const Duration(hours: 2)),
          ),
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

class _FakePlayer extends VideoPlayerHdrController {
  _FakePlayer(String url) : super.networkUrl(Uri.parse(url));
  @override
  Future<void> initialize(
      {VideoViewType viewType = VideoViewType.textureView}) async {
    value = value.copyWith(
        isInitialized: true,
        duration: const Duration(minutes: 30),
        size: const Size(1920, 1080));
  }

  @override
  Future<void> play() async => value = value.copyWith(isPlaying: true);
  @override
  Future<void> pause() async => value = value.copyWith(isPlaying: false);
  @override
  Future<void> seekTo(Duration position) async {}
  @override
  int get textureId => 9;
  @override
  bool isVideoTrackSupportAvailable() => false;
  @override
  bool isAudioTrackSupportAvailable() => false;
}

void main() {
  setUp(() {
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

  Future<void> pumpGuide(WidgetTester tester,
      {required bool television, int channels = 60}) async {
    _channels = _make(channels);
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({
      AppConstants.keyShowClock: false,
    });
    final storage = StorageService();
    await storage.init();
    final prefs = AppPreferences(storage);
    await prefs.init();
    prefs.isTelevision = television;
    prefs.guideViewMode = 'timeline';
    final playlist = _Playlist(storage);
    final playback = PlaybackService(storage, playlist)
      ..createController = (url, {closedCaptionFile, httpHeaders = const {}}) =>
          _FakePlayer(url);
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
    await tester.tap(find.text('News'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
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

  Finder channelLabel(String name) => find.descendant(
        of: find.byType(GuideChannelName),
        matching: find.text(name),
      );

  testWidgets(
      'Windows TV Guide Channels column has hover scrollbar that scrolls both channels and grid',
      variant: const TargetPlatformVariant({TargetPlatform.windows}),
      (tester) async {
    await pumpGuide(tester, television: false);

    expect(channelLabel('Channel 0'), findsOneWidget);
    expect(channelLabel('Channel 59'), findsNothing);
    expect(find.text('Show c59'), findsNothing);

    // Find the Scrollbar wrapping the Channels column.
    final channelScrollbar = find.ancestor(
      of: channelLabel('Channel 0'),
      matching: find.byType(Scrollbar),
    );
    expect(channelScrollbar, findsOneWidget);

    final scrollbarRect = tester.getRect(channelScrollbar);
    final thumbPoint = Offset(scrollbarRect.right - 4, scrollbarRect.top + 20);

    // Hover near the right edge of the Channels column to reveal the scrollbar,
    // then drag its thumb down to scroll far down the channel list.
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    await tester.pump();
    await mouse.moveTo(thumbPoint);
    await tester.pumpAndSettle();

    await mouse.down(thumbPoint);
    await tester.pump();
    await mouse.moveTo(Offset(thumbPoint.dx, scrollbarRect.bottom - 30));
    await tester.pumpAndSettle();
    await mouse.up();
    await tester.pumpAndSettle();

    // Both the mirrored channel labels and the programme grid scrolled down.
    expect(channelLabel('Channel 0'), findsNothing);
    expect(channelLabel('Channel 59'), findsOneWidget);
    expect(find.text('Show c59'), findsOneWidget);
  });

  testWidgets(
      'Windows TV Guide Channels scrollbar track click scrolls channels and grid',
      variant: const TargetPlatformVariant({TargetPlatform.windows}),
      (tester) async {
    await pumpGuide(tester, television: false);

    expect(channelLabel('Channel 0'), findsOneWidget);

    final channelScrollbar = find.ancestor(
      of: channelLabel('Channel 0'),
      matching: find.byType(Scrollbar),
    );
    expect(channelScrollbar, findsOneWidget);

    final scrollbarRect = tester.getRect(channelScrollbar);
    final trackPoint =
        Offset(scrollbarRect.right - 4, scrollbarRect.bottom - 20);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    await tester.pump();
    await mouse.moveTo(trackPoint);
    await tester.pumpAndSettle();

    await mouse.down(trackPoint);
    await tester.pump();
    await mouse.up();
    await tester.pumpAndSettle();

    expect(channelLabel('Channel 0'), findsNothing);
  });

  testWidgets(
      'Android TV Guide Channels column does not add a desktop Scrollbar',
      variant: const TargetPlatformVariant({TargetPlatform.android}),
      (tester) async {
    await pumpGuide(tester, television: true);

    expect(channelLabel('Channel 0'), findsOneWidget);
    final channelScrollbar = find.ancestor(
      of: channelLabel('Channel 0'),
      matching: find.byType(Scrollbar),
    );
    expect(channelScrollbar, findsNothing);
  });
}
