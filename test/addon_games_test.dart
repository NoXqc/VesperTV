// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nox_iptv/models/archive_models.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/epg_program.dart';
import 'package:nox_iptv/models/sports.dart';
import 'package:nox_iptv/screens/sports_screen.dart';
import 'package:nox_iptv/services/addon_games.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/archive_api_service.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/game_reminders.dart';
import 'package:nox_iptv/services/goals_alerts.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playing_game.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/sports_channel_matcher.dart';
import 'package:nox_iptv/services/sports_service.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:nox_iptv/utils/route_observer.dart';
import 'package:nox_iptv/widgets/addon_game_tiles.dart';
import 'package:nox_iptv/widgets/player_side_panel.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'native_live_zap_test.dart' show ZapStorage, ZapPlaylist;

/// Settings > Sports Trak > Games from TV add-ons (owner, 2026-12-27). A
/// made-up add-on: one entry per game, whose streams are the channels.
class _Addon {
  final requests = <String>[];

  /// Holds every answer back until it completes.
  Completer<void>? gate;
  Map<String, List<Map<String, Object?>>> lists = {};
  Map<String, List<Map<String, Object?>>> streams = {};

  late final client = MockClient((request) async {
    final path = Uri.decodeComponent(request.url.path);
    requests.add(path);
    await gate?.future;
    for (final e in lists.entries) {
      if (path == '/catalog/tv/${e.key}.json') {
        return http.Response.bytes(
            utf8.encode(jsonEncode({'metas': e.value})), 200);
      }
    }
    for (final e in streams.entries) {
      if (path == '/stream/tv/${e.key}.json') {
        return http.Response.bytes(
            utf8.encode(jsonEncode({'streams': e.value})), 200);
      }
    }
    return http.Response('{}', 404);
  });
}

Map<String, Object?> _entry(String id, String name,
        {DateTime? start, String? about}) =>
    {
      'id': id,
      'type': 'tv',
      'name': name,
      if (start != null) 'released': start.toUtc().toIso8601String(),
      if (about != null) 'description': about,
    };

ArchiveCatalog _catalog(String id, String name,
        {String type = 'tv', bool search = false}) =>
    ArchiveCatalog.fromJson({
      'type': type,
      'id': id,
      'name': name,
      if (search)
        'extra': [
          {'name': 'search', 'isRequired': true}
        ],
    })!;

ArchiveSource _source(List<ArchiveCatalog> catalogs,
        {String host = 'addon.example', String name = 'My add-on'}) =>
    ArchiveSource(
        manifestUrl: 'https://$host/manifest.json',
        name: name,
        catalogs: catalogs);

SportsGame _game({
  String league = 'eng.1',
  DateTime? start,
  GameState state = GameState.live,
  String home = 'Coventry City',
  String away = 'Chelsea',
  List<String> broadcasts = const [],
}) =>
    SportsGame(
      id: 'g1',
      league: sportsLeagueById(league)!,
      start: (start ?? DateTime.now().subtract(const Duration(minutes: 30)))
          .toUtc(),
      state: state,
      statusText: '',
      broadcasts: broadcasts,
      home:
          SportsTeam(id: 'h', name: home, shortName: home, abbreviation: 'HOM'),
      away:
          SportsTeam(id: 'a', name: away, shortName: away, abbreviation: 'AWY'),
    );

class _Playlist extends ZapPlaylist {
  _Playlist(super.storage);
  @override
  List<Channel> sportsChannels() => [live];
  @override
  List<Channel> sportsHiddenChannels() => const [];
  @override
  Future<void> ensureLiveChannelsLoaded() async {}
}

class _Epg extends EpgService {
  _Epg(super.storage);
  @override
  Future<double?> guideCoverageAt(DateTime at) async => null;
  @override
  Future<List<EpgProgram>> findProgrammesByTitle(
          DateTime from, DateTime to, List<String> terms) async =>
      [];
}

class _Playback extends PlaybackService {
  _Playback(super.storage, super.playlist);
  final plays = <Channel>[];
  @override
  Future<void> play(Channel channel,
      {bool recordHistory = true, bool switchSource = false}) async {
    plays.add(channel);
    currentChannel = channel;
    notifyListeners();
  }

