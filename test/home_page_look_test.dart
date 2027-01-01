// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/xtream_series.dart';
import 'package:nox_iptv/screens/home_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/home_categories.dart';
import 'package:nox_iptv/services/home_rows.dart';
import 'package:nox_iptv/services/home_wallpaper.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/sync_merge.dart';
import 'package:nox_iptv/services/viewer_profile_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:nox_iptv/utils/home_page_look.dart';
import 'package:nox_iptv/utils/vesper_sky.dart';
import 'package:nox_iptv/widgets/home_slideshow.dart';
import 'package:nox_iptv/widgets/hub_full.dart';
import 'package:nox_iptv/widgets/vesper_backdrop.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Owner, 2026-12-29: "more option to customize the home page" (Home layout,
/// Down from the first row, Home background, Row size).

const _names = ['Alpha', 'Bravo', 'Charlie'];
const _categories = [
  HomeCategory('p', 'series', 'Alpha'),
  HomeCategory('p', 'series', 'Bravo'),
  HomeCategory('p', 'series', 'Charlie'),
];

/// The shows' wide picture, when a test asks for one.
String? _art;

/// Three rows of eight shows.
class _Fake extends PlaylistManager {
  _Fake(StorageService storage)
      : _store = storage,
        super(storage, CatalogDatabase());
  final StorageService _store;

  @override
  List<Channel> visibleChannels(
          {String? playlistId, String? groupTitle, required String category}) =>
      const [];

  @override
  String homeCategoriesSig() => _store.getHomeCategories().join('|');

  @override
  Future<HomeCategoryTitles?> homeCategoryTitles(HomeCategory category,
          {int limit = 30}) async =>
      HomeCategoryTitles(category, category.title, series: [
        for (var i = 0; i < 8; i++)
          XtreamSeries(
              seriesId: _names.indexOf(category.title) * 100 + i,
              playlistId: 'p',
              name: '${category.title} $i',
              backdropUrl: _art,
              categoryId: category.title)
      ]);
}

