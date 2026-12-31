// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/epg_program.dart';
import 'package:nox_iptv/models/m3u_group.dart';
import 'package:nox_iptv/screens/search_screen.dart';
import 'package:nox_iptv/screens/tv_home_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/desktop_mini_player.dart';
import 'package:nox_iptv/services/device_memory_service.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/external_player.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/viewer_profile_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:nox_iptv/utils/route_observer.dart';
import 'package:nox_iptv/widgets/glass_menu_side_row.dart';
import 'package:nox_iptv/widgets/poster_card.dart';
import 'package:nox_iptv/widgets/tv_dialog_option.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Etherune (Discord, 2026-12-29): hold OK on a channel > "Search for
/// program", for a film on live TV that is half over. Owner: "I like this",
/// the menu "is already crowded" (so Edit, Record and More keep their rows
/// beside them, opened with Right) and "another way to do this" (Search's On now).
class _Live extends PlaylistManager {
  _Live(StorageService storage, {this.films = const []})
      : super(storage, CatalogDatabase());
  final List<String> films;

  static Channel _ch(String id, String name, String group) => Channel(
      id: 'p::$id',
      rawId: id,
      playlistId: 'p',
      name: name,
      group: group,
      url: 'https://example.com/$id');

  late final _tv = [
    for (var i = 1; i <= 3; i++) _ch('c$i', 'Channel $i', 'Liga'),
    _ch('rook', 'The Rookie 24/7', 'Liga'),
  ];
  late final _vod = [
    for (final (i, n) in films.indexed) _ch('f$i', n, 'Films')
  ];

  /// Merge copies… (and so a second row for More) is offered.
  bool copies = false;
  @override
  bool canMergeCopies(Channel channel) => copies;
  @override
  List<Channel> get channels => _tv;
  @override
  List<M3uGroup> get tvGroups =>
      [M3uGroup(title: 'Liga', playlistId: 'p', channels: _tv)];
  @override
  List<Channel> visibleChannels(
          {String? playlistId, String? groupTitle, required String category}) =>
      switch (category) { 'tv' => _tv, 'vod' => _vod, _ => const [] };
}

class _Guide extends EpgService {
  _Guide(super.storage, this.title);
  final String title;
  final _at = DateTime.now();
  late final _on = [
    for (final (id, t) in [
      ('c1', title),
      ('c2', title),
      ('c3', 'No information')
    ])
      EpgProgram(
          channelId: id,
          title: t,
          start: _at.subtract(const Duration(minutes: 50)),
          stop: _at.add(const Duration(minutes: 40)))
  ];

  @override
  List<EpgProgram> getPrograms(String channelId) => [
        for (final p in _on)
          if (p.channelId == channelId) p
      ];
  @override
  EpgProgram? getCurrentProgram(String channelId) =>
      getPrograms(channelId).firstOrNull;
  @override
  Future<List<EpgProgram>> searchProgrammes(String query,
          {Duration ahead = const Duration(hours: 48),
          int maxTitles = 60,
          int limit = 300,
          int sieve = 1000}) async =>
      [
        for (final p in _on)
          if (p.title.contains(query)) p
      ];
}

