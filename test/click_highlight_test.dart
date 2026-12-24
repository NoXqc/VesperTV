// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/m3u_group.dart';
import 'package:nox_iptv/screens/tv_home_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/viewer_profile_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:nox_iptv/utils/route_observer.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'wide_guide_back_test.dart' show GuideEpg, GuidePlaylist;

/// Forty live groups and forty movie categories: columns that scroll.
class _Playlist extends GuidePlaylist {
  _Playlist(super.storage);

  static Channel _ch(String id, String name, String group) => Channel(
      id: 'p::$id',
      rawId: id,
      playlistId: 'p',
      name: name,
      group: group,
      url: 'https://example.com/$id');

  final _live = [
    for (var i = 0; i < 40; i++) _ch('c$i', 'Channel $i', 'Live group $i')
  ];
  final _films = [
    for (var i = 0; i < 40; i++) _ch('xt_vod_$i', 'Film $i', 'Category $i')
  ];

  @override
  List<Channel> get channels => _live;

  @override
  List<M3uGroup> get tvGroups => [
        for (final c in _live)
          M3uGroup(title: c.group, playlistId: 'p', channels: [c])
      ];

  @override
  List<M3uGroup> get vodGroups => [
        for (final c in _films)
          M3uGroup(title: c.group, playlistId: 'p', channels: [c])
      ];

  @override
  List<Channel> visibleChannels(
          {String? playlistId, String? groupTitle, required String category}) =>
      [
        for (final c in category == 'vod' ? _films : _live)
          if (groupTitle == null || c.group == groupTitle) c
      ];
}

