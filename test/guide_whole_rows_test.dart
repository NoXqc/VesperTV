import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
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
import 'package:nox_iptv/utils/dunes.dart';
import 'package:nox_iptv/utils/filament.dart';
import 'package:nox_iptv/utils/focus_look.dart';
import 'package:nox_iptv/utils/frost_look.dart';
import 'package:nox_iptv/utils/oled_black.dart';
import 'package:nox_iptv/utils/refined_finish.dart';
import 'package:nox_iptv/utils/route_observer.dart';
import 'package:nox_iptv/utils/row_glide.dart';
import 'package:nox_iptv/utils/vesper_sky.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player_hdr/video_player_hdr.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

/// Unbeaten82 (Discord, 2026-11-21, two TV photos of the full-video
/// guide): (1) the bottom channel was always cut off: the rows sat a few
/// pixels off, the top one cut and the next one peeking under the last;
/// (2) the guide only went 6 hours ahead (an hour back to five ahead).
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
var _channels = _make(30);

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

/// Every channel: a programme on now, then two-hour ones for two days.
/// Channel 9's guide ended 40 minutes ago (its only programme is left of
/// the view, so focusing it scrolls the view sideways; the rest of its row
/// is the "No program data available" placeholder).
class _Epg extends EpgService {
  _Epg(super.storage);
  final Map<String, List<EpgProgram>> _rows = {};

