import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/epg_program.dart';
import 'package:nox_iptv/l10n/l10n.dart';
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
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

final _a = Channel(
  id: 'p::a.ca',
  rawId: 'a.ca',
  playlistId: 'p',
  name: 'V Sport UHD',
  group: 'Sports',
  url: 'http://host:80/live/u/pw/21.ts',
);
final _b = Channel(
    id: 'p::b.ca',
    rawId: 'b.ca',
    playlistId: 'p',
    name: 'BBC One London',
    group: 'Sports',
    url: 'http://host:80/live/u/pw/22.ts');

class _Playlist extends PlaylistManager {
  _Playlist(StorageService storage) : super(storage, CatalogDatabase());
  @override
  List<Channel> get channels => [_a, _b];
  @override
  List<M3uGroup> get tvGroups => [
        M3uGroup(title: 'Sports', playlistId: 'p', channels: [_a, _b])
      ];
  final _list = [_a, _b];
  @override
  List<Channel> visibleChannels(
          {String? playlistId, String? groupTitle, required String category}) =>
      _list;
  @override
  bool isPlaylistEnabled(String playlistId) => true;
  @override
  List<Channel> catchupLiveChannels() => const [];
}

class _Epg extends EpgService {
  _Epg(super.storage);
  @override
  List<EpgProgram> getPrograms(String channelId) => const [];
}

class _Platform extends VideoPlayerPlatform {
  @override
  Future<void> init() async {}
  @override
  Widget buildView(int id) => const SizedBox();
  @override
  Future<void> dispose(int id) async {}
}

/// "Now playing" on the channel playing in the Timeline guide's channel
/// column (owner, 2026-12-10): a tag + a faint fill and a bar on the row,
/// moving with the playing channel, never overlapping the other corner
/// items.
class _Playback extends PlaybackService {
  _Playback(super.storage, super.playlist);

  void playing(Channel? c) {
    currentChannel = c;
    notifyListeners();
  }
}

String get _tagText => tr('Now playing').toUpperCase();

void main() {
  setUp(() {
    final previousPlatform = VideoPlayerPlatform.instance;
    VideoPlayerPlatform.instance = _Platform();
    addTearDown(() => VideoPlayerPlatform.instance = previousPlatform);
    addTearDown(() => L10n.code = 'en');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMessageHandler(
        'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
        (_) async => const StandardMessageCodec().encodeMessage([null]));
    messenger.setMockMethodCallHandler(
        const MethodChannel('vespertv/stats'), (_) async => null);
  });

  Future<_Playback> pumpHome(WidgetTester tester,
      {bool logosOnly = false, bool compact = false, Channel? playing}) async {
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
    prefs.isTelevision = true;
    prefs.guideViewMode = 'timeline';
    prefs.guideFullVideo = false;
    if (logosOnly) prefs.setGuideLogosOnly(true);
    if (compact) prefs.setUiSize('compact');
    final playlist = _Playlist(storage);
    final playback = _Playback(storage, playlist);
    playback.currentChannel = playing;
    final epg = _Epg(storage);
    final viewers = ViewerProfileService(storage, playlist, playback);
    await tester.pumpWidget(MultiProvider(
        providers: [
          Provider.value(value: storage),
          ChangeNotifierProvider.value(value: prefs),
          ChangeNotifierProvider<PlaylistManager>.value(value: playlist),
          ChangeNotifierProvider<PlaybackService>.value(value: playback),
          ChangeNotifierProvider<EpgService>.value(value: epg),
          ChangeNotifierProvider.value(value: viewers),
          ChangeNotifierProvider(create: (_) => ArchiveService(storage)),
        ],
        child: MaterialApp(
            navigatorObservers: [appRouteObserver],
            home: const TvHomeScreen())));
    await tester.pumpAndSettle();
    final tabFocus = Focus.of(tester.element(find.text('TV')));
    await tester.tap(find.text('Sports'));
    await tester.pumpAndSettle();
    tabFocus.requestFocus();
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 16));
    addTearDown(() async {
      playback.currentChannel = null;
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
    return playback;
  }

  /// The channel's name in the guide's channel column (the playing one is
  /// also the preview's title).
  Finder nameOf(String name) => find.descendant(
      of: find.byWidgetPredicate(
          (w) => w is GuideChannelName && w.channel.name == name),
      matching: find.text(name));

  /// The tag sits in the row of [name] (rows are 64 px tall).
  bool tagInRowOf(WidgetTester tester, String name) {
    final tag = find.text(_tagText);
    if (tag.evaluate().length != 1) return false;
    final dy = (tester.getCenter(tag).dy - tester.getCenter(nameOf(name)).dy);
    return dy.abs() < 32;
  }

  testWidgets('only the playing channel wears the tag, and it moves',
      (tester) async {
    final playback = await pumpHome(tester, playing: _a);
    expect(find.text(_tagText), findsOneWidget);
    expect(tagInRowOf(tester, 'V Sport UHD'), isTrue);

    playback.playing(_b);
    await tester.pump();
    expect(find.text(_tagText), findsOneWidget);
    expect(tagInRowOf(tester, 'BBC One London'), isTrue,
        reason: 'the tag follows the zap');

    playback.playing(null);
    await tester.pump();
    expect(find.text(_tagText), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('nothing playing: no tag', (tester) async {
    await pumpHome(tester);
    expect(find.text(_tagText), findsNothing);
    expect(find.text('V Sport UHD'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a long translation scales down in the narrow columns',
      (tester) async {
    final playback = await pumpHome(tester, logosOnly: true);
    // The channel column (its search button spans it, less 4 px each side).
    final search =
        tester.getRect(find.bySemanticsLabel('Search channels').first);
    L10n.code = 'fr';
    expect(_tagText, 'EN COURS DE LECTURE');
    playback.playing(_a);
    await tester.pump();
    expect(find.text(_tagText), findsOneWidget);
    expect(tester.takeException(), isNull, reason: 'Logos only, 136 px');
    expect(tester.getRect(find.text(_tagText)).right,
        lessThanOrEqualTo(search.right + 4),
        reason: 'inside the column');
  });

  testWidgets('a long translation in the Compact UI column', (tester) async {
    final playback = await pumpHome(tester, compact: true);
    L10n.code = 'fr';
    playback.playing(_b);
    await tester.pump();
    expect(find.text(_tagText), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
