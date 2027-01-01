// flutter test test/benchmarks/live_search_benchmark.dart
// Live TV search's first letter over every channel (owner's Homatics,
// 2026-12-29: Search in hidden groups on, the app stopped answering).
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/services/channel_name_events.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/utils/live_search.dart';
import 'package:nox_iptv/utils/title_search.dart';

List<Channel> bench(int n, String tag) => [
      for (var i = 0; i < n; i++)
        Channel(
            id: 'p$tag::$i',
            rawId: 'c$i.ca',
            epgKey: i % 3 == 0 ? 'network${i % 900}.ca' : null,
            playlistId: 'p$tag',
            name: switch (i % 6) {
              0 => 'US: ESPN $i 4K',
              1 => 'UK | Sky Sports Main Event ᵁᴴᴰ $i',
              2 => 'NBA ${i % 90}: Nuggets vs. Pacers @ 7 Nov 04:58 PM ET',
              3 => 'TSN+ ${i % 90}: NO EVENT',
              4 => 'FR| CANAL+ CINÉMA FHD ${i % 50}',
              _ => 'QC: Télé-Québec HD $i',
            },
            group: 'G${i % 300}',
            url: 'http://host:80/live/u/pw/$i.ts')
    ];

void main() {
  test('live search', () async {
    for (final c in bench(3000, 'warm')) {
      (c.epgId, isEventSlotName(c.name));
    }
    for (final n in [30000, 90000]) {
      final all = bench(n, '$n');
      int ms(void Function() f) {
        final sw = Stopwatch()..start();
        f();
        return sw.elapsedMilliseconds;
      }

      final m = LiveSearchMatcher();
      void each(void Function(Channel) f) {
        for (final c in all) {
          f(c);
        }
      }

      final fold = ms(() => each((c) => TitleSearch.prepare(c.name)));
      final slot = ms(() => each((c) => isEventSlotName(c.name)));
      final first = ms(() => m.rankChannels(all, 'ts'));
      final second = ms(() => m.rankChannels(all, 'tsn'));
      final epg = ms(() => each((c) => normalizeEpgId(c.epgId)));
      final epg2 = ms(() => each((c) => normalizeEpgId(c.epgId)));
      // Now: the longest the UI thread is held, first search and the next.
      final fresh = bench(n, 'fresh$n');
      final later = LiveSearchMatcher();
      final gap = Stopwatch()..start();
      var longest = 0;
      final timer = Timer.periodic(const Duration(milliseconds: 1), (_) {
        if (gap.elapsedMilliseconds > longest) {
          longest = gap.elapsedMilliseconds;
        }
        gap.reset();
      });
      final whole = Stopwatch()..start();
      await later.rankLater(fresh, 'ts', stale: () => false);
      final firstLater = whole.elapsedMilliseconds;
      final firstHold = longest;
      longest = 0;
      whole.reset();
      await later.rankLater(fresh, 'tsn', stale: () => false);
      final nextLater = whole.elapsedMilliseconds;
      timer.cancel();
      // ignore: avoid_print
      print('$n channels: fold $fold, slot $slot; first search $first, '
          'second $second; guide ids $epg, again $epg2 ms\n'
          '  in slices: first $firstLater (held $firstHold), '
          'next $nextLater (held $longest) ms');
    }
  });
}
