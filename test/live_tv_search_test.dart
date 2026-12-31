import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/epg_program.dart';
import 'package:nox_iptv/models/m3u_group.dart';
import 'package:nox_iptv/screens/player_screen.dart';
import 'package:nox_iptv/screens/tv_home_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/programme_reminders.dart';
import 'package:nox_iptv/services/remote_buttons.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/viewer_profile_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:nox_iptv/utils/live_search.dart';
import 'package:nox_iptv/utils/route_observer.dart';
import 'package:nox_iptv/widgets/tv_top_pill.dart';
import 'package:nox_iptv/widgets/hold_to_activate.dart';
import 'package:nox_iptv/widgets/live_resume_hint.dart';
import 'package:nox_iptv/widgets/vesper_keyboard.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player_hdr/video_player_hdr.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

final _sports1 = Channel(
  id: 'p::tsn1',
  rawId: 'tsn1',
  playlistId: 'p',
  name: 'TSN 1',
  group: 'Sports',
  url: 'http://host:80/live/u/pw/1.ts',
);

final _sports2 = Channel(
  id: 'p::tsn2',
  rawId: 'tsn2',
  playlistId: 'p',
  name: 'TSN 2 HD',
  group: 'Sports',
  url: 'http://host:80/live/u/pw/2.ts',
);

final _news = Channel(
  id: 'p::cbc',
  rawId: 'cbc',
  playlistId: 'p',
  name: 'CBC News Network',
  group: 'News',
  url: 'http://host:80/live/u/pw/3.ts',
);

final _hidden = Channel(
  id: 'p::secret',
  rawId: 'secret',
  playlistId: 'p',
  name: 'TSN Secret Hidden',
  group: 'Hidden',
  url: 'http://host:80/live/u/pw/4.ts',
);

class _FakePlaylist extends PlaylistManager {
  _FakePlaylist(StorageService storage) : super(storage, CatalogDatabase());

  /// Every channel of a big provider beside them (hidden groups searched).
  static List<Channel> others = const [];
  late final List<Channel> visible = [_sports1, _sports2, _news, ...others];

  static List<Channel> favourites = const [];
  @override
  List<Channel> get favoriteLiveChannels => favourites;
  @override
  List<Channel> orderedFavoriteLiveChannels({bool mixPlaylists = false}) =>
      favourites;

  @override
  List<Channel> get channels => visible;

  @override
  List<Channel> searchChannels({bool? hiddenGroups}) => visible;

  @override
  List<M3uGroup> get tvGroups => [
        M3uGroup(title: 'Sports', playlistId: 'p', channels: [_sports1, _sports2]),
        M3uGroup(title: 'News', playlistId: 'p', channels: [_news]),
      ];

  @override
  List<Channel> visibleChannels(
      {String? playlistId, String? groupTitle, required String category}) {
    if (groupTitle == 'Sports') return [_sports1, _sports2];
    if (groupTitle == 'News') return [_news];
    return visible;
  }

  @override
  bool isPlaylistEnabled(String playlistId) => true;
}

class _FakeEpg extends EpgService {
  _FakeEpg(super.storage);

  late final List<EpgProgram> _all = () {
    final now = DateTime.now();
    return [
      EpgProgram(
        channelId: _sports1.rawId,
        title: 'Hockey Night Live',
        description: 'Live hockey coverage.',
        start: now.subtract(const Duration(minutes: 20)),
        stop: now.add(const Duration(minutes: 40)),
      ),
      EpgProgram(
        channelId: _news.rawId,
        title: 'Hockey Tonight Special',
        description: 'Post-game highlights and analysis.',
        start: now.add(const Duration(hours: 2)),
        stop: now.add(const Duration(hours: 3)),
      ),
      EpgProgram(
        channelId: _hidden.rawId,
        title: 'Hockey Hidden Broadcast',
        start: now.subtract(const Duration(minutes: 10)),
        stop: now.add(const Duration(minutes: 50)),
      ),
      EpgProgram(
        channelId: _sports2.rawId,
        title: 'Morning News Brief',
        start: now.subtract(const Duration(minutes: 15)),
        stop: now.add(const Duration(minutes: 45)),
      ),
    ];
  }();

  @override
  List<EpgProgram> getPrograms(String channelId) =>
      _all.where((p) => p.channelId == channelId).toList();

