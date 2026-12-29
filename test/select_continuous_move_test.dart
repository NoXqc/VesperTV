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

class _EditablePlaylist extends PlaylistManager {
  _EditablePlaylist(StorageService storage)
      : super(storage, CatalogDatabase()) {
    _channels = [
      for (var i = 0; i < 6; i++)
        Channel(
          id: 'p::c$i',
          rawId: 'c$i',
          playlistId: 'p',
          name: 'Channel $i',
          group: 'Group 1',
          url: 'http://host:80/live/u/pw/$i.ts',
        ),
    ];
    _groups = [
      M3uGroup(title: 'Group 1', playlistId: 'p', channels: _channels),
      for (var g = 2; g <= 5; g++)
        M3uGroup(title: 'Group $g', playlistId: 'p', channels: [
          Channel(
            id: 'p::g${g}c0',
            rawId: 'g${g}c0',
            playlistId: 'p',
            name: 'G$g Ch0',
            group: 'Group $g',
            url: 'http://host:80/live/u/pw/g${g}c0.ts',
          ),
        ]),
    ];
  }

  late List<Channel> _channels;
  late List<M3uGroup> _groups;

  List<String> get channelIds => [for (final c in _channels) c.id];
  List<String> get groupTitles => [for (final g in _groups) g.title];

  @override
  List<Channel> get channels => _channels;

  @override
  List<M3uGroup> get tvGroups => _groups;

  @override
  List<Channel> visibleChannels(
      {String? playlistId, String? groupTitle, required String category}) {
    if (groupTitle == null || groupTitle == 'Group 1') return _channels;
    for (final g in _groups) {
      if (g.title == groupTitle) return g.channels;
    }
    return const [];
  }

  @override
  bool isPlaylistEnabled(String playlistId) => true;

  @override
  Future<bool> setChannelOrder(
      String playlistId, String groupTitle, List<String> orderedIds) async {
    final byId = {for (final c in _channels) c.id: c};
    _channels = [
      for (final id in orderedIds)
        if (byId[id] case final c?) c,
    ];
    _groups = [
      for (final g in _groups)
        g.title == groupTitle
            ? M3uGroup(
                title: g.title,
                playlistId: g.playlistId,
                channels: _channels,
              )
            : g,
    ];
    notifyListeners();
    return true;
  }

