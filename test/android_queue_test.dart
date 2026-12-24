import 'dart:async';
import 'dart:collection';

// ignore: depend_on_referenced_packages
import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/perf_diagnostics.dart';
import 'package:nox_iptv/services/slow_calls.dart';
import 'package:video_player_android/src/messages.g.dart';
import 'package:video_player_android/src/one_at_a_time.dart';
import 'package:video_player_android/video_player_android.dart';

/// Owner's Homatics, build 1420 (2026-12-23): "Skipped 183 frames", "Live
/// pause state 6330ms". No thread was blocked: Android runs all of Flutter's
/// waiting work before each single message of its own, and the player's
/// questions (the position 10 times a second, answered or not) piled up in
/// front of the menus' next frame. Now a repeated question is never asked
/// again before its answer.
class _HeldApi extends VideoPlayerInstanceApi {
  _HeldApi() : super(messageChannelSuffix: '7');

  final positions = <Completer<int>>[];
  final buffers = <Completer<int>>[];
  final log = <String>[];

  @override
  Future<int> getCurrentPosition() {
    log.add('position');
    positions.add(Completer<int>());
    return positions.last.future;
  }

  @override
  Future<int> getBufferedPosition() {
    log.add('buffered');
    buffers.add(Completer<int>());
    return buffers.last.future;
  }

  @override
  Future<void> seekTo(int position) async => log.add('seek $position');
}

/// Android's main thread as Dart shares it: each turn runs all of Flutter's
/// waiting work (here one piece of [pieceMs] while Dart is busy), then ONE
/// message of Android's (`MessageQueue.next` -> `nativePollOnce`, AOSP 14).
class _Loop {
  _Loop(this.time);
  final FakeAsync time;
  final Queue<void Function()> android = Queue();

  /// Runs for [length] and returns how long each message posted by [frameAt]
  /// waited for its turn.
  List<int> run(
      {required Duration length,
      required int pieceMs,
      required List<int> frameAt}) {
    final waits = <int>[];
    final frames = Queue.of(frameAt);
    int now() => time.elapsed.inMilliseconds;
    while (now() < length.inMilliseconds) {
      final from = now();
      time.elapse(Duration(milliseconds: pieceMs));
      while (frames.isNotEmpty && frames.first <= now()) {
        final due = frames.removeFirst();
        // Android's own frame stands in line like everything else.
        android.add(() => waits.add(now() - due));
      }
      if (android.isNotEmpty) android.removeFirst()();
      time.flushMicrotasks();
      if (now() == from) time.elapse(const Duration(milliseconds: 1));
    }
    return waits;
  }
}

