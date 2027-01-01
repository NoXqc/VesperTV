import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/epg_program.dart';
import 'package:nox_iptv/models/m3u_group.dart';
import 'package:nox_iptv/screens/tv_home_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/viewer_profile_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:nox_iptv/utils/tablet_preview.dart';
import 'package:provider/provider.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/utils/route_observer.dart';
import 'package:shared_preferences/shared_preferences.dart';

class GuidePlaylist extends PlaylistManager {
  GuidePlaylist(StorageService storage) : super(storage, CatalogDatabase());

  final live = Channel(
      id: 'p::one',
      rawId: 'one',
      playlistId: 'p',
      name: 'Test channel',
      group: 'Test group',
      url: 'https://example.com/live');

  @override
  List<Channel> get channels => [live];

  @override
  List<M3uGroup> get tvGroups => [
        M3uGroup(title: 'Test group', playlistId: 'p', channels: [live])
      ];

  @override
  List<Channel> visibleChannels(
          {String? playlistId, String? groupTitle, required String category}) =>
      [live];
}

class GuideEpg extends EpgService {
  GuideEpg(super.storage);

  @override
  List<EpgProgram> getPrograms(String channelId) => [];
}

const _player = ValueKey('guide-small-player');

void main() {
  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
            'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
            (_) async => const StandardMessageCodec().encodeMessage([null]));
  });

  Future<void> pumpHome(WidgetTester tester, Size size,
      {bool television = false}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({AppConstants.keyShowClock: false});
    final storage = StorageService();
    await storage.init();
    final prefs = AppPreferences(storage);
    await prefs.init();
    prefs.isTelevision = television;
    prefs.guideViewMode = 'timeline';
    prefs.guideFullVideo = false;
    final playlist = GuidePlaylist(storage);
    final playback = PlaybackService(storage, playlist);
    final epg = GuideEpg(storage);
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
    await tester.pump(const Duration(seconds: 16));
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      playback.dispose();
      viewers.dispose();
      playlist.dispose();
      prefs.dispose();
      epg.dispose();
      await tester.pump();
    });
  }

  // Width x height of the small player with the groups open, then folded.
  const tablets = {
    'iPad 11 on its side': (Size(1194, 834), Size(494, 278)),
    'iPad 11 upright': (Size(834, 1194), Size(483, 272)),
    'iPad 13 on its side': (Size(1366, 1024), Size(606, 341)),
    'iPad 13 upright': (Size(1024, 1366), Size(673, 379)),
    'iPad mini on its side': (Size(1133, 744), Size(440, 248)),
    'iPad mini upright': (Size(744, 1133), Size(392, 221)),
    'Android tablet on its side': (Size(1280, 800), Size(472, 266)),
    'Android tablet upright': (Size(800, 1280), Size(449, 253)),
    'open foldable': (Size(840, 750), Size(444, 250)),
  };
  for (final MapEntry(:key, :value) in tablets.entries) {
    testWidgets('$key: the small player is a third of the screen, 16:9',
        (tester) async {
      await pumpHome(tester, value.$1);
      await tester.tap(find.text('TV').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Test group'));
      await tester.pumpAndSettle();
      final folded = tester.getSize(find.byKey(_player));
      expect(folded, value.$2);
      expect(folded.width / folded.height, closeTo(16 / 9, 0.02));
      // Nothing moves up or down when the groups open again.
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      final open = tester.getSize(find.byKey(_player));
      expect(open, value.$2);
      expect(tester.takeException(), isNull);
    },
        variant: const TargetPlatformVariant(
            {TargetPlatform.android, TargetPlatform.iOS}));
  }

  testWidgets('on-screen keyboard: the small player gives its room back',
      (tester) async {
    await pumpHome(tester, const Size(1194, 834));
    await tester.tap(find.text('Test group'));
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byKey(_player)).height, 278);
    tester.view.viewInsets = const FakeViewPadding(bottom: 420);
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byKey(_player)).height, lessThan(175));
    tester.view.viewInsets = FakeViewPadding.zero;
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byKey(_player)).height, 278);
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('a TV box and a phone on its side keep theirs', (tester) async {
    // Half the row while the tabs are open, as ever.
    await pumpHome(tester, const Size(960, 540), television: true);
    expect(tester.getSize(find.byKey(_player)), const Size(253, 160));
    await tester.pumpWidget(const SizedBox.shrink());
    await pumpHome(tester, const Size(1280, 720), television: true);
    expect(tester.getSize(find.byKey(_player)), const Size(284, 160));
    await tester.pumpWidget(const SizedBox.shrink());
    await pumpHome(tester, const Size(844, 390));
    expect(tester.getSize(find.byKey(_player)).height, 100);
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  test('never smaller than a TV box has it', () {
    expect(TabletPreview.height(const Size(600, 600), columns: 336), 160);
    expect(TabletPreview.fit(278, 300), 160);
    expect(TabletPreview.fit(278, 760), 278);
  });
}
