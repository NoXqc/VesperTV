import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/epg_program.dart';
import 'package:nox_iptv/models/m3u_group.dart';
import 'package:nox_iptv/models/profile_copy.dart';
import 'package:nox_iptv/screens/tv_home_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/profile_keys.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/viewer_profile_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:nox_iptv/utils/route_observer.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

/// "odd spaces between the guides" (a user, then the owner, 2026-12-29): 8 px
/// between two channels and 2 between two programmes. "Instead of making the
/// gap smaller can we fit more rows", then "the compact guide should probably
/// be the standard, the standard is now the toggle - larger with bigger font,
/// three rows on standard with small font doesn't make sense".
final _channels = [
  for (var i = 0; i < 14; i++)
    Channel(
        id: 'p::$i.ca',
        rawId: '$i.ca',
        playlistId: 'p',
        name: 'Channel $i',
        group: 'Sports',
        url: 'http://host:80/live/u/pw/$i.ts')
];

class _Playlist extends PlaylistManager {
  _Playlist(StorageService storage) : super(storage, CatalogDatabase());
  @override
  List<Channel> get channels => _channels;
  @override
  List<M3uGroup> get tvGroups =>
      [M3uGroup(title: 'Sports', playlistId: 'p', channels: _channels)];
  @override
  List<Channel> visibleChannels(
          {String? playlistId, String? groupTitle, required String category}) =>
      _channels;
  @override
  bool isPlaylistEnabled(String playlistId) => true;
  @override
  List<Channel> catchupLiveChannels() => const [];
}

class _Epg extends EpgService {
  _Epg(super.storage);
  final _lists = <String, List<EpgProgram>>{};
  @override
  List<EpgProgram> getPrograms(String channelId) => _lists[channelId] ??= () {
        final now = DateTime.now();
        final from = DateTime(now.year, now.month, now.day, now.hour);
        return [
          for (var h = 0; h < 6; h++)
            EpgProgram(
                channelId: channelId,
                title: 'Show $h on ${channelId.split('.').first}',
                start: from.add(Duration(hours: h)),
                stop: from.add(Duration(hours: h + 1))),
        ];
      }();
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

