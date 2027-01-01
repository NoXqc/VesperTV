import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/services/display_match.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'catchup_back_to_now_test.dart' show CuPlaylist, CuStorage, FakePlayer;

/// Settings > Playback > Frame rate & resolution > Only in full screen
/// (Discord suggestion, 2026-12-28): the small preview never switches the
/// TV, full screen does after about 2 seconds.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const display = MethodChannel('vespertv/display');
  const stats = MethodChannel('vespertv/stats');

  Channel channel(String id) => Channel(
        id: 'p::$id',
        rawId: id,
        playlistId: 'p',
        name: id,
        group: 'News',
        url: 'http://host:80/live/u/pw/$id.ts',
        streamId: id,
      );

  late PlaybackService playback;
  late CuPlaylist playlist;
  late List<String> asked;
  var fps = 50.0;

  Future<void> open({required bool onlyFull, bool rate = true}) async {
    SharedPreferences.setMockInitialValues({
      AppConstants.keyMatchFrameRate: rate,
      AppConstants.keyMatchResolution: !rate,
      AppConstants.keyMatchFullScreenOnly: onlyFull,
    });
    final storage = CuStorage();
    await storage.init();
    playlist = CuPlaylist(storage);
    playback = PlaybackService(storage, playlist)
      ..statsOf = ((_) async => null)
      ..createController = (url, {closedCaptionFile, httpHeaders = const {}}) =>
          FakePlayer(url, []);
  }

  setUp(() {
    asked = [];
    fps = 50;
    DisplayMatch.debugAndroid = true;
    messenger.setMockMessageHandler(
        'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
        (_) async => const StandardMessageCodec().encodeMessage([null]));
    messenger.setMockMethodCallHandler(
        stats,
        (_) async =>
            {'width': 1920, 'height': 1080, 'frameRate': fps, 'nowMs': 1});
    messenger.setMockMethodCallHandler(display, (call) async {
      asked.add(call.method == 'match'
          ? 'match ${(call.arguments as Map)['fps']}'
          : call.method);
      return '1920x1080 50.00 Hz';
    });
  });

  tearDown(() {
    playback.dispose();
    playlist.dispose();
    DisplayMatch.debugAndroid = null;
    messenger.setMockMethodCallHandler(stats, null);
    messenger.setMockMethodCallHandler(display, null);
  });

  Future<void> pass(WidgetTester tester, int ms) async {
    for (var i = 0; i < ms; i += 100) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// Starts [id] like a press does and lets its picture come.
  Future<void> play(WidgetTester tester, String id) async {
    final started = playback.play(channel(id));
    await pass(tester, 500);
    await started;
  }

  Future<void> end(WidgetTester tester) async {
    final stopped = playback.stop();
    await pass(tester, 500);
    await stopped;
    await tester.pump(const Duration(seconds: 90));
  }

  testWidgets('off: the preview switches the TV, full screen not again',
      (tester) async {
    await open(onlyFull: false);
    await play(tester, 'a');
    await pass(tester, 500);
    expect(asked, ['match 50.0']);
    playback.setFullscreenActive(true);
    await pass(tester, 4000);
    expect(asked, ['match 50.0']);
    playback.setFullscreenActive(false);
    await end(tester);
  });

  testWidgets('on: nothing in the preview, 2 s into full screen it switches',
      (tester) async {
    await open(onlyFull: true);
    await play(tester, 'a');
    await pass(tester, 8000);
    expect(asked, isEmpty);

    playback.setFullscreenActive(true);
    await pass(tester, 1800);
    expect(asked, isEmpty);
    await pass(tester, 600);
    expect(asked, ['match 50.0']);

    // Back in the preview, on this channel and on another one: the TV keeps
    // its mode.
    playback.setFullscreenActive(false);
    fps = 60;
    await play(tester, 'b');
    await pass(tester, 4000);
    expect(asked, ['match 50.0']);
    await end(tester);
    expect(asked, ['match 50.0', 'reset']);
  });

  testWidgets('on: channels skipped past in full screen never switch it',
      (tester) async {
    await open(onlyFull: true);
    playback.setFullscreenActive(true);
    for (final id in ['a', 'b', 'c']) {
      fps = id == 'c' ? 60 : 50;
      await play(tester, id);
      await pass(tester, 700);
    }
    expect(asked, isEmpty);
    await pass(tester, 3000);
    expect(asked, ['match 60.0']);
    playback.setFullscreenActive(false);
    await end(tester);
  });

  testWidgets('on: back in the preview before the 2 s = no switch',
      (tester) async {
    await open(onlyFull: true);
    await play(tester, 'a');
    playback.setFullscreenActive(true);
    await pass(tester, 1000);
    playback.setFullscreenActive(false);
    await pass(tester, 5000);
    expect(asked, isEmpty);
    // A quick second visit counts its own 2 s, once.
    playback.setFullscreenActive(true);
    await pass(tester, 500);
    playback.setFullscreenActive(false);
    playback.setFullscreenActive(true);
    await pass(tester, 4000);
    expect(asked, ['match 50.0']);
    playback.setFullscreenActive(false);
    await end(tester);
  });

  testWidgets('on: Match resolution alone follows the same rule',
      (tester) async {
    await open(onlyFull: true, rate: false);
    await play(tester, 'a');
    await pass(tester, 4000);
    expect(asked, isEmpty);
    playback.setFullscreenActive(true);
    await pass(tester, 3000);
    expect(asked, hasLength(1));
    playback.setFullscreenActive(false);
    await end(tester);
  });
}
