// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/screens/family_photos/family_film_wait.dart';

/// Look now over a film: it waits, and carries on afterwards.
void main() {
  late List<String> did;
  late bool playing, waits;
  late Object? player;
  late String id;

  setUp(() {
    did = [];
    playing = true;
    waits = true;
    player = Object();
    id = 'film';
  });

  FamilyFilm? film() => player == null
      ? null
      : (
          player: player!,
          id: id,
          waits: waits,
          playing: playing,
          pause: () async {
            did.add('pause');
            playing = false;
          },
          resume: () async {
            did.add('resume');
            playing = true;
          },
        );

  test('a film waits until the viewer is back', () async {
    final back = Completer<void>();
    final all = filmWaits(film, () => back.future);
    await Future<void>.delayed(Duration.zero);
    expect(did, ['pause']);
    back.complete();
    await all;
    expect(did, ['pause', 'resume']);
  });

  test('a live channel goes on', () async {
    waits = false;
    await filmWaits(film, () async {});
    expect(did, isEmpty);
  });

  test('a film that was paused already stays paused', () async {
    playing = false;
    await filmWaits(film, () async {});
    expect(did, isEmpty);
  });

  test('closed, changed or started again meanwhile: left alone', () async {
    await filmWaits(film, () async => player = null);
    expect(did, ['pause']);

    void setUpAgain() {
      did.clear();
      playing = true;
      player = Object();
      id = 'film';
    }

    setUpAgain();
    await filmWaits(film, () async => id = 'another');
    expect(did, ['pause']);
    setUpAgain();
    await filmWaits(film, () async => player = Object());
    expect(did, ['pause']);
    setUpAgain();
    await filmWaits(film, () async => playing = true);
    expect(did, ['pause']);
  });

  test('nothing plays: the photos open all the same', () async {
    player = null;
    var looked = false;
    await filmWaits(film, () async => looked = true);
    expect(looked, isTrue);
  });
}
