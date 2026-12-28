// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/playlist_like.dart';
import 'package:nox_iptv/utils/like_key.dart';
import 'package:nox_iptv/utils/like_slot.dart';

LikeChannel ch(String id, String name, String group,
        {String? shown,
        String? stream,
        String? guide,
        bool hidden = false,
        bool event = false,
        bool own = false}) =>
    LikeChannel(
        id: id,
        name: shown ?? name,
        source: name,
        group: group,
        stream: stream,
        guide: guide,
        hidden: hidden,
        event: event,
        own: own);

({LikePlan clean, LikePlan keep}) plan(List<LikeChannel> a, List<LikeChannel> b,
    {Set<String> aHidden = const {},
    Set<String> bHidden = const {},
    Map<String, String> pairs = const {},
    Map<String, List<String>> told = const {},
    bool suggest = false}) {
  List<LikeGroup> groups(List<LikeChannel> l, Set<String> hidden) => [
        for (final t in {
          for (final c in l)
            if (!c.own) c.group
        })
          LikeGroup(t, hidden: hidden.contains(t))
      ];
  return planLike(LikeInput(
      a: a,
      b: b,
      aGroups: groups(a, aHidden),
      bGroups: groups(b, bHidden),
      pairs: pairs,
      groups: told,
      suggest: suggest));
}

