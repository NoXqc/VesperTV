// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/video_window.dart';

/// VesperTV in a window: full screen while a video plays, then the window
/// again (GitHub #87).
void main() {
  late List<String> did;
  late VideoWindow window;
  Completer<void>? slow;

  setUp(() {
    did = [];
    slow = null;
    Future<void> say(String what) async {
      did.add(what);
      await slow?.future;
    }

    window = VideoWindow(enter: () => say('enter'), leave: () => say('leave'))
      ..windowed = true;
  });

  test('off: a video leaves the window alone', () async {
    window.opened('a');
    window.closed('a');
    await window.settled;
    expect(did, isEmpty);
  });

  test('F11 in a video, and the window again when it closes', () async {
    window.opened('a');
    window.toggle();
    await window.settled;
    expect(did, ['enter']);
    window.closed('a');
    await window.settled;
    expect(did, ['enter', 'leave']);
    // Remembered: the next video opens that way, F11 ends it.
    window.opened('b');
    await window.settled;
    expect(did, ['enter', 'leave', 'enter']);
    window.toggle();
    await window.settled;
    expect(did, ['enter', 'leave', 'enter', 'leave']);
    window.closed('b');
    await window.settled;
    expect(did, hasLength(4));
  });

  test('a player that replaces another keeps it full screen', () async {
    window.wanted.value = true;
    window.opened('a');
    window.opened('b');
    window.closed('a');
    await window.settled;
    expect(did, ['enter']);
  });

  test('closed while the window still moves: left right after', () async {
    slow = Completer<void>();
    window.wanted.value = true;
    window.opened('a');
    window.closed('a');
    expect(did, ['enter']);
    slow!.complete();
    await window.settled;
    expect(did, ['enter', 'leave']);
  });

  test('VesperTV itself in full screen: nothing to do', () async {
    window.windowed = false;
    window.wanted.value = true;
    window.opened('a');
    await window.settled;
    expect(did, isEmpty);
    window.windowed = true;
    await window.settled;
    expect(did, ['enter']);
  });

  test('a window that refuses is not asked again and again', () async {
    final stubborn = VideoWindow(
        enter: () async => throw StateError('no'), leave: () async {})
      ..windowed = true
      ..wanted.value = true
      ..opened('a');
    await stubborn.settled;
    stubborn.closed('a');
    await stubborn.settled;
  });
}
