import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/epg_program.dart';
import 'package:nox_iptv/models/m3u_group.dart';
import 'package:nox_iptv/screens/tv_home_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/viewer_profile_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Settings > Appearance > Theme > Filament > Group numbers (owner,
/// 2026-12-22: "some users will ask me to be able to remove the numbers
/// beside the groups and I know some will like having them").
class _Groups extends PlaylistManager {
  _Groups(StorageService storage) : super(storage, CatalogDatabase());

  static Channel _ch(String id, String group) => Channel(
      id: 'p::$id',
      rawId: id,
      playlistId: 'p',
      name: 'Channel $id',
      group: group,
      url: 'https://example.com/$id');

  late final a = [for (var i = 1; i <= 3; i++) _ch('a$i', 'Liga')];
  late final b = [for (var i = 1; i <= 2; i++) _ch('b$i', 'Cup')];

  @override
  List<Channel> get channels => [...a, ...b];

  @override
  List<M3uGroup> get tvGroups => [
        M3uGroup(title: 'Liga', playlistId: 'p', channels: a),
        M3uGroup(title: 'Cup', playlistId: 'p', channels: b),
      ];

  @override
  List<Channel> visibleChannels(
          {String? playlistId, String? groupTitle, required String category}) =>
      [
        for (final c in channels)
          if (groupTitle == null || c.group == groupTitle) c
      ];
}

class _NoGuide extends EpgService {
  _NoGuide(super.storage);

  @override
  List<EpgProgram> getPrograms(String channelId) => [];
}

void main() {
  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
            'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
            (_) async => const StandardMessageCodec().encodeMessage([null]));
  });

  Finder named(String type) =>
      find.byWidgetPredicate((w) => w.runtimeType.toString() == type);
  Finder row(String type, String label) =>
      find.ancestor(of: find.text(label).first, matching: named(type)).first;
  Finder within(Finder parent, Finder child) =>
      find.descendant(of: parent, matching: child);

  testWidgets('off: only the names, at the row\'s edge; on again: back',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({
      AppConstants.keyShowClock: false,
      AppConstants.keyOledBlack: false,
      AppConstants.keyFilament: 'oxblood',
    });
    final storage = StorageService();
    await storage.init();
    final prefs = AppPreferences(storage);
    await prefs.init();
    prefs.isTelevision = true;
    prefs.guideViewMode = 'live';
    prefs.keepGroupsOpen = true;
    final playlist = _Groups(storage);
    final playback = PlaybackService(storage, playlist);
    final epg = _NoGuide(storage);
    final viewers = ViewerProfileService(storage, playlist, playback);
    await tester.pumpWidget(MultiProvider(providers: [
      Provider.value(value: storage),
      ChangeNotifierProvider.value(value: prefs),
      ChangeNotifierProvider<PlaylistManager>.value(value: playlist),
      ChangeNotifierProvider.value(value: playback),
      ChangeNotifierProvider<EpgService>.value(value: epg),
      ChangeNotifierProvider.value(value: viewers),
    ], child: const MaterialApp(home: TvHomeScreen())));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 20));
    await tester.pumpAndSettle();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      playback.dispose();
      viewers.dispose();
      playlist.dispose();
      prefs.dispose();
      epg.dispose();
      await tester.pump();
    });

    final favourites = row('_SelectableRow', 'FAVOURITES');
    final liga = row('_GroupRow', 'LIGA');
    expect(within(favourites, find.text('01')), findsOneWidget);
    expect(within(liga, named('_FilamentNumber')), findsOneWidget);
    final numbered = tester.getTopLeft(find.text('LIGA').first).dx;

    prefs.setFilamentNumbers(false);
    await tester.pumpAndSettle();
    expect(named('_FilamentNumber'), findsNothing);
    // No icon takes the number's place, and no gap is left.
    for (final r in [favourites, liga]) {
      expect(within(r, find.byType(Icon)), findsNothing);
    }
    final bare = tester.getTopLeft(find.text('LIGA').first).dx;
    expect(bare, lessThan(numbered - 20));
    expect(
        tester.getTopLeft(find.text('FAVOURITES').first).dx, closeTo(bare, 1));

    prefs.setFilamentNumbers(true);
    await tester.pumpAndSettle();
    expect(within(liga, named('_FilamentNumber')), findsOneWidget);
    // Another look: its icons, whatever the switch says.
    prefs.setFilamentNumbers(false);
    prefs.setFilament('');
    await tester.pumpAndSettle();
    expect(
        within(row('_GroupRow', 'Liga'), find.byIcon(Icons.grid_view_rounded)),
        findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
