// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only


import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/archive_models.dart';
import 'package:nox_iptv/models/catchup.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/screens/player_screen.dart';
import 'package:nox_iptv/screens/settings/settings_catalog.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/archive_playback_sources.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/remote_buttons.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/utils/route_observer.dart';
import 'package:nox_iptv/utils/scrub_steps.dart';
import 'package:nox_iptv/utils/seek_step.dart';
import 'package:nox_iptv/utils/skip_step.dart';
import 'package:nox_iptv/widgets/player_controls.dart';
import 'package:nox_iptv/widgets/player_overlays.dart';
import 'package:nox_iptv/widgets/seek_step_picker.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player_hdr/video_player_hdr.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import 'native_live_zap_test.dart' show ZapPlaylist, ZapStorage;

class _VideoPlatform extends VideoPlayerPlatform {
  @override
  Future<void> init() async {}
  @override
  Widget buildView(int textureId) => const SizedBox();
  @override
  Future<void> dispose(int textureId) async {}
}

/// One hour into a two-hour film (or a live channel: no length).
class _Controller extends VideoPlayerHdrController {
  _Controller({Duration duration = const Duration(hours: 2)})
      : super.networkUrl(Uri.parse('https://example.com/movie')) {
    value = VideoPlayerHdrValue(
        duration: duration,
        position: duration == Duration.zero
            ? Duration.zero
            : const Duration(hours: 1),
        isInitialized: true,
        isPlaying: true,
        size: const Size(1920, 1080));
  }
  final seeks = <Duration>[];
  @override
  int get textureId => 55;
  @override
  Future<void> seekTo(Duration position) async {
    seeks.add(position);
    value = value.copyWith(position: position);
  }

  @override
  Future<void> play() async {}
  @override
  Future<void> pause() async {}
  @override
  bool isVideoTrackSupportAvailable() => false;
  @override
  bool isAudioTrackSupportAvailable() => false;
}

class _Playback extends PlaybackService {
  _Playback(super.storage, super.playlist);
  final catchups = <Duration>[];
  @override
  Future<void> playCatchup(Channel live, DateTime at,
          {bool retry = false, bool toProgrammeEnd = true}) async =>
      catchups.add(DateTime.now().difference(at));
}

const _left = LogicalKeyboardKey.arrowLeft;
const _right = LogicalKeyboardKey.arrowRight;
const _hour = Duration(hours: 1);
const _source = ArchiveSource(
    manifestUrl: 'https://example.com/manifest.json', name: 'Provider');
const _stream = ArchiveStreamOption(
    source: _source,
    stream: ArchiveStream(
        url: 'https://example.com/movie', name: '4K', title: '2160p'));

