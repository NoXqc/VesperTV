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
import 'package:nox_iptv/services/epg_database.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/viewer_profile_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:nox_iptv/utils/route_observer.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Owner's Homatics, 2026-12-26: a held Down drew 18 pictures a second over
/// guide rows shown for the first time and 33 over the same rows again. Each
/// new row was a query of its own, and its reply built the whole guide
/// again. Rows are read ahead, a few per query, and only a row that waited
/// for its programmes redraws the guide.
class _CountingDb extends EpgDatabase {
  _CountingDb({required super.database});
  final List<List<String>> asked = [];

  @override
  Future<Map<String, List<EpgRow>>> programmesFor(
      List<String> channelIds, int minStopMs) {
    asked.add(channelIds);
    return super.programmesFor(channelIds, minStopMs);
  }
}

final _channels = [
  for (var i = 0; i < 60; i++)
    Channel(
        id: 'p::c$i',
        rawId: 'c$i',
        playlistId: 'p',
        name: 'Channel $i',
        group: 'News',
        url: 'http://host:80/live/u/pw/$i.ts'),
];

class _Playlist extends PlaylistManager {
  _Playlist(StorageService storage) : super(storage, CatalogDatabase());
  @override
  List<Channel> get channels => _channels;
  @override
  List<M3uGroup> get tvGroups =>
      [M3uGroup(title: 'News', playlistId: 'p', channels: _channels)];
  @override
  List<Channel> visibleChannels(
          {String? playlistId, String? groupTitle, required String category}) =>
      _channels;
  @override
  bool isPlaylistEnabled(String playlistId) => true;
}

/// Rows are "read" when the test says so.
class _Epg extends EpgService {
  _Epg(super.storage);
  final Set<String> ready = {};
  final List<String> ahead = [];
  int asked = 0;
  Set<String>? _last;
  final Map<(String, bool), List<EpgProgram>> _rows = {};

  void arrive(Set<String> ids) {
    ready.addAll(ids);
    _last = ids;
    guideRowsLoaded.value++;
  }

  @override
  Set<String>? get lastRowsLoaded => _last;
  @override
  bool rowReady(String channelId) => ready.contains(channelId);
  @override
  void preloadRows(Iterable<String> channelIds) => ahead.addAll(channelIds);
  @override
  EpgProgram? getCurrentProgram(String channelId) => null;
  @override
  EpgProgram? getNextProgram(String channelId) => null;
  @override
  List<EpgProgram> getPrograms(String channelId) {
    asked++;
    final full = ready.contains(channelId);
    return _rows.putIfAbsent((channelId, full), () {
      final now = DateTime.now();
      EpgProgram p(String title, int from, int to) => EpgProgram(
          channelId: channelId,
          title: '$title $channelId',
          start: now.add(Duration(minutes: from)),
          stop: now.add(Duration(minutes: to)));
      return [p('On now', -40, 40), if (full) p('Later', 40, 280)];
    });
  }
}

void main() {
  group('EpgService.preloadRows', () {
    sqfliteFfiInit();

    test('reads rows a few per query, never one it has', () async {
      final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath,
          options: OpenDatabaseOptions(singleInstance: false));
      addTearDown(db.close);
      await EpgDatabase.createSchema(db);
      final counting = _CountingDb(database: db);
      final now = DateTime.now().millisecondsSinceEpoch;
      await counting.insertBatch([
        for (var i = 0; i < 40; i++)
          (
            channelId: 'c$i',
            startMs: now - 600000,
            stopMs: now + 3600000,
            title: 'On now $i',
            image: null,
            description: null,
          ),
      ], 'guide', 1);
      SharedPreferences.setMockInitialValues({});
      final storage = StorageService();
      await storage.init();
      final epg = EpgService(storage, database: counting);
      addTearDown(epg.dispose);
      Future<void> settle() =>
          Future<void>.delayed(const Duration(milliseconds: 150));

      epg.getPrograms('C0');
      await settle();
      expect(counting.asked, [
        ['c0']
      ]);
      expect(epg.rowReady('C0'), isTrue);
      expect(epg.rowReady('c1'), isFalse);

      counting.asked.clear();
      epg.preloadRows([for (var i = 0; i < 19; i++) 'C$i']);
      await settle();
      expect(counting.asked.map((q) => q.length), [6, 6, 6]);
      expect(
          counting.asked.expand((q) => q), [for (var i = 1; i < 19; i++) 'c$i'],
          reason: 'nearest first');
      expect(epg.lastRowsLoaded, {for (var i = 13; i < 19; i++) 'c$i'});
      // Shown at once, no query of its own.
      counting.asked.clear();
      expect(epg.getPrograms('c12').single.title, 'On now 12');
      await settle();
      expect(counting.asked, isEmpty);

      // Elsewhere before they were read: the old ones are dropped.
      epg.preloadRows([for (var i = 19; i < 37; i++) 'c$i']);
      epg.preloadRows(['c38', 'c39']);
      await settle();
      expect(counting.asked.expand((q) => q), [
        for (var i = 19; i < 25; i++) 'c$i',
        'c38',
        'c39',
      ]);
    });
  });

  testWidgets('rows read ahead redraw nothing, a waiting one only itself',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMessageHandler(
        'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
        (_) async => const StandardMessageCodec().encodeMessage([null]));
    messenger.setMockMethodCallHandler(
        const MethodChannel('vespertv/stats'), (_) async => null);
    SharedPreferences.setMockInitialValues({AppConstants.keyShowClock: false});
    final storage = StorageService();
    await storage.init();
    final prefs = AppPreferences(storage);
    await prefs.init();
    prefs.isTelevision = true;
    prefs.guideViewMode = 'timeline';
    final playlist = _Playlist(storage);
    final playback = PlaybackService(storage, playlist);
    final epg = _Epg(storage);
    final viewers = ViewerProfileService(storage, playlist, playback);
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
            home: const TvHomeScreen())));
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
    await tester.pumpAndSettle();
    await tester.tap(find.text('News'));
    await tester.pumpAndSettle();

    expect(find.text('On now c0'), findsOneWidget);
    expect(find.text('Later c0'), findsNothing);
    // The rows past the view are asked for before they show.
    expect(epg.ahead, contains('c24'));
    expect(find.text('Channel 20'), findsNothing);

    epg.asked = 0;
    epg.arrive({for (var i = 20; i < 25; i++) 'c$i'});
    await tester.pump();
    expect(epg.asked, 0, reason: 'nothing on screen waited for these');

    // The whole guide was drawn again for it, every channel name and logo: a
    // small skip in a long held Down (owner, 2026-12-29).
    final drawn = <String>[];
    debugOnRebuildDirtyWidget =
        (e, _) => drawn.add(e.widget.runtimeType.toString());
    epg.arrive({'c0', 'c1'});
    await tester.pump();
    debugOnRebuildDirtyWidget = null;
    expect(drawn.where((w) => w == '_GuideRowSlot'), hasLength(2));
    expect(drawn, isNot(contains('_ChannelLabel')));
    expect(epg.asked, greaterThan(0));
    expect(find.text('Later c0'), findsOneWidget);
    expect(find.text('Later c2'), findsNothing);

    epg.asked = 0;
    epg.arrive({'c0', 'c1'});
    await tester.pump();
    expect(epg.asked, 0, reason: 'they had them already');
  });
}
