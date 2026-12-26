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
import 'package:nox_iptv/widgets/native_video_hole.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

/// Holding Down through a long group: the guide keeps up to 200 built rows and
/// threw them all away when it had them, so every row on screen was built
/// again every 200 channels, in the middle of the scroll.
final _all = [
  for (var n = 0; n < 260; n++)
    Channel(
      id: 'p::$n',
      rawId: '$n',
      playlistId: 'p',
      name: 'Channel $n',
      group: 'News',
      url: 'http://host:80/live/u/pw/$n.ts',
    )
];

class _Playlist extends PlaylistManager {
  _Playlist(StorageService storage) : super(storage, CatalogDatabase());
  @override
  List<Channel> get channels => _all;
  @override
  List<M3uGroup> get tvGroups =>
      [M3uGroup(title: 'News', playlistId: 'p', channels: _all)];
  @override
  List<Channel> visibleChannels(
          {String? playlistId, String? groupTitle, required String category}) =>
      _all;
  @override
  bool isPlaylistEnabled(String playlistId) => true;
}

/// Hour-long programmes, the same list each time a channel is asked for.
class _Epg extends EpgService {
  _Epg(super.storage);
  final Map<String, List<EpgProgram>> _rows = {};

  @override
  List<EpgProgram> getPrograms(String channelId) =>
      _rows.putIfAbsent(channelId, () {
        final now = DateTime.now();
        return [
          for (var h = -2; h < 12; h++)
            EpgProgram(
                channelId: channelId,
                title: '$channelId $h',
                start: DateTime(now.year, now.month, now.day, now.hour + h),
                stop: DateTime(now.year, now.month, now.day, now.hour + h + 1)),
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

  Future<_Epg> pumpHome(WidgetTester tester) async {
    tester.view.physicalSize = const Size(960, 540);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({AppConstants.keyShowClock: false});
    final storage = StorageService();
    await storage.init();
    final prefs = AppPreferences(storage);
    await prefs.init();
    prefs.isTelevision = true;
    prefs.guideViewMode = 'timeline';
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
    return epg;
  }

  Future<void> intoGuide(WidgetTester tester) async {
    await tester.tap(find.text('News'));
    await tester.pumpAndSettle();
    for (var i = 0; i < 4; i++) {
      final here = FocusManager.instance.primaryFocus?.context;
      if (here != null && FocusScope.of(here).debugLabel == 'timeline-grid') {
        return;
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
    }
    fail('the remote never got into the guide');
  }

  /// The guide's rows on screen by channel number.
  Map<int, Widget> rows(WidgetTester tester) => {
        for (final w in tester.widgetList(find.byWidgetPredicate(
            (w) => w.runtimeType.toString() == '_TimelineRow')))
          (w as dynamic).rowIndex as int: w,
      };

  testWidgets('a new minute draws the rows one a frame, not while it moves',
      (tester) async {
    var minute = 1000;
    TvHomeScreen.debugMinute = () => minute;
    addTearDown(() => TvHomeScreen.debugMinute = null);
    final epg = await pumpHome(tester);
    await intoGuide(tester);
    final before = rows(tester);
    expect(before.length, greaterThan(3));
    List<int> drawnAgain(Map<int, Widget> from) => [
          for (final MapEntry(:key, :value) in rows(tester).entries)
            if (from[key] != null && !identical(from[key], value)) key
        ];

    // The picture glides back to its preview: no row is drawn again.
    minute++;
    NativeVideoSurface.gliding =
        ModalRoute.of(tester.element(find.byType(TvHomeScreen)));
    addTearDown(() => NativeVideoSurface.gliding = null);
    epg.guideRowsLoaded.value++;
    for (var i = 0; i < 5; i++) {
      tester.binding.scheduleFrame();
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(drawnAgain(before), isEmpty);

    // Then one a frame, by itself, until all have it.
    NativeVideoSurface.gliding = null;
    var drawn = 0;
    for (var i = 0; i < 40 && drawn < before.length; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      final now = drawnAgain(before).length;
      expect(now - drawn, lessThanOrEqualTo(1));
      drawn = now;
    }
    expect(drawn, before.length);
    final settled = rows(tester);
    await tester.pumpAndSettle();
    expect(drawnAgain(settled), isEmpty);
  });

  testWidgets('rows on screen are kept past 200 channels', (tester) async {
    final epg = await pumpHome(tester);
    await intoGuide(tester);
    var builtAgain = <int>[];
    for (var n = 0; n < 240; n++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump(const Duration(milliseconds: 40));
      if (n < 190) continue;
      // Every row is made again once a minute: not what this looks at.
      final minute = DateTime.now().minute;
      final before = rows(tester);
      epg.guideRowsLoaded.value++;
      await tester.pump();
      final after = rows(tester);
      if (DateTime.now().minute != minute) continue;
      builtAgain += [
        for (final MapEntry(:key, :value) in before.entries)
          if (after[key] != null && !identical(after[key], value)) key
      ];
    }
    expect(rows(tester).keys, contains(greaterThan(230)),
        reason: 'the remote got past 200');
    expect(builtAgain, isEmpty);
  });
}
