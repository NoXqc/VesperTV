// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/l10n/l10n.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/epg_program.dart';
import 'package:nox_iptv/models/m3u_group.dart';
import 'package:nox_iptv/screens/tv_home_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/catchup_session.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/guide_key.dart';
import 'package:nox_iptv/services/perf_diagnostics.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/programme_reminders.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/viewer_profile_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:nox_iptv/utils/redraw_check.dart';
import 'package:nox_iptv/utils/route_observer.dart';
import 'package:nox_iptv/widgets/live_resume_hint.dart';
import 'package:nox_iptv/widgets/player_controls.dart';
import 'package:nox_iptv/widgets/game_poster.dart';
import 'package:nox_iptv/widgets/programme_reminder_overlay.dart';
import 'package:nox_iptv/widgets/tv_top_pill.dart';
import 'package:nox_iptv/widgets/video_tap_layer.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import 'catchup_back_to_now_test.dart' show CuPlaylist, CuStorage, FakePlayer;

/// The TV home keeps its last picture when the player, the guide or a page
/// over it told it something it doesn't draw (dev-notes/tv-home-redraws.md):
/// it drew itself whole 5 times while a channel started, once for a dialog
/// opening and once for it closing. Each test here says one thing the screen
/// shows still follows, and fails when that is left out of the rule
/// (`_TvHomeScreenState._keepsPicture`).

Channel _ch(String id, String name, String group) => Channel(
    id: 'p::$id',
    rawId: id,
    playlistId: 'p',
    name: name,
    group: group,
    url: 'http://host:80/live/u/pw/$id.ts');

final _a = _ch('a', 'Alpha One', 'Sports');
final _b = _ch('b', 'Bravo Two', 'Sports');
final _c = _ch('c', 'Charlie Three', 'Sports');
final _n = _ch('n', 'November News', 'News');

class _Playlist extends CuPlaylist {
  _Playlist(super.storage);

  final sports = [_a, _b, _c];
  final news = [_n];

  @override
  List<Channel> get channels => [...sports, ...news];

  @override
  List<M3uGroup> get tvGroups => [
        M3uGroup(title: 'Sports', playlistId: 'p', channels: sports),
        M3uGroup(title: 'News', playlistId: 'p', channels: news),
      ];

  @override
  List<Channel> visibleChannels(
          {String? playlistId, String? groupTitle, required String category}) =>
      switch (groupTitle) {
        'Sports' => sports,
        'News' => news,
        _ => channels,
      };

  @override
  List<Channel> catchupLiveChannels() => const [];
}

/// One programme on now per channel, named by [title].
class _Epg extends EpgService {
  _Epg(super.storage);

  String title = 'First show';
  final _now = DateTime.now();
  final _made = <(String, String), List<EpgProgram>>{};

  @override
  List<EpgProgram> getPrograms(String channelId) =>
      _made[(channelId, title)] ??= [
        EpgProgram(
            channelId: channelId,
            title: '$title $channelId',
            start: _now.subtract(const Duration(minutes: 20)),
            stop: _now.add(const Duration(hours: 1))),
      ];

  /// What is on now, when the clock passed the end of [title].
  String? onNow;

  @override
  EpgProgram? getCurrentProgram(String channelId) {
    final listed = getPrograms(channelId).first;
    return onNow == null
        ? listed
        : EpgProgram(
            channelId: channelId,
            title: '$onNow $channelId',
            start: listed.start,
            stop: listed.stop);
  }

  @override
  EpgProgram? getNextProgram(String channelId) => null;

  /// A guide update came in.
  void update(String to) {
    title = to;
    notifyListeners();
  }
}

/// The preview's picture: a box, no real player.
class _Platform extends VideoPlayerPlatform {
  @override
  Future<void> init() async {}
  @override
  Widget buildView(int id) => const SizedBox();
  @override
  Future<void> dispose(int id) async {}
}