  @override
  Future<void> reorderShownGroups(
      String playlistId, String category, List<String> shownOrder) async {
    final byTitle = {for (final g in _groups) g.title: g};
    _groups = [
      for (final title in shownOrder)
        if (byTitle[title] case final g?) g,
    ];
    notifyListeners();
  }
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
      (_) async => const StandardMessageCodec().encodeMessage([null]),
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('vespertv/stats'),
      (_) async => null,
    );
  });

  Future<_EditablePlaylist> pumpGuide(WidgetTester tester,
      {required bool television, bool openGroup1 = true}) async {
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
    final playlist = _EditablePlaylist(storage);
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
        home: const TvHomeScreen(),
      ),
    ));
    await tester.pumpAndSettle();
    if (openGroup1) {
      await tester.tap(find.text('Group 1'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
    }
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
    return playlist;
  }

  Finder channelLabel(String name) => find.descendant(
        of: find.byType(GuideChannelName),
        matching: find.text(name),
      );

  Future<void> tapMenu(WidgetTester tester, String label) async {
    if (find.text(label).evaluate().isEmpty) {
      await tester.ensureVisible(find.text('Edit'));
      await tester.tap(find.text('Edit'));
      await tester.pumpAndSettle();
    }
    final target = find.text(label).last;
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  testWidgets(
      'Timeline guide channel labels and checkboxes toggle on click/tap on Windows and Android',
      variant: const TargetPlatformVariant({
        TargetPlatform.windows,
        TargetPlatform.android,
      }), (tester) async {
    await pumpGuide(tester, television: false);

    // Long-press a channel label in the Channels column to open options -> Select…
    await tester.longPress(channelLabel('Channel 0'));
    await tester.pumpAndSettle();
    await tapMenu(tester, 'Select…');
    expect(find.textContaining('1 selected'), findsOneWidget);

    // Click/tap another channel's label in the Channels column to tick it.
    await tester.tap(channelLabel('Channel 2'));
    await tester.pumpAndSettle();
    expect(find.textContaining('2 selected'), findsOneWidget);

    // Click/tap an unchecked selection circle directly to tick a third channel.
    final unchecked = find.byIcon(Icons.radio_button_unchecked);
    expect(unchecked, findsWidgets);
    await tester.tap(unchecked.first);
    await tester.pumpAndSettle();
    expect(find.textContaining('3 selected'), findsOneWidget);

    // Click/tap Channel 2 again to untick it.
    await tester.tap(channelLabel('Channel 2'));
    await tester.pumpAndSettle();
    expect(find.textContaining('2 selected'), findsOneWidget);

    // Long-pressing a channel label while selecting opens the bulk options menu.
    await tester.longPress(channelLabel('Channel 0'));
    await tester.pumpAndSettle();
    expect(find.text('2 selected'), findsOneWidget);
    expect(find.text('Move Up / Down'), findsOneWidget);
    await tapMenu(tester, 'Cancel');
  });

  testWidgets(
      'Timeline guide multi-select Move Up / Down slides channels continuously with arrows and move bar',
      variant: const TargetPlatformVariant({TargetPlatform.windows}),
      (tester) async {
    final playlist = await pumpGuide(tester, television: false);

    await tester.longPress(channelLabel('Channel 1'));
    await tester.pumpAndSettle();
    await tapMenu(tester, 'Select…');
    await tester.tap(channelLabel('Channel 3'));
    await tester.pumpAndSettle();
    expect(find.textContaining('2 selected'), findsOneWidget);

    await tester.longPress(channelLabel('Channel 1'));
    await tester.pumpAndSettle();
    await tapMenu(tester, 'Move Up / Down');

    expect(
      find.text('Moving 2 · Up / Down: move · OK / Back: done'),
      findsOneWidget,
    );
    expect(find.byIcon(Icons.keyboard_arrow_down), findsOneWidget);
    expect(find.byIcon(Icons.keyboard_arrow_up), findsOneWidget);

    // Continuous Down twice via keyboard without reopening the menu.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(
      playlist.channelIds,
      ['p::c0', 'p::c2', 'p::c1', 'p::c4', 'p::c3', 'p::c5'],
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(
      playlist.channelIds,
      ['p::c0', 'p::c2', 'p::c4', 'p::c1', 'p::c5', 'p::c3'],
    );

    // Continuous Up once via keyboard, then once via the floating move bar.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(
      playlist.channelIds,
      ['p::c0', 'p::c2', 'p::c1', 'p::c4', 'p::c3', 'p::c5'],
    );
    await tester.tap(find.byIcon(Icons.keyboard_arrow_up));
    await tester.pumpAndSettle();
    expect(
      playlist.channelIds,
      ['p::c0', 'p::c1', 'p::c2', 'p::c3', 'p::c4', 'p::c5'],
    );

    // Done button exits move mode back to selection mode.
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(find.textContaining('2 selected'), findsOneWidget);
    expect(
      find.text('Moving 2 · Up / Down: move · OK / Back: done'),
      findsNothing,
    );
  });

  testWidgets(
      'Groups multi-select Move Up / Down slides groups continuously with arrows and Escape finishes',
      variant: const TargetPlatformVariant({TargetPlatform.windows}),
      (tester) async {
    final playlist =
        await pumpGuide(tester, television: false, openGroup1: false);

    await tester.longPress(find.text('Group 3'));
    await tester.pumpAndSettle();
    await tapMenu(tester, 'Select…');
    await tester.tap(find.text('Group 4'));
    await tester.pumpAndSettle();
    expect(find.textContaining('2 selected'), findsOneWidget);

    await tester.longPress(find.text('Group 3'));
    await tester.pumpAndSettle();
    await tapMenu(tester, 'Move Up / Down');

    expect(
      find.text('Moving 2 · Up / Down: move · OK / Back: done'),
      findsOneWidget,
    );

    // Slide both selected groups up twice with arrow keys.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(
      playlist.groupTitles,
      ['Group 1', 'Group 3', 'Group 4', 'Group 2', 'Group 5'],
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(
      playlist.groupTitles,
      ['Group 3', 'Group 4', 'Group 1', 'Group 2', 'Group 5'],
    );

    // Slide back down once via the floating bar button.
    await tester.tap(find.text('Down'));
    await tester.pumpAndSettle();
    expect(
      playlist.groupTitles,
      ['Group 1', 'Group 3', 'Group 4', 'Group 2', 'Group 5'],
    );

    // Escape exits move mode back to selection mode (does not leave selection).
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.textContaining('2 selected'), findsOneWidget);
    expect(
      find.text('Moving 2 · Up / Down: move · OK / Back: done'),
      findsNothing,
    );
  });
}