const _down = LogicalKeyboardKey.arrowDown;
const _up = LogicalKeyboardKey.arrowUp;
const _right = LogicalKeyboardKey.arrowRight;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
            'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
            (_) async => const StandardMessageCodec().encodeMessage([null]));
  });

  test('sizes: all, one row, saved and read back', () {
    var sizes = const HomeRowSizes();
    expect(sizes.of('a'), 0.75);
    sizes = sizes.withAll('large').withRow('a', 'small');
    sizes = HomeRowSizes.decode(sizes.encode());
    expect(sizes.of('a'), 0.6);
    expect(sizes.of('b'), 1);
    expect(sizes.withRow('a', null).of('a'), 1);
    for (final bad in [
      null,
      '',
      '[]',
      'x',
      '{"all":7,"rows":3}',
      '{"all":"huge","rows":{"a":"huge","b":2}}'
    ]) {
      expect(HomeRowSizes.decode(bad).of('a'), 0.75, reason: '$bad');
      expect(HomeRowSizes.decode(bad).own, isEmpty, reason: '$bad');
    }
    expect(homeRowSizeLabels.keys, HomeRowSizes.steps.keys);
  });

  test('a category row keeps its size when sync renames its playlist', () {
    Map<String, Object?> tagged(String v) => {'t': 's', 'v': v};
    String playlist(String id) =>
        '[{"id":"$id","mode":"m3u","m3uUrl":"http://example.com/a.m3u"}]';
    final sizes = const HomeRowSizes()
        .withRow('cat|here::vod::Films', 'large')
        .withRow('watch_list', 'small');
    final out = matchSyncPlaylists({
      AppConstants.keyPlaylists: tagged(playlist('here')),
      AppConstants.keyHomeRowSizes: tagged(sizes.encode()),
    }, {
      AppConstants.keyPlaylists: tagged(playlist('there')),
    });
    final moved = HomeRowSizes.decode(
        (out[AppConstants.keyHomeRowSizes] as Map)['v'] as String);
    expect(
        moved.own, {'cat|there::vod::Films': 'large', 'watch_list': 'small'});
  });

  test('wallpapers: a new one is first, any can be, all go with the profile',
      () async {
    final dir = await Directory.systemTemp.createTemp('wallpapers');
    addTearDown(() => dir.delete(recursive: true));
    final w = HomeWallpaper(directory: dir);
    Uint8List shade(int v) => Uint8List.fromList(img.encodePng(img.fill(
        img.Image(width: 64, height: 36),
        color: img.ColorRgb8(v, v, v))));
    Future<List<int>> shades(String viewer) async => [
          for (final f in await w.files(viewer))
            (img.decodeJpg(await f.readAsBytes())!.getPixel(8, 8).r / 50)
                    .round() *
                50,
        ];
    for (final v in [50, 100, 150]) {
      expect(await w.addFirst('main', shade(v)), isTrue);
    }
    expect(await shades('main'), [150, 50, 100]);
    expect(await w.load('main'), isNotNull);
    await w.putFirst('main', (await w.files('main'))[2]);
    expect(await shades('main'), [100, 50, 150]);
    // The first one gone: the next is the wallpaper.
    await w.removeOne('main', (await w.files('main')).first);
    expect(await shades('main'), [50, 150]);
    expect(await w.load('main'), isNotNull);
    for (var n = 2; n < HomeWallpaper.most; n++) {
      expect(await w.addFirst('main', shade(200)), isTrue);
    }
    expect(await w.addFirst('main', shade(200)), isFalse);
    expect(await w.files('main'), hasLength(HomeWallpaper.most));
    await w.addFirst('kid', shade(100));
    await w.remove('main');
    expect(await w.files('main'), isEmpty);
    expect(await w.files('kid'), hasLength(1));
  });

  Future<AppPreferences> pump(WidgetTester tester,
      {bool tv = true,
      Size size = const Size(960, 540),
      void Function(AppPreferences prefs)? before}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({AppConstants.keyShowClock: false});
    final storage = StorageService();
    await storage.init();
    await storage.setHomeRows([
      HomeRowKind.iptvRows.id,
      for (final kind in HomeRowKind.values)
        if (kind != HomeRowKind.iptvRows) '-${kind.id}',
    ]);
    await storage.setHomeCategories([for (final c in _categories) c.encoded]);
    final playlist = _Fake(storage);
    final playback = PlaybackService(storage, playlist);
    final prefs = AppPreferences(storage);
    await prefs.init();
    prefs.isTelevision = tv;
    before?.call(prefs);
    final viewers = ViewerProfileService(storage, playlist, playback);
    final epg = EpgService(storage);
    await tester.pumpWidget(MultiProvider(providers: [
      Provider<StorageService>.value(value: storage),
      ChangeNotifierProvider<PlaylistManager>.value(value: playlist),
      ChangeNotifierProvider<PlaybackService>.value(value: playback),
      ChangeNotifierProvider<AppPreferences>.value(value: prefs),
      ChangeNotifierProvider<ViewerProfileService>.value(value: viewers),
      ChangeNotifierProvider<EpgService>.value(value: epg),
    ], child: const MaterialApp(home: HomeScreen())));
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      playback.dispose();
      viewers.dispose();
      playlist.dispose();
      prefs.dispose();
      epg.dispose();
      await tester.pump();
    });
    await tester.pumpAndSettle();
    return prefs;
  }

  Future<void> press(WidgetTester tester, List<LogicalKeyboardKey> keys) async {
    for (final key in keys) {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
    }
  }

  /// The rows on the page, by a card of theirs that is there.
  List<String> rows(WidgetTester tester) => [
        for (final n in _names)
          if (find.text('$n 0').evaluate().isNotEmpty ||
              find.text('$n 1').evaluate().isNotEmpty)
            n
      ];

  /// The card with the remote.
  String card(WidgetTester tester) {
    final ctx = FocusManager.instance.primaryFocus!.context!;
    final all = <String>[];
    void visit(Element e) {
      if (e.widget case final Text t) all.add(t.data ?? '');
      e.visitChildren(visit);
    }

    (ctx as Element).visitChildren(visit);
    if (all.isEmpty) {
      ctx.visitAncestorElements((e) {
        e.visitChildren(visit);
        return all.isEmpty;
      });
    }
    return all.firstWhere((t) => _names.any((n) => t.startsWith('$n ')),
        orElse: () => '$all');
  }

  testWidgets('the default is the page as it was', (tester) async {
    await pump(tester);
    expect(rows(tester), _names);
    expect(find.byType(HubNextRow), findsNothing);
    expect(find.byType(HomeSlideshow), findsNothing);
    expect(card(tester), 'Alpha 0');
  });

  testWidgets('Full picture, row by row: one row, the remote keeps its cards',
      (tester) async {
    await pump(tester, before: (p) => p.setHomeLayout(HomeLayout.full));
    expect(rows(tester), ['Alpha']);
    expect(find.text('Bravo'), findsOneWidget, reason: "the next row's name");
    await press(tester, [_right, _right]);
    expect(card(tester), 'Alpha 2');
    await press(tester, [_down]);
    expect(rows(tester), ['Bravo']);
    expect(card(tester), 'Bravo 0');
    await press(tester, [_right, _down, _down]);
    expect(rows(tester), ['Charlie']);
    expect(card(tester), 'Charlie 0');
    await press(tester, [_up]);
    expect(card(tester), 'Bravo 1');
    await press(tester, [_up]);
    expect(card(tester), 'Alpha 2');
    // The row stands at the bottom.
    expect(tester.getBottomLeft(find.byType(HubNextRow)).dy, greaterThan(500));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Down held: no row is lost on the way', (tester) async {
    await pump(tester, before: (p) => p.setHomeLayout(HomeLayout.full));
    await tester.sendKeyDownEvent(_down);
    await tester.sendKeyRepeatEvent(_down);
    await tester.sendKeyRepeatEvent(_down);
    await tester.sendKeyUpEvent(_down);
    await tester.pumpAndSettle();
    expect(rows(tester), hasLength(1));
    expect(card(tester), startsWith(rows(tester).single));
    expect(card(tester), isNot(startsWith('Alpha')));
  });

  testWidgets('Full picture, then all the rows; Up brings the picture back',
      (tester) async {
    await pump(tester, before: (p) {
      p.setHomeLayout(HomeLayout.full);
      p.setHomeDown(HomeDown.all);
    });
    expect(rows(tester), ['Alpha']);
    await press(tester, [_right, _down]);
    expect(rows(tester), _names);
    expect(card(tester), 'Bravo 0');
    expect(find.byType(HubNextRow), findsNothing);
    await press(tester, [_down]);
    expect(card(tester), 'Charlie 0');
    await press(tester, [_up, _up]);
    expect(rows(tester), ['Alpha']);
    expect(card(tester), 'Alpha 1');
    expect(tester.takeException(), isNull);
  });

  testWidgets('a mouse wheel goes from row to row and back', (tester) async {
    await pump(tester, tv: false, size: const Size(1280, 720), before: (p) {
      p.setHomeLayout(HomeLayout.full);
      p.setHomeDown(HomeDown.all);
    });
    Future<void> wheel(double dy) async {
      final mouse = TestPointer(1, PointerDeviceKind.mouse);
      mouse.hover(const Offset(500, 300));
      await tester.sendEventToBinding(mouse.scroll(Offset(0, dy)));
      await tester.pumpAndSettle();
    }

    expect(rows(tester), ['Alpha']);
    await wheel(100);
    expect(rows(tester), _names);
    await wheel(-2000);
    await wheel(-100);
    expect(rows(tester), ['Alpha']);
  });

  testWidgets('a phone keeps its rows', (tester) async {
    await pump(tester,
        tv: false,
        size: const Size(390, 844),
        before: (p) => p.setHomeLayout(HomeLayout.full));
    expect(rows(tester), _names);
    expect(find.byType(HubNextRow), findsNothing);
  });

  Size cardSize(WidgetTester tester, String text) => tester.getSize(find
      .ancestor(of: find.text(text).last, matching: find.byType(InkWell))
      .first);

  testWidgets('row size: all, then one row from its menu', (tester) async {
    final prefs = await pump(tester);
    final usual = cardSize(tester, 'Alpha 1').width;
    prefs.setHomeRowSizes(const HomeRowSizes(all: 'small'));
    await tester.pumpAndSettle();
    expect(cardSize(tester, 'Alpha 1').width, closeTo(usual * 0.8, 4));

    await tester.sendKeyDownEvent(LogicalKeyboardKey.select);
    await tester.pump(const Duration(milliseconds: 700));
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.select);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Row size…'));
    await tester.tap(find.text('Row size…'));
    await tester.pumpAndSettle();
    expect(find.text('Like all the rows (Small)'), findsOneWidget);
    await tester.tap(find.text('Large'));
    await tester.pumpAndSettle();
    expect(prefs.homeRowSizes.own, {'cat|${_categories[0].encoded}': 'large'});
    expect(cardSize(tester, 'Alpha 1').width, closeTo(usual * 4 / 3, 4));
    expect(card(tester), 'Alpha 0');
    expect(tester.takeException(), isNull);
  });

  for (final layout in HomeLayout.values) {
    testWidgets('the biggest rows fit (${layout.name})', (tester) async {
      await pump(tester, before: (p) {
        p.setHomeLayout(layout);
        p.setHomeRowSizes(const HomeRowSizes(all: 'xlarge'));
      });
      final box = tester.getRect(find
          .ancestor(
              of: find.text('Alpha 0').last, matching: find.byType(InkWell))
          .first);
      expect(box.bottom, lessThanOrEqualTo(540));
      expect(box.top, greaterThanOrEqualTo(0));
      await press(tester, [_down, _down, _up]);
      expect(tester.takeException(), isNull);
    });
  }

  // Owner, 2026-12-31, on Cosmos' black hole: "how can I get it to show on my
  // home screen instead of the current options ? I did briefly saw it then
  // the movies backdrop appeared".
  group('Only the theme', () {
    setUp(() => _art = 'http://example.com/wide.jpg');
    tearDown(() => _art = null);

    final art = find.byWidgetPredicate(
        (w) => w.key == const ValueKey('http://example.com/wide.jpg'));

    /// The theme's own ground, and whether it takes itself for hidden.
    bool hidden(WidgetTester tester) =>
        tester.widget<VesperBackdrop>(find.byType(VesperBackdrop)).covered!();

    for (final layout in HomeLayout.values) {
      testWidgets(
          'no picture over the theme, whatever the card '
          '(${layout.name})', (tester) async {
        final prefs = await pump(tester, before: (p) {
          p.setVesper(VesperGround.blue.id);
          p.setHomeLayout(layout);
        });
        await tester.pump(const Duration(seconds: 1));
        expect(card(tester), 'Alpha 0');
        expect(art, findsWidgets);
        expect(hidden(tester), isTrue);

        prefs.setHomeBackground(HomeBackground.theme);
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        expect(art, findsNothing);
        expect(find.byType(HomeSlideshow), findsNothing);
        expect(hidden(tester), isFalse);
        await press(tester, [_right, _down]);
        await tester.pump(const Duration(seconds: 1));
        expect(card(tester), startsWith('Bravo'));
        expect(art, findsNothing);
        expect(hidden(tester), isFalse);
        expect(tester.takeException(), isNull);
      });
    }

    test('saved by its name; an unknown one is What you are on', () {
      expect(HomeBackground.decode('theme'), HomeBackground.theme);
      expect(HomeBackground.decode('later'), HomeBackground.focus);
    });
  });

  group('slideshow', () {
    late Directory dir;
    late List<File> files;
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('home_slides');
      files = [
        for (var i = 0; i < 2; i++)
          await File('${dir.path}/$i.png')
              .writeAsBytes(img.encodePng(img.Image(width: 960, height: 540))),
      ];
    });
    tearDown(() async {
      HomeSlideshow.debugSlides = null;
      await dir.delete(recursive: true);
    });

    /// Reading and decoding a picture is real work.
    Future<void> real(WidgetTester tester) async {
      for (var i = 0; i < 12; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await tester.pump(const Duration(seconds: 1));
    }

    final slide = find.byKey(const ValueKey('home-slide'));
    String? name(WidgetTester tester) {
      final f = find.byKey(const ValueKey('home-slide-name'));
      return f.evaluate().isEmpty ? null : tester.widget<Text>(f).data;
    }

    testWidgets('one after the other, whatever the remote is on',
        (tester) async {
      HomeSlideshow.debugSlides = (kind) async => [
            HomeSlide('a', () async => files[0], name: 'Film A'),
            HomeSlide('b', () async => files[1], name: 'Film B'),
          ];
      await pump(tester, before: (p) {
        p.setHomeLayout(HomeLayout.full);
        p.setHomeBackground(HomeBackground.titles);
      });
      await real(tester);
      expect(slide, findsOneWidget);
      expect(name(tester), 'Film A');
      await press(tester, [_right, _down]);
      expect(name(tester), 'Film A');
      await tester.pump(HomeSlideshow.every);
      await real(tester);
      expect(name(tester), 'Film B');
      expect(tester.takeException(), isNull);
    });

    testWidgets('nothing to show = what the remote is on', (tester) async {
      HomeSlideshow.debugSlides = (kind) async => const [];
      final prefs = await pump(tester,
          before: (p) => p.setHomeBackground(HomeBackground.photos));
      await real(tester);
      expect(slide, findsNothing);
      expect(find.byType(HomeSlideshow), findsOneWidget);
      // A picture that can't be read is passed over.
      HomeSlideshow.debugSlides = (kind) async => [
            HomeSlide('gone', () async => File('${dir.path}/gone.png')),
            HomeSlide('b', () async => files[1]),
          ];
      prefs.setHomeBackground(HomeBackground.wallpapers);
      await tester.pump();
      await real(tester);
      expect(slide, findsOneWidget);
      expect(name(tester), isNull);
    });
  });
}
