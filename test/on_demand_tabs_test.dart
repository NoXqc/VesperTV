import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/epg_program.dart';
import 'package:nox_iptv/models/m3u_group.dart';
import 'package:nox_iptv/screens/tv_home_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/viewer_profile_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:nox_iptv/utils/route_observer.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

/// Settings > Appearance > Look > Main tabs = Top pill (owner, 2026-11-29:
/// "our left tab becomes a top pill style (similar to our bottom one on
/// phone) with all our left tab options sitting at the top"): no tabs
/// column, the pill on top; Down / Up / Back between the pill and the
/// groups; Vesper AI and Exit in its More.
final _full = Channel(
    id: 'p::full.ca',
    rawId: 'full.ca',
    playlistId: 'p',
    name: 'Full channel',
    group: 'Sports',
    url: 'http://host:80/live/u/pw/21.ts');
final _event = Channel(
    id: 'p::event.ca',
    rawId: 'event.ca',
    playlistId: 'p',
    name: 'Event channel 4K',
    group: 'Sports',
    url: 'http://host:80/live/u/pw/22.ts');

class _Playlist extends PlaylistManager {
  _Playlist(StorageService storage) : super(storage, CatalogDatabase());
  @override
  List<Channel> get channels => [_full, _event];
  @override
  List<M3uGroup> get tvGroups => [
        M3uGroup(title: 'Sports', playlistId: 'p', channels: [_full, _event])
      ];
  @override
  List<Channel> visibleChannels(
          {String? playlistId, String? groupTitle, required String category}) =>
      [_full, _event];
  @override
  bool isPlaylistEnabled(String playlistId) => true;
  @override
  List<Channel> catchupLiveChannels() => const [];
}

/// Half-hour programmes around the clock on the full channel; the event
/// channel has one game, 3 to 4 h from now.
class _Epg extends EpgService {
  _Epg(super.storage);
  final Map<String, List<EpgProgram>> _rows = {};

  @override
  List<EpgProgram> getPrograms(String channelId) =>
      _rows.putIfAbsent(channelId, () {
        final now = DateTime.now();
        final hour = DateTime(now.year, now.month, now.day, now.hour);
        if (channelId == 'event.ca') {
          return [
            EpgProgram(
                channelId: channelId,
                title: 'The big game',
                start: hour.add(const Duration(hours: 3)),
                stop: hour.add(const Duration(hours: 4))),
          ];
        }
        final base = hour.subtract(const Duration(hours: 6));
        return [
          for (var i = 0; i < 36; i++)
            EpgProgram(
                channelId: channelId,
                title: 'Show #$i',
                start: base.add(Duration(minutes: 30 * i)),
                stop: base.add(Duration(minutes: 30 * (i + 1)))),
        ];
      });
}

class _Platform extends VideoPlayerPlatform {
  @override
  Future<void> init() async {}
  @override
  Widget buildView(int id) => const SizedBox();
  @override
  Future<void> dispose(int id) async {}
}