  Future<AppPreferences> pump(WidgetTester tester,
      {void Function(AppPreferences prefs)? set,
      bool fullVideo = false}) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({AppConstants.keyShowClock: false});
    final storage = StorageService();
    await storage.init();
    final prefs = AppPreferences(storage);
    await prefs.init();
    prefs.isTelevision = true;
    prefs.guideViewMode = 'timeline';
    prefs.guideFullVideo = fullVideo;
    set?.call(prefs);
    final playlist = _Playlist(storage);
    final playback = PlaybackService(storage, playlist);
    final epg = _Epg(storage);
    final viewers = ViewerProfileService(storage, playlist, playback);
    await tester.pumpWidget(RepaintBoundary(
        child: MultiProvider(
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
                debugShowCheckedModeBanner: false,
                navigatorObservers: [appRouteObserver],
                home: const TvHomeScreen()))));
    // The Vesper theme's stars never settle.
    Future<void> settle() async {
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await settle();
    await tester
        .tap(find.textContaining(RegExp(r'^sports$', caseSensitive: false)));
    await settle();
    await tester.pump(const Duration(seconds: 20));
    // Into the guide: the passed columns go, the grid has the screen.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await settle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await settle();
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
    return prefs;
  }

  /// The box of the programme on now in row [i] (null = not built).
  Rect? box(WidgetTester tester, int i, [int show = 0]) {
    final label = find.text('Show $show on $i');
    if (label.evaluate().isEmpty) return null;
    return tester.getRect(find
        .ancestor(
            of: label,
            matching: find.byWidgetPredicate(
                (w) => w is Container && w.decoration != null))
        .first);
  }

  /// Rows whose box shows whole in the guide.
  int wholeRows(WidgetTester tester) {
    final view = tester.getRect(find
        .ancestor(of: find.text('Show 0 on 0'), matching: find.byType(Viewport))
        .first);
    var n = 0;
    for (var i = 0; i < _channels.length; i++) {
      final b = box(tester, i);
      if (b == null || b.bottom > view.bottom + 0.1 || b.bottom > 540) break;
      n++;
    }
    return n;
  }

  Future<void> picture(WidgetTester tester, String name) async {
    final out = Platform.environment['GUIDE_ROWS_OUT'];
    if (out == null) return;
    final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byType(RepaintBoundary).first);
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 2);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      await File('$out/$name.png').writeAsBytes(png!.buffer.asUint8List());
    });
  }

  double textSize(WidgetTester tester, String text) =>
      tester.widget<Text>(find.text(text).first).style!.fontSize!;

  for (final (name, boxHeight, text, set)
      in <(String, double, double, void Function(AppPreferences))>[
    ('normal', 38, 12, (p) {}),
    ('compact', 32, 12, (p) => p.setUiSize('compact')),
    ('large', 76, 12, (p) => p.setUiSize('large')),
    ('larger guide', 56, 15, (p) => p.setGuideLarger(true)),
    // The owner's box (2026-12-29): slim tabs and groups, the larger guide.
    (
      'compact larger',
      56,
      15,
      (p) => p
        ..setUiSize('compact')
        ..setGuideLarger(true)
    ),
    (
      'large larger',
      76,
      15,
      (p) => p
        ..setUiSize('large')
        ..setGuideLarger(true)
    ),
  ]) {
    testWidgets('$name: 2 px between two channels as between two programmes',
        (tester) async {
      await pump(tester, set: set);
      final first = box(tester, 0)!, second = box(tester, 1)!;
      expect(first.height, boxHeight);
      expect(second.height, boxHeight);
      expect(second.top - first.bottom, 2);
      final next = box(tester, 0, 1);
      if (next != null) expect(next.left - first.right, 2);
      // The names' column beside them keeps the same rows.
      expect(tester.getCenter(find.text('Channel 1')).dy,
          closeTo(second.center.dy, 1));
      expect(textSize(tester, 'Show 0 on 1'), text);
      expect(tester.takeException(), isNull);
      await picture(tester, name.replaceAll(' ', '_'));
    });
  }

  // The user's screen (tabs in the top pill, Vesper theme): six channels in
  // Compact, three in Normal, two and a slice in Large before.
  for (final (size, larger, rows) in [
    ('compact', false, 7),
    ('compact', true, 4),
    ('normal', false, 6),
    ('normal', true, 4),
    ('large', false, 3),
    ('large', true, 3),
  ]) {
    testWidgets(
        'top pill, Vesper theme, $size${larger ? ', Larger guide' : ''}: '
        '$rows whole channels', (tester) async {
      await pump(tester, set: (p) {
        p.setUiSize(size);
        p.setMainTabs('pill');
        p.setVesper('blue');
        if (larger) p.setGuideLarger(true);
      });
      await picture(tester, 'vesper_$size${larger ? '_larger' : ''}');
      expect(wholeRows(tester), rows);
      expect(tester.takeException(), isNull);
    });
  }

  for (final (name, set) in <(String, void Function(AppPreferences))>[
    ('Frost', (p) => p.setFrostTheme(true)),
    ('Dunes', (p) => p.setDunes('night_tan')),
    ('Filament', (p) => p.setFilament('black')),
  ]) {
    testWidgets('$name: the same rows as the other looks', (tester) async {
      for (final (size, row) in [('normal', 40), ('compact', 34)]) {
        await pump(tester, set: (p) {
          p.setUiSize(size);
          set(p);
        });
        double y(int i) => tester.getCenter(find.text('Show 0 on $i').last).dy;
        expect(y(1) - y(0), row, reason: size);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 30));
      }
    });
  }

  testWidgets('full-video strip: whole rows only', (tester) async {
    for (final (size, larger, rows) in [
      ('normal', false, 5),
      ('normal', true, 3),
      ('compact', false, 6),
      ('large', false, 3),
    ]) {
      await pump(tester, fullVideo: true, set: (p) {
        p.setUiSize(size);
        if (larger) p.setGuideLarger(true);
      });
      expect(wholeRows(tester), rows, reason: '$size $larger');
      final view = tester.getRect(find
          .ancestor(
              of: find.text('Show 0 on 0'), matching: find.byType(Viewport))
          .first);
      final last = box(tester, rows - 1)!;
      expect(view.bottom - last.bottom, closeTo(1, 0.6),
          reason: '$size: no part of a row under the last');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 30));
    }
  });

  group('the choice', () {
    Future<(AppPreferences, StorageService)> open(
        [Map<String, Object> saved = const {}]) async {
      SharedPreferences.setMockInitialValues(saved);
      final storage = StorageService();
      await storage.init();
      final prefs = AppPreferences(storage);
      await prefs.init();
      prefs.isTelevision = true;
      prefs.guideViewMode = 'timeline';
      addTearDown(prefs.dispose);
      return (prefs, storage);
    }

    test('a TV: the shorter rows until Larger guide is turned on', () async {
      final (prefs, storage) = await open();
      expect((prefs.guideShortRows, prefs.largerGuideOn), (true, false));
      prefs.setGuideLarger(true);
      expect((prefs.guideShortRows, prefs.largerGuideOn), (false, true));
      expect(storage.getGuideLarger(), isTrue);
      for (final size in ['compact', 'large', 'normal']) {
        prefs.setUiSize(size);
        expect(prefs.largerGuideOn, isTrue, reason: size);
      }
      prefs.setGuideViewMode('live');
      expect(prefs.largerGuideOn, isFalse, reason: "the Timeline's own");
    });

    test("the old Compact guide switch, on or off, never makes a TV's larger",
        () async {
      for (final compact in [true, false]) {
        final (prefs, _) = await open({AppConstants.keyGuideCompact: compact});
        expect(prefs.guideShortRows, isTrue, reason: '$compact');
        expect(prefs.largerGuideOn, isFalse, reason: '$compact');
      }
    });

    test('per profile: in a copy of Main, and known as a profile setting', () {
      expect(
          copyMainKey(AppConstants.keyGuideLarger, {ProfileCopy.home}), isTrue);
      expect(isProfileKeyBase(AppConstants.keyGuideLarger), isTrue);
      expect(StorageService.isLiveSyncKey(AppConstants.keyGuideLarger), isTrue);
    });

    test('a phone or a tablet keeps the taller rows and its own switch',
        () async {
      final (prefs, storage) = await open();
      prefs.isTelevision = false;
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        prefs.setGuideLarger(true);
        expect((prefs.guideShortRows, prefs.largerGuideOn), (false, false));
        prefs.setGuideLarger(false);
        prefs.setGuideShortRows(true);
        expect((prefs.guideCompact, prefs.guideLarger), (true, false));
        prefs.setGuideShortRows(false);
        expect(storage.getGuideLarger(), isFalse,
            reason: 'nothing for the TV on the same sync');
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    test('Minimalist: off while it is on, back after', () async {
      final (prefs, _) = await open();
      await prefs.setMinimalist(true);
      await prefs.setMinimalist(false);
      expect(prefs.guideLarger, isFalse);
      prefs.setGuideLarger(true);
      await prefs.setMinimalist(true);
      expect(prefs.guideLarger, isFalse);
      await prefs.setMinimalist(false);
      expect(prefs.guideLarger, isTrue);
    });
  });
}
