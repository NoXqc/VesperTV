import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/xtream_series.dart';
import 'package:nox_iptv/screens/group_catalog_screen.dart';
import 'package:nox_iptv/screens/movie_detail_screen.dart';
import 'package:nox_iptv/screens/series_detail_screen.dart';
import 'package:nox_iptv/screens/settings/settings_catalog.dart';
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
import 'package:nox_iptv/widgets/phone_pill_bar.dart';
import 'package:nox_iptv/widgets/poster_card.dart';
import 'package:nox_iptv/widgets/section_label.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'native_live_zap_test.dart' show ZapStorage;
import 'wide_guide_back_test.dart' show GuideEpg, MovieGuidePlaylist;

/// Records the title pages opened and takes them away again (they'd load
/// their details).
class _TitleRoutes extends NavigatorObserver {
  final opened = <String>[];
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (previousRoute == null || route is! MaterialPageRoute) return;
    final page = route.builder(navigator!.context);
    if (page is MovieDetailScreen) {
      opened.add(page.channel.name);
    } else if (page is SeriesDetailScreen) {
      opened.add(page.series.name);
    } else {
      return;
    }
    scheduleMicrotask(() => navigator!.removeRoute(route));
  }
}

/// Kal-el23 (Discord): hold OK on a Continue Watching card of Movies / TV
/// Shows > Details, first: the title's page (as OK on a title opens it).
void main() {
  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
            'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
            (_) async => const StandardMessageCodec().encodeMessage([null]));
  });

  testWidgets('Movies > Continue Watching: hold OK = Details first, its page',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({AppConstants.keyShowClock: false});
    final storage = ZapStorage();
    await storage.init();
    final prefs = AppPreferences(storage);
    await prefs.init();
    prefs.isTelevision = true;
    prefs.guideViewMode = 'timeline';
    prefs.guideFullVideo = false;
    final playlist = MovieGuidePlaylist(storage);
    final playback = PlaybackService(storage, playlist);
    final heat = Channel(
        id: 'p::xt_vod_5',
        rawId: 'xt_vod_5',
        playlistId: 'p',
        name: 'Heat',
        group: 'Movies',
        url: 'https://example.com/movie/5.mkv');
    await playback.recordWatched(heat);
    await storage.setLastPosition(heat.id, 60000);
    await storage.setLastDuration(heat.id, 100000);
    final epg = GuideEpg(storage);
    final viewers = ViewerProfileService(storage, playlist, playback);
    final routes = _TitleRoutes();
    await tester.pumpWidget(MultiProvider(
        providers: [
          Provider<StorageService>.value(value: storage),
          ChangeNotifierProvider.value(value: prefs),
          ChangeNotifierProvider<PlaylistManager>.value(value: playlist),
          ChangeNotifierProvider.value(value: playback),
          ChangeNotifierProvider<EpgService>.value(value: epg),
          ChangeNotifierProvider.value(value: viewers),
          ChangeNotifierProvider(create: (_) => ArchiveService(storage)),
        ],
        child: MaterialApp(
            navigatorObservers: [appRouteObserver, routes],
            home: const TvHomeScreen())));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 16));
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 20));
      playback.dispose();
      viewers.dispose();
      playlist.dispose();
      prefs.dispose();
      epg.dispose();
      await tester.pump();
    });
    // On Demand unfolds its choices (Movies, TV Shows) first.
    final onDemand = find.byWidgetPredicate((w) =>
        w.runtimeType.toString() == '_SelectableRow' &&
        (w as dynamic).label == 'On Demand');
    ((tester.widget(onDemand) as dynamic).focusNode as FocusNode)
        .requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    final movies = find.byWidgetPredicate((w) =>
        w.runtimeType.toString() == '_SelectableRow' &&
        ((w as dynamic).focusNode as FocusNode?)?.debugLabel ==
            'tv-tab-Movies');
    ((tester.widget(movies) as dynamic).focusNode as FocusNode).requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
    // What's New is the first rail entry: All shows the poster rows.
    final all = find.byWidgetPredicate((w) =>
        w.runtimeType.toString() == '_SelectableRow' &&
        (w as dynamic).label == 'All' &&
        !(((w as dynamic).focusNode as FocusNode?)?.debugLabel ?? '')
            .startsWith('tv-tab-'));
    await tester.tap(all);
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
    expect(find.text('Continue Watching'), findsOneWidget);
    final card = find.descendant(
        of: find.byType(PosterCard), matching: find.text('Heat'));
    expect(card, findsOneWidget);
    await tester.longPress(card);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
    expect(find.text('Details'), findsOneWidget);
    expect(tester.getTopLeft(find.text('Details')).dy,
        lessThan(tester.getTopLeft(find.text('Add to Favourites')).dy));
    await tester.tap(find.text('Details'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(routes.opened, ['Heat']);
  });
}