/// A mouse click brings the highlight along (GitHub #65): the tab or group
/// left behind kept the bright box, the one just opened only an outline.
void main() {
  late TestGesture mouse;

  Future<void> pumpHome(WidgetTester tester) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
            'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
            (_) async => const StandardMessageCodec().encodeMessage([null]));
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({
      AppConstants.keyShowClock: false,
      AppConstants.keyMainTabs: 'column',
    });
    final storage = StorageService();
    await storage.init();
    final prefs = AppPreferences(storage);
    await prefs.init();
    prefs.isTelevision = false;
    prefs.guideViewMode = 'timeline';
    final playlist = _Playlist(storage);
    final playback = PlaybackService(storage, playlist);
    final epg = GuideEpg(storage);
    final viewers = ViewerProfileService(storage, playlist, playback);
    final archive = ArchiveService(storage);
    await tester.pumpWidget(MultiProvider(
        providers: [
          Provider<StorageService>.value(value: storage),
          ChangeNotifierProvider<AppPreferences>.value(value: prefs),
          ChangeNotifierProvider<PlaylistManager>.value(value: playlist),
          ChangeNotifierProvider<PlaybackService>.value(value: playback),
          ChangeNotifierProvider<EpgService>.value(value: epg),
          ChangeNotifierProvider<ViewerProfileService>.value(value: viewers),
          ChangeNotifierProvider<ArchiveService>.value(value: archive),
        ],
        child: MaterialApp(
            navigatorObservers: [appRouteObserver],
            home: const TvHomeScreen())));
    await tester.pumpAndSettle();
    addTearDown(() async {
      await tester.pump(const Duration(seconds: 20));
      await tester.pumpWidget(const SizedBox());
      viewers.dispose();
      playback.dispose();
      playlist.dispose();
      prefs.dispose();
      epg.dispose();
      archive.dispose();
      await tester.pump();
    });
    mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(1200, 700));
    addTearDown(() => mouse.removePointer());
  }

  Future<void> click(WidgetTester tester, Finder on) async {
    final at = tester.getCenter(on);
    await mouse.moveTo(at);
    await tester.pump();
    await mouse.down(at);
    await mouse.up();
    await tester.pumpAndSettle();
  }

  Finder tab(String id) => find.byKey(ValueKey('tab-row-$id'));

  /// Whether the highlight is on [row] (its focus node is the lit one).
  bool lit(WidgetTester tester, Finder row) {
    final node = FocusManager.instance.primaryFocus;
    if (node?.context == null || node is FocusScopeNode) return false;
    final box = node!.context!.findRenderObject()! as RenderBox;
    final at = box.localToGlobal(box.size.center(Offset.zero));
    return tester.getRect(row).contains(at) && box.size.width < 400;
  }

  Future<void> key(WidgetTester tester, LogicalKeyboardKey k) async {
    await tester.sendKeyEvent(k);
    await tester.pumpAndSettle();
  }

  Finder group(int i) => find.byKey(ValueKey('p::Live group $i'));

  /// A row of the groups column by its name.
  Finder rowOf(String name) => find
      .ancestor(of: find.text(name).first, matching: find.byType(InkWell))
      .first;

  testWidgets('a clicked tab takes the highlight', (tester) async {
    await pumpHome(tester);
    await click(tester, tab('Movies'));
    await click(tester, tab('TV Shows'));
    expect(lit(tester, tab('TV Shows')), isTrue);
    expect(lit(tester, tab('Movies')), isFalse);
    // The arrows go on from there.
    await key(tester, LogicalKeyboardKey.arrowUp);
    expect(lit(tester, tab('Movies')), isTrue);
  });

  testWidgets('so do the rows of the groups column', (tester) async {
    await pumpHome(tester);
    await click(tester, tab('Movies'));
    await key(tester, LogicalKeyboardKey.arrowRight);
    final whatsNew = rowOf("What's New");
    expect(lit(tester, whatsNew), isTrue);
    for (final name in ['History', 'Favourites', 'All']) {
      await click(tester, rowOf(name));
      expect(lit(tester, rowOf(name)), isTrue, reason: name);
      expect(lit(tester, whatsNew), isFalse, reason: name);
    }
  });

  testWidgets(
      'a live group opens its guide, the groups stay put, and Left '
      'comes back to it', (tester) async {
    await pumpHome(tester);
    await key(tester, LogicalKeyboardKey.arrowRight);
    for (var i = 0; i < 12; i++) {
      await key(tester, LogicalKeyboardKey.arrowDown);
    }
    final from = [
      for (var i = 0; i < 40; i++)
        if (group(i).evaluate().isNotEmpty && lit(tester, group(i))) i
    ].single;
    final to = from + 2;
    final column = Scrollable.of(tester.element(group(to))).position;
    final offset = column.pixels;
    expect(offset, greaterThan(0));
    await click(tester, group(to));
    expect(find.text('Channel $to'), findsWidgets);
    expect(tester.getSize(tab('TV')).width, lessThan(100),
        reason: 'the columns fold for the guide');
    expect(column.pixels, offset, reason: 'nothing moves under the pointer');
    await key(tester, LogicalKeyboardKey.arrowLeft);
    expect(lit(tester, group(to)), isTrue);
    // With the arrows the column follows, as ever.
    await key(tester, LogicalKeyboardKey.arrowDown);
    expect(lit(tester, group(to + 1)), isTrue);
    expect(column.pixels, greaterThan(offset));
  });

  testWidgets('clicked from another column, a row leaves the highlight there',
      (tester) async {
    await pumpHome(tester);
    await click(tester, tab('Movies'));
    await key(tester, LogicalKeyboardKey.arrowRight);
    for (var i = 0; i < 6; i++) {
      await key(tester, LogicalKeyboardKey.arrowDown);
    }
    // Into the posters: the columns fold.
    await key(tester, LogicalKeyboardKey.enter);
    final category = find.byKey(const ValueKey('p::Category 3'));
    expect(tester.getSize(category).width, lessThan(100));
    final before = FocusManager.instance.primaryFocus;
    await click(tester, find.byIcon(Icons.apps).first);
    expect(FocusManager.instance.primaryFocus, before);
  });
}