  @override
  Future<List<EpgProgram>> searchProgrammes(String query,
      {Duration ahead = const Duration(days: 7),
      int maxTitles = 60,
      int limit = 300,
      int sieve = 1000}) async {
    final q = query.trim().toLowerCase();
    if (q.length < 3) return const [];
    return _all
        .where((p) => p.title.toLowerCase().contains(q))
        .toList();
  }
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
      size: const Size(1920, 1080),
    );
  }

  @override
  Future<void> play() async => value = value.copyWith(isPlaying: true);
  @override
  Future<void> pause() async => value = value.copyWith(isPlaying: false);
  @override
  Future<void> seekTo(Duration position) async {}
  @override
  int get textureId => 7;
  @override
  bool isVideoTrackSupportAvailable() => false;
  @override
  bool isAudioTrackSupportAvailable() => false;
}

void main() {
  group('LiveSearchMatcher', () {
    Channel ch(String id, String name, {String group = 'Live'}) => Channel(
          id: 'p::$id',
          rawId: id,
          playlistId: 'p',
          name: name,
          group: group,
          url: 'http://x/$id.ts',
        );

    test('ranks exact/prefix matches ahead of substrings and event slots last', () {
      final matcher = LiveSearchMatcher();
      final list = [
        ch('1', 'NHL 02: Leafs vs Habs @ 7PM'),
        ch('2', 'Watch NHL Network'),
        ch('3', 'NHL Network'),
        ch('4', 'ESPN'),
      ];
      final ranked = matcher.rankChannels(list, 'nhl');
      expect(ranked.map((c) => c.id).toList(), ['p::3', 'p::2', 'p::1']);
    });

    test('event slot ranking does not demote when query names the slot', () {
      final matcher = LiveSearchMatcher();
      final list = [
        ch('1', 'NHL 02: Leafs vs Habs @ 7PM'),
        ch('2', 'NHL 02 Replay'),
      ];
      final ranked = matcher.rankChannels(list, 'nhl 02');
      expect(ranked.length, 2);
    });

    test('folds accents and caps results', () {
      final matcher = LiveSearchMatcher();
      final list = [
        ch('a', 'Télé-Québec'),
        for (var i = 0; i < 200; i++) ch('c$i', 'Tele Channel $i'),
      ];
      final ranked = matcher.rankChannels(list, 'tele', limit: 25);
      expect(ranked.length, 25);
      expect(ranked.any((c) => c.id == 'p::a'), isTrue);
    });

    test('matchProgrammes maps only to searchable channels and respects limit', () async {
      final visible = [ch('tsn1', 'TSN 1'), ch('cbc', 'CBC')];
      final now = DateTime.now();
      final found = [
        EpgProgram(
            channelId: 'hidden',
            title: 'Hidden Game',
            start: now,
            stop: now.add(const Duration(hours: 1))),
        EpgProgram(
            channelId: 'TSN1',
            title: 'Visible Game',
            start: now,
            stop: now.add(const Duration(hours: 1))),
        EpgProgram(
            channelId: 'cbc',
            title: 'News Game',
            start: now,
            stop: now.add(const Duration(hours: 1))),
      ];
      final matched = (await LiveSearchMatcher.matchProgrammes(found, visible,
          limit: 1))!;
      expect(matched.length, 1);
      expect(matched.first.$1.title, 'Visible Game');
      expect(matched.first.$2.id, 'p::tsn1');
    });
  });

  group('TvHomeScreen Live TV Search', () {
    late PlaybackService playback;
    final opened = <String>[];

    setUp(() {
      opened.clear();
      _FakePlaylist.favourites = const [];
      _FakePlaylist.others = const [];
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

    Future<void> pumpHome(
      WidgetTester tester, {
      required bool isTv,
      String viewMode = 'timeline',
      bool fullVideo = false,
      String tabs = 'column',
    }) async {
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
      prefs.isTelevision = isTv;
      prefs.guideViewMode = viewMode;
      prefs.guideFullVideo = fullVideo;
      prefs.mainTabs = tabs;
      final playlist = _FakePlaylist(storage);
      playback = PlaybackService(storage, playlist)
        ..createController = (url, {closedCaptionFile, httpHeaders = const {}}) {
          opened.add(url);
          return _FakePlayer(url);
        };
      final epg = _FakeEpg(storage);
      final reminders = ProgrammeReminders(storage);
      final viewers = ViewerProfileService(storage, playlist, playback);
      await tester.pumpWidget(MultiProvider(
        providers: [
          Provider.value(value: storage),
          ChangeNotifierProvider.value(value: prefs),
          ChangeNotifierProvider<PlaylistManager>.value(value: playlist),
          ChangeNotifierProvider.value(value: playback),
          ChangeNotifierProvider<EpgService>.value(value: epg),
          ChangeNotifierProvider.value(value: reminders),
          ChangeNotifierProvider.value(value: viewers),
          ChangeNotifierProvider(create: (_) => ArchiveService(storage)),
        ],
        child: MaterialApp(
          navigatorObservers: [appRouteObserver],
          home: const TvHomeScreen(),
        ),
      ));
      await tester.pumpAndSettle();
      addTearDown(() async {
        await playback.stop();
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 20));
        playback.dispose();
        epg.dispose();
        reminders.dispose();
        playlist.dispose();
        viewers.dispose();
        prefs.dispose();
      });
    }

    Future<void> finishPlayback(WidgetTester tester) async {
      await playback.stop();
      await tester.pump(const Duration(seconds: 13));
    }

    double guideLeft(WidgetTester tester) => tester
        .getRect(find.byWidgetPredicate(
            (w) => w.runtimeType.toString() == '_TimelineGuide'))
        .left;
    String shownGroup(WidgetTester tester) => tester
        .widgetList(find.byWidgetPredicate(
            (w) => w.runtimeType.toString() == '_GroupRow'))
        .where((w) => (w as dynamic).selected == true)
        .map((w) => (w as dynamic).label as String)
        .join(',');
    bool groupHasRemote(String title) {
      final at = FocusManager.instance.primaryFocus?.context;
      var found = false;
      at?.visitAncestorElements((e) {
        if (e.widget.runtimeType.toString() == '_GroupRow') {
          found = (e.widget as dynamic).label == title;
          return false;
        }
        return true;
      });
      return found;
    }

    testWidgets(
        'Timeline guide: Search channels across groups, preview on 1st tap while staying in Search, and toggle Programmes',
        (tester) async {
      await pumpHome(tester, isTv: false, viewMode: 'timeline');

      // Open Live TV Search from the groups column (right under Favourites).
      final searchGroup = find.byKey(const ValueKey('live-search-group'));
      expect(searchGroup, findsOneWidget);
      await tester.tap(searchGroup);
      await tester.pumpAndSettle();

      // Empty hint before typing.
      expect(find.byKey(const ValueKey('live-search-field')), findsOneWidget);
      expect(find.text('Type to search channels and programmes.'), findsOneWidget);

      // Search for "TSN": matches TSN 1 and TSN 2 HD (excludes hidden channel).
      await tester.enterText(find.byKey(const ValueKey('live-search-field')), 'TSN');
      await tester.pump(const Duration(milliseconds: 1600));
      await tester.pumpAndSettle();

      expect(find.text('Channels (2)'), findsOneWidget);
      expect(find.text('TSN 1'), findsOneWidget);
      expect(find.text('TSN 2 HD'), findsOneWidget);
      expect(find.text('TSN Secret Hidden'), findsNothing);
      expect(find.text('CBC News Network'), findsNothing);

      // 1st tap on TSN 1 previews it inside Live TV while keeping Search open.
      await tester.tap(find.text('TSN 1'));
      await tester.pumpAndSettle();
      expect(opened, contains(_sports1.url));
      expect(playback.currentChannel?.id, _sports1.id);
      expect(find.byKey(const ValueKey('live-search-field')), findsOneWidget);

      // Switch to Programmes with a 2-letter query -> shows 3-letter hint.
      await tester.enterText(find.byKey(const ValueKey('live-search-field')), 'ho');
      await tester.pump(const Duration(milliseconds: 1600));
      await tester.tap(find.byKey(const ValueKey('live-search-mode-programmes')));
      await tester.pumpAndSettle();
      expect(find.text('Type at least 3 letters to search programmes.'),
          findsOneWidget);

      // Search for "hockey" -> finds on-now + upcoming programmes (no hidden).
      await tester.enterText(
          find.byKey(const ValueKey('live-search-field')), 'hockey');
      await tester.pump(const Duration(milliseconds: 1600));
      await tester.pumpAndSettle();

      expect(find.text('Programmes (2)'), findsOneWidget);
      expect(find.text('Hockey Night Live'), findsOneWidget);
      expect(find.text('Hockey Tonight Special'), findsOneWidget);
      expect(find.text('Hockey Hidden Broadcast'), findsNothing);

      // Tapping an upcoming programme opens the Remind / Record options menu.
      await tester.tap(find.text('Hockey Tonight Special'));
      await tester.pumpAndSettle();
      expect(find.text('Remind me'), findsOneWidget);

      // Dismiss dialog and switch back to Channels mode cleanly.
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('live-search-mode-channels')));
      await tester.pumpAndSettle();
      expect(find.text('No channels found.'), findsOneWidget);

      await finishPlayback(tester);
    });

    // Owner's Homatics, 2026-12-29: the app stopped answering at the first
    // search with hidden groups searched too.
    for (final mode in ['timeline', 'list']) {
      testWidgets('thousands of channels: found off the remote\'s thread ($mode)',
          (tester) async {
        _FakePlaylist.others = [
          for (var i = 0; i < 5000; i++)
            Channel(
              id: 'p::o$i',
              rawId: 'o$i',
              playlistId: 'p',
              name: 'Channel ${i % 7 == 0 ? 'Zeta' : 'Other'} $i',
              group: 'Hidden $i',
              url: 'http://host:80/live/u/pw/o$i.ts',
            )
        ];
        await pumpHome(tester, isTv: false, viewMode: mode);
        await tester.tap(find.byKey(const ValueKey('live-search-group')));
        await tester.pumpAndSettle();
        final field = find.byKey(const ValueKey('live-search-field'));
        await tester.enterText(field, 'cbc');
        await tester.pump(const Duration(milliseconds: 1600));
        await tester.pump(const Duration(milliseconds: 1));
        expect(find.byType(CircularProgressIndicator), findsWidgets,
            reason: 'looking, not "No channels found."');
        expect(find.text('No channels found.'), findsNothing);
        Future<void> wait(Finder until) async {
          for (var i = 0; i < 200 && until.evaluate().isEmpty; i++) {
            await tester.runAsync(
                () => Future<void>.delayed(const Duration(milliseconds: 20)));
            await tester.pump(const Duration(milliseconds: 20));
          }
          expect(until, findsOneWidget);
        }

        await wait(find.text('Channels (1)'));
        expect(find.text('CBC News Network'), findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsNothing);
        // Typed on before the last word was looked through: the newest wins.
        await tester.enterText(field, 'zeta');
        await tester.pump(const Duration(milliseconds: 1600));
        await tester.enterText(field, 'tsn');
        await tester.pump(const Duration(milliseconds: 1600));
        await wait(find.text('Channels (2)'));
        expect(find.text('TSN 1'), findsOneWidget);
        // The guide's hits on the same long list.
        await tester.enterText(field, 'hockey');
        await tester.pump(const Duration(milliseconds: 1600));
        await tester
            .tap(find.byKey(const ValueKey('live-search-mode-programmes')));
        await wait(find.text('Programmes (2)'));
        expect(tester.takeException(), isNull);
        await finishPlayback(tester);
      });
    }

    for (final mode in ['timeline', 'list']) {
      testWidgets(
          'thousands of channels: the Search key, then the remote on the '
          'channel found ($mode)', (tester) async {
        _FakePlaylist.others = [
          for (var i = 0; i < 5000; i++)
            Channel(
              id: 'p::o$i',
              rawId: 'o$i',
              playlistId: 'p',
              name: 'Other $i',
              group: 'Hidden $i',
              url: 'http://host:80/live/u/pw/o$i.ts',
            )
        ];
        await pumpHome(tester, isTv: true, viewMode: mode);
        await tester.tap(find.byKey(const ValueKey('live-search-group')));
        await tester.pumpAndSettle();
        final kb = VesperKeyboard.current!;
        for (final ch in ['c', 'b', 'c']) {
          expect(kb.debugFocus(ch), isTrue);
          await tester.sendKeyEvent(LogicalKeyboardKey.select);
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(kb.debugFocus('done'), isTrue);
        await tester.sendKeyEvent(LogicalKeyboardKey.select);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect(VesperKeyboard.isOpen, isFalse);
        expect(find.text('Channels (1)'), findsNothing,
            reason: 'the key press itself looks through nothing');
        for (var i = 0;
            i < 200 && find.text('Channels (1)').evaluate().isEmpty;
            i++) {
          await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 20)));
          await tester.pump(const Duration(milliseconds: 20));
        }
        await tester.pumpAndSettle();
        expect(find.text('CBC News Network'), findsWidgets);
        await tester.sendKeyEvent(LogicalKeyboardKey.select);
        await tester.pumpAndSettle();
        expect(playback.currentChannel?.id, _news.id,
            reason: 'OK plays the channel the remote is on');
        await finishPlayback(tester);
      });
    }

    // Its rows have no room for a description: over the full video it stands
    // above the list, never up in the tabs (a user's photo, 2026-12-29).
    for (final tabs in ['column', 'pill']) {
      testWidgets(
          'video behind the guide: a found programme\'s description is above '
          'the list, clear of the tabs ($tabs)', (tester) async {
        await pumpHome(tester, isTv: false, fullVideo: true, tabs: tabs);
        await tester.tap(find.byKey(const ValueKey('live-search-group')));
        await tester.pumpAndSettle();
        await tester.enterText(
            find.byKey(const ValueKey('live-search-field')), 'hockey');
        await tester.pump(const Duration(milliseconds: 1600));
        await tester
            .tap(find.byKey(const ValueKey('live-search-mode-programmes')));
        await tester.pumpAndSettle();
        final about = find.text('Live hockey coverage.');
        final later = find.text('Post-game highlights and analysis.');
        expect(about, findsNothing);
        // The remote on the one that is on later: its own.
        Focus.of(tester.element(find.text('Hockey Tonight Special'))).requestFocus();
        await tester.pumpAndSettle();
        expect(later, findsOneWidget);
        Focus.of(tester.element(find.text('Hockey Night Live')))
            .requestFocus();
        await tester.pumpAndSettle();
        expect(about, findsOneWidget);
        expect(later, findsNothing);
        final bar = tabs == 'pill'
            ? find.byType(TvTopPill)
            : find.byWidgetPredicate(
                (w) => w.runtimeType.toString() == '_TvTopBar');
        final card = tester.getRect(find.byWidgetPredicate(
            (w) => w.runtimeType.toString() == '_GuideNowPanel'));
        expect(card.top, greaterThanOrEqualTo(tester.getRect(bar).bottom));
        expect(
            card.bottom,
            lessThan(tester
                .getRect(find
                    .byKey(const ValueKey('live-search-programmes-list')))
                .top));
        expect(tester.takeException(), isNull);
        await finishPlayback(tester);
      });
    }

    testWidgets(
        'Plain Live List mode: Search shows Channels & Programmes toggle and previews on tap',
        (tester) async {
      await pumpHome(tester, isTv: false, viewMode: 'list');

      await tester.tap(find.byKey(const ValueKey('live-search-group')));
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const ValueKey('live-search-field')), 'CBC');
      await tester.pump(const Duration(milliseconds: 1600));
      await tester.pumpAndSettle();

      expect(find.text('Channels (1)'), findsOneWidget);
      expect(find.text('CBC News Network'), findsOneWidget);

      // Tap matching channel -> starts live preview while keeping Search open.
      await tester.tap(find.text('CBC News Network'));
      await tester.pumpAndSettle();
      expect(opened, contains(_news.url));
      expect(playback.currentChannel?.id, _news.id);
      expect(find.byKey(const ValueKey('live-search-field')), findsOneWidget);

      // Search programmes in Plain Live List mode and tap on-now programme.
      await tester.enterText(
          find.byKey(const ValueKey('live-search-field')), 'hockey');
      await tester.pump(const Duration(milliseconds: 1600));
      await tester.tap(find.byKey(const ValueKey('live-search-mode-programmes')));
      await tester.pumpAndSettle();

      expect(find.text('Hockey Night Live'), findsOneWidget);
      await tester.tap(find.text('Hockey Night Live'));
      await tester.pumpAndSettle();
      expect(opened, contains(_sports1.url));
      expect(playback.currentChannel?.id, _sports1.id);

      await finishPlayback(tester);
    });

    testWidgets(
        'TV mode (isTelevision): Search group becomes TextField with VesperKeyboard, confirms into results, Programmes list scrolls down & plays, and Back clears',
        (tester) async {
      await pumpHome(tester, isTv: true, viewMode: 'timeline');

      await tester.tap(find.byKey(const ValueKey('live-search-group')));
      await tester.pumpAndSettle();

      // Search group row became the actual search TextField and opened VesperKeyboard.
      expect(find.byKey(const ValueKey('live-search-field')), findsOneWidget);
      expect(VesperKeyboard.isOpen, isTrue);
      expect(find.text('Type to search channels and programmes.'), findsOneWidget);
      expect(find.byKey(const ValueKey('live-search-mode-channels')), findsOneWidget);
      expect(find.byKey(const ValueKey('live-search-mode-programmes')), findsOneWidget);

      // Type "hockey" via VesperKeyboard; remote movement resets debounce until rest.
      final kb = VesperKeyboard.current!;
      for (final ch in ['h', 'o', 'c', 'k', 'e', 'y']) {
        expect(kb.debugFocus(ch), isTrue);
        await tester.sendKeyEvent(LogicalKeyboardKey.select);
        await tester.pump(const Duration(milliseconds: 200));
      }
      // At 400ms after last key, debounce (1s) has not fired yet.
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Programmes (2)'), findsNothing);

      // Arrow movement on VesperKeyboard resets the wait; after resting 1.1s, search completes.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Programmes (2)'), findsNothing);
      await tester.pump(const Duration(milliseconds: 650));
      await tester.pumpAndSettle();
      expect(find.text('Programmes (2)'), findsOneWidget);

      // Confirm (Search/Done) on VesperKeyboard closes it and moves focus into results.
      expect(kb.debugFocus('done'), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(VesperKeyboard.isOpen, isFalse);
      // Query "hockey" has 0 channels, so Channels mode lands on the Channels chip.
      expect(FocusManager.instance.primaryFocus?.debugLabel,
          'live-search-channels-chip');

      // Right -> Programmes chip -> OK -> Down moves into Programmes results.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(FocusManager.instance.primaryFocus?.debugLabel,
          'live-search-programmes-chip');
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'live-search-prog-0');

      // Down moves from programme 0 to programme 1 (not swallowed by Timeline shortcuts!).
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'live-search-prog-1');

      // Up moves back to programme 0, then OK plays its channel in preview!
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'live-search-prog-0');
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(opened, contains(_sports1.url));
      expect(playback.currentChannel?.id, _sports1.id);

      // Up from programme 0 -> Programmes chip -> Left -> Channels chip -> Left -> Search field in groups column.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      expect(FocusManager.instance.primaryFocus?.debugLabel,
          'live-search-programmes-chip');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      expect(FocusManager.instance.primaryFocus?.debugLabel,
          'live-search-channels-chip');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus?.debugLabel,
          'live-search-field');
      expect(VesperKeyboard.isOpen, isFalse);

      // Right from search field returns to results (programme 0).
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'live-search-prog-0');

      // Back clears Live TV Search and opens the groups on the group of the
      // channel just played.
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('live-search-field')), findsNothing);
      expect(find.byKey(const ValueKey('live-search-mode-channels')), findsNothing);
      expect(find.byKey(const ValueKey('live-search-group')), findsOneWidget);
      expect(shownGroup(tester), 'Sports');
      expect(groupHasRemote('Sports'), isTrue);

      await finishPlayback(tester);
    });

    // Owner, 2026-12-22 (groups fold away): searched TSN, played it from the
    // results in the preview, Back: the guide only swapped to Favourites.
    Future<void> searchOnTv(WidgetTester tester, String text) async {
      await tester.tap(find.byKey(const ValueKey('live-search-group')));
      await tester.pumpAndSettle();
      final kb = VesperKeyboard.current!;
      for (final ch in text.split('')) {
        expect(kb.debugFocus(ch), isTrue);
        await tester.sendKeyEvent(LogicalKeyboardKey.select);
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pump(const Duration(milliseconds: 1600));
      await tester.pumpAndSettle();
      expect(kb.debugFocus('done'), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
    }

    testWidgets(
        'TV: a channel played from the results, Back: the groups open on its own group',
        (tester) async {
      // Favourites with a channel: the guide has something to take the
      // remote back to (the groups then never opened).
      _FakePlaylist.favourites = [_news];
      await pumpHome(tester, isTv: true, viewMode: 'timeline');
      await searchOnTv(tester, 'tsn');
      // The second result, in the preview; the groups are away.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(playback.currentChannel?.id, _sports2.id);
      expect(guideLeft(tester), lessThan(60));

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('live-search-field')), findsNothing);
      expect(shownGroup(tester), 'Sports');
      expect(groupHasRemote('Sports'), isTrue);
      expect(guideLeft(tester), greaterThan(200), reason: 'groups open');
      // Right: on the channel that plays, not the group's first.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(
          FocusManager.instance.primaryFocus?.context
              ?.findAncestorWidgetOfExactType<HoldToActivate>(),
          isNotNull);
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(playback.currentChannel?.id, _sports2.id);
      expect(tester.takeException(), isNull);
      await finishPlayback(tester);
    });

    for (final (mode, tv) in [('list', true), ('timeline', false), ('list', false)]) {
      testWidgets(
          '${tv ? 'TV' : 'Mouse'}, $mode: played from the results, Back: its own group',
          (tester) async {
        _FakePlaylist.favourites = [_news];
        await pumpHome(tester, isTv: tv, viewMode: mode);
        if (tv) {
          await searchOnTv(tester, 'tsn');
        } else {
          await tester.tap(find.byKey(const ValueKey('live-search-group')));
          await tester.pumpAndSettle();
          await tester.enterText(
              find.byKey(const ValueKey('live-search-field')), 'tsn');
          await tester.pump(const Duration(milliseconds: 1600));
          await tester.pumpAndSettle();
        }
        await tester.tap(find.text('TSN 2 HD').first);
        await tester.pumpAndSettle();
        expect(playback.currentChannel?.id, _sports2.id);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('live-search-field')), findsNothing);
        expect(shownGroup(tester), 'Sports');
        expect(groupHasRemote('Sports'), isTrue);
        expect(tester.takeException(), isNull);
        await finishPlayback(tester);
      });
    }

    testWidgets(
        'TV: nothing played, Back from the results: the groups open on Search',
        (tester) async {
      _FakePlaylist.favourites = [_news];
      await pumpHome(tester, isTv: true, viewMode: 'timeline');
      await searchOnTv(tester, 'tsn');
      expect(guideLeft(tester), lessThan(60));
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus?.debugLabel,
          'live-search-group-row');
      expect(guideLeft(tester), greaterThan(200), reason: 'groups open');
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'ResumeArrow.back: Back resumes full screen from the Guide only; Left arrow still goes from Guide to Groups',
        variant: TargetPlatformVariant.only(TargetPlatform.android),
        (tester) async {
      LiveResumeHint.holdRight.value = true;
      LiveResumeHint.resumeArrow.value = ResumeArrow.back;
      addTearDown(() {
        LiveResumeHint.resumeArrow.value = ResumeArrow.holdRight;
        LiveResumeHint.inLiveGuide.value = false;
      });

      await pumpHome(tester, isTv: true, viewMode: 'timeline');

      // Tap Sports group, then use D-pad Right -> Right to enter the Timeline guide (depth 2).
      await tester.tap(find.text('Sports'));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(LiveResumeHint.inLiveGuide.value, isTrue);

      // Select TSN 1 to start preview playback while staying in the Guide.
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(playback.currentChannel?.id, _sports1.id);
      expect(find.byType(PlayerScreen), findsNothing);
      expect(LiveResumeHint.inLiveGuide.value, isTrue);

      // Left arrow on the current programme still goes from Guide -> Groups (does NOT resume).
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(find.byType(PlayerScreen), findsNothing);
      expect(LiveResumeHint.inLiveGuide.value, isFalse);

      // Back from Groups does NOT resume full screen (Back resume is Guide-only).
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(PlayerScreen), findsNothing);

      // Re-enter Groups -> Guide (Right -> Right), then Back from the Guide resumes full screen!
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(LiveResumeHint.inLiveGuide.value, isTrue);
      expect(playback.currentChannel?.id, _sports1.id);
      expect(playback.controller, isNotNull);
      expect(playback.isFullscreenActive, isFalse);

      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 800));
      expect(LiveResumeHint.inLiveGuide.value, isFalse);
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'player-root');
      expect(playback.isFullscreenActive, isTrue);
      expect(find.byType(PlayerScreen, skipOffstage: false), findsOneWidget);

      await finishPlayback(tester);
    });
  });
}