typedef _Home = ({
  PlaybackService playback,
  _Playlist playlist,
  _Epg epg,
  AppPreferences prefs,
  NavigatorState navigator,
});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ValueNotifier<ThemeData> theme;
  late ValueNotifier<int> given;
  Future<void> Function()? close;

  /// Each home is closed inside its test: its timers are done by the end.
  void testHome(String name, Future<void> Function(WidgetTester) body) =>
      testWidgets(name, (tester) async {
        await body(tester);
        expect(tester.takeException(), isNull);
        await close?.call();
      });

  setUp(() {
    final platform = VideoPlayerPlatform.instance;
    VideoPlayerPlatform.instance = _Platform();
    addTearDown(() => VideoPlayerPlatform.instance = platform);
    clock = Duration.zero;
    final check = RedrawCheck.on;
    addTearDown(() => RedrawCheck.on = check);
    addTearDown(() => L10n.code = 'en');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMessageHandler(
        'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
        (_) async => const StandardMessageCodec().encodeMessage([null]));
    messenger.setMockMethodCallHandler(
        const MethodChannel('vespertv/stats'), (_) async => null);
  });

  Future<_Home> pumpHome(WidgetTester tester,
      {String view = 'timeline',
      bool fullVideo = false,
      bool pill = false,
      bool always = false,
      String tab = 'TV',
      Map<String, Object> saved = const {},
      bool launchCover = false,
      Widget Function(Widget)? above}) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // A second home in one test: never the first one's State.
    await close?.call();
    SharedPreferences.setMockInitialValues(
        {AppConstants.keyShowClock: false, ...saved});
    final storage = CuStorage();
    await storage.init();
    final prefs = AppPreferences(storage);
    await prefs.init();
    prefs.isTelevision = true;
    prefs.guideViewMode = view;
    prefs.guideFullVideo = fullVideo;
    if (pill) prefs.setMainTabs('pill');
    if (always) prefs.setRedrawHomeAlways(true);
    final playlist = _Playlist(storage);
    final playback = PlaybackService(storage, playlist)
      ..createController = (url, {closedCaptionFile, httpHeaders = const {}}) =>
          FakePlayer(url, []);
    final epg = _Epg(storage);
    final viewers = ViewerProfileService(storage, playlist, playback);
    final archive = ArchiveService(storage);
    theme = ValueNotifier(ThemeData());
    given = ValueNotifier(0);
    final home = ValueListenableBuilder(
        valueListenable: given,
        builder: (_, __, ___) =>
            TvHomeScreen(initialTab: tab, startupSportsCovered: launchCover));
    await tester.pumpWidget(MultiProvider(
        providers: [
          Provider<StorageService>.value(value: storage),
          ChangeNotifierProvider<AppPreferences>.value(value: prefs),
          ChangeNotifierProvider<PlaylistManager>.value(value: playlist),
          ChangeNotifierProvider<PlaybackService>.value(value: playback),
          ChangeNotifierProvider<EpgService>.value(value: epg),
          ChangeNotifierProvider<ViewerProfileService>.value(value: viewers),
          ChangeNotifierProvider<ArchiveService>.value(value: archive),
        ],
        child: ValueListenableBuilder(
            valueListenable: theme,
            builder: (_, value, __) => MaterialApp(
                theme: value,
                themeAnimationDuration: Duration.zero,
                navigatorObservers: [appRouteObserver],
                builder: above == null ? null : (_, child) => above(child!),
                onGenerateRoute: (_) =>
                    MaterialPageRoute<void>(builder: (_) => home),
                onGenerateInitialRoutes: (_) => [
                      MaterialPageRoute<void>(builder: (_) => home),
                      if (launchCover)
                        RawDialogRoute<void>(
                            pageBuilder: (_, __, ___) => const Text('Launch')),
                    ]))));
    await tester.pumpAndSettle();
    if (tab == 'TV' && !launchCover) {
      await tester.tap(find.text('Sports').first);
      await tester.pumpAndSettle();
    }
    await tester.pump(const Duration(seconds: 20));
    await tester.pumpAndSettle();
    close = () async {
      close = null;
      await playback.stop();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 20));
      playback.dispose();
      viewers.dispose();
      playlist.dispose();
      prefs.dispose();
      epg.dispose();
      archive.dispose();
      await tester.pump();
    };
    return (
      playback: playback,
      playlist: playlist,
      epg: epg,
      prefs: prefs,
      navigator: tester.state<NavigatorState>(find.byType(Navigator).first),
    );
  }

  /// Whole-screen drawings during [run], and how often the picture was kept.
  Future<({int drawn, int kept})> count(
      WidgetTester tester, Future<void> Function() run) async {
    final drawn = PerfDiagnostics.homeBuilds, kept = PerfDiagnostics.homeKept;
    await run();
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    return (
      drawn: PerfDiagnostics.homeBuilds - drawn,
      kept: PerfDiagnostics.homeKept - kept
    );
  }

  Future<void> play(WidgetTester tester, _Home home, Channel channel) async {
    unawaited(home.playback.play(channel));
    // As on a box: the frames in between see each step.
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pumpAndSettle();
    expect(home.playback.currentChannel?.id, channel.id);
  }

  /// OK on the channel the remote is on: it plays in the preview.
  Future<void> ok(WidgetTester tester, _Home home, Channel channel) async {
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pumpAndSettle();
    expect(home.playback.currentChannel?.id, channel.id);
  }

  /// The remote is on [text]: the focused widget holds it.
  bool on(String text) {
    final at = FocusManager.instance.primaryFocus?.context;
    return at != null &&
        find
            .descendant(
                of: find.byElementPredicate((e) => identical(e, at)),
                matching: find.textContaining(text))
            .evaluate()
            .isNotEmpty;
  }

  /// The remote from the tabs / groups onto the first channel.
  Future<void> enterGuide(WidgetTester tester, String view) async {
    final first = view == 'timeline' ? 'First show a' : _a.name;
    for (var i = 0; i < 3 && !on(first); i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
    }
    expect(on(first), isTrue, reason: 'the remote is on the first channel');
  }

  Future<void> dialog(WidgetTester tester, _Home home,
      {Future<void> Function()? inside}) async {
    unawaited(showDialog<void>(
        context: home.navigator.context,
        builder: (_) => const AlertDialog(content: Text('Hello'))));
    await tester.pumpAndSettle();
    expect(find.text('Hello'), findsOneWidget);
    await inside?.call();
    home.navigator.pop();
    await tester.pumpAndSettle();
    expect(find.text('Hello'), findsNothing);
  }

  Future<void> page(WidgetTester tester, _Home home,
      {Future<void> Function()? inside}) async {
    unawaited(home.navigator.push(MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('A page')))));
    await tester.pumpAndSettle();
    await inside?.call();
    home.navigator.pop();
    await tester.pumpAndSettle();
  }

  group('how often the whole screen is drawn', () {
    for (final view in ['timeline', 'live']) {
      testHome('$view: channel start, zap, dialog, Back, guide update',
          (tester) async {
        // The check draws again after each kept picture: off to count.
        RedrawCheck.on = false;
        // [always]: the way back (Advanced > Device fixes), as it was.
        Future<List<({int drawn, int kept})>> run(bool always) async {
          final home = await pumpHome(tester, view: view, always: always);
          await enterGuide(tester, view);
          return [
            await count(tester, () => ok(tester, home, _a)),
            await count(tester, () async {
              await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
              await ok(tester, home, _b);
            }),
            await count(tester, () => dialog(tester, home)),
            await count(tester, () => page(tester, home)),
            await count(tester, () async => home.epg.update('Second show')),
            await count(tester, () async {
              await home.playback.stop();
            }),
          ];
        }

        final now = await run(false);
        final before = await run(true);
        debugPrint('Redraws $view (start, zap, dialog, page + Back, guide, '
            'stop): before ${before.map((e) => e.drawn).toList()} '
            'now ${now.map((e) => e.drawn).toList()} '
            'kept ${now.map((e) => e.kept).toList()}');
        for (final e in before) {
          expect(e.kept, 0, reason: 'the switch draws for everything');
        }
        expect(now[0].drawn, lessThan(before[0].drawn));
        expect(now[1].drawn, lessThan(before[1].drawn));
        expect((now[2].drawn, before[2].drawn), (0, 2), reason: 'a dialog');
        expect(now[3].drawn, 1, reason: 'shown again after a page');
        expect((now[4].drawn, before[4].drawn), (0, 1), reason: 'the guide');
      });
    }

    testHome('the way back works at once, both ways', (tester) async {
      RedrawCheck.on = false;
      final home = await pumpHome(tester);
      Future<int> aGuideUpdate() async =>
          (await count(tester, () async => home.epg.update('Next'))).drawn;
      expect(await aGuideUpdate(), 0);
      home.prefs.setRedrawHomeAlways(true);
      await tester.pumpAndSettle();
      expect(await aGuideUpdate(), 1);
      home.prefs.setRedrawHomeAlways(false);
      await tester.pumpAndSettle();
      expect(await aGuideUpdate(), 0);
      expect(home.prefs.storage.getRedrawHomeAlways(), isFalse);
    });

    testHome('anything it cannot explain is drawn', (tester) async {
      RedrawCheck.on = false;
      final home = await pumpHome(tester);
      final element = tester.element(find.byType(TvHomeScreen));
      // Marked dirty by nobody it knows (a hot reload).
      expect(
          (await count(tester, () async => element.markNeedsBuild())).drawn, 1);
      // Given again from above, with a player notify.
      expect(
          (await count(tester, () async {
            given.value++;
            home.playback.notifyListeners();
          }))
              .drawn,
          1);
      // Told by the page itself, not that something is over it.
      final entry = LocalHistoryEntry();
      expect(
          (await count(tester, () async {
            ModalRoute.of(element)!.addLocalHistoryEntry(entry);
          }))
              .drawn,
          1);
      entry.remove();
      await tester.pumpAndSettle();
      expect(home.playback.currentChannel, isNull);
    });

    testHome('Movies: as before for the player and a page closing',
        (tester) async {
      RedrawCheck.on = false;
      final home = await pumpHome(tester, tab: 'Movies');
      // Watched marks and progress move with the player.
      expect(
          (await count(tester, () async => home.playback.notifyListeners()))
              .drawn,
          1);
      final opened = await count(tester, () async {
        unawaited(showDialog<void>(
            context: home.navigator.context,
            builder: (_) => const AlertDialog(content: Text('Hello'))));
      });
      expect(opened.drawn, 0, reason: 'a menu opening changes nothing');
      expect(
          (await count(tester, () async => home.epg.update('Next'))).drawn, 0);
      expect((await count(tester, () async => home.navigator.pop())).drawn, 1,
          reason: 'a title may be marked watched');
    });

    testHome('Home on a phone: as before', (tester) async {
      RedrawCheck.on = false;
      final home = await pumpHome(tester, tab: 'Home');
      expect(
          (await count(tester, () async => home.epg.update('Next'))).drawn, 1);
    });

    // Something else the screen depends on, changed together with a player
    // notify, would go unseen: it has to go into `_drawnFrom` first.
    testHome('it depends on nothing the rule does not know', (tester) async {
      for (final (tab, view, full, pill) in [
        ('TV', 'timeline', false, false),
        ('TV', 'timeline', true, true),
        ('TV', 'live', false, true),
        ('Movies', 'live', false, false),
        ('TV Shows', 'live', false, true),
      ]) {
        final home = await pumpHome(tester,
            view: view, fullVideo: full, pill: pill, tab: tab);
        if (tab == 'TV') await play(tester, home, _a);
        final told = DiagnosticPropertiesBuilder();
        tester.element(find.byType(TvHomeScreen)).debugFillProperties(told);
        final on = told.properties
            .firstWhere((p) => p.name == 'dependencies')
            .value as Set<InheritedElement>;
        expect(
            {for (final e in on) '${e.widget.runtimeType}'}.difference({
              '_InheritedProviderScope<AppPreferences?>',
              '_InheritedProviderScope<PlaybackService?>',
              '_InheritedProviderScope<EpgService?>',
              'MediaQuery',
              '_ModalScopeStatus',
              // Hidden behind an opaque page and shown again.
              '_EffectiveTickerMode',
              // All three through Theme.of.
              '_InheritedTheme',
              'InheritedCupertinoTheme',
              '_LocalizationsScope',
            }),
            isEmpty,
            reason: '$tab $view');
      }
    });
  });

  // With the check on: a kept picture that should have been drawn also fails
  // there, whatever the expectation looks at.
  group('what the screen shows still follows', () {
    /// In the now card beside the preview (none over the full video: its
    /// guide has the description under the programme).
    Finder card(String text) => find.descendant(
        of: find.byWidgetPredicate((w) =>
            '${w.runtimeType}' == '_GuideNowPanel' ||
            '${w.runtimeType}' == '_ProgramDetails'),
        matching: find.text(text));

    /// No group picked: the one on screen is the playing channel's.
    Future<void> followGroup(WidgetTester tester) async {
      GuideKey.showPlayingGroupOnHome();
      await tester.pumpAndSettle();
    }

    for (final (view, full) in [
      ('timeline', false),
      ('timeline', true),
      ('live', false)
    ]) {
      testHome('the channel that plays: preview, card, tag ($view $full)',
          (tester) async {
        final home = await pumpHome(tester, view: view, fullVideo: full);
        // The remote on the groups: the card says what plays.
        if (view == 'live') {
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
        }
        await play(tester, home, _a);
        Key? pane() =>
            tester.widget<VideoPlayerPane>(find.byType(VideoPlayerPane)).key;
        expect(pane(), ValueKey(_a.id));
        final cards = full ? findsNothing : findsOneWidget;
        expect(card('First show a'), cards);
        await play(tester, home, _b);
        expect(pane(), ValueKey(_b.id));
        expect(card('First show b'), cards);
        if (view == 'timeline') {
          expect(find.text(tr('Now playing').toUpperCase()), findsOneWidget);
        }
        await home.playback.stop();
        await tester.pumpAndSettle();
        expect(find.byType(VideoPlayerPane), findsNothing);
        expect(find.text(tr('Now playing').toUpperCase()), findsNothing);
      });
    }

    testHome('a catch-up programme after another, on the same channel',
        (tester) async {
      final home = await pumpHome(tester);
      Channel past(String id) => Channel(
          id: 'p::cu_$id',
          rawId: 'cu_$id',
          playlistId: 'p',
          name: _a.name,
          group: 'Sports',
          url: 'http://host:80/timeshift/$id.ts');
      Future<void> catchup(Channel live, Channel channel) async {
        final player = FakePlayer(channel.url, []);
        await player.initialize();
        home.playback
          ..catchup = CatchupSession(
              live: live,
              requestStart: DateTime.now().subtract(const Duration(hours: 3)),
              channel: channel)
          ..currentChannel = channel
          ..controller = player
          ..notifyListeners();
        await tester.pumpAndSettle();
      }

      final one = past('1'), two = past('2');
      await catchup(_a, one);
      Key? pane() =>
          tester.widget<VideoPlayerPane>(find.byType(VideoPlayerPane)).key;
      expect(pane(), ValueKey(one.id));
      await catchup(_a, two);
      expect(pane(), ValueKey(two.id));
      // The live channel behind it says which group is on screen.
      await followGroup(tester);
      expect(find.text(_a.name), findsWidgets);
      expect(find.text(_n.name), findsNothing);
      await catchup(_n, two);
      expect(find.text(_n.name), findsWidgets);
    });

    testHome('the launch channel waiting to resume', (tester) async {
      final home = await pumpHome(tester, fullVideo: true);
      await followGroup(tester);
      home.playback.setPendingResumeChannel(_a);
      await tester.pumpAndSettle();
      expect(find.text(_a.name), findsWidgets);
      expect(find.text(_n.name), findsNothing);
      home.playback.setPendingResumeChannel(_n);
      await tester.pumpAndSettle();
      expect(find.text(_n.name), findsWidgets);
      expect(find.text(_a.name), findsNothing);
    });

    testHome('an error in the preview: its buttons get the taps',
        (tester) async {
      final home = await pumpHome(tester, view: 'live');
      await play(tester, home, _a);
      VoidCallback? onTap() =>
          tester.widget<VideoTapLayer>(find.byType(VideoTapLayer)).onTap;
      expect(onTap(), isNotNull);
      home.playback
        ..error = 'HTTP 404'
        ..notifyListeners();
      await tester.pumpAndSettle();
      expect(onTap(), isNull);
    });

    testHome('a setting, the size, the theme, changed as a channel starts',
        (tester) async {
      final home = await pumpHome(tester,
          saved: {AppConstants.keyColumnLines: 'accent'});
      // Each together with a player notify, which alone draws nothing.
      expect(find.byType(TvTopPill), findsNothing);
      home.prefs.setMainTabs('pill');
      home.playback.notifyListeners();
      await tester.pumpAndSettle();
      expect(find.byType(TvTopPill), findsOneWidget);
      expect(tester.takeException(), isNull);

      theme.value =
          ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: Colors.pink));
      home.playback.notifyListeners();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'the column lines');

      tester.view.physicalSize = const Size(420, 900);
      home.playback.notifyListeners();
      await tester.pumpAndSettle();
      expect(find.byType(TvTopPill), findsNothing, reason: 'a phone upright');
    });

    testHome('its own steps while the player talks: columns, Back',
        (tester) async {
      final home = await pumpHome(tester);
      await enterGuide(tester, 'timeline');
      double tabs() => tester
          .getSize(find
              .byWidgetPredicate((w) => w is TimedSubtree && w.label == 'tabs'))
          .width;
      final folded = tabs();
      Future<void> step(Future<void> Function() press) async {
        await press();
        home.playback.notifyListeners();
        home.epg.notifyListeners();
        await tester.pumpAndSettle();
      }

      // The guide -> the groups -> the tabs, which unfold on the way.
      await step(tester.binding.handlePopRoute);
      expect(on('Favourites'), isTrue, reason: 'Back: the groups');
      await step(tester.binding.handlePopRoute);
      expect(tabs(), greaterThan(folded));
      expect(on('TV'), isTrue);
      await step(() => tester.sendKeyEvent(LogicalKeyboardKey.arrowRight));
      await step(() => tester.sendKeyEvent(LogicalKeyboardKey.arrowRight));
      expect(tabs(), folded);
    });

    testHome('the video hidden under the launch page comes back',
        (tester) async {
      // The home is on screen behind it (not hidden, which draws anyway).
      final home = await pumpHome(tester,
          saved: {AppConstants.keyHideVideoOnSports: true}, launchCover: true);
      await play(tester, home, _a);
      expect(find.byType(VideoPlayerPane), findsNothing);
      home.navigator.pop();
      await tester.pumpAndSettle();
      expect(find.byType(VideoPlayerPane), findsOneWidget);
    });

    testHome('a guide update: the rows and the card, without the screen',
        (tester) async {
      for (final view in ['timeline', 'live']) {
        final home = await pumpHome(tester, view: view);
        await play(tester, home, _a);
        expect(find.text('First show b'), findsOneWidget);
        expect(card('First show a'), findsOneWidget);
        home.epg.update('Second show');
        await tester.pumpAndSettle();
        expect(find.text('Second show b'), findsOneWidget, reason: view);
        expect(card('Second show a'), findsOneWidget, reason: view);
        expect(find.textContaining('First show'), findsNothing, reason: view);
        // Behind a player: seen on the way back.
        await page(tester, home,
            inside: () async => home.epg.update('Third show'));
        expect(find.text('Third show b'), findsOneWidget, reason: view);
        expect(card('Third show a'), findsOneWidget, reason: view);
        expect(tester.takeException(), isNull, reason: view);
      }
    });

    testHome('the clock: the card and the list move on', (tester) async {
      var minute = 100;
      TvHomeScreen.debugMinute = () => minute;
      addTearDown(() => TvHomeScreen.debugMinute = null);
      for (final view in ['timeline', 'live']) {
        final home = await pumpHome(tester, view: view);
        await play(tester, home, _a);
        expect(card('First show a'), findsOneWidget);
        // The next programme is on now: nobody says so.
        home.epg.onNow = 'Next show';
        minute++;
        await dialog(tester, home);
        expect(card('Next show a'), findsOneWidget, reason: view);
        if (view == 'live') expect(find.text('Next show b'), findsOneWidget);
        expect(tester.takeException(), isNull, reason: view);
      }
    });

    testHome('nothing playing: the picture of what is on', (tester) async {
      // The check's own redraw would put it right.
      RedrawCheck.on = false;
      var minute = 100;
      TvHomeScreen.debugMinute = () => minute;
      addTearDown(() => TvHomeScreen.debugMinute = null);
      final home = await pumpHome(tester, view: 'live');
      await enterGuide(tester, 'live');
      String? title() => tester
          .widget<ProgrammePictureBuilder>(find.byType(ProgrammePictureBuilder))
          .title;
      expect(title(), 'First show a');
      home.epg.update('Second show');
      await tester.pumpAndSettle();
      expect(title(), 'Second show a');
      home.epg.onNow = 'Next show';
      minute++;
      home.playback.notifyListeners();
      await tester.pumpAndSettle();
      expect(title(), 'Next show a');
    });

    testHome('the resume pill stays away from the guide', (tester) async {
      RedrawCheck.on = false;
      final home = await pumpHome(tester);
      await enterGuide(tester, 'timeline');
      await ok(tester, home, _a);
      expect(LiveResumeHint.inLiveGuide.value, isTrue);
      unawaited(home.navigator.push(PageRouteBuilder<void>(
          opaque: false, pageBuilder: (_, __, ___) => const Text('Over'))));
      await tester.pumpAndSettle();
      expect(LiveResumeHint.inLiveGuide.value, isFalse);
      home.navigator.pop();
      await tester.pumpAndSettle();
      expect(LiveResumeHint.inLiveGuide.value, isTrue);
    });

    testHome('a dialog: the remote is back where it was', (tester) async {
      for (final view in ['timeline', 'live']) {
        final home = await pumpHome(tester, view: view);
        await enterGuide(tester, view);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        final second = view == 'timeline' ? 'First show b' : _b.name;
        expect(on(second), isTrue);
        await dialog(tester, home);
        expect(on(second), isTrue, reason: view);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        expect(on(view == 'timeline' ? 'First show c' : _c.name), isTrue,
            reason: view);
        expect(tester.takeException(), isNull, reason: view);
      }
    });

    testHome('the pill: a page and a dialog leave it as it was',
        (tester) async {
      final home = await pumpHome(tester, pill: true);
      Future<void> toPill() async {
        for (var i = 0; i < 4 && !on('TV'); i++) {
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
        }
      }

      await toPill();
      expect(on('TV'), isTrue);
      await play(tester, home, _a);
      expect(on('TV'), isTrue, reason: 'a channel starting');
      await dialog(tester, home);
      expect(on('TV'), isTrue, reason: 'a dialog');
      // A tab hidden from another device, in the middle of a zap.
      expect(find.text('V-Musik'), findsOneWidget);
      home.prefs.setHideMusic(true);
      home.playback.notifyListeners();
      await tester.pumpAndSettle();
      expect(find.text('V-Musik'), findsNothing);
    });

    testHome('Multiview and back: the channel it left with', (tester) async {
      final home = await pumpHome(tester);
      await play(tester, home, _a);
      await page(tester, home, inside: () async {
        await home.playback.stop();
        await tester.pumpAndSettle();
      });
      await play(tester, home, _b);
      expect(tester.widget<VideoPlayerPane>(find.byType(VideoPlayerPane)).key,
          ValueKey(_b.id));
      expect(find.text(tr('Now playing').toUpperCase()), findsOneWidget);
      // Changed behind the page only: drawn once it is gone.
      await page(tester, home, inside: () async {
        home.playlist.news.add(_ch('m', 'Mike Morning', 'News'));
        await play(tester, home, _n);
      });
      await followGroup(tester);
      expect(find.text('Mike Morning'), findsOneWidget);
    });

    testHome('a reminder pops up: nothing moves under it', (tester) async {
      RedrawCheck.on = false;
      final now = DateTime.now().toUtc();
      final home = await pumpHome(tester,
          saved: {
            AppConstants.keyProgrammeReminders: jsonEncode([
              {
                'key': 'x',
                'title': 'The Final',
                'channel': 'Alpha One',
                'start': now.add(const Duration(minutes: 6)).toIso8601String(),
                'stop': now.add(const Duration(hours: 2)).toIso8601String(),
              }
            ])
          },
          above: (child) => ChangeNotifierProvider(
              create: (context) => ProgrammeReminders(
                  Provider.of<StorageService>(context, listen: false),
                  now: () => now.add(clock)),
              child:
                  Stack(children: [child, const ProgrammeReminderOverlay()])));
      await enterGuide(tester, 'timeline');
      expect(find.textContaining('The Final'), findsNothing);
      final shown = await count(tester, () async {
        clock = const Duration(minutes: 1, seconds: 5);
        for (var i = 0;
            i < 61 && find.textContaining('The Final').evaluate().isEmpty;
            i++) {
          await tester.pump(const Duration(seconds: 1));
        }
        expect(find.textContaining('The Final'), findsOneWidget);
      });
      expect(shown.drawn, 0);
      expect(on('First show a'), isTrue);
      await play(tester, home, _b);
      expect(tester.widget<VideoPlayerPane>(find.byType(VideoPlayerPane)).key,
          ValueKey(_b.id));
    });
  });
}

/// What [ProgrammeReminders] adds to the real clock.
var clock = Duration.zero;
