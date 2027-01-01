import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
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

/// Live TV's Playlists menu (owner, 2026-12-27): with one playlist too when
/// the viewer turns it on, and it may hide every playlist's groups. Only
/// Favourites and the like are left then, with all their channels.
Channel _channel(String playlist, String name, String group) => Channel(
    id: '$playlist::$name',
    rawId: name,
    playlistId: playlist,
    name: name,
    group: group,
    url: 'http://host:80/$playlist/$name.ts');

class _Playlist extends PlaylistManager {
  _Playlist(StorageService storage, {required this.two})
      : super(storage, CatalogDatabase());

  final bool two;

  late final List<M3uGroup> _groups = [
    for (var i = 0; i < 60; i++)
      M3uGroup(
          title: 'First ${i.toString().padLeft(2, '0')}',
          playlistId: 'p',
          channels: [_channel('p', 'P$i', 'First $i')]),
    if (two)
      for (var i = 0; i < 4; i++)
        M3uGroup(
            title: 'Second $i',
            playlistId: 'q',
            channels: [_channel('q', 'Q$i', 'Second $i')]),
  ];

  @override
  List<Channel> get channels => [for (final g in _groups) ...g.channels];
  @override
  List<M3uGroup> get tvGroups => _groups;
  @override
  String playlistNameFor(String playlistId) =>
      playlistId == 'p' ? 'Alpha TV' : 'Beta TV';
  @override
  List<Channel> visibleChannels(
          {String? playlistId, String? groupTitle, required String category}) =>
      [
        for (final g in _groups)
          if (groupTitle == null || g.title == groupTitle) ...g.channels,
      ];
  @override
  bool isPlaylistEnabled(String playlistId) => true;
}

void main() {
  late StorageService storage;

  setUp(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMessageHandler(
          'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
          (_) async => const StandardMessageCodec().encodeMessage([null])));

  Future<void> pumpHome(WidgetTester tester,
      {bool two = true,
      bool mix = false,
      bool menu = false,
      List<String> hidden = const []}) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({
      AppConstants.keyShowClock: false,
      if (mix) AppConstants.keyMixGroupPlaylists: true,
      if (menu) AppConstants.keyPlaylistsMenuAlone: true,
      if (hidden.isNotEmpty)
        '${AppConstants.keyHiddenPlaylistGroups}_tv': hidden,
    });
    storage = StorageService();
    await storage.init();
    final prefs = AppPreferences(storage);
    await prefs.init();
    prefs.isTelevision = true;
    final playlist = _Playlist(storage, two: two);
    final playback = PlaybackService(storage, playlist);
    final epg = EpgService(storage);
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
    await tester.pump(const Duration(seconds: 16));
    // Into the groups column.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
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

  String? focused() {
    String? text;
    void walk(Element e) {
      final w = e.widget;
      if (w is Text && text == null) text = w.data;
      if (text == null) e.visitChildElements(walk);
    }

    final context = FocusManager.instance.primaryFocus?.context;
    if (context is Element) walk(context);
    return text;
  }

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key,
      [int times = 1]) async {
    for (var i = 0; i < times; i++) {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
    }
  }

  Future<void> downTo(WidgetTester tester, String label) async {
    for (var i = 0; i < 90 && focused() != label; i++) {
      await press(tester, LogicalKeyboardKey.arrowDown);
    }
    expect(focused(), label);
  }

  testWidgets('one playlist: hidden and shown again from the Playlists menu',
      (tester) async {
    await pumpHome(tester, two: false, menu: true);
    await downTo(tester, 'Playlists');
    await press(tester, LogicalKeyboardKey.select);
    expect(find.text('60 groups'), findsOneWidget);
    // Right on the playlist: Hide.
    await press(tester, LogicalKeyboardKey.arrowRight);
    await press(tester, LogicalKeyboardKey.select);
    expect(storage.getHiddenPlaylistGroups('tv'), {'p'});
    expect(find.textContaining('First '), findsNothing);
    expect(focused(), 'Playlists');
    // The groups themselves aren't: that would empty Favourites too.
    expect(storage.getHiddenGroups('p'), isEmpty);
    await press(tester, LogicalKeyboardKey.select);
    expect(find.textContaining('Hidden here'), findsOneWidget);
    // OK on it = shown again, on its first group.
    await press(tester, LogicalKeyboardKey.select);
    expect(storage.getHiddenPlaylistGroups('tv'), isEmpty);
    expect(focused(), 'First 00');
    expect(tester.takeException(), isNull);
  });

  testWidgets('one playlist: no Playlists row unless turned on',
      (tester) async {
    await pumpHome(tester, two: false);
    expect(find.text('Playlists'), findsNothing);
    expect(find.text('First 00'), findsOneWidget);
  });

  testWidgets('turned off again while hidden: the row stays to show it',
      (tester) async {
    await pumpHome(tester, two: false, hidden: ['p']);
    expect(find.textContaining('First '), findsNothing);
    await downTo(tester, 'Playlists');
  });

  testWidgets('two playlists: both can be hidden', (tester) async {
    await pumpHome(tester);
    for (final name in ['Alpha TV', 'Beta TV']) {
      await tester.tap(find.text('Playlists'));
      await tester.pumpAndSettle();
      for (var i = 0; i < 4 && focused() != name; i++) {
        await press(tester, LogicalKeyboardKey.arrowDown);
      }
      expect(focused(), name);
      await press(tester, LogicalKeyboardKey.arrowRight);
      await press(tester, LogicalKeyboardKey.select);
    }
    expect(storage.getHiddenPlaylistGroups('tv'), {'p', 'q'});
    expect(find.textContaining('First '), findsNothing);
    expect(find.textContaining('Second '), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('mixed groups: a hidden playlist can still be shown again',
      (tester) async {
    await pumpHome(tester, mix: true, hidden: ['p', 'q']);
    expect(find.text('Playlists'), findsOneWidget);
  });
}