  @override
  Future<void> stop() async {
    currentChannel = null;
    notifyListeners();
  }
}

class _Feed extends SportsService {
  _Feed(this.games)
      : super.forTesting(MockClient((_) async => http.Response('{}', 200)));
  final List<SportsGame> games;
  @override
  Future<List<SportsGame>> gamesForDay(List<SportsLeague> leagues, DateTime day,
          {Duration? slowWait}) async =>
      games;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ZapStorage storage;
  late EpgService epg;
  late _Addon addon;

  Future<ArchiveService> hub(List<ArchiveSource> sources,
      {bool on = true}) async {
    SharedPreferences.setMockInitialValues({
      AppConstants.keyArchiveSources:
          jsonEncode([for (final s in sources) s.toJson()]),
      if (on) 'vesper_sports_addon_games': true,
    });
    storage = ZapStorage();
    await storage.init();
    epg = _Epg(storage);
    addon = _Addon();
    return ArchiveService(storage,
        api: ArchiveApiService(client: addon.client));
  }

  setUp(() {
    AddonGames.instance.debugReset();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
            'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
            (_) async => const StandardMessageCodec().encodeMessage([null]));
  });

  Future<AddonGameLookup> look(ArchiveService service, SportsGame game,
      {bool again = false}) async {
    final lookup = AddonGames.instance
        .lookup(game, hub: service, epg: epg, storage: storage, again: again);
    for (var i = 0; i < 200 && lookup.looking; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(lookup.looking, isFalse);
    return lookup;
  }

  Future<List<String>> entries(
      List<Map<String, Object?>> metas, SportsGame game) async {
    await hub([]);
    final found = await AddonGames.gameEntries(
        [for (final m in metas) ArchiveMeta.fromJson(m)!],
        game,
        epg,
        SportsChannelPicks.load(storage));
    return [for (final f in found) f.$1.id];
  }

  group('which lists are asked', () {
    List<String> ids(List<ArchiveCatalog> all, SportsGame game) =>
        [for (final c in AddonGames.gameCatalogs(all, game)) c.id];

    test("the game's sport and the live ones first, never replays or movies",
        () {
      final all = [
        _catalog('replays', 'Replays'),
        _catalog('networks', 'TV networks'),
        _catalog('nfl', 'American Football'),
        _catalog('up', 'Upcoming'),
        _catalog('live', 'Live now'),
        _catalog('soccer', 'Soccer'),
        _catalog('find', 'Search', search: true),
        _catalog('films', 'Films', type: 'movie'),
      ];
      final game = _game();
      expect(ids(all, game).first, 'nfl',
          reason: 'both say football: asked together, in the add-on\'s order');
      expect(ids(all, game).take(3), ['nfl', 'soccer', 'live']);
      expect(
          ids(all, game),
          isNot(
              anyOf(contains('replays'), contains('find'), contains('films'))));
      expect(ids(all, game).indexOf('up'), greaterThan(2));
    });
  });

  group("which entries are the game's", () {
    test('both teams and the start time; not the under-13s of that day',
        () async {
      final game = _game();
      expect(
          await entries([
            _entry('other', 'Arsenal vs. Fulham', start: game.start),
            _entry('kids', 'Coventry City vs. Chelsea',
                start: game.start, about: 'League: Premier League U13'),
            _entry('kids2', 'Coventry City U-19 vs Chelsea U-19',
                start: game.start),
            _entry('women', 'Coventry City Women vs. Chelsea Women',
                start: game.start),
            _entry('later', 'Coventry City vs. Chelsea',
                start: game.start.add(const Duration(hours: 5))),
            _entry('it', '\u{1F534} LIVE: Coventry City vs. Chelsea',
                start: game.start),
          ], game),
          ['it']);
    });

    test('no start time is fine, unless another entry has the right one',
        () async {
      final game = _game();
      final bare = _entry('bare', 'Coventry City vs Chelsea');
      expect(await entries([bare], game), ['bare']);
      expect(
          await entries([
            bare,
            _entry('timed', 'Coventry City v Chelsea', start: game.start)
          ], game),
          ['timed']);
    });

    test('a plain date, or the time the list was made, says nothing', () async {
      final game = _game();
      final day = game.start.toIso8601String().substring(0, 10);
      final metas = [
        {..._entry('date', 'Coventry City vs Chelsea'), 'released': day},
        _entry('now', 'Coventry City vs Chelsea', start: DateTime.now()),
      ];
      expect(await entries([metas[0]], game), ['date']);
      expect(await entries([metas[1]], game), ['now']);
    });

    test("a women's league keeps its own games", () async {
      final game =
          _game(league: 'wnba', home: 'Seattle Storm', away: 'Phoenix Mercury');
      expect(
          await entries([
            _entry('w', 'Seattle Storm vs. Phoenix Mercury',
                start: game.start, about: "League: WNBA (Women's basketball)")
          ], game),
          ['w']);
    });

    test('a plain channel of the network that shows it', () async {
      final game = _game(
          league: 'nfl',
          home: 'Detroit Lions',
          away: 'New York Giants',
          broadcasts: ['ESPN']);
      expect(
          await entries([
            _entry('golf', 'Golf Channel'),
            _entry('espn', '\u{1F4FA} ESPN'),
          ], game),
          ['espn']);
    });
  });

  group('titles', () {
    List<String> titles(List<(String, String)> labels) =>
        AddonGames.streamTitles([
          for (final (name, title) in labels)
            ArchiveStream(url: 'https://x/1', name: name, title: title)
        ]);

    test('what the rows share goes, pictures too, flags stay', () {
      expect(
          titles([
            ('\u{26A1} Direct Stream · \u{26BD} Site', '\u{1F4FA} Sky Sports'),
            (
              '\u{26A1} Direct Stream · \u{26BD} Site',
              '\u{1F1EA}\u{1F1F8} DAZN 1'
            ),
          ]),
          ['Sky Sports', '\u{1F1EA}\u{1F1F8} DAZN 1']);
    });

    test('a bare quality or number keeps the rest of its label', () {
      expect(titles([('Sky Sports', '1080p'), ('Sky Sports', '720p')]),
          ['Sky Sports · 1080p', 'Sky Sports · 720p']);
      expect(titles([('Site', 'Server 1'), ('Site', 'Server 2')]),
          ['Site · Server 1', 'Site · Server 2']);
    });

    test('one stream says all it has; links never show', () {
      expect(titles([('Site', 'ESPN HD\nhttps://x.y/secret?token=1')]),
          ['Site · ESPN HD']);
    });
  });

  group('the lookup', () {
    late ArchiveService service;
    late SportsGame game;

    Future<void> start({bool on = true}) async {
      service = await hub([
        _source([_catalog('live', 'Live now'), _catalog('replays', 'Replays')])
      ], on: on);
      game = _game();
      addon.lists = {
        'live': [
          _entry('m1', 'LIVE: Coventry City vs. Chelsea', start: game.start),
          _entry('m2', 'Arsenal vs. Fulham', start: game.start),
        ],
      };
      addon.streams = {
        'm1': [
          {'name': 'Site', 'title': 'Sky Sports 1080p', 'url': 'https://s/1'},
          {'name': 'Site', 'title': 'TNT Sports', 'url': 'https://s/2'},
          {'name': 'Site', 'title': 'Trailer', 'ytId': 'abc'},
        ],
      };
    }

    test('off by default; on = live or within the hour, with a TV add-on',
        () async {
      await start(on: false);
      expect(AddonGames.offered(service, storage, game), isFalse);
      await start();
      expect(AddonGames.offered(service, storage, game), isTrue);
      expect(AddonGames.offered(null, storage, game), isFalse);
      SportsGame at(Duration d, GameState s) =>
          _game(start: DateTime.now().add(d), state: s);
      expect(
          AddonGames.offered(
              service, storage, at(const Duration(minutes: 40), GameState.pre)),
          isTrue);
      expect(
          AddonGames.offered(
              service, storage, at(const Duration(hours: 3), GameState.pre)),
          isFalse);
      expect(
          AddonGames.offered(
              service, storage, at(const Duration(hours: -3), GameState.post)),
          isFalse);
      expect(AddonGames.offered(await hub([]), storage, game), isFalse);
    });

    test("the game's streams, one request each, kept for the next opening",
        () async {
      await start();
      final lookup = await look(service, game);
      expect(lookup.streams.map((s) => s.title),
          ['Sky Sports 1080p', 'TNT Sports']);
      expect(lookup.streams.map((s) => s.subtitle), ['My add-on', 'My add-on']);
      expect(addon.requests, ['/catalog/tv/live.json', '/stream/tv/m1.json']);
      final c = lookup.streams.first.channel;
      expect(c.url, isEmpty);
      expect(c.isLive, isTrue);
      expect(c.transientPlayback, isTrue);
      expect(Channel.isHubLiveId(c.rawId), isTrue);
      expect(lookup.streams.map((s) => s.channel.id).toSet(), hasLength(2));

      expect(identical(await look(service, game), lookup), isTrue);
      expect(addon.requests, hasLength(2));

      // New links, the same rows.
      addon.streams['m1']![0]['url'] = 'https://s/new';
      final fresh = await look(service, game, again: true);
      expect(fresh.streams.map((s) => s.channel.id),
          lookup.streams.map((s) => s.channel.id));
      expect(fresh.streams.first.option.stream.url, 'https://s/new');
    });

    test('an add-on that fails or has nothing ends quietly', () async {
      await start();
      addon.lists = {};
      expect((await look(service, game)).streams, isEmpty);
    });

    test(
        'an opened stream belongs to its game, and is never what a launch '
        'resumes', () async {
      await start();
      final stream = (await look(service, game)).streams.first;
      final channel = await AddonGames.instance.open(stream, game, service);
      expect(channel!.url, 'https://s/1');
      expect(channel.id, stream.channel.id);
      final on = AddonGames.instance.gameOn(channel, [game], const {});
      expect(on?.game.id, game.id);
      expect(on?.sources, isEmpty);
      // Up to an hour ahead, not only the last 30 minutes: it was opened
      // for this game.
      final now = DateTime.now();
      final early = _game(
          start: now.add(const Duration(minutes: 50)), state: GameState.pre);
      expect(PlayingGame.nearby([early], now), isEmpty);
      addon.lists['live']![0] =
          _entry('m1', 'Coventry City vs. Chelsea', start: early.start);
      final later = await AddonGames.instance.open(
          (await look(service, early, again: true)).streams.first,
          early,
          service);
      expect(PlayingGame.nearby([early], now, channel: later), [early]);
      expect(
          PlayingGame.nearby([early], now,
              channel: Channel(
                  id: 'p::tsn',
                  rawId: 'tsn',
                  playlistId: 'p',
                  name: 'TSN',
                  group: 'Sports',
                  url: 'https://t')),
          isEmpty);
      await storage.setLastChannelId('p::tsn');
      await storage.setLastChannelId(channel.id);
      expect(storage.getLastChannelId(), 'p::tsn');
    });
  });

  testWidgets(
      'game menu: the first row says it looks, then is the first '
      'stream; the remote stays on it', (tester) async {
    final service = await hub([
      _source([_catalog('live', 'Live now')])
    ]);
    final game = _game();
    addon
      ..gate = Completer<void>()
      ..lists = {
        'live': [_entry('m1', 'Coventry City vs. Chelsea', start: game.start)]
      }
      ..streams = {
        'm1': [
          {'title': 'Sky Sports', 'url': 'https://s/1'},
          {'title': 'TNT Sports', 'url': 'https://s/2'},
        ]
      };
    final played = <String>[];
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: ListView(children: [
      AddonGameTiles(
        autofocus: true,
        look: ({bool again = false}) => AddonGames.instance.lookup(game,
            hub: service, epg: epg, storage: storage, again: again),
        onPlay: (s) => played.add(s.title),
      ),
    ]))));
    await tester.pump();
    expect(find.text('Looking in your TV add-ons…'), findsOneWidget);
    final node = FocusManager.instance.primaryFocus;
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    expect(played, isEmpty);
    addon.gate!.complete();
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(find.text('Looking in your TV add-ons…'), findsNothing);
    expect(find.text('Sky Sports'), findsOneWidget);
    expect(FocusManager.instance.primaryFocus, node);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    expect(played, ['Sky Sports', 'TNT Sports']);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'game menu: the first stream is whole when it arrives, and '
      'nothing found can be asked again', (tester) async {
    final service = await hub([
      _source([_catalog('live', 'Live now')])
    ]);
    final game = _game();
    addon.gate = Completer<void>();
    Future<void> settle() async {
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
    }

    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Align(
      alignment: Alignment.topLeft,
      child: SizedBox(
        height: 300,
        child: SingleChildScrollView(
            child: Column(children: [
          const SizedBox(height: 220),
          AddonGameTiles(
            autofocus: true,
            look: ({bool again = false}) => AddonGames.instance.lookup(game,
                hub: service, epg: epg, storage: storage, again: again),
            onPlay: (_) {},
          ),
        ])),
      ),
    ))));
    await tester.pump();
    addon.gate!.complete();
    await settle();
    expect(find.text('Nothing in your TV add-ons'), findsOneWidget);
    expect(find.text('OK to look again'), findsOneWidget);
    addon
      ..lists = {
        'live': [_entry('m1', 'Coventry City vs. Chelsea', start: game.start)]
      }
      ..streams = {
        'm1': [
          for (var i = 1; i < 6; i++)
            {'title': 'Test Sports $i', 'url': 'https://s/$i'},
        ]
      };
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await settle();
    final first =
        tester.getRect(find.byKey(const ValueKey('addon-games-first')));
    expect(first.top, greaterThanOrEqualTo(0));
    expect(first.bottom, lessThan(270),
        reason: 'the next row shows under it');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'Sports Trak: a game no playlist has plays from an add-on, and '
      'ends with the page', (tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final service = await hub([
      _source([_catalog('live', 'Live now')])
    ]);
    await storage.setSportsLeagues(['eng.1']);
    final game = _game();
    addon
      ..lists = {
        'live': [_entry('m1', 'Coventry City vs. Chelsea', start: game.start)]
      }
      ..streams = {
        'm1': [
          {'title': 'Sky Sports', 'url': 'https://s/1'},
        ]
      };
    final prefs = AppPreferences(storage);
    await prefs.init();
    prefs.isTelevision = true;
    final playlist = _Playlist(storage);
    final playback = _Playback(storage, playlist);
    Future<void> settle() async {
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    await tester.pumpWidget(MultiProvider(
        providers: [
          Provider<StorageService>.value(value: storage),
          ChangeNotifierProvider<AppPreferences>.value(value: prefs),
          ChangeNotifierProvider<PlaylistManager>.value(value: playlist),
          ChangeNotifierProvider<PlaybackService>.value(value: playback),
          ChangeNotifierProvider<EpgService>.value(value: epg),
          ChangeNotifierProvider<ArchiveService>.value(value: service),
          ChangeNotifierProvider<GoalsAlerts>(
              create: (_) => GoalsAlerts(storage)),
          ChangeNotifierProvider<GameReminders>(
              create: (_) => GameReminders(storage)),
        ],
        child: MaterialApp(
            navigatorObservers: [appRouteObserver],
            home: SportsScreen(service: _Feed([game])))));
    await settle();
    expect(addon.requests, isEmpty, reason: 'asked only when a menu opens');
    // A game without a channel opens its menu, the remote on the add-ons.
    await tester.tap(find.text('Pick a channel'));
    await settle();
    expect(find.text('From your TV add-ons'), findsOneWidget);
    expect(find.text('Sky Sports'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await settle();
    expect(playback.plays.single.url, 'https://s/1');
    expect(SportsChannelPicks.load(storage).channelIdFor(game), isNull);
    await tester.pumpWidget(const SizedBox());
    await settle();
    expect(playback.currentChannel, isNull);
    playback.dispose();
    playlist.dispose();
    prefs.dispose();
    await tester.pump(const Duration(seconds: 31));
  });

  group("the player's This game tab", () {
    late SportsGame game;
    late List<Channel> played;
    late int closed;

    Future<void> open(WidgetTester tester, {bool on = true}) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final service = await hub([
        _source([_catalog('live', 'Live now')])
      ], on: on);
      game = _game();
      played = [];
      closed = 0;
      addon
        ..gate = Completer<void>()
        ..lists = {
          'live': [_entry('m1', 'Coventry City vs. Chelsea', start: game.start)]
        }
        ..streams = {
          'm1': [
            {'title': 'Sky Sports', 'url': 'https://s/1'},
            {'title': 'TNT Sports', 'url': 'https://s/2'},
          ]
        };
      SportsService.debugInstance = _Feed([game]);
      addTearDown(() => SportsService.debugInstance = null);
      PlayingGame.debugReset();
      final prefs = AppPreferences(storage);
      await prefs.init();
      prefs.isTelevision = true;
      final playlist = _Playlist(storage);
      final playback = PlaybackService(storage, playlist);
      // The playing channel is the game's pick: This game opens on it.
      final playing = playlist.live;
      await SportsChannelPicks.load(storage).pickForGame(game, playing.id);
      addTearDown(() {
        playback.dispose();
        playlist.dispose();
        prefs.dispose();
      });
      await tester.pumpWidget(MultiProvider(
          providers: [
            Provider<StorageService>.value(value: storage),
            ChangeNotifierProvider<AppPreferences>.value(value: prefs),
            ChangeNotifierProvider<PlaylistManager>.value(value: playlist),
            ChangeNotifierProvider<PlaybackService>.value(value: playback),
            ChangeNotifierProvider<EpgService>.value(value: epg),
            ChangeNotifierProvider<ArchiveService>.value(value: service),
          ],
          child: MaterialApp(
              home: Scaffold(
                  body: SizedBox(
            width: PlayerSidePanel.width,
            child: PlayerSidePanel(
                current: playing,
                onClose: () => closed++,
                onPlay: (c) async => played.add(c)),
          )))));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(find.text('This game'), findsOneWidget);
    }

    Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
    }

    Future<void> answer(WidgetTester tester) async {
      addon.gate!.complete();
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
    }

    String highlighted(WidgetTester tester) => tester
        .widgetList<Text>(find.descendant(
            of: find.byWidgetPredicate((w) =>
                w.runtimeType.toString() == 'PlayerPanelRow' &&
                (w as dynamic).selected == true),
            matching: find.byType(Text)))
        .map((t) => t.textSpan?.toPlainText() ?? t.data ?? '')
        .first;

    testWidgets(
        'its streams come after the sources; OK plays one, never as '
        "the game's pick", (tester) async {
      await open(tester);
      expect(find.text('Looking in your TV add-ons…'), findsOneWidget);
      await answer(tester);
      expect(highlighted(tester), 'Test channel');
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(highlighted(tester), 'Sky Sports');
      await press(tester, LogicalKeyboardKey.arrowDown);
      await press(tester, LogicalKeyboardKey.enter);
      expect(played.single.url, 'https://s/2');
      expect(closed, 1);
      expect(SportsChannelPicks.load(storage).channelIdFor(game), 'p::one');
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets(
        'the highlight stays on Choose a different channel when they '
        'arrive', (tester) async {
      await open(tester);
      await press(tester, LogicalKeyboardKey.arrowDown);
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(highlighted(tester), 'Choose a different channel');
      await answer(tester);
      expect(highlighted(tester), 'Choose a different channel');
      await press(tester, LogicalKeyboardKey.arrowUp);
      expect(highlighted(tester), 'TNT Sports');
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('off: the tab as before, nothing asked', (tester) async {
      await open(tester, on: false);
      await answer(tester);
      expect(addon.requests, isEmpty);
      expect(find.text('No other source found for this game.'), findsOneWidget);
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(highlighted(tester), 'Choose a different channel');
      await tester.pumpWidget(const SizedBox());
    });
  });
}
