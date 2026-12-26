import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/services/growing_recording.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/recording_service.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

/// A player whose place and events the test sets.
class _Video extends VideoPlayerPlatform {
  final events = StreamController<VideoEvent>.broadcast(sync: true);
  final seeks = <Duration>[];
  final created = <DataSource>[];
  Duration position = Duration.zero;
  int paused = 0;

  @override
  Future<void> init() async {}
  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async {
    created.add(options.dataSource);
    return 7;
  }

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) => events.stream;
  @override
  Future<void> dispose(int playerId) async {}
  @override
  Future<void> play(int playerId) async {}
  @override
  Future<void> pause(int playerId) async => paused++;
  @override
  Future<void> setLooping(int playerId, bool looping) async {}
  @override
  Future<void> setVolume(int playerId, double volume) async {}
  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}
  @override
  Future<void> setMixWithOthers(bool mixWithOthers) async {}
  @override
  Future<void> setPreventsDisplaySleepDuringVideoPlayback(
      int playerId, bool prevents) async {}
  @override
  Future<Duration> getPosition(int playerId) async => position;
  @override
  Future<void> seekTo(int playerId, Duration to) async {
    seeks.add(to);
    position = to;
  }

  @override
  Widget buildView(int playerId) => const SizedBox.expand();
}

RecordingEntry _entry(String id,
        {RecState state = RecState.recording,
        String kind = '',
        String path = '/data/rec/Game.ts'}) =>
    RecordingEntry(
        id: id,
        title: 'Game',
        league: '',
        gameKey: '',
        leagueId: '',
        gameStart: DateTime(2026, 12, 24, 20),
        startAt: DateTime(2026, 12, 24, 20),
        endAt: DateTime(2026, 12, 24, 23),
        channelId: 'p::1',
        channelName: 'One',
        playlistId: 'p',
        url: 'http://provider/1.ts',
        path: path,
        state: state,
        kind: kind,
        bytes: 1000);

Duration _s(num seconds) => Duration(milliseconds: (seconds * 1000).round());

