// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/utils/typing_pause.dart';

/// Results follow the text after a pause, at once when emptied, never for
/// the cursor alone (VesperTV's keyboard froze with Settings search,
/// Homatics 1260, 2026-12-10).
void main() {
  testWidgets('a pause, the cursor alone, emptied, now()', (tester) async {
    {
      final c = TextEditingController();
      var changes = 0;
      final pause = TypingPause(c, () => changes++)..listen();
      c.text = 's';
      c.text = 'sp';
      await tester.pump(const Duration(milliseconds: 100));
      expect(changes, 0, reason: 'still typing');
      expect(pause.text, '');
      await tester.pump(TypingPause.defaultDelay);
      expect(changes, 1);
      expect(pause.text, 'sp');
      // The keyboard's ‹ ›: the cursor moves, the text doesn't.
      c.selection = const TextSelection.collapsed(offset: 1);
      await tester.pump(const Duration(seconds: 1));
      expect(changes, 1, reason: 'no rebuild for the cursor');
      // Emptied: at once.
      c.clear();
      expect(changes, 2);
      expect(pause.text, '');
      // The search key within the pause.
      c.text = 'tmdb';
      pause.now();
      expect(pause.text, 'tmdb');
      expect(changes, 3);
      await tester.pump(const Duration(seconds: 1));
      expect(changes, 3, reason: 'the timer was cancelled');
      pause.dispose();
      c.dispose();
    }
  });
}