void main() {
  void plain() {
    SkipStep.seconds = SkipStep.defaultSeconds;
    SeekStep.pictureChoice = null;
    SeekStep.barChoice = null;
  }

  setUp(plain);
  tearDown(plain);

  Duration sec(int s) => Duration(seconds: s);

  Future<void> wait(WidgetTester t, int ms) async {
    for (var i = 0; i < ms ~/ 50; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> open(
    WidgetTester tester,
    Future<void> Function(_Controller c, _Playback playback, ZapStorage storage)
        check, {
    bool hub = false,
    bool live = false,
    bool noLength = false,
    bool tv = true,
  }) async {
    final previous = VideoPlayerPlatform.instance;
    VideoPlayerPlatform.instance = _VideoPlatform();
    addTearDown(() => VideoPlayerPlatform.instance = previous);
    tester.view.physicalSize = const Size(960, 540);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final storage = ZapStorage();
    await storage.init();
    final buttons = RemoteButtons.instance..attach(storage);
    await buttons.reset();
    final prefs = AppPreferences(storage);
    await prefs.init();
    prefs.isTelevision = tv;
    final playlist = ZapPlaylist(storage);
    final channel = Channel(
        id: live ? 'p::news' : 'p::xt_vod_1',
        rawId: live ? 'news' : 'xt_vod_1',
        playlistId: 'p',
        name: 'Movie',
        group: 'G',
        url: 'https://example.com/movie',
        catchupDays: live ? 3 : 0,
        catchupKind: live ? CatchupKind.xc : null);
    final playback = _Playback(storage, playlist);
    final controller = _Controller(
        duration: live || noLength ? Duration.zero : const Duration(hours: 2));
    playback
      ..controller = controller
      ..currentChannel = channel;
    final epg = EpgService(storage);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
            'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
            (_) async => const StandardMessageCodec().encodeMessage([null]));
    // Real time passes in the hold tests: the subtitle stream answers then.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('vespertv/subtitles/cues'), (_) async => null);
    await tester.pumpWidget(MultiProvider(
        providers: [
          Provider<StorageService>.value(value: storage),
          ChangeNotifierProvider<AppPreferences>.value(value: prefs),
          ChangeNotifierProvider<PlaylistManager>.value(value: playlist),
          ChangeNotifierProvider<PlaybackService>.value(value: playback),
          ChangeNotifierProvider<EpgService>.value(value: epg),
        ],
        child: MaterialApp(
            navigatorObservers: [appRouteObserver],
            home: PlayerScreen(
                channel: channel,
                sources: hub
                    ? ArchivePlaybackSources(
                        load: (_) async => [_stream],
                        current: (_) => _stream,
                        select: (_, o) async => channel,
                        remember: (_, __) async {})
                    : null))));
    await tester.pump(const Duration(milliseconds: 400));
    await check(controller, playback, storage);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    playback.dispose();
    playlist.dispose();
    epg.dispose();
    prefs.dispose();
    await tester.pump();
  }

  final drawer = find.byKey(const ValueKey('media-hub-source-drawer'));

  test('each step follows Skip buttons until it is picked', () {
    expect((SeekStep.picture, SeekStep.bar), (10, 10));
    SkipStep.seconds = 15;
    expect((SeekStep.picture, SeekStep.bar), (15, 15));
    SeekStep.barChoice = 300;
    SeekStep.pictureChoice = 5;
    expect((SeekStep.picture, SeekStep.bar), (5, 300));
    SeekStep.pictureChoice = 0;
    expect(SeekStep.onPicture, isFalse);
    // A value from another version: as never picked.
    SeekStep.pictureChoice = 7;
    SeekStep.barChoice = 7;
    expect((SeekStep.picture, SeekStep.bar), (15, 15));
    // Every Skip buttons step is one of Left / Right's choices (the Seek
    // window opens on it).
    expect(SeekStep.pictureChoices, containsAll(SkipStep.choices));
  });

  test('a held key never moves less than its own step, long ones slower', () {
    var now = DateTime(2027);
    final steps = ScrubSteps(clock: () => now);
    Duration? at(int ms, {bool repeat = true}) {
      now = DateTime(2027).add(Duration(milliseconds: ms));
      return steps.next(repeat: repeat, tap: const Duration(minutes: 5));
    }

    expect(at(0, repeat: false), const Duration(minutes: 5));
    expect(at(250), isNull);
    expect(at(450), const Duration(minutes: 5));
  });

  testWidgets('a movie: Left / Right seek with nothing on screen',
      (tester) async {
    await open(tester, (c, playback, storage) async {
      await tester.sendKeyEvent(_right);
      await tester.pump();
      expect(tester.widget<SkipCue>(find.byType(SkipCue)).target,
          _hour + sec(10));
      // Presses add up to one seek.
      await tester.sendKeyEvent(_right);
      await tester.sendKeyEvent(_right);
      expect(c.seeks, isEmpty);
      await wait(tester, 750);
      expect(c.seeks, [_hour + sec(30)]);
      expect(find.byType(SkipCue), findsNothing);

      SeekStep.pictureChoice = 60;
      await tester.sendKeyEvent(_left);
      await wait(tester, 750);
      expect(c.seeks.last, _hour + sec(30) - sec(60));

      // Held: it goes on.
      await tester.sendKeyDownEvent(_left);
      final from = c.value.position;
      await tester
          .runAsync(() => Future.delayed(const Duration(milliseconds: 230)));
      await tester.sendKeyRepeatEvent(_left);
      await tester.sendKeyUpEvent(_left);
      await wait(tester, 750);
      expect(c.seeks.last, from - sec(120));
      // The player bar stays away the whole time.
      expect(FocusManager.instance.primaryFocus?.debugLabel,
          isNot('scrub-bar'));
    });
  });

  testWidgets('the rest of a press from another page seeks nothing',
      (tester) async {
    await open(tester, (c, playback, storage) async {
      await simulateKeyDownEvent(_right);
      await wait(tester, 750);
      c.seeks.clear();
      await tester.sendKeyUpEvent(_right);
      await tester.sendKeyEvent(_left);
      await wait(tester, 750);
      expect(c.seeks, hasLength(1));
    });
  });

  testWidgets('a Media Hub title: a press seeks, held = its sources',
      (tester) async {
    await open(tester, hub: true, (c, playback, storage) async {
      await tester.sendKeyEvent(_right);
      await wait(tester, 750);
      expect(c.seeks, [_hour + sec(10)]);
      expect(drawer, findsNothing);

      await tester.sendKeyDownEvent(_right);
      await wait(tester, 300);
      await tester.sendKeyRepeatEvent(_right);
      await wait(tester, 400);
      await tester.sendKeyRepeatEvent(_right);
      await tester.sendKeyUpEvent(_right);
      await tester.pumpAndSettle();
      expect(drawer, findsOneWidget);
      await wait(tester, 750);
      expect(c.seeks, hasLength(1), reason: 'the hold itself seeks nothing');
      await tester.sendKeyEvent(_left);
      await tester.pumpAndSettle();
      expect(drawer, findsNothing);
      await wait(tester, 800);
      expect(c.seeks, hasLength(1), reason: 'Left closed the drawer only');

      await tester.sendKeyEvent(_left);
      await wait(tester, 750);
      expect(c.seeks.last, _hour);
    });
  });

  testWidgets('off: Right = the sources at once, Left nothing', (tester) async {
    SeekStep.pictureChoice = 0;
    await open(tester, hub: true, (c, playback, storage) async {
      // The player read the viewer's own choice (none): set again.
      SeekStep.pictureChoice = 0;
      await tester.sendKeyEvent(_left);
      await wait(tester, 750);
      expect(c.seeks, isEmpty);
      await tester.sendKeyEvent(_right);
      await tester.pumpAndSettle();
      expect(drawer, findsOneWidget);
      expect(c.seeks, isEmpty);
    });
  });

  testWidgets('a title still loading: Right = the sources at once',
      (tester) async {
    await open(tester, hub: true, noLength: true, (c, playback, _) async {
      await tester.sendKeyEvent(_right);
      await tester.pumpAndSettle();
      expect(drawer, findsOneWidget);
      expect(c.seeks, isEmpty);
    });
  });

  testWidgets('a live channel keeps its arrows, or Rewind when set',
      (tester) async {
    await open(tester, live: true, (c, playback, storage) async {
      final buttons = RemoteButtons.instance;
      expect(buttons.arrowAction(PlayerArrow.left), 'panel');
      await buttons.setArrow(PlayerArrow.left, 'rewind');
      await tester.sendKeyEvent(_left);
      await tester.pump();
      expect(tester.widget<SkipCue>(find.byType(SkipCue)).live, isTrue);
      await wait(tester, 750);
      expect(playback.catchups.single.inMinutes, 2);

      // Held (Right's hold is the Sources until picked): it goes on.
      await buttons.setArrowHold(PlayerArrow.right, 'rewind');
      await tester.sendKeyDownEvent(_right);
      await wait(tester, 600);
      await tester
          .runAsync(() => Future.delayed(const Duration(milliseconds: 230)));
      await tester.sendKeyRepeatEvent(_right);
      await tester.sendKeyUpEvent(_right);
      await wait(tester, 750);
      expect(playback.catchups.last.inMinutes, 3);
    });
  });

  testWidgets('options row: the Seek tile on a movie, not on live',
      (tester) async {
    for (final live in [false, true]) {
      await open(tester, live: live, (c, playback, storage) async {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        if (live) return;
        await tester.pump(const Duration(milliseconds: 300));
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('Seek'), findsOneWidget);
        expect(find.text('Skip'), findsOneWidget);
      });
    }
  });

  testWidgets('the seek bar moves by its own step and stops before the end',
      (tester) async {
    final seeks = <Duration>[];
    var at = _hour;
    SeekStep.barChoice = 600;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: StatefulBuilder(
                builder: (context, set) => ScrubBar(
                    onSeek: (to) {
                      seeks.add(to);
                      set(() => at = to);
                    },
                    position: at,
                    duration: const Duration(hours: 2))))));
    tester
        .widgetList<Focus>(find.byType(Focus))
        .firstWhere((f) => f.focusNode?.debugLabel == 'scrub-bar')
        .focusNode!
        .requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(_right);
    await tester.pump();
    expect(find.text('1:10:00  (+10:00)'), findsOneWidget);
    await wait(tester, 750);
    expect(seeks, [const Duration(hours: 1, minutes: 10)]);
    // Five more: 2:00:00 is the end, the bar stops 10 s before it...
    for (var i = 0; i < 5; i++) {
      await tester.sendKeyEvent(_right);
    }
    await wait(tester, 750);
    expect(seeks.last, const Duration(hours: 1, minutes: 59, seconds: 50));
    // ...and one more press goes there.
    await tester.sendKeyEvent(_right);
    await wait(tester, 750);
    expect(seeks.last, const Duration(hours: 2));
    await tester.sendKeyEvent(_left);
    await wait(tester, 750);
    expect(seeks.last, const Duration(hours: 1, minutes: 50));
  });

  testWidgets('the Seek window: two columns, one window, saved at once',
      (tester) async {
    tester.view.physicalSize = const Size(960, 540);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService();
    await storage.init();
    await tester.pumpWidget(Provider<StorageService>.value(
        value: storage,
        child: MaterialApp(
            home: Builder(
                builder: (context) => Scaffold(
                    body: TextButton(
                        onPressed: () => showSeekStepPicker(context),
                        child: const Text('open')))))));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    // Nothing to scroll.
    final scroll = tester.state<ScrollableState>(find.byType(Scrollable).last);
    expect(scroll.position.maxScrollExtent, 0);

    Future<void> press(LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pump(const Duration(milliseconds: 200));
    }

    bool ticked(String key) => find
        .descendant(
            of: find.byKey(ValueKey(key)), matching: find.byIcon(Icons.check))
        .evaluate()
        .isNotEmpty;
    expect(ticked('seek-0-10'), isTrue);
    expect(ticked('seek-1-10'), isTrue);

    // Opens on 10 s of Left / Right; down = 15 s, right = the seek bar's
    // line beside it (2 min), down = 5 min.
    await press(LogicalKeyboardKey.arrowDown);
    await press(LogicalKeyboardKey.enter);
    expect(storage.getSeekPictureSeconds(), 15);
    await press(_right);
    await press(LogicalKeyboardKey.arrowDown);
    await press(LogicalKeyboardKey.enter);
    expect(storage.getSeekBarSeconds(), 300);
    expect((SeekStep.picture, SeekStep.bar), (15, 300));
    expect(ticked('seek-0-15') && ticked('seek-1-300'), isTrue);
    expect(ticked('seek-0-10') || ticked('seek-1-10'), isFalse);
    // The edges hold.
    await press(_right);
    for (var i = 0; i < 4; i++) {
      await press(LogicalKeyboardKey.arrowDown);
    }
    await press(LogicalKeyboardKey.enter);
    expect(storage.getSeekBarSeconds(), 600);
    // Skip buttons are another setting.
    expect(storage.getSkipSeconds(), 10);
  });

  testWidgets('Settings > Playback: the two rows are for TVs', (tester) async {
    for (final tv in [true, false]) {
      SharedPreferences.setMockInitialValues({});
      final storage = StorageService();
      await storage.init();
      final prefs = AppPreferences(storage);
      await prefs.init();
      prefs.isTelevision = tv;
      late List<SettingsItem> items;
      await tester.pumpWidget(MultiProvider(
          key: ValueKey(tv),
          providers: [
            Provider<StorageService>.value(value: storage),
            ChangeNotifierProvider<AppPreferences>.value(value: prefs),
          ],
          child: MaterialApp(home: Builder(builder: (context) {
            items = [
              for (final c in SettingsCatalog(context, refresh: () {}).build())
                for (final s in c.sections) ...s.items,
            ];
            return const SizedBox();
          }))));
      final rows = {
        for (final item in items.whereType<SettingsChoice>()) item.id: item
      };
      expect(rows.containsKey('seek_picture'), tv);
      expect(rows.containsKey('seek_bar'), tv);
      if (tv) {
        expect(rows['seek_picture']!.selected, '10');
        rows['seek_picture']!.onPick('0');
        rows['seek_bar']!.onPick('300');
        await tester.pump();
        expect(storage.getSeekPictureSeconds(), 0);
        expect(storage.getSeekBarSeconds(), 300);
        expect((SeekStep.picture, SeekStep.bar), (0, 300));
      }
      await tester.pumpWidget(const SizedBox());
      prefs.dispose();
    }
  });
}
