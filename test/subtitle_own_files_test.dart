import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/media_subtitle.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/subtitle_tracks.dart';
import 'package:nox_iptv/widgets/player_controls.dart';
import 'package:nox_iptv/widgets/tv_menu_tile.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player_hdr/video_player_hdr.dart';

/// The subtitle files a title brings along (a media server's beside the
/// video) are in the player's Subtitles with the file's own tracks, not only
/// under Search online subtitles (GitHub #83).
class _Controller extends VideoPlayerHdrController {
  _Controller(this.id) : super.networkUrl(Uri.parse('https://nas/v.mkv')) {
    value = const VideoPlayerHdrValue(
        duration: Duration(minutes: 40),
        position: Duration(minutes: 5),
        isInitialized: true,
        size: Size(1920, 1080));
  }
  final int id;
  @override
  int get textureId => id;
  @override
  bool isVideoTrackSupportAvailable() => false;
  @override
  bool isAudioTrackSupportAvailable() => false;
}

Channel _episode(int n) => Channel(
      id: 'hub::arc_ep_src1_$n',
      rawId: 'arc_ep_src1_$n',
      playlistId: 'hub',
      name: 'Episode $n',
      group: 'Show',
      seriesName: 'Show',
      url: 'https://nas/$n.mkv',
      subtitles: [
        MediaSubtitle(
            url: 'https://nas/$n.dan.srt',
            language: 'dan',
            name: 'Episode $n.dan.srt'),
        MediaSubtitle(
            url: 'https://nas/$n.x.srt', name: 'Episode $n.commentary.srt'),
      ],
    );

void main() {
  const bridge = MethodChannel('vespertv/subtitles');
  late StorageService storage;
  late PlaybackService playback;

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    storage = StorageService();
    await storage.init();
    playback =
        PlaybackService(storage, PlaylistManager(storage, CatalogDatabase()));
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            bridge,
            (call) async => call.method == 'getTextTracks'
                ? [
                    {'group': 1, 'track': 0, 'language': 'eng'},
                  ]
                : null);
  });

  tearDown(() {
    SubtitleTracks.externalFor.value = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(bridge, null);
  });

  final asked = <String>[];
  final client = MockClient((r) async {
    asked.add('${r.url}');
    return http.Response(
        '1\n00:00:01,000 --> 00:10:00,000\nHej\n', 200,
        headers: {'content-type': 'text/plain; charset=utf-8'});
  });

  Future<void> pump(WidgetTester tester, _Controller controller,
      {bool active = true}) async {
    tester.view.physicalSize = const Size(412, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MultiProvider(
      providers: [
        Provider.value(value: storage),
        ChangeNotifierProvider.value(value: AppPreferences(storage)),
        ChangeNotifierProvider.value(value: playback),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: PlayerControls(
              insetForSystemBars: true,
              touchLayout: true,
              showActions: true,
              active: active,
              controller: controller,
              title: 'Episode',
              channelId: 'c',
              isLive: false,
              onToggleMore: () {},
            ),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
  }

  Future<void> open(WidgetTester tester) async {
    if (find.text('Audio & subtitles').evaluate().isNotEmpty) {
      await tester.tap(find.text('Audio & subtitles'));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.text('Subtitles').last);
    await tester.pumpAndSettle();
  }

  bool ticked(WidgetTester tester, String title) => find
      .descendant(
          of: find.widgetWithText(TvMenuTile, title),
          matching: find.byIcon(Icons.check_circle))
      .evaluate()
      .isNotEmpty;

  testWidgets('listed with the tracks, picked, ticked, kept for the show',
      (tester) async {
    await http.runWithClient(() async {
      final first = _Controller(71);
      playback.currentChannel = _episode(1);
      await pump(tester, first);
      await open(tester);
      expect(find.text('English'), findsOneWidget);
      expect(find.text('Dansk'), findsOneWidget);
      expect(find.text('Episode 1.dan.srt'), findsOneWidget);
      // No language said: the file's name.
      expect(find.text('Episode 1.commentary.srt'), findsOneWidget);
      expect(find.text('Search online subtitles'), findsNothing,
          reason: 'no add-on is on');
      expect(ticked(tester, 'Off'), isTrue);

      await tester.tap(find.text('Dansk'));
      await tester.pumpAndSettle();
      expect(asked, ['https://nas/1.dan.srt']);
      expect(SubtitleTracks.externalFor.value, 71);
      expect(storage.getOnlineSubtitleLangs(), isEmpty,
          reason: 'not an online pick');

      await open(tester);
      expect(ticked(tester, 'Dansk'), isTrue);
      expect(ticked(tester, 'Off'), isFalse);
      expect(find.text('Dansk'), findsOneWidget, reason: 'not twice');
      await tester.tap(find.text('Dansk'));
      await tester.pumpAndSettle();
      expect(asked, hasLength(1), reason: 'already on');

      // The next episode: its own Danish file, with no add-on on.
      final next = _Controller(72);
      final applied = await SubtitleTracks.applyForSeries(
          storage, _episode(2), next);
      expect(applied, isTrue);
      expect(asked.last, 'https://nas/2.dan.srt');
      expect(SubtitleTracks.externalFor.value, 72);
      expect(tester.takeException(), isNull);
    }, () => client);
  });

  // Seen on a phone, 2026-12-29: the bar hides after 6 s, also behind the
  // open menu, and its pill went back to the first page: the button that
  // waited for the pick was gone, and nothing happened.
  testWidgets('picked after the bar has hidden behind the menu',
      (tester) async {
    await http.runWithClient(() async {
      final controller = _Controller(73);
      playback.currentChannel = _episode(3);
      await pump(tester, controller);
      await open(tester);
      await pump(tester, controller, active: false);
      await tester.tap(find.text('Dansk'));
      await tester.pumpAndSettle();
      expect(SubtitleTracks.externalFor.value, 73);
      // The next time the bar shows: the first pill.
      await pump(tester, controller);
      expect(find.text('Audio & subtitles'), findsOneWidget);
    }, () => client);
  });
}
