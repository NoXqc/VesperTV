// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/screens/sports_channels_screen.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/multiview_sports.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/sports_channel_library.dart';
import 'package:nox_iptv/services/sports_networks.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _LargeNetworkPlaylist extends PlaylistManager {
  _LargeNetworkPlaylist(super.storage, super.catalogDb, this.list);
  List<Channel> list;
  int sportsChannelsCalls = 0;

  @override
  List<Channel> sportsChannels() {
    sportsChannelsCalls++;
    return list;
  }

  void pingUnrelated() => notifyListeners();

  void replaceChannels(List<Channel> next) {
    list = next;
    notifyListeners();
  }
}

Channel _ch(String id, String name, {String group = 'US | Entertainment'}) =>
    Channel(
      id: 'p::$id',
      rawId: id,
      playlistId: 'p',
      name: name,
      group: group,
      url: 'https://example.com/$id.ts',
    );

SportsNetwork? _bruteForceNetwork(Channel c) {
  final upper = c.sourceName.toUpperCase();
  for (final n in kSportsNetworks) {
    if (RegExp(n.pattern).hasMatch(upper)) return n;
  }
  return null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
      'word-indexed sportsNetworkOf matches brute-force regexes for every network',
      () {
    final samples = <String>[
      'US: NHL Network HD',
      'US: NHLNETWORK',
      'US: NBA TV',
      'US: NBATV',
      'US: NFL Network',
      'US: NFL RedZone',
      'US: NFLREDZONE',
      'US: NFL RED ZONE',
      'US: MLB Network',
      'US: MLB Strike Zone',
      'US: MLBSTRIKEZONE',
      'US: MLS Season Pass 01',
      'US: MLSNETWORK',
      'US: Golf Channel',
      'US: GOLFTV',
      'US: Tennis+ 1',
      'US: TennisPlus 2',
      'US: Tennis Channel',
      'US: TENNISCHANNEL',
      'US: Big Ten Network',
      'US: BIGTEN',
      'US: BTN',
      'US: SEC Network',
      'US: ACC Network',
      'US: FanDuel Sports Detroit',
      'US: Bally Sports Sun',
      'US: FDSN South',
      'US: NBC Sports Bay Area',
      'US: NBCSPORTSCHICAGO',
      'US: NBC Sports Philly',
      'US: SportsNet LA',
      'US: Spectrum SportsNet',
      'US: SNY',
      'US: MSG 2',
      'US: NESN 4K',
      'US: YES Network',
      'US: Marquee Sports Network',
      'US: Monumental Sports',
      'US: Altitude 2',
      'US: Root Sports NW',
      'US: Chicago Sports Network',
      'US: CHSN',
      'US: Space City Home Network',
      'US: ESPN+ 12',
      'US: ESPNPlus 4',
      'US: ESPN 2 FHD',
      'US: ESPNU',
      'CA: TSN+ 01: ATP 250 Tennis',
      'CA: TSNPlus',
      'CA: TSN 1 FHD',
      'CA: TSN4',
      'CA: Sportsnet Ontario',
      'CA: SN1',
      'CA: SN 360',
      'CA: SNONE',
      'CA: SNWORLD',
      'CA: RDS 2',
      'CA: RDSInfo',
      'CA: TVA Sports',
      'CA: TVASPORT',
      'US: Fox Sports 1',
      'US: FS1',
      'US: FS 2',
      'US: CBS Sports Network',
      'US: CBSSN',
      'US: NBC Sports',
      'UK: TNT Sports 1 UHD',
      'UK: BT Sport 2',
      'UK: BTSPORT',
      'UK: Sky Sports Main Event',
      'UK: SKYSPORTS F1',
      'AR: beIN Sports 1',
      'CA: DAZN 1',
      'EU: Eurosport 1',
      'ZA: SuperSport Premier League',
      'GR: Nova Sports 1',
      'GR: Cosmote Sport 1',
      'RO: Digi Sport 1',
      'RO: Prima Sport 1',
      'RS: Arena Sport 1',
      'RS: Sport Klub 1',
      'FR: Canal+ Sport 360',
      'FR: Canal+Sport',
      'SE: Viaplay Sport 1',
      'US: Willow Cricket',
      // Non-matches and edge cases
      'US: CNN HD',
      'US: HBO Max',
      'US: PGA Tour Golf Live',
      'UK: BBC One',
      'US: Entertainment 4K',
      'US: HDF1 News',
    ];
    for (var i = 0; i < samples.length; i++) {
      final c = _ch('s$i', samples[i]);
      expect(
        sportsNetworkOf(c)?.id,
        _bruteForceNetwork(c)?.id,
        reason: 'mismatch for "${samples[i]}"',
      );
    }
    // Every single entry in kSportsNetworks must be matched by at least one
    // sample above so new networks cannot slip in without trigger words.
    final matchedIds = {
      for (var i = 0; i < samples.length; i++)
        if (sportsNetworkOf(_ch('m$i', samples[i])) case final n?) n.id,
    };
    for (final n in kSportsNetworks) {
      expect(matchedIds, contains(n.id),
          reason: 'missing trigger coverage for ${n.id}');
    }
  });

  test('word-set MultiviewSports.isSports matches regex semantics', () {
    final original = RegExp(
        r'\b(sports?|deportes?|esportes?|espn\w*|tsn\d*|sportsnet|dazn|bein|'
        r'eurosport|supersport|nfl|nba|nhl|mlb|mls|ncaa|ufc|wwe|pfl|bkfc|ppv|f1|'
        r'formula 1|nascar|indycar|motogp|golf|tennis|boxing|hockey|soccer|'
        r'football|futbol|basketball|baseball|cricket|rugby|racing|redzone)\b',
        caseSensitive: false);
    final cases = <(String, String)>[
      ('US | Entertainment', 'US: CNN'),
      ('CA | Sports', 'Local Arena 1'),
      ('ES | Deportes', 'Canal 1'),
      ('PT | Esportes', 'Canal 2'),
      ('US | General', 'US: ESPN2 FHD'),
      ('US | General', 'US: ESPNU'),
      ('CA | General', 'CA: TSN1'),
      ('CA | General', 'CA: TSNABC'),
      ('UK | General', 'UK: Formula 1 UHD'),
      ('UK | General', 'UK: Formula 10'),
      ('UK | General', 'UK: Formula 2'),
      ('UK | General', 'UK: HDF1'),
      ('UK | General', 'UK: F1 TV'),
      ('US | General', 'US: MotoGP Live'),
      ('US | General', 'US: BKFC PPV'),
      ('US | General', 'US: RedZone'),
    ];
    for (var i = 0; i < cases.length; i++) {
      final (group, name) = cases[i];
      final c = _ch('sp$i', name, group: group);
      final expected = original.hasMatch(group) || original.hasMatch(name);
      expect(MultiviewSports.isSports(c), expected,
          reason: 'mismatch for group="$group" name="$name"');
    }
  });

  test('allGroups and buildNetworkGroupsAsync match 4-pass groups()', () async {
    final channels = [
      _ch('1', 'CA: TSN 1 FHD', group: 'CA Sports'),
      _ch('2', 'CA: TSN 2 FHD', group: 'CA Sports'),
      _ch('3', 'US: NHL Network', group: 'US Sports'),
      _ch('4', 'US: MSG 1', group: 'US Sports'),
      _ch('5', 'UK: PPV Event 1 FHD', group: 'UK Sports'),
      _ch('6', 'US: CNN', group: 'News'),
    ];
    final lib = SportsChannelLibrary(channels);
    final syncAll = SportsChannelLibrary.allGroups(channels);
    final asyncAll = await lib.buildNetworkGroupsAsync(const {});
    expect(asyncAll, isNotNull);
    for (final row in SportsChannelLibrary.networkRowOrder) {
      final legacy = SportsChannelLibrary.groups(channels, row: row);
      expect(syncAll[row]!.map((g) => g.id).toList(),
          legacy.map((g) => g.id).toList(),
          reason: 'allGroups mismatch on $row');
      expect(asyncAll!.rows[row]!.map((g) => g.id).toList(),
          legacy.map((g) => g.id).toList(),
          reason: 'buildNetworkGroupsAsync mismatch on $row');
    }
    expect(asyncAll!.sports.length, 5);
  });

  group('SportsChannelsScreen non-blocking large playlist', () {
    late StorageService storage;

    setUp(() async {
      SportsChannelsScreen.debugClearCache();
      SharedPreferences.setMockInitialValues({});
      storage = StorageService();
      await storage.init();
    });

    tearDown(SportsChannelsScreen.debugClearCache);

    List<Channel> makeLargeList() => [
          for (var i = 0; i < 1200; i++)
            _ch('m$i', 'US | Movie News Channel $i FHD'),
          _ch('tsn1', 'CA | TSN 1 FHD', group: 'CA | Sports'),
          _ch('espn1', 'US | ESPN 1 FHD', group: 'US | Sports'),
          _ch('ev1', 'UK | Boxing PPV 1 FHD', group: 'UK | Sports'),
        ];

    testWidgets(
        'large playlist opens asynchronously without blocking first frame, then caches across reopens',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final channels = makeLargeList();
      final playlist = _LargeNetworkPlaylist(
        storage,
        CatalogDatabase(),
        channels,
      );
      final epg = EpgService(storage);
      var left = 0;

      Widget app() => MultiProvider(
            providers: [
              Provider<StorageService>.value(value: storage),
              ChangeNotifierProvider<PlaylistManager>.value(value: playlist),
              ChangeNotifierProvider<EpgService>.value(value: epg),
            ],
            child: MaterialApp(
              home: SportsChannelsScreen(
                onGames: () => left++,
                onPreview: (_) async {},
                onFullScreen: (_) async {},
              ),
            ),
          );

      // First frame paints shell + spinner immediately (zero synchronous scan).
      await tester.pumpWidget(app());
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.text('Games'), findsOneWidget);

      // Async slices complete and display network cards.
      await tester.pumpAndSettle();
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('TSN'), findsWidgets);
      expect(find.text('ESPN'), findsWidgets);
      expect(find.text('3 channels'), findsOneWidget);

      // Unrelated PlaylistManager notifications with identical Channel
      // instances do not trigger a loading state or rebuild flicker.
      playlist.pingUnrelated();
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('TSN'), findsWidgets);

      // Re-opening Networks hits the cross-mount cache synchronously (no spinner).
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(app());
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('TSN'), findsWidgets);

      // Opening Filters works asynchronously and counts only sports channels.
      await tester.tap(find.text('Filters'));
      await tester.pumpAndSettle();
      expect(find.text('Network'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      // Replacing channels (e.g. LiveRefresh) updates cleanly.
      playlist.replaceChannels([
        ...channels,
        _ch('dazn1', 'CA | DAZN 1 FHD', group: 'CA | Sports'),
      ]);
      await tester.pumpAndSettle();
      expect(find.text('DAZN'), findsWidgets);
      expect(find.text('4 channels'), findsOneWidget);

      // Back calls onGames cleanly.
      await tester.tap(find.text('Games'));
      await tester.pump();
      expect(left, 1);

      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      playlist.dispose();
      epg.dispose();
      await tester.pump();
    });

    testWidgets('leaving Networks mid-load cancels cleanly with no errors',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final playlist = _LargeNetworkPlaylist(
        storage,
        CatalogDatabase(),
        makeLargeList(),
      );
      final epg = EpgService(storage);

      await tester.pumpWidget(MultiProvider(
        providers: [
          Provider<StorageService>.value(value: storage),
          ChangeNotifierProvider<PlaylistManager>.value(value: playlist),
          ChangeNotifierProvider<EpgService>.value(value: epg),
        ],
        child: MaterialApp(
          home: SportsChannelsScreen(
            onGames: () {},
            onPreview: (_) async {},
            onFullScreen: (_) async {},
          ),
        ),
      ));
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      // Unmount immediately before async slices complete.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      playlist.dispose();
      epg.dispose();
      await tester.pump();
    });
  });
}