// The On Demand tab (owner, 2026-12-08): the main tabs are Home · Search ·
// Multiview · Sports Trak · TV · On Demand · Media Hub · V-Musik · More in
// both Main tabs styles ("users prefer having TV separated to keep it easier
// and more natural. So TV its own button and On Demand for movies and
// series"). "Making sure focus doesn't get lost from up down left right":
// every remote path.
void main() {
  setUp(() {
    final previousPlatform = VideoPlayerPlatform.instance;
    VideoPlayerPlatform.instance = _Platform();
    addTearDown(() => VideoPlayerPlatform.instance = previousPlatform);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMessageHandler(
        'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
        (_) async => const StandardMessageCodec().encodeMessage([null]));
    messenger.setMockMethodCallHandler(
        const MethodChannel('vespertv/stats'), (_) async => null);
  });

  late AppPreferences prefs;
  late StorageService storage;
  late ValueNotifier<int> viewerKey;
  late WidgetTester tester;

  /// A slot / row's focus node, from its label.
  FocusNode nodeOf(String label) =>
      Focus.of(tester.element(find.text(label).first));

  /// On Demand's slot / row (its own node, or the only choice's).
  FocusNode onDemandNode() => nodeOf('On Demand');

  Future<void> pumpHome(WidgetTester t,
      {String tabs = 'pill',
      bool hideMovies = false,
      bool hideShows = false,
      bool hideTv = false,
      String initialTab = 'TV'}) async {
    tester = t;
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({
      AppConstants.keyShowClock: false,
    });
    storage = StorageService();
    await storage.init();
    prefs = AppPreferences(storage);
    await prefs.init();
    prefs.isTelevision = true;
    prefs.guideViewMode = 'timeline';
    prefs.guideFullVideo = false;
    prefs.setMainTabs(tabs);
    if (hideMovies) prefs.setHideMovies(true);
    if (hideShows) prefs.setHideShows(true);
    if (hideTv) prefs.setHideLiveTv(true);
    final playlist = _Playlist(storage);
    final playback = PlaybackService(storage, playlist);
    final epg = _Epg(storage);
    final viewers = ViewerProfileService(storage, playlist, playback);
    viewerKey = ValueNotifier<int>(0);
    await tester.pumpWidget(MultiProvider(
        providers: [
          Provider.value(value: storage),
          ChangeNotifierProvider.value(value: prefs),
          ChangeNotifierProvider<PlaylistManager>.value(value: playlist),
          ChangeNotifierProvider.value(value: playback),
          ChangeNotifierProvider<EpgService>.value(value: epg),
          ChangeNotifierProvider.value(value: viewers),
          ChangeNotifierProvider(create: (_) => ArchiveService(storage)),
        ],
        child: MaterialApp(
            navigatorObservers: [appRouteObserver],
            // A profile switch remounts the TV home (main.dart keys it by
            // viewer).
            home: ValueListenableBuilder<int>(
                valueListenable: viewerKey,
                builder: (_, n, __) => TvHomeScreen(
                    key: ValueKey('viewer$n'), initialTab: initialTab)))));
    await tester.pumpAndSettle();
    if (initialTab == 'TV' && !hideTv) {
      await tester.tap(find.text('Sports'));
      await tester.pumpAndSettle();
    }
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 16));
    addTearDown(() async {
      await playback.stop();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 20));
      playback.dispose();
      viewers.dispose();
      playlist.dispose();
      prefs.dispose();
      epg.dispose();
      viewerKey.dispose();
      await tester.pump();
    });
  }

  Future<void> key(WidgetTester tester, LogicalKeyboardKey k) async {
    await tester.sendKeyEvent(k);
    await tester.pumpAndSettle();
  }

  Future<void> focus(FocusNode node) async {
    node.requestFocus();
    await tester.pumpAndSettle();
  }

  Future<void> back() async {
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
  }

  String? focused() => FocusManager.instance.primaryFocus?.debugLabel;

  String focusedScope() {
    final primary = FocusManager.instance.primaryFocus!;
    if (primary is FocusScopeNode) return 'scope:${primary.debugLabel}';
    return FocusScope.of(primary.context!).debugLabel ?? '';
  }

  bool onOnDemand() => onDemandNode().hasFocus;

  /// The pill slot [label] is lit (selected).
  bool selected(String label) => find
      .byWidgetPredicate((w) =>
          w is Semantics &&
          w.properties.label == label &&
          w.properties.selected == true)
      .evaluate()
      .isNotEmpty;

  Finder sub(String tab) => find.byKey(ValueKey('top-sub-pill-ondemand:$tab'));

  Future<void> hold(WidgetTester tester) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.select);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.select);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.select);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
  }

  /// Up until [done] (the page's top edge and beyond).
  Future<void> upUntil(bool Function() done) async {
    for (var i = 0; i < 6 && !done(); i++) {
      await key(tester, LogicalKeyboardKey.arrowUp);
    }
  }

  group('top pill', () {
    testWidgets('the main tabs: TV and On Demand; no sub-pill on TV',
        (tester) async {
      await pumpHome(tester);
      for (final id in ['search', 'TV', 'ondemand', 'more']) {
        expect(find.byKey(ValueKey('top-pill-$id')), findsOneWidget,
            reason: id);
      }
      for (final id in ['Movies', 'TV Shows', 'recordings', 'watch']) {
        expect(find.byKey(ValueKey('top-pill-$id')), findsNothing, reason: id);
      }
      expect(selected('TV'), isTrue);
      expect(sub('Movies'), findsNothing, reason: 'TV on screen');
      expect(tester.takeException(), isNull);
    });

    testWidgets('OK on On Demand: its sub-pill hangs under it, centred',
        (tester) async {
      await pumpHome(tester);
      await focus(onDemandNode());
      await key(tester, LogicalKeyboardKey.select);
      expect(onOnDemand(), isTrue, reason: 'the remote stays on On Demand');
      expect(selected('Movies'), isTrue, reason: 'Movies by default');
      expect(sub('Movies'), findsOneWidget);
      expect(sub('TV'), findsNothing);
      expect(
          find.descendant(of: sub('TV Shows'), matching: find.text('Series')),
          findsOneWidget);
      final anchor =
          tester.getCenter(find.byKey(const ValueKey('top-pill-ondemand')));
      final subCentre = (tester.getTopLeft(sub('Movies')).dx +
              tester.getTopRight(sub('TV Shows')).dx) /
          2;
      expect((subCentre - anchor.dx).abs(), lessThan(4));
      expect(tester.getTopLeft(sub('Movies')).dy, greaterThan(anchor.dy));
      expect(tester.takeException(), isNull);
    });

    testWidgets('TV: Down into the page, Up and Back land on the TV slot',
        (tester) async {
      await pumpHome(tester);
      await focus(nodeOf('TV'));
      await key(tester, LogicalKeyboardKey.arrowDown);
      expect(focusedScope(), 'tv-col1', reason: 'TV has no sub-pill');
      await upUntil(() => focusedScope() == 'tv-tabs');
      expect(focused(), 'tv-tab-TV', reason: 'Up from the groups');
      // Up from the guide too.
      await key(tester, LogicalKeyboardKey.arrowDown);
      await key(tester, LogicalKeyboardKey.arrowRight);
      expect(focusedScope(), isNot(anyOf('tv-col1', 'tv-tabs')));
      await upUntil(() => focusedScope() == 'tv-tabs');
      expect(focused(), 'tv-tab-TV', reason: 'Up from the guide');
      // Down goes back where Up came from (the guide); Back walks out to
      // the TV slot: the guide, the groups, then the pill.
      await key(tester, LogicalKeyboardKey.arrowDown);
      expect(focusedScope(), isNot('tv-tabs'));
      for (var i = 0; i < 3 && focusedScope() != 'tv-tabs'; i++) {
        await back();
      }
      expect(focused(), 'tv-tab-TV', reason: 'Back from the groups');
      expect(tester.takeException(), isNull);
    });

    testWidgets('On Demand: Down -> its choice -> the page; Up walks back',
        (tester) async {
      await pumpHome(tester);
      await focus(onDemandNode());
      await key(tester, LogicalKeyboardKey.select);
      await key(tester, LogicalKeyboardKey.arrowDown);
      expect(focused(), 'tv-tab-Movies', reason: 'Down: the sub-pill');
      await key(tester, LogicalKeyboardKey.arrowDown);
      expect(focusedScope(), startsWith('tv-col'), reason: 'into the page');
      await upUntil(() => focused() == 'tv-tab-Movies');
      expect(focused(), 'tv-tab-Movies', reason: 'Up: the sub-pill');
      await key(tester, LogicalKeyboardKey.arrowUp);
      expect(onOnDemand(), isTrue);
      await key(tester, LogicalKeyboardKey.arrowUp);
      expect(onOnDemand(), isTrue, reason: 'Up on the main pill: stays');
      expect(tester.takeException(), isNull);
    });

    testWidgets('with Movies on screen, Down from TV / another slot: the page',
        (tester) async {
      await pumpHome(tester);
      await focus(onDemandNode());
      await key(tester, LogicalKeyboardKey.select);
      for (final label in ['TV', 'Search']) {
        await focus(nodeOf(label));
        await key(tester, LogicalKeyboardKey.arrowDown);
        expect(focusedScope(), startsWith('tv-col'), reason: label);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets("Left / Right stop at both pills' ends; never wrap",
        (tester) async {
      await pumpHome(tester);
      await focus(onDemandNode());
      await key(tester, LogicalKeyboardKey.select);
      await key(tester, LogicalKeyboardKey.arrowDown);
      await key(tester, LogicalKeyboardKey.arrowLeft);
      expect(focused(), 'tv-tab-Movies', reason: 'the sub-pill starts');
      await key(tester, LogicalKeyboardKey.arrowRight);
      expect(focused(), 'tv-tab-TV Shows');
      await key(tester, LogicalKeyboardKey.arrowRight);
      expect(focused(), 'tv-tab-TV Shows', reason: 'its end');
      await key(tester, LogicalKeyboardKey.arrowUp);
      expect(onOnDemand(), isTrue);
      for (var i = 0; i < 10; i++) {
        await key(tester, LogicalKeyboardKey.arrowRight);
      }
      expect(
          Focus.of(tester.element(find.descendant(
                  of: find.byKey(const ValueKey('top-pill-more')),
                  matching: find.byType(Icon))))
              .hasFocus,
          isTrue);
      for (var i = 0; i < 12; i++) {
        await key(tester, LogicalKeyboardKey.arrowLeft);
      }
      expect(focused(), 'tv-tab-Home', reason: 'the main pill starts at Home');
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'OK on a choice opens it and stays; Movies <-> Series keep the '
        'page in place', (tester) async {
      await pumpHome(tester);
      await focus(onDemandNode());
      await key(tester, LogicalKeyboardKey.select);
      double pageTop() => tester.getTopLeft(find.byType(PageStorage).last).dy;
      final moviesTop = pageTop();
      await key(tester, LogicalKeyboardKey.arrowDown);
      await key(tester, LogicalKeyboardKey.arrowRight);
      await key(tester, LogicalKeyboardKey.select);
      expect(focused(), 'tv-tab-TV Shows');
      expect(selected('Series'), isTrue);
      expect(pageTop(), moviesTop, reason: 'Movies <-> Series: no shift');
      await key(tester, LogicalKeyboardKey.arrowDown);
      expect(focusedScope(), startsWith('tv-col'));
      await upUntil(() => focused() == 'tv-tab-TV Shows');
      expect(focused(), 'tv-tab-TV Shows');
      expect(tester.takeException(), isNull);
    });

    testWidgets('Back: content -> groups -> sub-pill -> On Demand',
        (tester) async {
      await pumpHome(tester);
      await focus(onDemandNode());
      await key(tester, LogicalKeyboardKey.select);
      await key(tester, LogicalKeyboardKey.arrowDown);
      await key(tester, LogicalKeyboardKey.arrowDown);
      expect(focusedScope(), startsWith('tv-col'));
      // Into the content when there is some (this playlist has no movies:
      // Right stays on the groups), then Back to the groups.
      await key(tester, LogicalKeyboardKey.arrowRight);
      if (focusedScope() != 'tv-col1') await back();
      expect(focusedScope(), 'tv-col1');
      await back();
      expect(focused(), 'tv-tab-Movies', reason: 'Back from the groups');
      await back();
      expect(onOnDemand(), isTrue, reason: 'Back from the sub-pill');
      expect(tester.takeException(), isNull);
    });

    testWidgets('slides away: Down folds it, Up brings the sub-pill back',
        (tester) async {
      await pumpHome(tester, tabs: 'pill_auto');
      await focus(onDemandNode());
      await key(tester, LogicalKeyboardKey.select);
      await key(tester, LogicalKeyboardKey.arrowDown);
      await key(tester, LogicalKeyboardKey.arrowDown);
      expect(focusedScope(), startsWith('tv-col'));
      await upUntil(() => focused() == 'tv-tab-Movies');
      expect(focused(), 'tv-tab-Movies');
      expect(tester.getSize(sub('Movies')).height, greaterThan(0));
      await key(tester, LogicalKeyboardKey.arrowUp);
      expect(onOnDemand(), isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Search and More closed again: the remote is where it was',
        (tester) async {
      await pumpHome(tester);
      FocusNode slot(String id) => Focus.of(tester.element(find.descendant(
          of: find.byKey(ValueKey('top-pill-$id')),
          matching: find.byType(Icon))));
      for (final id in ['search', 'more']) {
        await focus(slot(id));
        await key(tester, LogicalKeyboardKey.select);
        await back();
        expect(slot(id).hasFocus, isTrue, reason: id);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('OK on On Demand opens its default; hold OK picks it',
        (tester) async {
      await pumpHome(tester);
      await focus(onDemandNode());
      await hold(tester);
      expect(find.text('Open by default'), findsOneWidget);
      expect(find.text('TV'), findsWidgets);
      await tester.tap(find.text('Series').last);
      await tester.pumpAndSettle();
      expect(prefs.onDemandDefault, 'TV Shows');
      expect(storage.getOnDemandDefault(), 'series');
      await focus(onDemandNode());
      await key(tester, LogicalKeyboardKey.select);
      expect(selected('Series'), isTrue);
      expect(onOnDemand(), isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'one choice left: On Demand opens it, no sub-pill, a hold is '
        'a press', (tester) async {
      await pumpHome(tester, hideShows: true);
      expect(focused(), isNot('tv-tab-#ondemand'));
      await focus(onDemandNode());
      expect(focused(), 'tv-tab-Movies', reason: "On Demand takes its node");
      await hold(tester);
      expect(find.text('Open by default'), findsNothing);
      expect(selected('On Demand'), isTrue);
      expect(sub('Movies'), findsNothing);
      await key(tester, LogicalKeyboardKey.arrowDown);
      expect(focusedScope(), startsWith('tv-col'));
      expect(tester.takeException(), isNull);
    });

    testWidgets('Movies and Series hidden: no On Demand', (tester) async {
      await pumpHome(tester, hideMovies: true, hideShows: true);
      expect(find.byKey(const ValueKey('top-pill-ondemand')), findsNothing);
      expect(find.byKey(const ValueKey('top-pill-TV')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('TV hidden: no TV slot, On Demand still works', (tester) async {
      await pumpHome(tester, hideTv: true);
      expect(find.byKey(const ValueKey('top-pill-TV')), findsNothing);
      await focus(onDemandNode());
      await key(tester, LogicalKeyboardKey.arrowDown);
      expect(focused(), startsWith('tv-tab-'), reason: 'the sub-pill');
      expect(tester.takeException(), isNull);
    });

    testWidgets('a profile switch on Movies: the new TV home works the same',
        (tester) async {
      await pumpHome(tester);
      await focus(onDemandNode());
      await key(tester, LogicalKeyboardKey.select);
      viewerKey.value++;
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('top-pill-ondemand')), findsOneWidget);
      await focus(onDemandNode());
      await key(tester, LogicalKeyboardKey.select);
      await key(tester, LogicalKeyboardKey.arrowDown);
      expect(focused(), 'tv-tab-Movies', reason: 'the sub-pill');
      await key(tester, LogicalKeyboardKey.arrowDown);
      expect(focusedScope(), startsWith('tv-col'));
      expect(tester.takeException(), isNull);
    });
  });

  group('left column', () {
    /// The column's row [label] shows as the tab on screen.
    bool rowSelected(String label) => find
        .byWidgetPredicate((w) =>
            w.runtimeType.toString() == '_SelectableRow' &&
            (w as dynamic).label == label &&
            (w as dynamic).selected == true)
        .evaluate()
        .isNotEmpty;

    Finder row(String label) => find.ancestor(
        of: find.text(label),
        matching: find.byWidgetPredicate(
            (w) => w.runtimeType.toString() == '_SelectableRow'));

    testWidgets('TV, On Demand with its choices indented, Media Hub, More',
        (tester) async {
      await pumpHome(tester, tabs: 'column');
      final order = [
        'Search',
        'TV',
        'On Demand',
        'Movies',
        'Series',
        'Media Hub',
        'More'
      ];
      final ys = [for (final l in order) tester.getTopLeft(row(l).first).dy];
      for (var i = 1; i < ys.length; i++) {
        expect(ys[i], greaterThan(ys[i - 1]), reason: order[i]);
      }
      expect(tester.getTopLeft(row('Movies').first).dx,
          greaterThan(tester.getTopLeft(row('On Demand').first).dx));
      expect(tester.getTopLeft(row('TV').first).dx,
          tester.getTopLeft(row('On Demand').first).dx,
          reason: 'TV is a main tab, not indented');
      expect(rowSelected('TV'), isTrue);
      expect(find.text('Update Content'), findsNothing);
      await tester.tap(find.text('More'));
      await tester.pumpAndSettle();
      expect(find.text('Settings'), findsOneWidget);
      expect(find.text('Update Content'), findsOneWidget);
      expect(find.text('Sort groups'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Up / Down: TV, On Demand, its choices; Right / Left / Back',
        (tester) async {
      await pumpHome(tester, tabs: 'column');
      await focus(nodeOf('TV'));
      await key(tester, LogicalKeyboardKey.arrowDown);
      expect(onOnDemand(), isTrue);
      await key(tester, LogicalKeyboardKey.arrowDown);
      expect(focused(), 'tv-tab-Movies');
      await key(tester, LogicalKeyboardKey.arrowDown);
      expect(focused(), 'tv-tab-TV Shows');
      await key(tester, LogicalKeyboardKey.arrowUp);
      await key(tester, LogicalKeyboardKey.arrowUp);
      await key(tester, LogicalKeyboardKey.arrowUp);
      expect(focused(), 'tv-tab-TV');
      // TV: Right into the page, Left back to TV.
      await key(tester, LogicalKeyboardKey.arrowRight);
      expect(focusedScope(), 'tv-col1');
      await key(tester, LogicalKeyboardKey.arrowLeft);
      expect(focused(), 'tv-tab-TV');
      // A choice: OK opens it, Right in, Left / Back to the same row.
      await key(tester, LogicalKeyboardKey.arrowDown);
      await key(tester, LogicalKeyboardKey.arrowDown);
      await key(tester, LogicalKeyboardKey.select);
      expect(rowSelected('Movies'), isTrue);
      await key(tester, LogicalKeyboardKey.arrowRight);
      expect(focusedScope(), 'tv-col1');
      await key(tester, LogicalKeyboardKey.arrowLeft);
      expect(focused(), 'tv-tab-Movies');
      await key(tester, LogicalKeyboardKey.arrowRight);
      expect(focusedScope(), 'tv-col1');
      await back();
      expect(focused(), 'tv-tab-Movies');
      expect(tester.takeException(), isNull);
    });

    testWidgets('OK on On Demand opens its default; hold OK picks it',
        (tester) async {
      await pumpHome(tester, tabs: 'column');
      prefs.setOnDemandDefault('TV Shows');
      await tester.pumpAndSettle();
      await focus(onDemandNode());
      await key(tester, LogicalKeyboardKey.select);
      expect(rowSelected('Series'), isTrue);
      expect(onOnDemand(), isTrue);
      await hold(tester);
      expect(find.text('Open by default'), findsOneWidget);
      await tester.tap(find.text('Movies').last);
      await tester.pumpAndSettle();
      expect(prefs.onDemandDefault, 'Movies');
      expect(tester.takeException(), isNull);
    });

    testWidgets('More closed again: the remote is back on More',
        (tester) async {
      await pumpHome(tester, tabs: 'column');
      final more = nodeOf('More');
      await focus(more);
      await key(tester, LogicalKeyboardKey.select);
      expect(find.text('Update Content'), findsOneWidget);
      await back();
      expect(more.hasFocus, isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('one choice: no choices under On Demand', (tester) async {
      await pumpHome(tester, tabs: 'column', hideShows: true);
      expect(find.text('Series'), findsNothing);
      expect(row('Movies'), findsNothing,
          reason: 'On Demand is the Movies tab itself');
      await focus(onDemandNode());
      expect(focused(), 'tv-tab-Movies');
      await key(tester, LogicalKeyboardKey.select);
      expect(rowSelected('On Demand'), isTrue);
      await key(tester, LogicalKeyboardKey.arrowRight);
      expect(focusedScope(), 'tv-col1');
      await key(tester, LogicalKeyboardKey.arrowLeft);
      expect(onOnDemand(), isTrue);
      expect(tester.takeException(), isNull);
    });
  });

  for (final tabs in ['pill', 'column']) {
    testWidgets('Open on = Series ($tabs): the remote starts on Series',
        (tester) async {
      await pumpHome(tester, tabs: tabs, initialTab: 'TV Shows');
      expect(focused(), 'tv-tab-TV Shows');
      expect(tester.takeException(), isNull);
    });

    testWidgets('Open on = Movies ($tabs): the remote starts on Movies',
        (tester) async {
      await pumpHome(tester, tabs: tabs, initialTab: 'Movies');
      expect(focused(), 'tv-tab-Movies');
      expect(tester.takeException(), isNull);
    });
  }

  test('the default choice is per profile', () async {
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService();
    await storage.init();
    final prefs = AppPreferences(storage);
    await prefs.init();
    expect(prefs.onDemandDefault, 'Movies');
    expect(prefs.onDemandOpens, 'Movies');
    prefs.setOnDemandDefault('TV Shows');
    expect(storage.getOnDemandDefault(), 'series');
    await storage.setActiveViewerId('kid');
    prefs.reloadPaletteForViewer();
    expect(prefs.onDemandDefault, 'Movies');
    await storage.setActiveViewerId(AppConstants.mainViewerId);
    prefs.reloadPaletteForViewer();
    expect(prefs.onDemandDefault, 'TV Shows');
    // A hidden default: the first choice left.
    prefs.setHideShows(true);
    expect(prefs.onDemandOpens, 'Movies');
    prefs.dispose();
  });
}
