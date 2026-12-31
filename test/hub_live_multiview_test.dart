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
import 'package:nox_iptv/screens/archive_live_tv_screen.dart';
import 'package:nox_iptv/screens/desktop_multiview_screen.dart';
import 'package:nox_iptv/screens/multiview_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/archive_api_service.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/hub_live_channels.dart';
import 'package:nox_iptv/services/multiview_presets.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:nox_iptv/widgets/sports_mode_live_panel.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'native_live_zap_test.dart' show ZapPlaylist, ZapStorage;

/// Media Hub's live channels in Multiview (Andrew12345, Discord 2026-12-27;
/// owner, 2026-12-29: from Multiview's picker and from Media Hub > Live TV,
/// "so they can choose where to start"). A made-up TV add-on.
class _Addon {
  final requests = <String>[];

  /// Holds the stream answers back until it completes.
  Completer<void>? gate;
  Map<String, List<Map<String, Object?>>> lists = {};
  Map<String, List<String>> streams = {};

  int asked(String path) => requests.where((r) => r == path).length;

  late final client = MockClient((request) async {
    final path = Uri.decodeComponent(request.url.path);
    requests.add(path);
    for (final e in lists.entries) {
      if (path == '/catalog/tv/${e.key}.json') {
        return http.Response.bytes(
            utf8.encode(jsonEncode({'metas': e.value})), 200);
      }
    }
    if (path.startsWith('/stream/')) await gate?.future;
    for (final e in streams.entries) {
      if (path == '/stream/tv/${e.key}.json') {
        return http.Response.bytes(
            utf8.encode(jsonEncode({
              'streams': [
                for (final u in e.value) {'url': u, 'name': u.split('/').last}
              ]
            })),
            200);
      }
    }
    return http.Response('{}', 404);
  });
}

Map<String, Object?> _entry(String id, String name) =>
    {'id': id, 'type': 'tv', 'name': name};

ArchiveSource _source(List<(String, String)> catalogs,
        {String host = 'addon.example', String name = 'My add-on'}) =>
    ArchiveSource(
        manifestUrl: 'https://$host/manifest.json',
        name: name,
        catalogs: [
          for (final (id, title) in catalogs)
            ArchiveCatalog.fromJson({'type': 'tv', 'id': id, 'name': title})!
        ]);

class _Epg extends EpgService {
  _Epg(super.storage);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ZapStorage storage;
  late _Addon addon;
  late ArchiveService hub;

  Future<void> start(List<ArchiveSource> sources,
      {Map<String, Object> saved = const {}}) async {
    SharedPreferences.setMockInitialValues({
      AppConstants.keyArchiveSources:
          jsonEncode([for (final s in sources) s.toJson()]),
      AppConstants.keyMultiviewHideTips: true,
      ...saved,
    });
    storage = ZapStorage();
    await storage.init();
    addon = _Addon();
    hub = ArchiveService(storage, api: ArchiveApiService(client: addon.client));
  }

