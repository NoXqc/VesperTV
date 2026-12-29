// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/epg_program.dart';
import 'package:nox_iptv/utils/channel_names.dart';
import 'package:nox_iptv/utils/live_search.dart';
import 'package:nox_iptv/utils/title_search.dart';

/// A search over every channel of every playlist (owner's Homatics,
/// 2026-12-29: Search in hidden groups on, "VesperTV isn't responding").
void main() {
  List<Channel> many(int n) => [
        for (var i = 0; i < n; i++)
          Channel(
              id: 'p::$i',
              rawId: 'c$i.ca',
              playlistId: 'p',
              name: switch (i % 5) {
                0 => 'US: ESPN $i 4K',
                1 => 'UK | Sky Sports Main Event ᵁᴴᴰ $i',
                2 => 'TSN+ ${i % 90}: NO EVENT',
                3 => 'QC: Télé-Québec HD $i',
                _ => 'CA| TSN ${i % 9} HD',
              },
              group: 'G${i % 300}',
              url: 'http://host:80/live/u/pw/$i.ts')
      ];

  test('in slices, with the names from another isolate: the same answers',
      () async {
    final all = many(6000);
    final names = ChannelNames();
    await names.prepare(all);
    for (final (q, slotsLast, limit) in [
      ('tsn', true, null),
      ('tsn', false, 150),
      ('tele quebec', true, null),
      ('main sky', true, 40),
      ('nothing at all', true, null),
    ]) {
      final search = TitleSearch(q);
      final now = ChannelNames()
          .rankNow(all, search, slotsLast: slotsLast, limit: limit);
      final later = await names.rank(all, search,
          slotsLast: slotsLast, limit: limit, stale: () => false);
      expect(later!.map((c) => c.id), now.map((c) => c.id), reason: q);
    }
  });

  test('best match first, event slots last, the list\'s order within one', () {
    final all = many(20);
    final found = ChannelNames()
        .rankNow(all, TitleSearch('tsn'), slotsLast: true)
        .map((c) => c.rawId)
        .toList();
    expect(found, [
      for (final i in [4, 9, 14, 19, 2, 7, 12, 17]) 'c$i.ca'
    ]);
  });

  test('other work gets its turn while a long list is searched', () async {
    final all = many(40000);
    var turns = 0;
    final timer =
        Timer.periodic(const Duration(milliseconds: 1), (_) => turns++);
    final found = await ChannelNames().rank(all, TitleSearch('tsn'),
        slotsLast: true, stale: () => false);
    timer.cancel();
    expect(found, isNotEmpty);
    expect(turns, greaterThan(5));
  });

  test('typed on: the old search stops', () async {
    final all = many(40000);
    final names = ChannelNames();
    await names.prepare(all);
    expect(
        await names.rank(all, TitleSearch('tsn'),
            slotsLast: true, stale: () => true),
        isNull);
  });

  test('a renamed channel is folded again', () {
    final names = ChannelNames();
    final c = many(1).single;
    expect(names.of(c).$1.joined, 'usespn04k');
    c.nameOverride = 'Mine';
    expect(names.of(c).$1.joined, 'mine');
  });

  test('programmes land on the first channel of their guide channel', () async {
    final all = many(3000);
    final at = DateTime(2026, 12, 29, 20);
    EpgProgram on(String id) => EpgProgram(
        channelId: id,
        title: 'Hockey $id',
        start: at,
        stop: at.add(const Duration(hours: 1)));
    final found = await LiveSearchMatcher.matchProgrammes(
        [on('C2999.CA'), on('gone'), on('c5.ca')], all);
    expect(found!.map((f) => f.$2.rawId), ['c2999.ca', 'c5.ca']);
  });
}