void main() {
  const stats = MethodChannel('vespertv/stats');
  late _Video video;

  /// What the native side answers: (still recording, length in ms), or null
  /// = a file it doesn't follow.
  (bool, int)? answer;
  var asked = 0;
  final players = <int>{};

  setUp(() {
    video = _Video();
    answer = (true, 100000);
    asked = 0;
    final previous = VideoPlayerPlatform.instance;
    VideoPlayerPlatform.instance = video;
    addTearDown(() => VideoPlayerPlatform.instance = previous);
    final messenger =
        TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(stats, (call) async {
      if (call.method != 'recordingLength') return null;
      players.add((call.arguments as Map)['playerId'] as int);
      asked++;
      final a = answer;
      return a == null ? null : {'growing': a.$1, 'ms': a.$2};
    });
    addTearDown(() => messenger.setMockMethodCallHandler(stats, null));
    addTearDown(() => RecordingService.instance.debugSetItems(const []));
  });

  Future<GrowingRecordingController> open(WidgetTester tester,
      {int nativeMs = 100000}) async {
    final c = GrowingRecordingController(Uri.file('/data/rec/Game.ts'),
        httpHeaders: const {GrowingRecording.header: '/data/rec/Game.ts'});
    final ready = c.initialize();
    await tester.pump();
    video.events.add(VideoEvent(
        eventType: VideoEventType.initialized,
        duration: Duration(milliseconds: nativeMs),
        size: const Size(1280, 720)));
    await tester.pump(const Duration(milliseconds: 200));
    await ready;
    return c;
  }

  group('which recordings', () {
    Map<String, String> hint(RecordingEntry r) {
      RecordingService.instance.debugSetItems([r]);
      return GrowingRecording.withHint(
          const {'A': 'b'}, RecordingService.instance.channelFor(r));
    }

    test('one that still records says which file it is', () {
      expect(hint(_entry('a')),
          {'A': 'b', GrowingRecording.header: '/data/rec/Game.ts'});
      const smb = 'smb://nas/Recordings/Émission.ts';
      expect(hint(_entry('a', path: smb))[GrowingRecording.header], smb);
    });

    test('anything else plays as before', () {
      for (final r in [
        _entry('a', state: RecState.done),
        _entry('a', state: RecState.stopped),
        _entry('a', kind: 'catchup'),
        _entry('a', kind: 'download'),
        _entry('a', path: '/data/rec/Movie.mkv'),
      ]) {
        expect(hint(r), {'A': 'b'}, reason: '${r.state} ${r.kind} ${r.path}');
      }
      // Moved to the device by the recorder since the list was shown.
      final old = RecordingService.instance.channelFor(_entry('a'));
      RecordingService.instance
          .debugSetItems([_entry('a', path: '/other/Game.ts')]);
      expect(GrowingRecording.withHint(const {}, old), isEmpty);
      // A channel.
      expect(
          GrowingRecording.withHint(
              const {},
              Channel(
                  id: 'p::1',
                  rawId: '1',
                  playlistId: 'p',
                  name: 'One',
                  group: '',
                  url: 'http://provider/1.ts')),
          isEmpty);
    });

    test('only on Android', () {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      expect(hint(_entry('a')), {'A': 'b'});
    });
  });

  testWidgets('streamController opens it at the address it was given',
      (tester) async {
    const headers = {GrowingRecording.header: 'smb://nas/a.ts'};
    for (final (url, uri) in [
      ('/data/rec/Émission 1.ts', Uri.file('/data/rec/Émission 1.ts')),
      (
        'http://127.0.0.1:4000/f/a.ts',
        Uri.parse('http://127.0.0.1:4000/f/a.ts')
      ),
    ]) {
      final c = streamController(url, httpHeaders: headers);
      expect(c, isA<GrowingRecordingController>());
      expect(c.dataSource, uri.toString());
      expect(c.httpHeaders, headers);
    }
    expect(streamController('/data/rec/a.ts'),
        isNot(isA<GrowingRecordingController>()));
  });

  testWidgets('the length follows the recording', (tester) async {
    final c = await open(tester);
    expect(c.value.duration, _s(100));
    answer = (true, 101000);
    await tester.pump(const Duration(seconds: 1));
    expect(c.value.duration, _s(101));
    // Paused too.
    answer = (true, 130000);
    await tester.pump(const Duration(seconds: 1));
    expect(c.value.duration, _s(130));
    expect(players, {7});
    unawaited(c.dispose());
  });

  testWidgets('a length that is not known yet is waited for', (tester) async {
    answer = (true, 0);
    final c = GrowingRecordingController(Uri.file('/data/rec/Game.ts'));
    var ready = false;
    unawaited(c.initialize().then((_) => ready = true));
    await tester.pump();
    video.events.add(VideoEvent(
        eventType: VideoEventType.initialized,
        duration: Duration.zero,
        size: const Size(1280, 720)));
    await tester.pump(const Duration(milliseconds: 50));
    expect(ready, isFalse);
    answer = (true, 60000);
    await tester.pump(const Duration(milliseconds: 1100));
    expect(ready, isTrue);
    expect(c.value.duration, _s(60));
    unawaited(c.dispose());
  });

  testWidgets('waiting for the recorder is not the end', (tester) async {
    final c = await open(tester);
    await c.play();
    // The picture reached the newest part.
    video.position = _s(100);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(milliseconds: 100));
    expect(c.value.isCompleted, isFalse);
    expect(c.value.position, _s(100));
    expect(c.value.duration, greaterThan(_s(100)));
    // Play doesn't start over.
    video.seeks.clear();
    await c.play();
    expect(video.seeks, isEmpty);
    unawaited(c.dispose());
  });

  testWidgets('a skip past the end lands just before it', (tester) async {
    final c = await open(tester);
    await c.seekTo(_s(1000));
    expect(video.seeks, [_s(92)]);
    // Again: nothing newer to show.
    await c.seekTo(_s(100));
    expect(video.seeks, [_s(92)]);
    // Back always works.
    await c.seekTo(_s(80));
    await c.seekTo(_s(-5));
    expect(video.seeks, [_s(92), _s(80), Duration.zero]);
    unawaited(c.dispose());
  });

  test('where a skip lands', () {
    Duration? at(num position, num target, num end) => GrowingRecording.landing(
        position: _s(position), target: _s(target), end: _s(end));
    expect(at(0, 50, 100), _s(50));
    expect(at(0, 95, 100), _s(92));
    expect(at(95, 97, 100), isNull);
    expect(at(97, 94, 100), _s(94));
    // Only just started.
    expect(at(1, 3, 5), isNull);
    expect(at(0, 3, 5), isNull);
    expect(at(3, 1, 5), _s(1));
  });

  testWidgets('it ends once the recording has, at its real length',
      (tester) async {
    final c = await open(tester);
    await c.play();
    video.position = _s(119);
    answer = (true, 120000);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(milliseconds: 100));
    expect(c.value.isCompleted, isFalse);
    // Stopped and read to its last sample.
    video.position = _s(120.4);
    answer = (false, 120440);
    video.events.add(VideoEvent(eventType: VideoEventType.completed));
    await tester.pump(const Duration(milliseconds: 50));
    expect(c.value.isCompleted, isTrue);
    expect(c.value.duration, _s(120.44));
    expect(c.value.position, _s(120.44));
    expect(video.seeks, [_s(120.44)]);
    // From then on a file like any other.
    final before = asked;
    await tester.pump(const Duration(seconds: 3));
    expect(asked, before);
    await c.seekTo(_s(118));
    expect(video.seeks.last, _s(118));
    unawaited(c.dispose());
  });

  testWidgets('a recording that ends while it is watched keeps its length',
      (tester) async {
    final c = await open(tester);
    answer = (false, 104000);
    await tester.pump(const Duration(seconds: 1));
    expect(c.growing, isFalse);
    expect(c.value.duration, _s(104));
    await c.seekTo(_s(103));
    expect(video.seeks, [_s(103)]);
    final before = asked;
    await tester.pump(const Duration(seconds: 3));
    expect(asked, before);
    unawaited(c.dispose());
  });

  testWidgets('a player that does not follow it: an ordinary file',
      (tester) async {
    answer = null;
    final c = await open(tester, nativeMs: 90000);
    expect(c.growing, isFalse);
    expect(c.value.duration, _s(90));
    await c.seekTo(_s(200));
    expect(video.seeks, [_s(90)]);
    expect(asked, 1);
    unawaited(c.dispose());
  });

  testWidgets('nothing is asked once it is closed', (tester) async {
    final c = await open(tester);
    unawaited(c.dispose());
    final before = asked;
    await tester.pump(const Duration(seconds: 3));
    expect(asked, before);
  });
}