  setUp(() {
    HubLiveChannels.instance.debugReset();
    SportsModeLivePanelState.debugReset();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
            'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
            (_) async => const StandardMessageCodec().encodeMessage([null]));
  });

  Future<void> pump(WidgetTester tester, Widget home) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final prefs = AppPreferences(storage);
    await prefs.init();
    prefs.isTelevision = true;
    final playlist = ZapPlaylist(storage);
    await tester.pumpWidget(MultiProvider(
      providers: [
        Provider<StorageService>.value(value: storage),
        ChangeNotifierProvider.value(value: prefs),
        ChangeNotifierProvider<PlaylistManager>.value(value: playlist),
        ChangeNotifierProvider<ArchiveService>.value(value: hub),
        ChangeNotifierProvider<PlaybackService>(
            create: (_) => PlaybackService(storage, playlist)),
        ChangeNotifierProvider<EpgService>(create: (_) => _Epg(storage)),
      ],
      child: MaterialApp(home: home),
    ));
    await tester.pump();
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await settle(tester);
  }

  /// The channel name the tests look for in a panel row.
  Finder row(String text) => find.text(text);

  group('the channels', () {
    test('groups of every TV add-on, read once in ten minutes', () async {
      await start([
        _source([('news', 'News'), ('sport', 'Sports')]),
        _source([('kids', 'Kids')], host: 'other.example', name: 'Other'),
      ]);
      addon.lists = {
        'news': [_entry('n1', 'News One'), _entry('n2', 'News Two')],
        'sport': [_entry('s1', 'Sports One'), _entry('n1', 'News One')],
        'kids': [_entry('k1', 'Kids One')],
      };
      final live = HubLiveChannels.instance;
      expect(live.cachedGroups(hub), isNull);
      // Two asking at once share one answer.
      final both = await Future.wait([live.groups(hub), live.groups(hub)]);
      expect(addon.asked('/catalog/tv/news.json'), 1);
      expect(both.first.map((g) => (g.title, g.source)), [
        ('News', 'My add-on'),
        ('Sports', 'My add-on'),
        ('Kids', 'Other'),
      ]);
      // The same channel in two groups counts once.
      expect(HubLiveChannels.channelsOf(both.first).map((c) => c.name),
          ['News One', 'News Two', 'Sports One', 'Kids One']);
      await live.groups(hub);
      expect(addon.asked('/catalog/tv/news.json'), 1);
      expect(live.cachedGroups(hub)!.length, 3);
      await live.groups(hub, again: true);
      expect(addon.asked('/catalog/tv/news.json'), 2);
    });

    test('an add-on that answers nothing is asked again the next time',
        () async {
      await start([
        _source([('news', 'News')])
      ]);
      final live = HubLiveChannels.instance;
      expect(await live.groups(hub), isEmpty);
      addon.lists = {
        'news': [_entry('n1', 'News One')]
      };
      expect((await live.groups(hub)).single.title, 'News');
    });

    test('a channel has no address until its add-on is asked', () async {
      await start([
        _source([('news', 'News')])
      ]);
      addon
        ..lists = {
          'news': [_entry('n1', 'News One'), _entry('n2', 'News Two')]
        }
        ..streams = {
          'n1': ['https://cdn.example/a.m3u8', 'https://cdn.example/b.m3u8']
        };
      final live = HubLiveChannels.instance;
      final channels = (await live.groups(hub)).single.channels;
      final one = channels.first;
      expect(HubLiveChannels.needsLink(one), isTrue);
      expect(one.isLive, isTrue);
      final opened = (await live.open(hub, one))!;
      expect(opened.id, one.id);
      expect(opened.url, 'https://cdn.example/a.m3u8');
      expect(HubLiveChannels.needsLink(opened), isFalse);
      // No streams: null.
      expect(await live.open(hub, channels.last), isNull);

      // Stream sources: the other one, taken again by a reload.
      final sources = live.sourcesOf(hub, one);
      final options = await sources.load(one.id);
      expect(options.length, 2);
      expect(sources.current(one.id)!.stream.url, 'https://cdn.example/a.m3u8');
      await sources.remember(one.id, options.last);
      // Opened again at once: the links it just gave. A reload asks it.
      final asked = addon.asked('/stream/tv/n1.json');
      await live.open(hub, one);
      expect(addon.asked('/stream/tv/n1.json'), asked);
      expect((await live.open(hub, one, again: true))!.url,
          'https://cdn.example/b.m3u8');
      expect(addon.asked('/stream/tv/n1.json'), asked + 1);
      expect((await live.open(hub, one))!.url, 'https://cdn.example/b.m3u8');
    });

    test("a playlist's channel is never one of them", () {
      expect(
          HubLiveChannels.needsLink(Channel(
              id: 'p::1',
              rawId: '1',
              playlistId: 'p',
              name: 'One',
              group: 'News',
              url: '')),
          isFalse);
    });
  });

  group('presets', () {
    test('a Media Hub channel comes back after a restart', () async {
      final source = _source([('news', 'News')]);
      await start([source]);
      addon
        ..lists = {
          'news': [_entry('n1', 'News One')]
        }
        ..streams = {
          'n1': ['https://cdn.example/a.m3u8']
        };
      final one =
          (await HubLiveChannels.instance.groups(hub)).single.channels.single;
      final tv = Channel(
          id: 'p::1',
          rawId: '1',
          playlistId: 'p',
          name: 'News One',
          group: 'News',
          url: 'http://host/live/1.ts');
      final preset = MultiviewPresets.fromScreens(channels: [
        await HubLiveChannels.instance.open(hub, one),
        tv,
      ], main: false, pip: false, audio: 0, hubRef: hub.liveChannelRef)!;
      final json = jsonEncode(preset.toJson());
      // Its link (often private, and gone in an hour) is never saved.
      expect(json, isNot(contains('cdn.example')));

      // A fresh start: no list read yet.
      final fresh =
          ArchiveService(storage, api: ArchiveApiService(client: addon.client));
      expect(fresh.knowsLive(one.id), isFalse);
      final saved = MultiviewPreset.fromJson(jsonDecode(json))!;
      final found = MultiviewPresets.resolve(saved, [tv],
          hubChannel: fresh.liveChannelFrom);
      expect(found.missing, 0);
      expect(found.channels.map((c) => c?.id), [one.id, tv.id]);
      expect(HubLiveChannels.needsLink(found.channels.first!), isTrue);
      expect(
          (await HubLiveChannels.instance.open(fresh, found.channels.first!))!
              .url,
          'https://cdn.example/a.m3u8');

      // Its add-on is gone: missing, never the playlist's namesake.
      await start([]);
      final gone = MultiviewPresets.resolve(saved, [tv],
          hubChannel: hub.liveChannelFrom);
      expect(gone.missing, 1);
      expect(gone.channels.first, isNull);
    });
  });

  group("Multiview's guide", () {
    Future<(List<Channel>, GlobalKey<SportsModeLivePanelState>)> panel(
        WidgetTester tester,
        {bool withHub = true}) async {
      final played = <Channel>[];
      final key = GlobalKey<SportsModeLivePanelState>();
      await pump(
          tester,
          Scaffold(
              body: Align(
                  alignment: Alignment.centerLeft,
                  child: SportsModeLivePanel(
                      key: key,
                      hub: withHub ? hub : null,
                      onPlay: (c, _) async => played.add(c)))));
      await settle(tester);
      return (played, key);
    }

    testWidgets('a Media Hub row opens onto the add-ons groups',
        (tester) async {
      await start([
        _source([('news', 'Hub news'), ('sport', 'Hub sports')])
      ]);
      addon.lists = {
        'news': [_entry('n1', 'News One')],
        'sport': [_entry('s1', 'Sports One'), _entry('s2', 'Sports Two')],
      };
      final (played, _) = await panel(tester);
      expect(row('Media Hub'), findsOneWidget);
      // Nothing is asked of an add-on nobody opens.
      expect(addon.requests, isEmpty);
      expect(row('Hub sports'), findsNothing);
      await tester.tap(row('Media Hub'));
      await settle(tester);
      expect(row('Hub news'), findsOneWidget);
      await tester.tap(row('Hub sports'));
      await settle(tester);
      expect(row('Sports Two'), findsOneWidget);
      // No guide for them: the add-on's name, not "No program data".
      expect(row('My add-on'), findsNWidgets(2));
      await tester.tap(row('Sports Two'));
      await settle(tester);
      expect(played.single.name, 'Sports Two');
      expect(HubLiveChannels.needsLink(played.single), isTrue);
      // OK on the row again folds them.
      await tester.tap(row('Media Hub'));
      await settle(tester);
      expect(row('Hub news'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('opens on the group Media Hub was on', (tester) async {
      final source = _source([('news', 'Hub news'), ('sport', 'Hub sports')]);
      await start([source]);
      addon.lists = {
        'news': [_entry('n1', 'News One')],
        'sport': [_entry('s1', 'Sports One')],
      };
      await tester.runAsync(() => HubLiveChannels.instance.rows(hub));
      SportsModeLivePanelState.startOnHub(
          HubLiveGroup.keyOf(source, 'Hub sports'));
      final (_, key) = await panel(tester);
      key.currentState!.openGuide();
      await settle(tester);
      expect(row('Sports One'), findsOneWidget);
      expect(row('News One'), findsNothing);
    });

    testWidgets('no TV add-on, or outside Multiview: no such row',
        (tester) async {
      await start([]);
      await panel(tester);
      expect(row('Media Hub'), findsNothing);
      await start([
        _source([('news', 'Hub news')])
      ]);
      await panel(tester, withHub: false);
      expect(row('Media Hub'), findsNothing);
    });
  });

  group('Media Hub > Live TV', () {
    Future<void> open(WidgetTester tester,
        {Map<String, Object> saved = const {}}) async {
      await start([
        _source([('news', 'Hub news'), ('sport', 'Hub sports')])
      ], saved: saved);
      addon.lists = {
        'news': [_entry('n1', 'News One'), _entry('n2', 'News Two')],
        'sport': [_entry('s1', 'Sports One')],
      };
      await pump(tester, const ArchiveLiveTvScreen());
      await settle(tester);
      expect(find.textContaining('Hub news'), findsOneWidget);
    }

    testWidgets('Up from the first row = Multiview, its guide on this row',
        (tester) async {
      await open(tester);
      await press(tester, LogicalKeyboardKey.arrowDown);
      await press(tester, LogicalKeyboardKey.arrowUp);
      await press(tester, LogicalKeyboardKey.arrowUp);
      expect(
          FocusManager.instance.primaryFocus!.debugLabel, 'hub-live-multiview');
      // Down: back among the channels.
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(FocusManager.instance.primaryFocus!.debugLabel, 'hub-live-grid');
      await press(tester, LogicalKeyboardKey.arrowUp);
      await press(tester, LogicalKeyboardKey.select);
      expect(find.byType(DesktopMultiviewScreen), findsOneWidget);
      expect(find.byType(SportsModeLivePanel), findsOneWidget);
      expect(
          find.descendant(
              of: find.byType(SportsModeLivePanel), matching: row('News Two')),
          findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('hold OK: Play in Multiview; a press alone still plays',
        (tester) async {
      await open(tester);
      await press(tester, LogicalKeyboardKey.arrowRight);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.select);
      await tester.pump(const Duration(milliseconds: 500));
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.select);
      await settle(tester);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
      await settle(tester);
      // The hold opened the menu and played nothing.
      expect(row('Play in Multiview'), findsOneWidget);
      expect(addon.requests.where((r) => r.startsWith('/stream/')), isEmpty);
      await tester.tap(row('Play in Multiview'));
      await settle(tester);
      final view = tester
          .widget<DesktopMultiviewScreen>(find.byType(DesktopMultiviewScreen));
      expect(view.initialChannel!.name, 'News Two');
      expect(view.pickFirst, isFalse);
      expect(addon.asked('/stream/tv/n2.json'), 1);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 6));

      await open(tester);
      await press(tester, LogicalKeyboardKey.select);
      expect(find.byType(DesktopMultiviewScreen), findsNothing);
      expect(addon.asked('/stream/tv/n1.json'), 1);
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('Multiview hidden in Settings: neither shows', (tester) async {
      await open(tester, saved: {AppConstants.keyHideMultiview: true});
      expect(row('Multiview'), findsNothing);
      await press(tester, LogicalKeyboardKey.arrowUp);
      expect(FocusManager.instance.primaryFocus!.debugLabel, 'hub-live-grid');
    });
  });

  group('a screen', () {
    Future<Channel> one() async {
      await start([
        _source([('news', 'Hub news')])
      ]);
      addon.lists = {
        'news': [_entry('n1', 'News One')]
      };
      return (await HubLiveChannels.instance.groups(hub))
          .single
          .channels
          .single;
    }

    testWidgets('Android: says it is opening, then that there is no stream',
        (tester) async {
      final channel = (await tester.runAsync(one))!;
      addon.gate = Completer<void>();
      await pump(tester, MultiviewScreen(initialChannel: channel));
      await settle(tester);
      expect(find.byType(MultiviewOpeningBadge), findsOneWidget);
      expect(addon.asked('/stream/tv/n1.json'), 1);
      addon.gate!.complete();
      await settle(tester);
      expect(find.byType(MultiviewOpeningBadge), findsNothing);
      expect(find.text('No playable stream for this title.'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('computers and Apple TV: the same', (tester) async {
      final channel = (await tester.runAsync(one))!;
      addon.gate = Completer<void>();
      await pump(tester, DesktopMultiviewScreen(initialChannel: channel));
      await settle(tester);
      expect(find.byType(MultiviewOpeningBadge), findsOneWidget);
      addon.gate!.complete();
      await settle(tester);
      expect(find.byType(MultiviewOpeningBadge), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 6));
    });
  });
}
