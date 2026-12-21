// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

// ignore: depend_on_referenced_packages
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/pulse_picture_watch.dart';

void main() {
  final mpv = Object(), aether = Object();
  PulsePlayerLook at(int seconds,
          {Object? player,
          bool playing = true,
          bool buffering = false,
          int? width = 1920,
          bool refused = false}) =>
      (
        player: player ?? mpv,
        playing: playing,
        buffering: buffering,
        width: width,
        position: Duration(seconds: seconds),
        refused: refused
      );
  final opening = at(0, buffering: true, width: null);

  void run(void Function(FakeAsync t, void Function(PulsePlayerLook) shows,
          PulsePictureWatch watch, List<String> said)
      body) {
    fakeAsync((t) {
      var now = at(100);
      final said = <String>[];
      final watch = PulsePictureWatch(
          look: () => now,
          onPicture: () => said.add('picture'),
          onFailed: () => said.add('failed'));
      body(t, (l) => now = l, watch, said);
      watch.stop();
      expect(t.pendingTimers, isEmpty);
    });
  }

  test('the old picture never counts, the new one does, once', () {
    run((t, shows, watch, said) {
      watch.asked();
      for (var i = 0; i < 6; i++) {
        shows(at(100 + i ~/ 3));
        t.elapse(const Duration(milliseconds: 300));
      }
      expect(said, isEmpty);
      shows(opening);
      t.elapse(const Duration(milliseconds: 600));
      shows(at(0));
      t.elapse(const Duration(seconds: 20));
      expect(said, ['picture']);
      expect(watch.waiting, isFalse);
    });
  });

  test('a start too quick to be seen opening: the position went back', () {
    run((t, shows, watch, said) {
      watch.asked();
      shows(at(1));
      t.elapse(const Duration(milliseconds: 200));
      expect(said, ['picture']);
    });
  });

  test('another player (AetherEngine) with a picture is the new channel', () {
    run((t, shows, watch, said) {
      watch.asked();
      shows(at(500, player: aether));
      t.elapse(const Duration(milliseconds: 200));
      expect(said, ['picture']);
    });
  });

  test('nothing in 12 s: failed, once', () {
    run((t, shows, watch, said) {
      watch.asked();
      shows(opening);
      t.elapse(const Duration(seconds: 11));
      expect(said, isEmpty);
      t.elapse(const Duration(seconds: 30));
      expect(said, ['failed']);
    });
  });

  test('the old picture staying for good is a failure too', () {
    run((t, shows, watch, said) {
      watch.asked();
      t.elapse(const Duration(seconds: 13));
      expect(said, ['failed']);
    });
  });

  test('refused by the provider: at once', () {
    run((t, shows, watch, said) {
      watch.asked();
      shows(opening);
      t.elapse(const Duration(seconds: 1));
      expect(said, isEmpty);
      shows(at(0, playing: false, width: null, refused: true));
      t.elapse(const Duration(milliseconds: 200));
      expect(said, ['failed']);
    });
  });

  test('after a refused channel the next one gets its own time', () {
    run((t, shows, watch, said) {
      final dead = at(0, playing: false, width: null, refused: true);
      shows(dead);
      watch.asked();
      t.elapse(const Duration(seconds: 1));
      expect(said, isEmpty, reason: 'the refusal is the one before');
      shows(opening);
      t.elapse(const Duration(seconds: 1));
      shows(at(1));
      t.elapse(const Duration(milliseconds: 300));
      expect(said, ['picture']);
    });
  });

  test('asked again before an answer: only the last one counts', () {
    run((t, shows, watch, said) {
      watch.asked();
      shows(opening);
      t.elapse(const Duration(seconds: 10));
      watch.asked();
      t.elapse(const Duration(seconds: 10));
      expect(said, isEmpty);
      shows(at(1));
      t.elapse(const Duration(seconds: 5));
      expect(said, ['picture']);
    });
  });

  test('sound only: a channel without a picture plays after 2 s', () {
    run((t, shows, watch, said) {
      watch.asked();
      shows(opening);
      t.elapse(const Duration(milliseconds: 300));
      shows(at(1, width: null));
      t.elapse(const Duration(milliseconds: 300));
      expect(said, isEmpty);
      shows(at(3, width: null));
      t.elapse(const Duration(milliseconds: 300));
      expect(said, ['picture']);
    });
  });
}