  @override
  List<EpgProgram> getPrograms(String channelId) =>
      _rows.putIfAbsent(channelId, () {
        final now = DateTime.now();
        final base = DateTime(now.year, now.month, now.day, now.hour,
            now.minute - now.minute % 30);
        EpgProgram p(String title, int from, int to) => EpgProgram(
            channelId: channelId,
            title: '$title $channelId',
            start: base.add(Duration(minutes: from)),
            stop: base.add(Duration(minutes: to)));
        if (channelId == 'c9') {
          final end = now.subtract(const Duration(minutes: 40));
          return [
            EpgProgram(
                channelId: channelId,
                title: 'Ended c9',
                start: end.subtract(const Duration(minutes: 20)),
                stop: end),
          ];
        }
        return [
          p('On now', -60, 60),
          for (var h = 0; h < 24; h++)
            p('Show ${h + 1}', 60 + h * 120, 180 + h * 120),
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

/// A row of Larger guide: three of them show here.
const _row = 58.0;

final _picture = GlobalKey();

void main() {
  late PlaybackService playback;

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
      {int channels = 30,
      String uiSize = 'normal',
      bool rowDetails = false,
      bool fullVideo = true,
      Map<String, Object> look = const {}}) async {
    _channels = _make(channels);
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({
      AppConstants.keyShowClock: false,
      ...look,
    });
    final storage = StorageService();
    await storage.init();
    final prefs = AppPreferences(storage);
    await prefs.init();
    prefs.isTelevision = true;
    prefs.guideViewMode = 'timeline';
    prefs.setGuideLarger(true);
    prefs.guideFullVideo = fullVideo;
    prefs.guideRowDetails = rowDetails;
    prefs.uiSize = uiSize;
    final playlist = _Playlist(storage);
    playback = PlaybackService(storage, playlist)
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
        child: RepaintBoundary(
          key: _picture,
          child: MaterialApp(
              navigatorObservers: [appRouteObserver],
              home: const TvHomeScreen()),
        )));
    await tester.pumpAndSettle();
    final tabFocus = Focus.of(tester.element(find.text('TV')));
    // Filament writes it in capitals.
    await tester
        .tap(find.textContaining(RegExp(r'^news$', caseSensitive: false)));
    await tester.pumpAndSettle();
    tabFocus.requestFocus();
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 16));
    final player = playback;
    addTearDown(() async {
      await player.stop();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 20));
      player.dispose();
      viewers.dispose();
      playlist.dispose();
      prefs.dispose();
      epg.dispose();
      await tester.pump();
    });
  }

  Future<void> key(WidgetTester tester, LogicalKeyboardKey k,
      {int times = 1}) async {
    for (var i = 0; i < times; i++) {
      await tester.sendKeyEvent(k);
      await tester.pumpAndSettle();
    }
  }

  String focusedScope() {
    final primary = FocusManager.instance.primaryFocus!;
    return FocusScope.of(primary.context!).debugLabel ?? '';
  }

  String titleOf(Widget block) {
    final dynamic it = block;
    return (it.program as EpgProgram?)?.title ??
        it.placeholderLabel as String? ??
        '';
  }

  bool isBlock(Widget w) => w.runtimeType.toString() == '_ProgramBlock';

  /// The programme the remote is on: its node hangs on the programme itself
  /// on a TV box, on a Focus in it with a screen reader.
  String focusedTitle() {
    final context = FocusManager.instance.primaryFocus!.context!;
    if (isBlock(context.widget)) return titleOf(context.widget);
    var title = '';
    context.visitAncestorElements((e) {
      if (!isBlock(e.widget)) return true;
      title = titleOf(e.widget);
      return false;
    });
    return title;
  }

  /// Its channel's place in the list.
  int focusedRow() =>
      int.parse(RegExp(r' c(\d+)$').firstMatch(focusedTitle())!.group(1)!);

  /// Every programme in a light box (a TV box, no screen reader) and in the
  /// full one.
  void testBoth(String what, WidgetTesterCallback body) {
    testWidgets(what, body, semanticsEnabled: false);
    testWidgets('$what, with a screen reader', body);
  }

  /// The guide grid's vertical scroll (the one the programme blocks are in).
  ScrollPosition gridRows() {
    final block = FocusManager.instance.primaryFocus!.context!;
    return Scrollable.of(block, axis: Axis.vertical).position;
  }

  testBoth('rows stay whole when focus lands on a programme off the view',
      (tester) async {
    await pumpHome(tester);
    await key(tester, LogicalKeyboardKey.arrowRight, times: 2);
    expect(focusedScope(), 'timeline-grid');
    await key(tester, LogicalKeyboardKey.arrowDown, times: 9);
    // Down keeps the time: the placeholder after the guide's end, then
    // Left to the old programme off the view.
    expect(focusedTitle(), 'No program data available');
    // On now a tap of Left opens the groups; holding it walks back
    // (owner, 2026-12-04).
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(focusedTitle(), startsWith('Ended c9'));
    final rows = gridRows();
    expect(rows.pixels % _row, 0,
        reason: 'the view scrolled sideways to the old programme, never '
            'to a few pixels inside a row');
    expect(rows.pixels, 8 * _row,
        reason: 'the row stays the middle one of three');
    await key(tester, LogicalKeyboardKey.arrowDown);
    expect(gridRows().pixels, 9 * _row);
    expect(tester.takeException(), isNull);
  });

  group('rows glide', () {
    var now = Duration.zero;
    setUp(() {
      now = Duration.zero;
      RowGlide.debugJumps = false;
      RowGlide.clock = () => now;
    });
    tearDown(() => RowGlide.debugJumps = true);

    /// [ms] of frames, and the grid's place after each.
    Future<List<double>> frames(WidgetTester tester, int ms) async {
      final at = <double>[];
      for (var i = 0; i < ms; i += 10) {
        now += const Duration(milliseconds: 10);
        await tester.pump(const Duration(milliseconds: 10));
        at.add(gridRows().pixels);
      }
      return at;
    }

    testBoth('a step from the middle row: the channels move under it',
        (tester) async {
      await pumpHome(tester);
      await key(tester, LogicalKeyboardKey.arrowRight, times: 2);
      // Three rows show: the highlight goes to the middle one by itself.
      now += const Duration(seconds: 1);
      await key(tester, LogicalKeyboardKey.arrowDown);
      expect(gridRows().pixels, 0);
      now += const Duration(seconds: 1);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      expect(gridRows().pixels, 0);
      final at = await frames(tester, 200);
      expect(focusedTitle(), startsWith('On now c2'),
          reason: 'the highlight is there from the first frame');
      expect(at.first, inExclusiveRange(0, 40));
      expect(at.where((x) => x > 0 && x < _row).length, greaterThan(5));
      for (var i = 1; i < at.length; i++) {
        expect(at[i], greaterThanOrEqualTo(at[i - 1]));
      }
      expect(at.last, _row);
      // The names beside it move with it.
      final name = tester.getCenter(find.text('Channel 2').first).dy;
      final block = tester.getCenter(find.text('On now c2').first).dy;
      expect((name - block).abs(), lessThan(2));
      // Back up the same way, and to the first row by itself again.
      for (final (row, top) in [(1, 0.0), (0, 0.0)]) {
        now += const Duration(seconds: 1);
        await key(tester, LogicalKeyboardKey.arrowUp);
        expect(focusedTitle(), startsWith('On now c$row'));
        expect(gridRows().pixels, top);
      }
      expect(tester.takeException(), isNull);
    });

    final ring =
        find.byWidgetPredicate((w) => w.runtimeType.toString() == '_GuideRing');

    testBoth('a held key: the channels run evenly under a still ring',
        (tester) async {
      await pumpHome(tester, channels: 200);
      await key(tester, LogicalKeyboardKey.arrowRight, times: 2);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
      await frames(tester, 400);
      final at = <double>[];
      final tops = <double>{};
      for (var i = 0; i < 40; i++) {
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowDown);
        for (var f = 0; f < 5; f++) {
          at.addAll(await frames(tester, 10));
          if (i > 5) {
            expect(ring, findsNWidgets(2), reason: 'behind and over them');
            tops.add(tester.getTopLeft(ring.first).dy);
          }
        }
      }
      expect(tops.length, 1, reason: 'it stands still: $tops');
      // One a repeat, as Android sends them; the one under way counts too.
      expect(focusedRow(), inInclusiveRange(41, 42));
      // Once it runs: every frame moves, all of them the same.
      final steps = [
        for (var i = 40; i < at.length; i++) at[i] - at[i - 1],
      ];
      expect(steps.reduce((a, b) => a < b ? a : b), closeTo(_row / 5, 0.1));
      expect(steps.reduce((a, b) => a > b ? a : b), closeTo(_row / 5, 0.1));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
      await frames(tester, 200);
      expect(ring, findsNothing);
      expect(gridRows().pixels, (focusedRow() - 1) * _row,
          reason: 'whole rows at rest');
      // Landed where the ring stood.
      final block =
          tester.getCenter(find.text('On now c${focusedRow()}').first).dy;
      expect(block, closeTo(tops.single + _row / 2, 1));
      expect(tester.takeException(), isNull);
    });

    // The Homatics, 2026-12-29: busy with the pictures it sent the repeats 60
    // to 250 ms apart, and the guide stood still between them.
    testBoth('repeats that come late: it runs on as evenly', (tester) async {
      await pumpHome(tester, channels: 200);
      await key(tester, LogicalKeyboardKey.arrowRight, times: 2);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
      await frames(tester, 400);
      final at = <double>[];
      for (final wait in [60, 250, 90, 200, 140, 250, 70, 180, 250, 110]) {
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowDown);
        at.addAll(await frames(tester, wait));
      }
      final steps = [
        for (var i = 20; i < at.length; i++) at[i] - at[i - 1],
      ];
      expect(steps.reduce((a, b) => a < b ? a : b), closeTo(_row / 5, 0.1));
      expect(steps.reduce((a, b) => a > b ? a : b), closeTo(_row / 5, 0.1));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
      final let = focusedRow();
      await frames(tester, 200);
      expect(focusedRow(), let, reason: 'it stops where it was let go');
      expect(gridRows().pixels, (let - 1) * _row);
    });

    testBoth('a release nobody told about: it stops by itself', (tester) async {
      await pumpHome(tester, channels: 200);
      await key(tester, LogicalKeyboardKey.arrowRight, times: 2);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
      await frames(tester, 400);
      for (var i = 0; i < 5; i++) {
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowDown);
        await frames(tester, 50);
      }
      await frames(tester, 1000);
      final row = focusedRow();
      expect(row, lessThan(25));
      await frames(tester, 1000);
      expect(focusedRow(), row);
      expect(gridRows().pixels, (row - 1) * _row);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
      await frames(tester, 50);
      expect(ring, findsNothing);
    });

    // Laying out its title and description again for every channel passed was
    // a quarter of a held Down's time on the Homatics.
    testBoth('held: the description above changes now and then',
        (tester) async {
      await pumpHome(tester, channels: 200, fullVideo: false);
      await key(tester, LogicalKeyboardKey.arrowRight, times: 2);
      expect(focusedScope(), 'timeline-grid');
      final panel = find.byWidgetPredicate(
          (w) => w.runtimeType.toString() == '_GuideNowPanel');
      String told() => tester
          .widgetList<Text>(
              find.descendant(of: panel, matching: find.byType(Text)))
          .map((t) => t.data ?? '')
          .firstWhere((t) => t.startsWith('On now'), orElse: () => '');
      expect(told(), 'On now c0');
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
      await frames(tester, 400);
      expect(told(), 'On now c1', reason: 'a single step at once');
      final seen = <String>{};
      for (var i = 0; i < 40; i++) {
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowDown);
        await frames(tester, 50);
        seen.add(told());
      }
      expect(focusedRow(), greaterThan(35));
      expect(seen.length, inInclusiveRange(3, 8));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
      await frames(tester, 200);
      expect(told(), 'On now c${focusedRow()}', reason: 'at rest at once');
    });

    testBoth('a held key to the last channel and back to the first',
        (tester) async {
      await pumpHome(tester, channels: 24);
      await key(tester, LogicalKeyboardKey.arrowRight, times: 2);
      Future<void> hold(LogicalKeyboardKey k, int repeats) async {
        now += const Duration(seconds: 1);
        await tester.sendKeyDownEvent(k);
        await frames(tester, 400);
        for (var i = 0; i < repeats; i++) {
          await tester.sendKeyRepeatEvent(k);
          await frames(tester, 50);
        }
        await tester.sendKeyUpEvent(k);
        await frames(tester, 300);
        expect(ring, findsNothing);
      }

      await hold(LogicalKeyboardKey.arrowDown, 30);
      expect(focusedTitle(), startsWith('On now c23'));
      final rows = gridRows();
      expect(rows.pixels, rows.maxScrollExtent);
      await hold(LogicalKeyboardKey.arrowUp, 22);
      expect(focusedTitle(), startsWith('On now c0'));
      expect(gridRows().pixels, 0);
      expect(tester.takeException(), isNull);
    });

    for (final (what, look, isOn)
        in <(String, Map<String, Object>, bool Function(BuildContext))>[
      ('OLED black', {AppConstants.keyOledBlack: true}, OledBlack.of),
      (
        'Refined finish',
        {AppConstants.keyRefinedFinish: true},
        RefinedFinish.of
      ),
      ('Quiet', {AppConstants.keyFocusStyle: 'quiet'}, FocusLook.of),
      ('Eclipse', {AppConstants.keyPaletteId: 'eclipse'}, FocusLook.rimOf),
      ('Frost', {AppConstants.keyFrostTheme: true}, FrostScope.of),
      ('Vesper', {AppConstants.keyDeepBlue: true}, VesperSky.isOn),
      ('Filament', {AppConstants.keyFilament: 'black'}, Filament.isOn),
      ('Dunes', {AppConstants.keyDunes: 'night_tan'}, Dunes.isOn),
    ]) {
      testBoth('$what: the ring stands still in the guide too', (tester) async {
        await pumpHome(tester,
            look: {AppConstants.keyOledBlack: false, ...look});
        await key(tester, LogicalKeyboardKey.arrowRight, times: 2);
        expect(focusedScope(), 'timeline-grid');
        expect(isOn(FocusManager.instance.primaryFocus!.context!), isTrue);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
        await frames(tester, 400);
        final places = <Rect>{};
        for (var i = 0; i < 14; i++) {
          await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowDown);
          for (var f = 0; f < 5; f++) {
            await frames(tester, 10);
            // Channel 9's programmes are others: the ring changes width there.
            if (i > 10) {
              expect(ring, findsNWidgets(2));
              final r = tester.getRect(ring.first);
              places.add(Rect.fromLTRB(
                  r.left.roundToDouble(),
                  r.top.roundToDouble(),
                  r.right.roundToDouble(),
                  r.bottom.roundToDouble()));
            }
          }
        }
        expect(places, hasLength(1));
        await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
        await frames(tester, 200);
        expect(ring, findsNothing);
        expect(focusedRow(), inInclusiveRange(15, 16));
        expect(gridRows().pixels % _row, 0);
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('light programmes on a TV box', () {
    Finder blocks() => find.byWidgetPredicate(isBlock);
    const folders = MethodChannel('plugins.flutter.io/path_provider');
    setUp(() {
      // A channel that plays goes into History, a file.
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final files = Directory.systemTemp.createTempSync('vesper_guide_rows');
      messenger.setMockMethodCallHandler(folders, (_) async => files.path);
      addTearDown(() {
        messenger.setMockMethodCallHandler(folders, null);
        files.deleteSync(recursive: true);
      });
    });
    Future<void> away(WidgetTester tester) async {
      await playback.stop();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 20));
    }

    testWidgets('OK, a held OK, a click and a long click',
        semanticsEnabled: false, (tester) async {
      await pumpHome(tester);
      await key(tester, LogicalKeyboardKey.arrowRight, times: 2);
      expect(find.descendant(of: blocks(), matching: find.byType(Focus)),
          findsNothing);
      await key(tester, LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pump(const Duration(seconds: 1));
      expect(playback.currentChannel?.id, 'p::c1');
      expect(focusedTitle(), 'On now c1');

      Future<void> menu(Future<void> Function() open) async {
        expect(find.text('Hide this channel'), findsNothing);
        await open();
        await tester.pump(const Duration(seconds: 1));
        expect(find.text('Hide this channel'), findsOneWidget);
        Navigator.of(tester.element(find.text('Hide this channel'))).pop();
        await tester.pump(const Duration(seconds: 1));
        await tester.pump(const Duration(seconds: 1));
        expect(find.text('Hide this channel'), findsNothing);
      }

      await menu(() async {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.select);
        await tester.pump(const Duration(milliseconds: 600));
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.select);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
      });
      expect(playback.currentChannel?.id, 'p::c1', reason: 'only the menu');
      await tester.tapAt(tester.getCenter(find.text('On now c2').first));
      await tester.pump(const Duration(seconds: 1));
      expect(playback.currentChannel?.id, 'p::c2');
      expect(focusedTitle(), 'On now c2');
      await menu(() =>
          tester.longPressAt(tester.getCenter(find.text('On now c1').first)));
      expect(playback.currentChannel?.id, 'p::c2');
      expect(tester.takeException(), isNull);
      await away(tester);
    });

    for (final (what, look) in <(String, Map<String, Object>)>[
      ('Plain', {}),
      ('OLED black', {AppConstants.keyOledBlack: true}),
      ('Refined finish', {AppConstants.keyRefinedFinish: true}),
      ('Quiet', {AppConstants.keyFocusStyle: 'quiet'}),
      ('Eclipse', {AppConstants.keyPaletteId: 'eclipse'}),
      ('Frost', {AppConstants.keyFrostTheme: true}),
      ('Vesper', {AppConstants.keyDeepBlue: true}),
      ('Filament', {AppConstants.keyFilament: 'black'}),
      ('Dunes', {AppConstants.keyDunes: 'night_tan'}),
    ]) {
      testWidgets('$what: the same picture as the full ones',
          semanticsEnabled: false, (tester) async {
        Future<ByteData> picture() async {
          await pumpHome(tester,
              fullVideo: false,
              look: {AppConstants.keyOledBlack: false, ...look});
          await key(tester, LogicalKeyboardKey.arrowRight, times: 2);
          await key(tester, LogicalKeyboardKey.arrowDown);
          await tester.sendKeyEvent(LogicalKeyboardKey.select);
          await tester.pump(const Duration(seconds: 1));
          await key(tester, LogicalKeyboardKey.arrowDown);
          await tester.pump(const Duration(seconds: 1));
          final page = _picture.currentContext!.findRenderObject()!
              as RenderRepaintBoundary;
          return (await tester.runAsync(() async {
            final image = await page.toImage();
            final data = await image.toByteData();
            image.dispose();
            return data!;
          }))!;
        }

        // The line at now steps on with the clock's minute: both pictures in
        // the same one.
        final second = DateTime.now().second;
        if (second >= 45) {
          await tester.runAsync(
              () => Future<void>.delayed(Duration(seconds: 61 - second)));
        }
        // Its sand is drawn off the page once, and there from then on.
        if (what == 'Dunes') {
          await picture();
          await away(tester);
        }
        final light = await picture();
        final guideTop =
            tester.getTopLeft(find.text('Channel 0').first).dy.floor() - 10;
        expect(find.descendant(of: blocks(), matching: find.byType(Focus)),
            findsNothing);
        await away(tester);
        final reader = tester.ensureSemantics();
        final ByteData full;
        try {
          full = await picture();
          expect(find.descendant(of: blocks(), matching: find.byType(Focus)),
              findsWidgets);
          await away(tester);
        } finally {
          reader.dispose();
        }
        var other = 0;
        // The guide: the programme's progress above it goes by the clock.
        for (var i = guideTop * 1280 * 4; i < light.lengthInBytes; i += 4) {
          for (var k = 0; k < 3; k++) {
            if ((light.getUint8(i + k) - full.getUint8(i + k)).abs() > 3) {
              other++;
              break;
            }
          }
        }
        expect(other, 0, reason: 'pixels that differ');
      });
    }
  });

  testBoth('Right goes past the first six hours, Left comes back',
      (tester) async {
    await pumpHome(tester);
    await key(tester, LogicalKeyboardKey.arrowRight, times: 2);
    expect(focusedScope(), 'timeline-grid');
    expect(focusedTitle(), startsWith('On now c0'));
    // On now, then two-hour shows: Show 5 starts 9 h after the current
    // half-hour, past the old window (1 h back, 5 h ahead).
    await key(tester, LogicalKeyboardKey.arrowRight, times: 5);
    expect(focusedTitle(), startsWith('Show 5 c0'));
    await key(tester, LogicalKeyboardKey.arrowRight, times: 6);
    expect(focusedTitle(), startsWith('Show 11 c0'), reason: 'a day ahead');
    await key(tester, LogicalKeyboardKey.arrowDown);
    expect(focusedTitle(), startsWith('Show 11 c1'),
        reason: 'Down keeps the time');
    await key(tester, LogicalKeyboardKey.arrowLeft, times: 11);
    expect(focusedTitle(), startsWith('On now c1'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a short group in Compact: every row lines up with its name',
      (tester) async {
    await pumpHome(tester, channels: 3, uiSize: 'compact', rowDetails: true);
    await key(tester, LogicalKeyboardKey.arrowRight, times: 2);
    expect(focusedScope(), 'timeline-grid');
    void linedUp(String why) {
      for (var i = 0; i < 3; i++) {
        final name = tester.getCenter(find.text('Channel $i').first).dy;
        final block = tester.getCenter(find.text('On now c$i').first).dy;
        expect((name - block).abs(), lessThan(2), reason: '$why: row $i');
      }
    }

    linedUp('on entry');
    // The highlight rests: the details open under the row, then close.
    await tester.pump(const Duration(milliseconds: 1200));
    await tester.pumpAndSettle();
    await key(tester, LogicalKeyboardKey.arrowDown);
    linedUp('after the details');
    await tester.pump(const Duration(milliseconds: 1200));
    await tester.pumpAndSettle();
    // To the last channel, then twice Down: the wrap takes a second press.
    await key(tester, LogicalKeyboardKey.arrowDown, times: 3);
    linedUp('after wrapping to the first');
    expect(tester.takeException(), isNull);
  });

  testWidgets('a sideways wheel goes past the first six hours too',
      (tester) async {
    await pumpHome(tester);
    await key(tester, LogicalKeyboardKey.arrowRight, times: 2);
    final at = tester.getCenter(find.text('On now c0').first);
    final mouse = TestPointer(1, PointerDeviceKind.mouse);
    await tester.sendEventToBinding(mouse.hover(at));
    // Show 5 starts nine hours after the current half-hour.
    for (var i = 0; i < 12 && find.text('Show 5 c0').evaluate().isEmpty; i++) {
      await tester.sendEventToBinding(mouse.scroll(const Offset(1500, 0)));
      await tester.pumpAndSettle();
    }
    expect(find.text('Show 5 c0'), findsWidgets,
        reason: 'the wheel at the edge opens the hours after');
    for (var i = 0; i < 12 && find.text('On now c0').evaluate().isEmpty; i++) {
      await tester.sendEventToBinding(mouse.scroll(const Offset(-1500, 0)));
      await tester.pumpAndSettle();
    }
    expect(find.text('On now c0'), findsWidgets, reason: 'and back');
    expect(tester.takeException(), isNull);
  });
}