void main() {
  group('LikeKey', () {
    test('tags, quality and spelling do not count', () {
      final keys = [
        LikeKey.of('CA: TSN1 FHD'),
        LikeKey.of('|CA| TSN 1 ᶠᴴᴰ'),
        LikeKey.of('TSN 01 (CA)'),
        LikeKey.of('TSN 1 HEVC | CA'),
        LikeKey.of('QC: TSN 1 60 FPS'),
        LikeKey.of('TSN 1', groupRegion: LikeKey.regionOf('Canada Sports')),
      ];
      for (final k in keys) {
        expect((k.region, k.base), ('CA', '1 tsn'), reason: k.base);
      }
      expect(keys[0].rank, 4);
      expect(keys[1].rank, 4);
      expect(keys[2].quality, '');
    });

    test('countries by name, in group titles too', () {
      for (final (title, code) in const [
        ('United States 2', 'US'),
        ('United Kingdom', 'UK'),
        ('Norway 6', 'NO'),
        ('Romania', 'RO'),
        ('Danmark sport', 'DK'),
        ('South Korea', 'KR'),
        ('Entertainment', null),
        ('Georgia', null), // a country and a US state
      ]) {
        expect(LikeKey.regionOf(title), code, reason: title);
      }
      expect(LikeKey.of('TLC UK HD').region, 'UK');
      expect(LikeKey.of('TLC UK HD').loose, LikeKey.of('UK: TLC').loose);
    });

    test('a tag is taken off once; a name that starts like one is kept', () {
      expect(LikeKey.of('IN: IND 24').base, '24 ind');
      expect(LikeKey.of('US: CAN TV36').base, contains('can'));
      final can = LikeKey.of('CAN TV36', groupRegion: 'US');
      expect((can.region, can.base), ('US', LikeKey.of('US: CAN TV36').base));
      expect(LikeKey.of('USA Network').base, 'network usa');
      expect(LikeKey.of('US: USA NETWORK FHD').base, 'network usa');
    });

    test('what tells channels apart stays', () {
      String base(String n) => LikeKey.of(n).base;
      expect(base('ESPN+'), isNot(base('ESPN')));
      expect(base('ESPN+'), base('ESPN Plus'));
      expect(base('US: HBO West'), isNot(base('US: HBO')));
      expect(base('TSN 1'), isNot(base('TSN 2')));
      expect(LikeKey.of('NFL Network').loose, LikeKey.of('NFL TV').loose);
      expect(LikeKey.noiseFits(LikeKey.of('NFL Network'), LikeKey.of('NFL TV')),
          isFalse);
      // Nothing left but a number: never "loosely the same".
      expect(LikeKey.of('France 24').loose, '');
      // Other alphabets are letters too.
      expect(LikeKey.of('AR: الجزيرة HD').base, isNotEmpty);
    });

    test('A\'s name with the copy\'s own quality', () {
      expect(LikeKey.nameWithQuality('TSN 1 4K', 'hd'), 'TSN 1 HD');
      expect(LikeKey.nameWithQuality('TSN 1 [FHD]', ''), 'TSN 1');
      expect(LikeKey.nameWithQuality('CA | RDS ᴴᴰ', 'fhd'), 'CA | RDS FHD');
      expect(LikeKey.nameWithQuality('4K', 'hd'), '4K');
    });
  });

  test('names, groups, order; the rest is hidden or follows', () {
    final a = [
      ch('a1', 'RDS', 'Canada Sports'),
      ch('a2', 'TSN 1', 'Canada Sports'),
      ch('a3', 'TSN 2', 'Canada Sports'),
      ch('a4', 'CNN', 'USA News'),
      ch('a5', 'Fox News', 'USA News'),
    ];
    final b = [
      ch('b1', 'CA: TSN 1 FHD', 'CA| SPORTS'),
      ch('b2', 'CA: TSN 1 SD', 'CA| SPORTS'),
      ch('b3', 'CA: TSN2 FHD', 'CA| SPORTS'),
      ch('b4', 'CA: RDS HD', 'CA| SPORTS'),
      ch('b5', 'CA: FISHING', 'CA| SPORTS'),
      ch('b6', 'UK: SKY NEWS', 'UK| NEWS'),
      ch('b7', 'US: FOX NEWS HD', 'US| NEWS'),
      ch('b8', 'US: CNN HD', 'US| NEWS'),
      ch('b9', 'UK: CNN HD', 'UK| NEWS'),
    ];
    final p = plan(a, b);
    final clean = p.clean;
    expect((clean.found, clean.wanted), (5, 5));
    expect(clean.groupNames,
        {'CA| SPORTS': 'Canada Sports', 'US| NEWS': 'USA News'});
    expect(clean.groupOrder, ['Canada Sports', 'USA News']);
    expect(clean.order['Canada Sports'], ['b4', 'b1', 'b3']);
    expect(clean.order['USA News'], ['b8', 'b7']);
    expect(clean.names, {
      'b4': 'RDS',
      'b1': 'TSN 1',
      'b3': 'TSN 2',
      'b8': 'CNN',
      'b7': 'Fox News',
    });
    // The SD copy stays a backup, the rest of the group is hidden, a group
    // A has nothing of is hidden whole.
    expect(clean.hide, {'b2', 'b5'});
    expect(clean.backups['b1'], ['b2']);
    expect(clean.hideGroups, {'UK| NEWS'});
    expect(clean.leftGroups, {'UK| NEWS': 2});
    expect(clean.hidden, 4);
    expect(clean.moves, isEmpty);

    final keep = p.keep;
    expect(keep.hide, isEmpty);
    expect(keep.hideGroups, isEmpty);
    expect(keep.hidden, 0);
    // The copy right after its channel; what A doesn't have follows.
    expect(keep.order['Canada Sports'], ['b4', 'b1', 'b2', 'b3']);
  });

  test('a channel A keeps elsewhere moves; a new group is made', () {
    final a = [
      ch('a1', 'CNN', 'News'),
      ch('a2', 'BBC News', 'News'),
      ch('a3', 'Sky News', 'News'),
      ch('a4', 'Discovery', 'Docs'),
    ];
    final b = [
      ch('b1', 'CNN', 'NEWS'),
      ch('b2', 'BBC News', 'NEWS'),
      for (var i = 0; i < 400; i++) ch('m$i', 'Some Channel $i x', 'MIX'),
      ch('b3', 'Sky News', 'MIX'),
      ch('b4', 'Discovery Channel', 'MIX'),
    ];
    final p = plan(a, b);
    expect(p.clean.groupNames, {'NEWS': 'News'});
    expect(p.clean.moves, {'b3': 'News', 'b4': 'Docs'});
    expect(p.clean.groupOrder, ['News', 'Docs']);
    expect(p.clean.hideGroups, {'MIX'});
    // The emptied group is hidden once, not 400 channels one by one.
    expect(p.clean.hide, isEmpty);
    expect(p.clean.hidden, 400);
    expect(p.clean.loose, [(a: 'Discovery', b: 'Discovery Channel')]);
    expect(p.keep.hideGroups, isEmpty);
    expect(p.keep.moves, {'b3': 'News', 'b4': 'Docs'});
  });

  test('which country: the tag, the group, then the group\'s others', () {
    final a = [
      ch('a1', 'ESPN', 'Sports'),
      ch('a2', 'ESPN 2', 'Sports'),
      ch('a3', 'FS1', 'Sports'),
      ch('a4', 'NBA TV', 'Sports'),
    ];
    final b = [
      ch('n1', 'NL: ESPN', 'NL| SPORT'),
      ch('n2', 'NL: ESPN 2', 'NL| SPORT'),
      ch('u1', 'US: ESPN', 'US| SPORTS'),
      ch('u2', 'US: ESPN 2', 'US| SPORTS'),
      ch('u3', 'US: FS1', 'US| SPORTS'),
      ch('u4', 'US: NBA TV', 'US| SPORTS'),
    ];
    final p = plan(a, b).clean;
    expect(p.pairs, {'a1': 'u1', 'a2': 'u2', 'a3': 'u3', 'a4': 'u4'});
    // A country that says otherwise is never taken.
    final none = plan([ch('a1', 'UK: ESPN', 'UK')], b).clean;
    expect(none.found, 0);
    expect(none.missing.single.name, 'UK: ESPN');
  });

  test('quality: the same one first, then the nearest; its name says so', () {
    final a = [
      ch('a1', 'TSN 1 4K', 'S'),
      ch('a2', 'TSN 1 FHD', 'S'),
      ch('a3', 'TSN 2 4K', 'S'),
    ];
    final b = [
      ch('b1', 'TSN 1 HD', 'S'),
      ch('b2', 'TSN 1 FHD', 'S'),
      ch('b3', 'TSN 1 UHD', 'S'),
      ch('b4', 'TSN 2 SD', 'S'),
      ch('b5', 'TSN 2 FHD', 'S'),
    ];
    final p = plan(a, b).clean;
    expect(p.pairs, {'a1': 'b3', 'a2': 'b2', 'a3': 'b5'});
    expect(
        p.names,
        {'b3': 'TSN 1 UHD', 'b5': 'TSN 2 FHD'}
          ..removeWhere((k, v) => b.any((c) => c.id == k && c.name == v)));
  });

  test('one provider, two accounts: the stream number decides', () {
    final a = [
      for (var i = 0; i < 12; i++)
        ch('a$i', 'Channel Number $i', 'G', stream: '$i'),
      ch('ax', 'Clean Name', 'G', stream: '99'),
    ];
    final b = [
      for (var i = 0; i < 12; i++)
        ch('b$i', 'XX - Channel Number $i HD', 'G2', stream: '$i'),
      ch('bx', 'Very Clean Thing', 'G2', stream: '99'),
      ch('by', 'Clean Name', 'Other', stream: '100'),
    ];
    final p = plan(a, b).clean;
    expect(p.pairs['ax'], 'bx');
    expect(p.pairs.length, 13);
  });

  test('event slots pair by their slot and keep the provider\'s name', () {
    final a = [
      ch('a1', 'NBA 01: Lakers vs. Heat @ 7 Nov 04:58 PM ET', 'NBA',
          event: true),
    ];
    final b = [
      ch('b2', 'NBA 02: Bulls vs. Jazz @ 7 Nov 04:58 PM ET', 'US| NBA',
          event: true),
      ch('b1', 'NBA 1: Suns vs. Nets @ 8 Nov 04:58 PM ET', 'US| NBA',
          event: true),
    ];
    final p = plan(a, b).clean;
    expect(p.pairs, {'a1': 'b1'});
    expect(p.names, isEmpty);
  });

  test('what A hides is hidden, and never takes a channel A shows', () {
    final a = [
      ch('a1', 'TSN 1 SD', 'S', hidden: true),
      ch('a2', 'TSN 1 HD', 'S'),
      ch('a3', 'Shop TV', 'S', hidden: true),
      ch('a4', 'Kids One', 'Kids', hidden: true),
    ];
    final b = [
      ch('b1', 'TSN 1 SD', 'S'),
      ch('b3', 'Shop TV', 'S'),
      ch('b4', 'Kids One', 'KIDS'),
    ];
    final p = plan(a, b, aHidden: {'Kids'});
    expect(p.keep.pairs, {'a2': 'b1'});
    expect(p.keep.hide, {'b3'});
    expect(p.keep.hideGroups, {'Kids'});
    expect(p.keep.hidden, 2);
    expect(p.clean.hide, {'b3'});
  });

  test('a group of A\'s name with unknown channels keeps them', () {
    final a = [
      ch('a1', 'CNN', 'News'),
      for (var i = 0; i < 20; i++) ch('l$i', 'Local $i abc', 'US | Local'),
    ];
    final b = [
      ch('b1', 'CNN', 'NEWS'),
      for (var i = 0; i < 20; i++) ch('k$i', 'Station $i xyz', 'US| LOCAL'),
    ];
    final p = plan(a, b).clean;
    expect(p.groupNames['US| LOCAL'], 'US | Local');
    expect(p.hide, isEmpty);
    expect(p.poor, isTrue);
  });

  group('two providers\' ways of writing (2026-12-27)', () {
    test('an event slot is read in every way it is written', () {
      for (final (name, service, number) in const [
        ('US (ESPN+ 012) | Reds vs. Blues (2026-12-27 19:00)', 'espn+', 12),
        ('Reds vs Blues @ Dec 27 7:00 PM :ESPN+  12', 'espn+', 12),
        (
          '- NO EVENT STREAMING - | 8K EXCLUSIVE | US: ESPN+ PPV 12',
          'espn+',
          12
        ),
        ('ESPN+ 12: Reds vs. Blues', 'espn+', 12),
        ('(FLSP 007) | Cup final', 'flo', 7),
        ('UEFA | 03 - Reds vs Blues 8:00 PM', 'uefa', 3),
      ]) {
        final slot = LikeSlot.of(name);
        expect((slot?.service, slot?.number), (service, number), reason: name);
      }
      for (final name in const ['24/7: Friends 2', 'TSN 1', 'BBC Two']) {
        expect(LikeSlot.of(name), isNull, reason: name);
      }
    });

    test('slots pair by service and number, and are counted apart', () {
      final p = plan([
        for (var i = 1; i <= 3; i++)
          ch('a$i', 'US (ESPN+ 00$i) | Reds vs. Blues', 'ESPN+', event: true),
        ch('a9', 'US (ESPN+ 009) | Greens vs. Greys', 'ESPN+', event: true),
        ch('n', 'CNN', 'News'),
      ], [
        for (var i = 1; i <= 3; i++)
          ch('b$i', 'Pinks vs Reds @ 7:00 PM :ESPN+  $i', 'US| ESPN+ PPV',
              event: true),
        for (var i = 1; i <= 3; i++)
          ch('c$i', 'Pinks vs Reds @ 7:00 PM :DAZN  $i', 'US| DAZN PPV',
              event: true),
        ch('m', 'US: CNN HD', 'US| NEWS'),
      ]);
      expect(p.clean.pairs, {'a1': 'b1', 'a2': 'b2', 'a3': 'b3', 'n': 'm'});
      expect((p.clean.found, p.clean.wanted), (1, 1));
      expect((p.clean.slotsFound, p.clean.slots), (3, 4));
      expect(p.clean.missingSlots, {'ESPN+': 1});
      expect(p.clean.missing, isEmpty);
      expect(p.clean.groupNames['US| ESPN+ PPV'], 'ESPN+');
    });

    test('a package before the name, a station by its call sign', () {
      final p = plan([
        ch('a1', 'Quest', 'UK'),
        ch('a2', 'SPRINGFIELD ABC 7 (WXQZ)', 'Locals'),
      ], [
        for (final (i, n) in ['ONE', 'TWO', 'THREE', 'FOUR', 'FIVE'].indexed)
          ch('v$i', 'VIP: CHANNEL $n', 'UK| VIP'),
        ch('b1', 'VIP: QUEST ᴿᴬᵂ', 'UK| VIP'),
        ch('b2', 'US: ABC (WXQZ) SPRINGFIELD NORTH', 'US| ABC'),
      ]);
      expect(p.clean.pairs, {'a1': 'b1', 'a2': 'b2'});
    });

    test('a channel listed in two groups is a copy in the second', () {
      final p = plan([
        ch('a1', 'TSN 1', 'Sports'),
        ch('a2', 'RDS', 'Sports'),
        ch('a3', 'TSN 1', 'Canada'),
        ch('a4', 'CTV', 'Canada'),
      ], [
        ch('b1', 'CA: TSN 1 HD', 'CA| SPORTS'),
        ch('b2', 'CA: RDS HD', 'CA| SPORTS'),
        ch('b4', 'CA: CTV HD', 'CA| GENERAL'),
      ]);
      expect(p.clean.copies, {
        'b1': ['Canada']
      });
      expect(p.clean.order['Canada'], ['b1', 'b4']);
      expect((p.clean.found, p.clean.wanted), (4, 4));
      expect(p.clean.missing, isEmpty);
    });

    // Balkan channels in a group nobody could tell from its name.
    final tidy = [
      ch('a1', 'Vesti', 'Balkans'),
      ch('a2', 'Planina TV', 'Balkans'),
      ch('a3', 'Reka', 'Balkans'),
      ch('a4', 'Unknown one', 'Balkans'),
      ch('n', 'CNN', 'News'),
    ];
    final messy = [
      ch('b1', 'RS: VESTI HD', 'EXYU| VIP'),
      ch('b2', 'HR: PLANINA', 'EXYU| VIP'),
      ch('b3', 'MK: REKA TV', 'EXYU| VIP'),
      for (var i = 0; i < 30; i++)
        ch('x$i', 'RS: STANICA ${'ABCDEFGHIJKLMNOPQRSTUVWXYZABCD'[i]}$i',
            'EXYU| VIP'),
      ch('m', 'US: CNN HD', 'US| NEWS'),
    ];

    test('a group somebody said is one: its name, and the rest hidden', () {
      final p = plan(tidy, messy, told: {
        'Balkans': ['EXYU| VIP'],
      });
      // Three of four found: what is left there is not the other's. They
      // leave it, and it is hidden as one group.
      expect(p.clean.pairs.keys, containsAll(['a1', 'a2', 'a3', 'n']));
      expect(
          p.clean.moves, {'b1': 'Balkans', 'b2': 'Balkans', 'b3': 'Balkans'});
      expect(p.clean.hideGroups, contains('EXYU| VIP'));
      expect(p.clean.hide, isEmpty);
      expect(p.clean.hidden, 30);
      // Kept instead, everything stays in the group.
      expect(p.keep.groupNames['EXYU| VIP'], 'Balkans');
      expect(p.keep.hidden, 0);
    });

    test('a group said to be one but hardly recognized keeps its channels', () {
      final p = plan([
        for (var i = 0; i < 12; i++) ch('a$i', 'Number $i Nord', 'Nordic'),
        ch('n', 'CNN', 'News'),
      ], [
        for (var i = 0; i < 12; i++)
          ch('b$i', 'KANAL ${'ABCDEFGHIJKL'[i] * 3}', 'SE| MIX'),
        ch('m', 'US: CNN HD', 'US| NEWS'),
      ], told: {
        'Nordic': ['SE| MIX'],
      });
      expect(p.clean.groupNames['SE| MIX'], 'Nordic');
      expect(p.clean.hide, isEmpty);
    });

    test('what it did not find comes with what it might be', () {
      final p = plan([
        ch('a1', 'CNN', 'News'),
        ch('a2', 'The Old Moose Channel', 'News'),
      ], [
        ch('b1', 'US: CNN HD', 'US| NEWS'),
        ch('b2', 'US: MOOSE CLASSICS', 'US| NEWS'),
        ch('b3', 'US: WEATHER', 'US| NEWS'),
      ], suggest: true);
      expect(p.clean.missing.map((m) => m.id), ['a2']);
      expect(p.clean.maybe['a2'], ['b2']);
      final news = p.clean.groups['News']!;
      expect((news.found, news.of), (1, 2));
      expect(news.from, {'US| NEWS': 1});
    });

    test('of what it might be, the rarest word they share comes first', () {
      final p = plan([
        ch('a1', 'ICI RADIO-CANADA PRAIRIE', 'Québec'),
      ], [
        // Dozens say Radio-Canada, one says Prairie.
        for (var i = 0; i < 60; i++)
          ch('x$i', 'CA FR: ICI RADIO CANADA STATION $i', 'CA| FR'),
        ch('b1', 'CA FR: ICI TELE PRAIRIE', 'CA| FR'),
      ], suggest: true);
      expect(p.clean.maybe['a1']!.first, 'b1');
    });

    test('hiding the rest starts off only when next to nothing is found', () {
      ({LikePlan clean, LikePlan keep}) of(int found) => plan([
            for (var i = 0; i < 10; i++) ch('a$i', 'Kanal Nr$i', 'All'),
          ], [
            for (var i = 0; i < found; i++) ch('b$i', 'KANAL NR$i HD', 'MIX'),
            ch('z', 'OTHER', 'MIX'),
          ]);
      expect(of(3).clean.poor, isFalse);
      expect(of(2).clean.poor, isTrue);
    });
  });

  test('own groups, pairs picked by hand, a second run changes nothing', () {
    final a = [
      ch('a1', 'TSN 1', 'My Sports', own: true),
      ch('a2', 'RDS', 'Sports'),
      ch('a3', 'Le Canal Nouvelles', 'Sports'),
    ];
    final b = [
      ch('b1', 'TSN 1', 'SPORTS'),
      ch('b2', 'RDS', 'SPORTS'),
      ch('b3', 'LCN', 'SPORTS'),
    ];
    final p = plan(a, b, pairs: {'a3': 'b3'}).clean;
    expect(p.ownMoves, {'b1': 'My Sports'});
    expect(p.names, {'b3': 'Le Canal Nouvelles'});
    expect(p.hide, isEmpty);

    // B as it shows afterwards: LCN is found by the name it has now.
    final again = plan(a, [
      ch('b1', 'TSN 1', 'SPORTS'),
      ch('b2', 'RDS', 'SPORTS'),
      ch('b3', 'LCN', 'SPORTS', shown: 'Le Canal Nouvelles'),
    ]).clean;
    expect(again.found, 3);
    expect(again.names, isEmpty);
  });

  test('categories: names, order, the same titles inside, the rest', () {
    final a = [
      const LikeCategory('NETFLIX', shown: 'Netflix'),
      const LikeCategory('ACTION'),
      const LikeCategory('KIDS', hidden: true),
      const LikeCategory('DOCS'),
      const LikeCategory('ANIME'),
    ];
    final b = [
      const LikeCategory('EN - ACTION MOVIES'),
      const LikeCategory('EN - KIDS'),
      const LikeCategory('XX Stuff'),
      const LikeCategory('EN - NETFLIX 4K'),
      const LikeCategory('AR - Something'),
    ];
    final p = planLikeCategories(a, b, same: {'XX Stuff': 'DOCS'});
    expect(p.clean.names, {
      'EN - NETFLIX 4K': 'Netflix',
      'EN - ACTION MOVIES': 'ACTION',
      'EN - KIDS': 'KIDS',
      'XX Stuff': 'DOCS',
    });
    expect(p.clean.order,
        ['EN - NETFLIX 4K', 'EN - ACTION MOVIES', 'EN - KIDS', 'XX Stuff']);
    expect(p.clean.missing, ['ANIME']);
    expect(p.clean.left, ['AR - Something']);
    expect(p.clean.hide, {'EN - KIDS', 'AR - Something'});
    expect(p.keep.hide, {'EN - KIDS'});
    expect((p.clean.found, p.clean.wanted, p.clean.hidden), (3, 4, 2));

    // Two countries' Action: not guessed.
    final two = planLikeCategories([
      const LikeCategory('Action')
    ], [
      const LikeCategory('FR | Action'),
      const LikeCategory('DE | Action'),
    ]);
    expect(two.clean.found, 0);
  });
}
