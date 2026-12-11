// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/box_in_use.dart';
import 'package:nox_iptv/services/user_activity.dart';

/// When the content update may run while VesperTV is on screen (owner,
/// 2026-12-10: "Playing = in use").
void main() {
  final now = DateTime(2026, 12, 10, 20);

  String? reason({
    bool player = false,
    bool multiview = false,
    bool music = false,
    bool recording = false,
    DateTime? lastInput,
  }) =>
      BoxInUse.reasonOf(
          player: player,
          multiview: multiview,
          music: music,
          recording: recording,
          lastInput: lastInput,
          now: now);

  test('nothing going on, no input known: not in use', () {
    expect(reason(), isNull);
  });

  test('each reason', () {
    expect(reason(player: true), 'player');
    expect(reason(multiview: true), 'multiview');
    expect(reason(music: true), 'music');
    expect(reason(recording: true), 'recording');
  });

  test('the remote in the last 30 minutes', () {
    expect(reason(lastInput: now.subtract(const Duration(minutes: 29))),
        'remote 29 min ago');
    expect(
        reason(lastInput: now.subtract(const Duration(minutes: 30))), isNull);
    expect(reason(lastInput: now.subtract(const Duration(hours: 5))), isNull);
  });

  test('the live state: hooks, Multiview count, the input clock', () {
    addTearDown(() {
      BoxInUse.playerOpen = null;
      BoxInUse.musicPlaying = null;
      BoxInUse.recordingNow = null;
      BoxInUse.multiviewOpen = 0;
      UserActivity.debugNote(null);
    });
    UserActivity.debugNote(null);
    expect(BoxInUse.current(now), isNull);
    BoxInUse.playerOpen = () => true;
    expect(BoxInUse.current(now), 'player');
    BoxInUse.playerOpen = () => false;
    BoxInUse.multiviewOpen = 1;
    expect(BoxInUse.current(now), 'multiview');
    BoxInUse.multiviewOpen = 0;
    BoxInUse.musicPlaying = () => true;
    expect(BoxInUse.current(now), 'music');
    BoxInUse.musicPlaying = () => false;
    BoxInUse.recordingNow = () => true;
    expect(BoxInUse.current(now), 'recording');
    BoxInUse.recordingNow = () => false;
    UserActivity.debugNote(now.subtract(const Duration(minutes: 3)));
    expect(BoxInUse.current(now), 'remote 3 min ago');
    UserActivity.debugNote(now.subtract(const Duration(minutes: 45)));
    expect(BoxInUse.current(now), isNull);
  });
}
