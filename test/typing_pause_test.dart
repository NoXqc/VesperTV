// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/utils/typing_pause.dart';
import 'package:nox_iptv/widgets/vesper_keyboard.dart';

/// Results follow the text once typing has rested: 1 s after the last remote
/// press on VesperTV's keyboard (arrows too), 1.5 s after the last letter on
/// a system keyboard; at once when emptied or down to one letter; never for
/// the cursor alone; the search key shows them at once (owner, 1261: "the
/// search filtering content as you type slows the input").
void main() {
  tearDown(() => TypingWait.debugKeyboard = null);

  const second = Duration(seconds: 1);

  testWidgets('system keyboard: 1.5 s after the last letter', (tester) async {
    TypingWait.debugKeyboard = false;
    final c = TextEditingController();
    var changes = 0;
    final pause = TypingPause(c, () => changes++)..listen();
    c.text = 's';
    c.text = 'sp';
    await tester.pump(const Duration(milliseconds: 1400));
    expect(changes, 0, reason: 'still waiting');
    expect(pause.text, '');
    c.text = 'spo'; // a letter: the wait starts again
    await tester.pump(const Duration(milliseconds: 1400));
    expect(changes, 0);
    await tester.pump(const Duration(milliseconds: 150));
    expect(changes, 1);
    expect(pause.text, 'spo');
    pause.dispose();
    c.dispose();
  });

  testWidgets('VesperTV keyboard: 1 s after the last press, arrows included',
      (tester) async {
    TypingWait.debugKeyboard = true;
    final c = TextEditingController();
    var changes = 0;
    final pause = TypingPause(c, () => changes++)..listen();
    c.text = 'sp';
    // The remote travels to the next letter: 0.5 s apart, arrows between.
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 500));
      VesperKeyboard.debugPress();
    }
    expect(changes, 0, reason: 'nothing runs while the remote travels');
    await tester.pump(const Duration(milliseconds: 900));
    expect(changes, 0);
    await tester.pump(const Duration(milliseconds: 150));
    expect(changes, 1);
    expect(pause.text, 'sp');
    // Presses after the results came do nothing.
    VesperKeyboard.debugPress();
    await tester.pump(second * 3);
    expect(changes, 1);
    pause.dispose();
    c.dispose();
  });

  testWidgets('cursor alone, emptied, one letter, the search key',
      (tester) async {
    TypingWait.debugKeyboard = false;
    final c = TextEditingController();
    var changes = 0;
    final pause = TypingPause(c, () => changes++)..listen();
    c.text = 'tmdb';
    pause.now();
    expect(pause.text, 'tmdb');
    expect(changes, 1);
    // The keyboard's ‹ ›: the cursor moves, the text doesn't.
    c.selection = const TextSelection.collapsed(offset: 1);
    await tester.pump(const Duration(seconds: 3));
    expect(changes, 1, reason: 'no rebuild for the cursor');
    // Down to one letter: the empty state at once, no search for it.
    c.text = 't';
    expect(changes, 2);
    expect(pause.text, '');
    await tester.pump(const Duration(seconds: 3));
    expect(changes, 2, reason: 'one letter never searches');
    // Its search key does, at any length.
    pause.now();
    expect(pause.text, 't');
    expect(changes, 3);
    // Emptied: at once.
    c.clear();
    expect(changes, 4);
    expect(pause.text, '');
    // A pending wait is cancelled by the search key.
    c.text = 'tm';
    pause.now();
    expect(changes, 5);
    await tester.pump(const Duration(seconds: 3));
    expect(changes, 5, reason: 'the timer was cancelled');
    pause.dispose();
    c.dispose();
  });
}