void main() {
  AndroidVideoPlayer playerWith(_HeldApi api,
          {Stream<PlatformVideoEvent> events = const Stream.empty()}) =>
      AndroidVideoPlayer(
        playerApiProvider: (_) => api,
        videoEventStreamProvider: (_) => events,
      )..ensurePlayerInitialized(
          7, const VideoPlayerTextureViewState(textureId: 7));

  group('the player\'s position', () {
    test('one question at a time; everyone gets its answer', () async {
      final api = _HeldApi();
      final player = playerWith(api);
      final answers = [for (var i = 0; i < 40; i++) player.getPosition(7)];
      expect(api.log, ['position'], reason: 'was 40 messages in the queue');
      api.positions.single.complete(1234);
      expect(await Future.wait(answers),
          List.filled(40, const Duration(milliseconds: 1234)));

      // Answered: the next one is a new question, as before.
      final next = player.getPosition(7);
      expect(api.log, ['position', 'position']);
      api.positions.last.complete(1334);
      expect(await next, const Duration(milliseconds: 1334));
    });

    test('whoever waited and asks again sends a new question', () async {
      final api = _HeldApi();
      final player = playerWith(api);
      final again = player.getPosition(7).then((_) => player.getPosition(7));
      api.positions.single.complete(1);
      await pumpEventQueue();
      expect(api.positions, hasLength(2));
      api.positions.last.complete(2);
      expect(await again, const Duration(milliseconds: 2));
    });

    test('after a seek: asked behind it, never the place before', () async {
      final api = _HeldApi();
      final player = playerWith(api);
      final before = player.getPosition(7);
      unawaited(player.seekTo(7, const Duration(seconds: 90)));
      final after = player.getPosition(7);
      expect(api.log, ['position', 'seek 90000', 'position']);
      api.positions.first.complete(1000);
      api.positions.last.complete(90000);
      expect(await before, const Duration(seconds: 1));
      expect(await after, const Duration(seconds: 90));
      // The old answer didn't end the new question early.
    });

    test('an error reaches whoever asked, and the next one asks again',
        () async {
      final api = _HeldApi();
      final player = playerWith(api);
      final a = player.getPosition(7);
      final b = player.getPosition(7);
      unawaited(expectLater(a, throwsStateError));
      unawaited(expectLater(b, throwsStateError));
      api.positions.single.completeError(StateError('gone'));
      await pumpEventQueue();
      final c = player.getPosition(7);
      expect(api.positions, hasLength(2));
      api.positions.last.complete(5);
      expect(await c, const Duration(milliseconds: 5));
    });

    test('a question that never comes back is given up', () async {
      var now = 0;
      final asked = <Completer<int>>[];
      final q = OneAtATime<int>(() {
        asked.add(Completer<int>());
        return asked.last.future;
      }, nowMs: () => now);
      unawaited(q.ask());
      now = 9999;
      unawaited(q.ask());
      expect(asked, hasLength(1));
      expect(q.waiting, isTrue);
      now = 10000;
      expect(q.waiting, isFalse);
      final late = q.ask();
      expect(asked, hasLength(2));
      // The lost one turns up after all: it doesn't end the new question.
      asked.first.complete(1);
      await pumpEventQueue();
      expect(q.waiting, isTrue);
      asked.last.complete(2);
      expect(await late, 2);
      expect(q.waiting, isFalse);
    });
  });

  test('how much is buffered: asked every second, not again while unanswered',
      () {
    fakeAsync((time) {
      final api = _HeldApi();
      final events = StreamController<PlatformVideoEvent>();
      playerWith(api, events: events.stream);
      events.add(InitializationEvent(
          duration: 0, width: 1920, height: 1080, rotationCorrection: 0));
      time.flushMicrotasks();
      time.elapse(const Duration(seconds: 6));
      expect(api.buffers, hasLength(1), reason: 'was 6');
      api.buffers.single.complete(100);
      for (var i = 0; i < 3; i++) {
        time.elapse(const Duration(seconds: 1));
        api.buffers.last.complete(200 + i);
        time.flushMicrotasks();
      }
      expect(api.buffers, hasLength(4), reason: 'answered: every second');
      events.close();
      time.flushMicrotasks();
    });
  });

  test('the menus\' next frame no longer waits behind a pile of questions', () {
    // What plays asks Android: the position every 100 ms; the buffer, Live
    // pause and the freeze guard every second (the guard was already one at a
    // time). Dart is busy for 10 s in pieces of 200 ms (the log's 100-250).
    List<int> frames({required bool oneAtATime}) {
      late List<int> waits;
      fakeAsync((time) {
        final loop = _Loop(time);
        Future<int> android() {
          final answer = Completer<int>();
          loop.android.add(() => answer.complete(0));
          return answer.future;
        }

        void poll(Duration every, {bool? guarded}) {
          final q = OneAtATime<int>(android,
              nowMs: () => time.elapsed.inMilliseconds);
          Timer.periodic(
              every, (_) => (guarded ?? oneAtATime) ? q.ask() : android());
        }

        poll(const Duration(milliseconds: 100));
        poll(const Duration(seconds: 1));
        poll(const Duration(seconds: 1));
        poll(const Duration(seconds: 1), guarded: true);
        waits = loop.run(
            length: const Duration(seconds: 10),
            pieceMs: 200,
            frameAt: [1000, 2500, 4000]);
      });
      return waits;
    }

    // As on the box: 1-5 s, longer the longer Dart is busy.
    final before = frames(oneAtATime: false);
    // The third never came in the 10 s.
    expect(before, hasLength(2));
    expect(before.last, greaterThan(3000));

    final now = frames(oneAtATime: true);
    expect(now, hasLength(3));
    expect(now.every((ms) => ms <= 1000), isTrue, reason: '$now');
  });

  group('Send log', () {
    late List<String> lines;
    late DebugPrintCallback print;
    setUp(() {
      lines = [];
      print = debugPrint;
      debugPrint = (m, {wrapWidth}) => lines.add(m ?? '');
      SlowCalls.debugDisarm();
      SlowCalls.takeBusy();
    });
    tearDown(() {
      debugPrint = print;
      SlowCalls.debugDisarm();
    });

    test('a slow call says where its time went; a quick one says nothing',
        () async {
      expect(
          await PerfDiagnostics.timedCall('quick', () async => 1,
              detail: (_, __) => fail('not asked')),
          1);
      expect(lines, isEmpty);
      final answer = await PerfDiagnostics.timedCall(
          'x', () => Future.delayed(const Duration(milliseconds: 130), () => 7),
          detail: (a, ms) => 'answer $a after ${ms >= 100}');
      expect(answer, 7);
      expect(lines.single,
          matches(RegExp(r'^SlowCall: x \d+ms \(answer 7 after true\)$')));
      lines.clear();
      await expectLater(
          PerfDiagnostics.timedCall<int>(
              'y',
              () => Future.delayed(const Duration(milliseconds: 130),
                  () => throw StateError('no'))),
          throwsStateError);
      expect(lines.single, matches(RegExp(r'^SlowCall: y \d+ms$')));
    });

    test('a long wait in the queue names the Dart work it stood behind',
        () async {
      void work(int ms) {
        final sw = Stopwatch()..start();
        while (sw.elapsedMilliseconds < ms) {}
      }

      Future<void> twoPieces() => runZoned(() async {
            for (var i = 0; i < 2; i++) {
              final fired = Completer<void>();
              Timer(Duration.zero, () {
                work(80);
                fired.complete();
              });
              await fired.future;
            }
          },
              zoneSpecification: const ZoneSpecification(
                run: SlowCalls.run,
                runUnary: SlowCalls.runUnary,
                runBinary: SlowCalls.runBinary,
                registerCallback: SlowCalls.registerCallback,
                registerUnaryCallback: SlowCalls.registerUnaryCallback,
                registerBinaryCallback: SlowCalls.registerBinaryCallback,
                createTimer: SlowCalls.createTimer,
              ));

      await twoPieces();
      final first = SlowCalls.takeBusy();
      expect(first.count, 2);
      expect(first.ms, inInclusiveRange(160, 400));
      expect(first.by, isEmpty, reason: 'names cost: only after a long wait');
      expect(SlowCalls.takeBusy().count, 0, reason: 'a new window');

      PerfDiagnostics.queueWaited(300);
      expect(SlowCalls.armed, isFalse);
      PerfDiagnostics.queueWaited(3388);
      expect(SlowCalls.armed, isTrue);
      await twoPieces();
      final busy = SlowCalls.takeBusy();
      expect(busy.by, hasLength(1));
      expect(
          busy.by.single,
          matches(RegExp(
              r'^timer android_queue_test\.dart:\d+ main\..* \d+ms x2$')));

      expect(PerfDiagnostics.queueLine(699, busy), isNull);
      expect(
          PerfDiagnostics.queueLine(
              3388, (count: 31, ms: 5120, by: ['a 2100ms x14', 'b 900ms x3'])),
          'AndroidQueue: a call waited 3388ms for its turn; Dart work of '
          '50ms+ in these 10 s: 31, 5120ms in all [a 2100ms x14, b 900ms x3]');
    });
  });
}
