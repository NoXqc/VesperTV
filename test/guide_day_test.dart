import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:nox_iptv/models/catchup.dart';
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
import 'package:nox_iptv/utils/time_format.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

/// Discord, 2026-12-23: "when using EPG back or forward, we know which day we
/// are on along with the time". The day above the channel names, at midnight
/// on the time line and in the programme's details.
final _all = [
  for (final n in ['One', 'Two'])
    Channel(
      id: 'p::$n',
      rawId: n,
      playlistId: 'p',
      name: 'Channel $n',
      group: 'News',
      url: 'http://host:80/live/u/pw/$n.ts',
      catchupDays: 3,
      catchupKind: CatchupKind.xc,
      streamId: n,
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

/// Hour-long programmes from two days ago to three ahead.
class _Epg extends EpgService {
  _Epg(super.storage);
  final Map<String, List<EpgProgram>> _rows = {};

  @override
  List<EpgProgram> getPrograms(String channelId) =>
      _rows.putIfAbsent(channelId, () {
        final now = DateTime.now();
        return [
          for (var h = -48; h < 72; h++)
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

  Future<void> pumpHome(WidgetTester tester,
      {void Function(AppPreferences)? setUp,
      Size size = const Size(960, 540)}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({AppConstants.keyShowClock: false});
    final storage = StorageService();
    await storage.init();
    final prefs = AppPreferences(storage);
    await prefs.init();
    prefs.isTelevision = true;
    prefs.guideViewMode = 'timeline';
    setUp?.call(prefs);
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

  /// The words above the channel names.
  String shown(WidgetTester tester) => tester
      .widget<Text>(find.byKey(const ValueKey('guide-day')))
      .textSpan!
      .toPlainText();

  String said(DateTime day, {bool short = false}) =>
      '${(short ? DateFormat.E() : DateFormat.EEEE()).format(day)}'
      '  ${DateFormat.MMMd().format(day)}';

  DateTime dayFromToday(int n) {
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day + n);
  }

  testWidgets('Right past midnight: tomorrow, then the day after, and back',
      (tester) async {
    await pumpHome(tester);
    await intoGuide(tester);
    expect(shown(tester), said(dayFromToday(0)));
    // Nothing about the day in today's details.
    final midnight = '${TimeFormat.day(dayFromToday(1))}  '
        '${TimeFormat.hm.format(dayFromToday(1))}';
    var sawMidnight = false;
    for (var day = 1; day <= 2; day++) {
      for (var i = 0; i < 26 && shown(tester) != said(dayFromToday(day)); i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pumpAndSettle();
        sawMidnight = sawMidnight ||
            find
                .textContaining(midnight, findRichText: true)
                .evaluate()
                .isNotEmpty;
      }
      expect(shown(tester), said(dayFromToday(day)));
      // The details say it too, with the time.
      final time = TimeFormat.hm.format(dayFromToday(day));
      expect(
          find.textContaining('${TimeFormat.day(dayFromToday(day))}  $time - ',
              findRichText: true),
          findsOneWidget,
          reason: 'the first programme of day $day');
    }
    expect(sawMidnight, isTrue, reason: 'the time line says the new day');

    // Back = now, today again.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(shown(tester), said(dayFromToday(0)));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Left into the past: yesterday', (tester) async {
    await pumpHome(tester);
    await intoGuide(tester);
    // Held once off "now" (a tap opens the groups), then a press each.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowLeft);
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 200));
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowLeft);
    }
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    for (var i = 0; i < 52 && shown(tester) != said(dayFromToday(-1)); i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
    }
    expect(shown(tester), said(dayFromToday(-1)));
    expect(
        find.textContaining('${TimeFormat.day(dayFromToday(-1))}  ',
            findRichText: true),
        findsWidgets,
        reason: 'the details');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(shown(tester), said(dayFromToday(0)));
    expect(tester.takeException(), isNull);
  });

  test('midnight on the ruler names its day, never under the time tag', () {
    final midnight = DateTime(2026, 12, 24);
    bool says(DateTime tick, Duration later, {bool tag = true}) =>
        rulerNamesDay(tick, midnight.add(later), tag: tag);
    expect(says(midnight, const Duration(minutes: -30)), isTrue);
    expect(says(midnight, const Duration(minutes: 8)), isFalse);
    expect(says(midnight, const Duration(minutes: 8), tag: false), isTrue);
    expect(says(midnight, const Duration(minutes: 50)), isTrue);
    expect(says(DateTime(2026, 12, 24, 0, 30), Duration.zero), isFalse);
  });

  testWidgets('a narrow column (Logos only): the short weekday, whole',
      (tester) async {
    await pumpHome(tester, setUp: (p) => p.setGuideLogosOnly(true));
    await intoGuide(tester);
    expect(shown(tester), said(dayFromToday(0), short: true));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Up from the first row still reaches the search button',
      (tester) async {
    await pumpHome(tester);
    await intoGuide(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus?.debugLabel,
        'timeline-filter-button');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(
        FocusScope.of(FocusManager.instance.primaryFocus!.context!).debugLabel,
        'timeline-grid');
    expect(tester.takeException(), isNull);
  });
}
