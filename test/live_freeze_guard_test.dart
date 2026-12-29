import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/live_freeze_guard.dart';

void main() {
  late int frames;
  late int height;
  late bool resting;
  late int buffered;
  late int? bytes;
  late bool playing;
  late bool buffering;
  late String key;
  late bool watched;
  late List<String> actions;
  late DateTime now;
  late LiveFreezeGuard guard;

  setUp(() {
    frames = 0;
    height = 1080;
    resting = false;
    buffered = 15000;
    bytes = null;
    playing = true;
    buffering = false;
    key = 'p1|ch1';
    watched = true;
    actions = [];
    now = DateTime(2026, 11, 24, 18);
    guard = LiveFreezeGuard(
      target: () => watched
          ? (
              player: Object(),
              key: key,
              channel: 'ch1',
              playing: playing,
              buffering: buffering
            )
          : null,
      stats: (_) async => {
        'rendered': frames,
        'height': height,
        'resting': resting,
        'bufferedMs': buffered,
        if (bytes != null) 'bytes': bytes,
      },
      nudge: () async => actions.add('nudge'),
      reload: () async => actions.add('reload'),
      clock: () => now,
    );
  });

  /// One poll; [moving] = 25 new frames since the last.
  Future<void> poll({bool moving = false}) async {
    if (moving) frames += 25;
    await guard.tick();
  }

  Future<void> playFor(int seconds) async {
    for (var i = 0; i < seconds; i++) {
      await poll(moving: true);
    }
  }

  test('stuck with the sound on: Pause/Play, then one reload', () async {
    await playFor(3);
    await poll();
    await poll();
    expect(actions, isEmpty);
    await poll();
    expect(actions, ['nudge']);
    await poll();
    await poll();
    await poll();
    expect(actions, ['nudge', 'reload']);
    // Still stuck after the reload: nothing more until it moves.
    for (var i = 0; i < 6; i++) {
      await poll();
    }
    expect(actions, ['nudge', 'reload']);
  });

  test('a picture resting under Sports Trak is not stuck, and has time to '
      'come back', () async {
    await playFor(3);
    resting = true;
    for (var i = 0; i < 60; i++) {
      await poll();
    }
    resting = false;
    // Back within its extra seconds.
    for (var i = 0; i < 5; i++) {
      await poll();
    }
    expect(actions, isEmpty);
    await playFor(3);
    expect(actions, isEmpty);
    // Watched as before from there.
    await poll();
    await poll();
    await poll();
    expect(actions, ['nudge']);
  });

  test('a picture that never comes back after the rest is still helped',
      () async {
    await playFor(3);
    resting = true;
    await poll();
    resting = false;
    for (var i = 0; i < 7; i++) {
      await poll();
    }
    expect(actions, ['nudge']);
  });

  test('Pause/Play that helps: no reload, and a later freeze starts over',
      () async {
    await playFor(3);
    for (var i = 0; i < 3; i++) {
      await poll();
    }
    expect(actions, ['nudge']);
    await playFor(5);
    for (var i = 0; i < 3; i++) {
      await poll();
    }
    expect(actions, ['nudge', 'nudge']);
  });

  test('never while paused, waiting for data, with little buffered or no video',
      () async {
    await playFor(3);
    playing = false;
    for (var i = 0; i < 5; i++) {
      await poll();
    }
    playing = true;
    buffering = true;
    for (var i = 0; i < 5; i++) {
      await poll();
    }
    buffering = false;
    buffered = 400;
    for (var i = 0; i < 5; i++) {
      await poll();
    }
    buffered = 15000;
    height = 0;
    for (var i = 0; i < 5; i++) {
      await poll();
    }
    watched = false;
    for (var i = 0; i < 5; i++) {
      await poll();
    }
    expect(actions, isEmpty);
  });

  test('not before the channel showed a picture; a new channel starts over',
      () async {
    for (var i = 0; i < 6; i++) {
      await poll();
    }
    expect(actions, isEmpty, reason: 'no frame yet (starting / radio)');
    await playFor(3);
    key = 'p1|ch2';
    for (var i = 0; i < 6; i++) {
      await poll();
    }
    expect(actions, isEmpty, reason: 'the new channel showed nothing yet');
  });

  test('at most two reloads in five minutes', () async {
    Future<void> freeze() async {
      await playFor(2);
      for (var i = 0; i < 6; i++) {
        await poll();
      }
    }

    await freeze();
    await freeze();
    await freeze();
    expect(actions.where((a) => a == 'reload'), hasLength(2));
    expect(actions.where((a) => a == 'nudge'), hasLength(3));
    now = now.add(const Duration(minutes: 6));
    await freeze();
    expect(actions.where((a) => a == 'reload'), hasLength(3));
  });

  test('stuck waiting while data keeps coming: one reload', () async {
    // ESPN News, 110 s behind live: one track silent, the player buffering
    // for good with 0.2 s buffered while the connection delivered.
    bytes = 0;
    await playFor(3);
    buffered = 200;
    buffering = true;
    for (var i = 0; i < 9; i++) {
      bytes = bytes! + 300 * 1024;
      await poll();
    }
    expect(actions, isEmpty);
    bytes = bytes! + 300 * 1024;
    await poll();
    expect(actions, ['reload']);
    // Still stuck after it: nothing more until the picture moves.
    for (var i = 0; i < 20; i++) {
      bytes = bytes! + 300 * 1024;
      await poll();
    }
    expect(actions, ['reload']);
  });

  test('no picture and no data (network down) is left to the reconnect',
      () async {
    bytes = 5 * 1024 * 1024;
    await playFor(3);
    buffered = 0;
    buffering = true;
    for (var i = 0; i < 25; i++) {
      await poll();
    }
    expect(actions, isEmpty);
  });

  test('a counter that starts over (reused player) is not a freeze', () async {
    await playFor(3);
    frames = 0;
    await poll();
    await playFor(3);
    expect(actions, isEmpty);
  });

  // Reddit, Fire TV Cube, LOG-HJ9DVR, 2026-12-29: "Channel just keeps
  // repeating same thing over n over". The provider's stream lost a piece,
  // the picture stood still, and the restart from the device's own copy began
  // at the keyframe before it: 259 times in 30 minutes.
  group('a bad spot in the copy', () {
    /// A copy with keyframes at [keys] (seconds) whose picture stands still
    /// from each of [spots] until the next keyframe, while the sound (and so
    /// the position) goes on.
    late List<int> keys;
    late List<int> spots;
    late int pos;
    late bool copy;

    Future<void> second() async {
      final key = keys.lastWhere((k) => k <= pos);
      if (!spots.any((s) => s >= key && s <= pos)) frames += 25;
      pos++;
      now = now.add(const Duration(seconds: 1));
      await guard.tick();
    }

    setUp(() {
      keys = [for (var k = 0; k <= 400; k += 10) k];
      pos = 0;
      copy = true;
      guard = LiveFreezeGuard(
        target: () => (
          player: Object(),
          key: 'p1|ch1',
          channel: 'ch1',
          playing: true,
          buffering: false
        ),
        stats: (_) async =>
            {'rendered': frames, 'height': 1080, 'bufferedMs': 60000},
        nudge: () async {
          actions.add('back');
          pos = keys.lastWhere((k) => k <= pos);
        },
        skipAhead: () async {
          if (!copy) return false;
          actions.add('past');
          pos = keys.firstWhere((k) => k > pos);
          return true;
        },
        reload: () async => actions.add('reload'),
        nudgeReconnects: () => !copy,
        clock: () => now,
      );
    });

    test('goes back once, then on past it', () async {
      spots = [24];
      for (var i = 0; i < 90; i++) {
        await second();
      }
      expect(actions, ['back', 'past']);
      expect(pos, greaterThan(80));
    });

    test('another one much later is a first freeze again', () async {
      spots = [24, 124];
      for (var i = 0; i < 160; i++) {
        await second();
      }
      expect(actions, ['back', 'past', 'back', 'past']);
    });

    test('bad spots all the way: reloads, at most two', () async {
      spots = [for (var s = 4; s < 400; s += 10) s];
      for (var i = 0; i < 200; i++) {
        await second();
      }
      expect(actions.take(6), ['back', 'past', 'past', 'past', 'past', 'reload']);
      expect(actions.where((a) => a == 'reload'), hasLength(2));
    });

    test('Live pause & rewind off: Pause/Play each time, as before', () async {
      copy = false;
      spots = [24];
      for (var i = 0; i < 60; i++) {
        await second();
      }
      expect(actions.toSet(), {'back'});
    });
  });
}
