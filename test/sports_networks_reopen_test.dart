// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

// Sports Trak > Networks builds its rows in slices and keeps them for the next
// visit (`gemini/networks-anr`). What it keeps must not change what the page
// does: the My lists menus, a renamed channel, Filters.

import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/screens/sports_channels_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/multiview_sports.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/sports_channel_library.dart';
import 'package:nox_iptv/services/sports_networks.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Playlist extends PlaylistManager {
  _Playlist(super.storage, super.catalogDb, this.list);
  List<Channel> list;

  @override
  List<Channel> sportsChannels() => List.of(list);

  void ping() => notifyListeners();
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

/// Over the size the page builds in one go.
List<Channel> _big() => [
      for (var i = 0; i < 1200; i++) _ch('m$i', 'US | Movie News Channel $i'),
      _ch('tsn1', 'CA | TSN 1 FHD', group: 'CA | Sports'),
      _ch('espn1', 'US | ESPN 1 FHD', group: 'US | Sports'),
      _ch('ev1', 'UK | Boxing PPV 1 FHD', group: 'UK | Sports'),
    ];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late StorageService storage;
  late _Playlist playlist;
  late EpgService epg;
  late AppPreferences prefs;

  setUp(() async {
    SportsChannelsScreen.debugClearCache();
    SharedPreferences.setMockInitialValues({});
    storage = StorageService();
    await storage.init();
    playlist = _Playlist(storage, CatalogDatabase(), _big());
    epg = EpgService(storage);
    prefs = AppPreferences(storage);
  });

  tearDown(SportsChannelsScreen.debugClearCache);

  Widget page() => MultiProvider(
        providers: [
          Provider<StorageService>.value(value: storage),
          ChangeNotifierProvider<PlaylistManager>.value(value: playlist),
          ChangeNotifierProvider<EpgService>.value(value: epg),
          ChangeNotifierProvider<AppPreferences>.value(value: prefs),
        ],
        child: MaterialApp(
          home: SportsChannelsScreen(
            onGames: () {},
            onPreview: (_) async {},
            onFullScreen: (_) async {},
          ),
        ),
      );

  void size(WidgetTester tester) {
    tester.view.physicalSize = const Size(1600, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(page());
    await tester.pumpAndSettle();
  }

  /// Leaves the page and comes back, as Sports Trak's Games / Networks do.
  Future<void> reopen(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await open(tester);
  }

  Future<void> close(WidgetTester tester) async {
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    playlist.dispose();
    epg.dispose();
    prefs.dispose();
    await tester.pump();
  }

  Future<void> makeList(String name) async {
    final lists = SportsChannelLists(storage);
    lists.create(name, ['p::ev1', 'p::tsn1']);
    await lists.save();
  }

  /// Holds OK on a card of the list called [list], then Edit list.
  Future<void> openListMenu(WidgetTester tester, String list) async {
    final top = tester.getTopLeft(find.text(list).last).dy;
    final cards = find.textContaining('Boxing PPV 1');
    // The header names the focused card too, and the channel has its own card
    // further down: the first one below the list's title is the list's.
    final below = [
      for (var i = 0; i < cards.evaluate().length; i++)
        if (tester.getTopLeft(cards.at(i)).dy > top) i,
    ]..sort((a, b) => tester
        .getTopLeft(cards.at(a))
        .dy
        .compareTo(tester.getTopLeft(cards.at(b)).dy));
    await tester.longPress(cards.at(below.first));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit list'));
    await tester.pumpAndSettle();
  }

  testWidgets('a list can be deleted on the second visit', (tester) async {
    size(tester);
    await makeList('My games');
    await open(tester);
    await reopen(tester);
    expect(find.text('My games'), findsWidgets);
    await openListMenu(tester, 'My games');
    await tester.tap(find.text('Delete list'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(SportsChannelLists(storage).lists, isEmpty);
    expect(find.text('My games'), findsNothing);
    await close(tester);
  });

  testWidgets('a list can be renamed and moved on the second visit',
      (tester) async {
    size(tester);
    await makeList('My games');
    final other = SportsChannelLists(storage);
    other.create('Second', ['p::espn1']);
    await other.save();
    await open(tester);
    await reopen(tester);

    await openListMenu(tester, 'My games');
    await tester.tap(find.text('Rename list'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Fights');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(SportsChannelLists(storage).lists.map((l) => l.name),
        ['Fights', 'Second']);

    await reopen(tester);
    await openListMenu(tester, 'Fights');
    await tester.tap(find.text('Move Up / Down'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Second').last);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(SportsChannelLists(storage).lists.map((l) => l.name),
        ['Second', 'Fights']);
    await close(tester);
  });

  testWidgets('a renamed channel shows its new name, page open or reopened',
      (tester) async {
    size(tester);
    await open(tester);
    expect(find.textContaining('Boxing PPV 1'), findsWidgets);
    final boxing = playlist.list.last;

    boxing.nameOverride = 'Fight Night Boxing';
    playlist.ping();
    await tester.pumpAndSettle();
    expect(find.textContaining('Fight Night Boxing'), findsWidgets);

    await tester.pumpWidget(const SizedBox.shrink());
    boxing.nameOverride = 'Late Boxing';
    await open(tester);
    expect(find.textContaining('Late Boxing'), findsWidgets);
    expect(find.textContaining('Fight Night Boxing'), findsNothing);
    await close(tester);
  });

  testWidgets('the first card takes the remote, also after a change mid-load',
      (tester) async {
    size(tester);
    await tester.pumpWidget(page());
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    // A playlist finishes loading while the rows are being made.
    playlist.list = [...playlist.list, _ch('dazn1', 'CA | DAZN 1')];
    playlist.ping();
    await tester.pumpAndSettle();
    expect(find.text('DAZN'), findsWidgets);
    // Games, Filters and Create list are above the cards.
    final focused = tester.getCenter(find.byWidgetPredicate(
        (w) => w is Focus && (w.focusNode?.hasPrimaryFocus ?? false)));
    expect(
        focused.dy, greaterThan(tester.getBottomLeft(find.text('Games')).dy));
    await close(tester);
  });

  testWidgets('two quick presses on Filters open one menu', (tester) async {
    size(tester);
    // Enough sports channels for the count to take more than one slice.
    playlist.list = [
      for (var i = 0; i < 40000; i++)
        _ch('s$i', 'US | Boxing Hockey Event $i', group: 'US | Sports'),
    ];
    await open(tester);
    await tester.tap(find.text('Filters'));
    await tester.tap(find.text('Filters'));
    await tester.pumpAndSettle();
    expect(find.text('Clear all'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    // And it opens again afterwards.
    await tester.tap(find.text('Filters'));
    await tester.pumpAndSettle();
    expect(find.text('Clear all'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await close(tester);
  });

  test('a letter that only becomes a plain one in capitals still counts', () {
    // Turkish lists write "beıN": in capitals that is BEIN.
    expect(sportsNetworkOf(_ch('tr1', 'TR: beıN Sports 1'))?.id, 'bein');
    expect(sportsNetworkOf(_ch('tr2', 'TR: Dıgı Sport 1'))?.id, 'digi_sport');
  });

  // The word lookup must answer exactly as the patterns it stands in for.
  test('every network and sports word, against the patterns, on made-up names',
      () {
    final patterns = [
      for (final n in kSportsNetworks) (n.id, RegExp(n.pattern)),
    ];
    String? byPattern(Channel c) {
      final upper = c.sourceName.toUpperCase();
      for (final (id, re) in patterns) {
        if (re.hasMatch(upper)) return id;
      }
      return null;
    }

    final sportsWords = RegExp(
        r'\b(sports?|deportes?|esportes?|espn\w*|tsn\d*|sportsnet|dazn|bein|'
        r'eurosport|supersport|nfl|nba|nhl|mlb|mls|ncaa|ufc|wwe|pfl|bkfc|ppv|f1|'
        r'formula 1|nascar|indycar|motogp|golf|tennis|boxing|hockey|soccer|'
        r'football|futbol|basketball|baseball|cricket|rugby|racing|redzone)\b',
        caseSensitive: false);

    // Every word the patterns are made of, plus what sits around them.
    final words = <String>{
      for (final n in kSportsNetworks)
        ...RegExp(r'[A-Z0-9]+')
            .allMatches(n.pattern.replaceAll(r'\b', ' '))
            .map((m) => m[0]!),
      ...'SPORT SPORTS DEPORTE DEPORTES ESPORTE ESPORTES NCAA UFC WWE PFL BKFC '
              'PPV F1 FORMULA NASCAR INDYCAR MOTOGP BOXING HOCKEY SOCCER '
              'FOOTBALL FUTBOL BASKETBALL BASEBALL CRICKET RUGBY RACING '
              'REDZONE NEWS HD FHD 4K UHD US CA UK FR A X 0 1 2 3 12 360 U TV'
          .split(' '),
      'é',
      'İ',
      'ı',
      'ß',
      'ſ',
      '日本',
    }.toList();
    const gaps = [
      '', '', ' ', ' ', ' ', '  ', '+', '_', '-', ': ', '| ', '.', '\t', //
      '\u00a0', '/',
    ];
    final random = Random(20261223);
    String made() {
      final text = StringBuffer();
      for (var i = 1 + random.nextInt(5); i > 0; i--) {
        var word = words[random.nextInt(words.length)];
        if (random.nextInt(20) == 0) {
          word = word.replaceFirst('I', 'ı').replaceFirst('S', 'ſ');
        }
        text.write(switch (random.nextInt(4)) {
          0 => word.toLowerCase(),
          1 when word.length > 1 =>
            word.substring(0, 1) + word.substring(1).toLowerCase(),
          _ => word,
        });
        text.write(gaps[random.nextInt(gaps.length)]);
      }
      return text.toString();
    }

    final found = <String>{};
    for (var i = 0; i < 150000; i++) {
      final c = _ch('f$i', made(), group: made());
      final expected = byPattern(c);
      if (expected != null) found.add(expected);
      expect(sportsNetworkOf(c)?.id, expected, reason: 'name "${c.name}"');
      expect(MultiviewSports.isSports(c),
          sportsWords.hasMatch(c.group) || sportsWords.hasMatch(c.name),
          reason: 'group "${c.group}" name "${c.name}"');
    }
    // The made-up names really reach (nearly) every network.
    expect(found.length, greaterThan(kSportsNetworks.length - 6),
        reason: '$found');
  });
}
