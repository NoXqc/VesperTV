// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/services/desktop_live_recovery.dart';

/// GitHub #78 (LOG-6TGFKM, Linux): the provider closed a live channel about
/// once a minute. The first "ended" reconnected; a later one logged
/// "playing again after try 1 (54.6 s, 0.1 s since it stopped)": the ended
/// stream's own last position, against the first reconnect's reopen time,
/// cancelled the reopen. The channel stayed stopped, and Play replayed the
/// minute mpv still had cached.
void main() {
  final channel = Channel(
    id: 'p::cmt',
    rawId: 'cmt',
    playlistId: 'p',
    name: 'CMT',
    group: 'US',
    url: 'http://example.invalid/live/u/p/1.ts',
  );

  testWidgets('a stream that ends again after a reconnect reconnects again',
      (tester) async {
    final savedOpen = DesktopLiveRecovery.reopenStream;
    final savedQuick = DesktopLiveRecovery.quickFirstReopenAfterEnd;
    final opened = <String>[];
    DesktopLiveRecovery.reopenStream = (_, c) async {
      opened.add(c.url);
    };
    DesktopLiveRecovery.quickFirstReopenAfterEnd = false;
    final player = _FakePlayer();
    final recovery = DesktopLiveRecovery.of(player);
    try {
      recovery.watch(channel);
      player.emitPosition(const Duration(seconds: 20));
      await tester.pump();
      expect(recovery.status.value, isNull);

      // The provider closed it and the cache played out.
      player.emitCompleted();
      await tester.pump();
      expect(recovery.status.value, isNotNull);
      await tester.pump(const Duration(seconds: 3));
      expect(opened, hasLength(1));
      // The reopened stream plays.
      player.emitPosition(const Duration(seconds: 2));
      await tester.pump();
      expect(recovery.status.value, isNull);

      // A minute later the provider closes it again; media_kit sends the
      // ended stream's last position just after.
      await tester.pump(const Duration(seconds: 60));
      player.emitCompleted();
      await tester.pump();
      player.emitPosition(const Duration(seconds: 50));
      await tester.pump();
      expect(recovery.status.value, isNotNull,
          reason: "the ended stream's position isn't playing again");
      await tester.pump(const Duration(seconds: 3));
      expect(opened, hasLength(2), reason: 'the second end reopens it too');
      player.emitPosition(const Duration(seconds: 2));
      await tester.pump();
      expect(recovery.status.value, isNull);
    } finally {
      recovery.stop();
      recovery.dispose();
      await player.close();
      DesktopLiveRecovery.reopenStream = savedOpen;
      DesktopLiveRecovery.quickFirstReopenAfterEnd = savedQuick;
    }
  });
}

/// A player with the streams and state the recovery reads (a real one
/// needs libmpv).
class _FakePlayer implements Player {
  Duration _position = Duration.zero;
  bool _completed = false;
  final _completedEvents = StreamController<bool>.broadcast();
  final _positionEvents = StreamController<Duration>.broadcast();
  late final _FakeStream _stream =
      _FakeStream(_completedEvents.stream, _positionEvents.stream);

  void emitCompleted() {
    _completed = true;
    _completedEvents.add(true);
  }

  void emitPosition(Duration position) {
    _position = position;
    _completed = false;
    _positionEvents.add(position);
  }

  Future<void> close() async {
    await _completedEvents.close();
    await _positionEvents.close();
  }

  @override
  PlayerStream get stream => _stream;

  @override
  PlayerState get state =>
      _FakeState(position: _position, completed: _completed);

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeStream implements PlayerStream {
  _FakeStream(this.completed, this.position);

  @override
  final Stream<bool> completed;

  @override
  final Stream<Duration> position;

  @override
  Stream<bool> get buffering => const Stream<bool>.empty();

  @override
  Stream<String> get error => const Stream<String>.empty();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeState implements PlayerState {
  _FakeState({required this.position, required this.completed});

  @override
  final Duration position;

  @override
  final bool completed;

  @override
  bool get buffering => false;

  @override
  bool get playing => !completed;

  @override
  Duration get duration => Duration.zero;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