const _mainRows = [
  'Add to Favourites',
  'Hide this channel',
  'Edit',
  'Search for this show',
  'More',
  'Settings',
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Live playlist;
  late PlaybackService playback;

  setUp(() {
    DeviceTypeService.television = true;
    addTearDown(() => DeviceTypeService.television = false);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
            'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
            (_) async => const StandardMessageCodec().encodeMessage([null]));
  });

  Future<void> pump(WidgetTester tester, Widget page,
      {String title = 'The Rookie: Burn Rate',
      List<String> films = const [],
      List<String> recents = const [],
      bool television = true,
      Size size = const Size(960, 540),
      Channel? playing}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({AppConstants.keyShowClock: false});
    final storage = StorageService();
    await storage.init();
    for (final r in recents.reversed) {
      await storage.addRecentSearch(r);
    }
    final prefs = AppPreferences(storage);
    await prefs.init();
    prefs.isTelevision = television;
    prefs.guideViewMode = 'live';
    prefs.keepGroupsOpen = true;
    playlist = _Live(storage, films: films);
    // Both players' places for it: these tests run on a computer.
    playback = PlaybackService(storage, playlist)..currentChannel = playing;
    DesktopMiniPlayer.instance.channel.value = playing;
    addTearDown(() => DesktopMiniPlayer.instance.channel.value = null);
    final epg = _Guide(storage, title);
    final viewers = ViewerProfileService(storage, playlist, playback);
    final hub = ArchiveService(storage);
    await tester.pumpWidget(MultiProvider(
        providers: [
          Provider<StorageService>.value(value: storage),
          Provider<CatalogDatabase>.value(value: CatalogDatabase()),
          ChangeNotifierProvider<AppPreferences>.value(value: prefs),
          ChangeNotifierProvider<PlaylistManager>.value(value: playlist),
          ChangeNotifierProvider<PlaybackService>.value(value: playback),
          ChangeNotifierProvider<EpgService>.value(value: epg),
          ChangeNotifierProvider<ArchiveService>.value(value: hub),
          ChangeNotifierProvider.value(value: viewers),
        ],
        child: MaterialApp(
            theme: ThemeData.dark(),
            navigatorObservers: [appRouteObserver],
            home: page)));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 20));
      playback.dispose();
      viewers.dispose();
      playlist.dispose();
      prefs.dispose();
      epg.dispose();
      hub.dispose();
      await tester.pump();
    });
  }

  Future<void> key(WidgetTester tester, LogicalKeyboardKey k,
      [int times = 1]) async {
    for (var i = 0; i < times; i++) {
      await tester.sendKeyEvent(k);
      await tester.pumpAndSettle();
    }
  }

  Finder row(String label) => find.descendant(
      of: find.byWidgetPredicate(
          (w) => w.runtimeType.toString() == '_SelectableRow'),
      matching: find.text(label));

  /// Opens the group and holds OK on [channel].
  Future<void> hold(WidgetTester tester, String channel) async {
    Focus.of(tester.element(find.text('Liga').first)).requestFocus();
    await tester.pumpAndSettle();
    await key(tester, LogicalKeyboardKey.select);
    await tester.pump(const Duration(milliseconds: 800));
    Focus.of(tester.element(row(channel).first)).requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.select);
    await tester.pump(const Duration(milliseconds: 600));
    for (var i = 0; i < 4; i++) {
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.select);
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
  }

  List<String> texts(WidgetTester tester, Finder of) => [
        for (final t in tester.widgetList<Text>(
            find.descendant(of: of, matching: find.byType(Text))))
          t.data ?? ''
      ];
  List<String> menu(WidgetTester tester) => [
        for (final o
            in tester.widgetList<TvDialogOption>(find.byType(TvDialogOption)))
          texts(tester, find.byWidget(o)).join(' / ')
      ];

  /// The menu row the remote is on.
  String? on(WidgetTester tester) {
    final option = FocusManager.instance.primaryFocus?.context
        ?.findAncestorWidgetOfExactType<TvDialogOption>();
    return option == null
        ? null
        : texts(tester, find.byWidget(option)).join(' / ');
  }

  /// Down to the menu row that starts with [label].
  Future<void> to(WidgetTester tester, String label) async {
    for (var i = 0; i < 12 && !(on(tester) ?? '').startsWith(label); i++) {
      await key(tester, LogicalKeyboardKey.arrowDown);
    }
    expect(on(tester), startsWith(label));
  }

  String? card() => FocusManager.instance.primaryFocus?.context
      ?.findAncestorWidgetOfExactType<PosterCard>()
      ?.title;
  String field(WidgetTester tester) =>
      tester.widget<TextField>(find.byType(TextField)).controller!.text;

  group('the channel menu', () {
    testWidgets('short, Edit\'s rows beside it with Right, Left / Back closes',
        (tester) async {
      await pump(tester, const TvHomeScreen());
      await hold(tester, 'Channel 2');
      expect(menu(tester), [
        'Add to Favourites',
        'Hide this channel',
        'Edit',
        'Search for this show / The Rookie: Burn Rate',
        'Channel link', // More's only row here
        'Settings',
      ]);
      expect(on(tester), 'Add to Favourites', reason: 'hold, OK = favourite');

      await key(tester, LogicalKeyboardKey.arrowDown, 2);
      expect(on(tester), 'Edit');
      final menuAt = tester.getTopLeft(find.text('Settings'));
      await key(tester, LogicalKeyboardKey.arrowRight);
      expect(on(tester), 'Select…');
      expect(find.text('Rename…'), findsOneWidget);
      expect(find.text('Move to group…'), findsOneWidget);
      expect(tester.getTopLeft(find.text('Settings')), menuAt,
          reason: 'the menu stays where it is');
      expect(tester.getTopLeft(find.text('Select…')).dx,
          greaterThan(tester.getTopRight(find.text('Edit')).dx),
          reason: 'beside it');
      for (final t in ['Select…', 'Rename…']) {
        final r = tester.getRect(find.text(t));
        expect(r.right <= 960 && r.bottom <= 540, isTrue, reason: '$t: $r');
      }

      // Up at the top stays in it; Left goes back to the row.
      await key(tester, LogicalKeyboardKey.arrowUp);
      expect(on(tester), 'Select…');
      await key(tester, LogicalKeyboardKey.arrowDown);
      expect(on(tester), isNot('Select…'));
      await key(tester, LogicalKeyboardKey.arrowLeft);
      expect(on(tester), 'Edit');
      expect(find.text('Rename…'), findsNothing);

      // OK opens it too, Back closes only it, then the menu.
      await key(tester, LogicalKeyboardKey.select);
      expect(on(tester), 'Select…');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(on(tester), 'Edit');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(TvDialogOption), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a row beside it does what it says', (tester) async {
      await pump(tester, const TvHomeScreen());
      await hold(tester, 'Channel 2');
      await to(tester, 'Edit');
      await key(tester, LogicalKeyboardKey.arrowRight);
      await to(tester, 'Rename…');
      await key(tester, LogicalKeyboardKey.select);
      expect(find.byType(GlassMenuSideRow), findsNothing);
      expect(find.byType(TextField), findsOneWidget, reason: 'the new name');
    });

    testWidgets('More: the player apps, the link and the copies',
        (tester) async {
      ExternalPlayer.onAndroid = () => true;
      addTearDown(() {
        ExternalPlayer.onAndroid = () => Platform.isAndroid;
        ExternalPlayer.instance.reset();
      });
      await pump(tester, const TvHomeScreen());
      playlist.copies = true;
      final storage =
          tester.element(find.byType(TvHomeScreen)).read<StorageService>();
      ExternalPlayer.instance.attach(storage, playback);
      await storage.setExternalPlayerApp('net.gtvbox.videoplayer',
          label: 'Vimu');
      await hold(tester, 'Channel 2');
      expect(menu(tester), [
        'Add to Favourites',
        'Hide this channel',
        'Edit',
        'Search for this show / The Rookie: Burn Rate',
        'More',
        'Settings',
      ]);
      await to(tester, 'More');
      await key(tester, LogicalKeyboardKey.arrowRight);
      final all = menu(tester);
      expect(all.where((r) => !_mainRows.any(r.startsWith)), [
        'Open in Vimu',
        'Open in another player…',
        'Channel link',
        'Merge copies…',
      ]);
      expect(on(tester), 'Open in Vimu');
      // A tap on another row: its options take the place of these.
      await tester.tap(find.text('Edit'));
      await tester.pumpAndSettle();
      expect(find.text('Open in Vimu'), findsNothing);
      expect(on(tester), 'Select…');
      await tester.tap(find.text('More'));
      await tester.pumpAndSettle();
      expect(find.text('Select…'), findsNothing);
      expect(on(tester), 'Open in Vimu');
      await key(tester, LogicalKeyboardKey.arrowLeft);
      expect(on(tester), 'More');
      expect(find.text('Open in Vimu'), findsNothing);
    });

    testWidgets('a phone: over the menu, on the screen', (tester) async {
      DeviceTypeService.television = false;
      await tester.pumpWidget(const SizedBox());
      tester.view.physicalSize = const Size(390, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
              body: Center(
                  child: SizedBox(
                      width: 330,
                      child: GlassMenuSideRow(label: 'More', options: [
                        for (final t in ['One', 'Two'])
                          TvDialogOption(onPressed: () {}, child: Text(t)),
                      ]))))));
      await tester.tap(find.text('More'));
      await tester.pumpAndSettle();
      for (final t in ['One', 'Two']) {
        final r = tester.getRect(find.ancestor(
            of: find.text(t), matching: find.byType(TvDialogOption)));
        expect(r.left >= 0 && r.right <= 390, isTrue, reason: '$t: $r');
      }
    });

    testWidgets('no row without a show to look for', (tester) async {
      await pump(tester, const TvHomeScreen());
      await hold(tester, 'Channel 3');
      expect(menu(tester), contains('Add to Favourites'));
      expect(find.text('Search for this show'), findsNothing);
    });
  });

  group('Search for this show', () {
    testWidgets('from the menu: the film first, the remote on it',
        (tester) async {
      await pump(tester, const TvHomeScreen(),
          title: 'The Rookie (1990)',
          films: ['The Rookie', 'Rookie of the Year']);
      await hold(tester, 'Channel 2');
      await to(tester, 'Search for this show / The Rookie (1990)');
      await key(tester, LogicalKeyboardKey.select);
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(find.byType(SearchScreen), findsOneWidget);
      expect(field(tester), 'The Rookie');
      expect(card(), 'The Rookie');
      expect(tester.getTopLeft(find.text('Movies').first).dy,
          lessThan(tester.getTopLeft(find.text('Live TV').first).dy),
          reason: 'films lead, then channels');
    });

    for (final playing in [false, true]) {
      testWidgets(
          'Back from it: the channel held, '
          '${playing ? 'not the one playing' : 'not the tabs'}',
          (tester) async {
        await pump(tester, const TvHomeScreen(),
            films: ['The Rookie'],
            playing: playing ? _Live._ch('c1', 'Channel 1', 'Liga') : null);
        await hold(tester, 'Channel 2');
        await to(tester, 'Search for this show');
        await key(tester, LogicalKeyboardKey.select);
        await tester.pump(const Duration(seconds: 1));
        await tester.pumpAndSettle();
        expect(find.byType(SearchScreen), findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        await tester.pump(const Duration(seconds: 1));
        await tester.pumpAndSettle();
        expect(find.byType(SearchScreen), findsNothing);
        final at = FocusManager.instance.primaryFocus!.context!;
        expect(
            find.descendant(
                of: find.byElementPredicate((e) => identical(e, at)),
                matching: find.text('Channel 2')),
            findsOneWidget);
      });
    }

    testWidgets('an episode\'s name finds nothing: the show alone',
        (tester) async {
      await pump(
          tester,
          const SearchScreen(
              initialScope: 'TV', showTitle: 'The Rookie: Burn Rate'),
          films: ['The Rookie S01']);
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(field(tester), 'The Rookie');
      expect(card(), 'The Rookie S01');
    });

    testWidgets('a film found keeps its whole title', (tester) async {
      await pump(
          tester,
          const SearchScreen(
              initialScope: 'TV', showTitle: 'The Rookie: Burn Rate'),
          films: ['The Rookie: Burn Rate', 'The Rookie']);
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(field(tester), 'The Rookie: Burn Rate');
      expect(card(), 'The Rookie: Burn Rate');
    });

    testWidgets('typing after it: channels lead again', (tester) async {
      await pump(tester,
          const SearchScreen(initialScope: 'TV', showTitle: 'The Rookie'),
          films: ['The Rookie']);
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(card(), 'The Rookie');
      await key(tester, LogicalKeyboardKey.arrowUp, 2);
      await key(tester, LogicalKeyboardKey.select);
      await tester.enterText(find.byType(TextField), 'rookie');
      await tester.pump(const Duration(milliseconds: 1600));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.text('Live TV').first).dy,
          lessThan(tester.getTopLeft(find.text('Movies').first).dy));
    });
  });

  group('On now in Search', () {
    final playing = _Live._ch('c1', 'Channel 1', 'Liga');

    testWidgets('one press for what plays, before the recent searches',
        (tester) async {
      await pump(tester, const SearchScreen(initialScope: 'TV'),
          playing: playing,
          title: 'The Rookie',
          films: ['The Rookie'],
          recents: ['hockey']);
      expect(find.byType(ActionChip), findsNWidgets(2));
      await key(tester, LogicalKeyboardKey.arrowDown);
      await key(tester, LogicalKeyboardKey.select);
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(field(tester), 'The Rookie');
      expect(card(), 'The Rookie');
    });

    testWidgets('no recent search: there alone, the remote reaches it',
        (tester) async {
      await pump(tester, const SearchScreen(initialScope: 'TV'),
          playing: playing);
      expect(find.text('On now: The Rookie: Burn Rate'), findsOneWidget);
      expect(find.text('Recent searches'), findsNothing);
      await key(tester, LogicalKeyboardKey.arrowDown);
      expect(
          FocusManager.instance.primaryFocus?.context
              ?.findAncestorWidgetOfExactType<ActionChip>(),
          isNotNull);
    });

    for (final (label, channel) in [
      ('nothing plays', null),
      ('nothing to look for', _Live._ch('c3', 'Channel 3', 'Liga')),
    ]) {
      testWidgets('$label: no chip', (tester) async {
        await pump(tester, const SearchScreen(initialScope: 'TV'),
            playing: channel);
        expect(find.byType(ActionChip), findsNothing);
      });
    }
  });
}
