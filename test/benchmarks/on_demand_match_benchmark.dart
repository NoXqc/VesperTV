// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

// flutter test test/benchmarks/on_demand_match_benchmark.dart
// The time On Demand's rows take to be found in a 280,000-movie catalog.
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/on_demand_match.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  test('280,000 movies, 900 wanted titles', () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final temp = await Directory.systemTemp.createTemp('vesper-ondemand-');
    final catalog = CatalogDatabase(databasePath: '${temp.path}/c.db');
    final random = Random(7);
    const words = [
      'night', 'the', 'house', 'of', 'love', 'war', 'last', 'king', 'blood', //
      'summer', 'girl', 'man', 'dark', 'city', 'river', 'lost', 'dream', 'fire',
      'dead', 'star', 'secret', 'life', 'moon', 'train', 'winter', 'queen'
    ];
    String title() => [
          for (var i = 0; i < 2 + random.nextInt(3); i++)
            words[random.nextInt(words.length)]
        ].join(' ');
    const tags = ['EN - ', '4K-EN - ', 'FR - ', '|AR| ', 'DE - ', ''];
    for (var c = 0; c < 140; c++) {
      await catalog.upsertVodCategory('p', 'C$c', [
        for (var i = 0; i < 2000; i++)
          Channel(
              id: 'p::xt_vod_${c * 2000 + i}',
              rawId: 'xt_vod_${c * 2000 + i}',
              playlistId: 'p',
              name: '${tags[random.nextInt(tags.length)]}${title()} '
                  '(${1980 + random.nextInt(46)})',
              group: 'C$c',
              url: 'http://example.test/movie/u/p/${c * 2000 + i}.mkv',
              onDemand: true)
      ]);
    }
    final wanted = <WantedTitle>[
      for (var i = 0; i < 900; i++)
        (
          title: title(),
          original: null,
          year: 1980 + random.nextInt(46),
          tmdb: '$i'
        )
    ];
    final names = WantedNames(wanted);
    final read = Stopwatch(), rough = Stopwatch(), exact = Stopwatch();
    final slowest = Stopwatch();
    var worst = 0;
    final ids = <int>[];
    var after = 0;
    while (true) {
      slowest
        ..reset()
        ..start();
      read.start();
      final page = await catalog.titleLines(['p'], after: after);
      read.stop();
      worst = max(worst, slowest.elapsedMilliseconds);
      if (page == null) break;
      after = page.last;
      rough.start();
      ids.addAll(roughMatches((page.lines, names)));
      rough.stop();
    }
    exact.start();
    final rows = await catalog.titlesAt(ids);
    final found = exactMatches((wanted, rows, 'en'));
    exact.stop();
    // ignore: avoid_print
    print('read ${read.elapsedMilliseconds} ms (slowest page $worst ms), '
        'rough ${rough.elapsedMilliseconds} ms (${ids.length} rows), '
        'exact ${exact.elapsedMilliseconds} ms, '
        '${found.where((c) => c.isNotEmpty).length} titles found');
    await catalog.close();
    await temp.delete(recursive: true);
  }, timeout: const Timeout(Duration(minutes: 10)));
}
