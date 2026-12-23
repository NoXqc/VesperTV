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
import 'package:nox_iptv/utils/oled_black.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Settings > Appearance > Theme > OLED black (owner, 2026-12-09): the TV
/// home's rows lose their dark-blue box (Refined finish's glass, the white
/// wash) while the remote is elsewhere; the focused row keeps its highlight.
class _Groups extends PlaylistManager {
  _Groups(StorageService storage) : super(storage, CatalogDatabase());

  static Channel _ch(String id, String name, String group) => Channel(
      id: 'p::$id',
      rawId: id,
      playlistId: 'p',
      name: name,
      group: group,
      url: 'https://example.com/$id');

  late final a = [for (var i = 1; i <= 3; i++) _ch('a$i', 'Liga $i', 'Liga')];
  late final b = [for (var i = 1; i <= 2; i++) _ch('b$i', 'Cup $i', 'Cup')];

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

  Future<void> pumpHome(WidgetTester tester,
      {required bool oled, bool refined = true}) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({
      AppConstants.keyShowClock: false,
      AppConstants.keyRefinedFinish: refined,
      AppConstants.keyOledBlack: oled,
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
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 16));
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      playback.dispose();
      viewers.dispose();
      playlist.dispose();
      prefs.dispose();
      epg.dispose();
      await tester.pump();
    });
  }

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pumpAndSettle();
  }

  Finder rowText(String type, String label) => find.descendant(
      of: find.byWidgetPredicate((w) => w.runtimeType.toString() == type),
      matching: find.text(label));

  Future<void> focusRow(WidgetTester tester, String type, String label) async {
    Focus.of(tester.element(rowText(type, label).first)).requestFocus();
    await settle(tester);
  }

  /// Whether the row around [label] paints a box: a gradient or shadow on
  /// one of its Containers (Refined finish's glass, the focus sheen) or a
  /// fill on its Material (the white wash).
  bool hasBox(WidgetTester tester, String type, String label) {
    final row = find
        .ancestor(
            of: rowText(type, label).first,
            matching:
                find.byWidgetPredicate((w) => w.runtimeType.toString() == type))
        .first;
    final text = find.descendant(of: row, matching: find.text(label)).first;
    for (final c in tester.widgetList<Container>(find.ancestor(
        of: text,
        matching:
            find.descendant(of: row, matching: find.byType(Container))))) {
      final d = c.decoration;
      if (d is BoxDecoration &&
          (d.gradient != null ||
              (d.boxShadow?.isNotEmpty ?? false) ||
              (d.color != null && d.color!.a > 0))) {
        return true;
      }
    }
    for (final m in tester.widgetList<Material>(find.ancestor(
        of: text,
        matching: find.descendant(of: row, matching: find.byType(Material))))) {
      if (m.color != null && m.color!.a > 0) return true;
    }
    return false;
  }

  for (final refined in [true, false]) {
    final finish = refined ? 'Refined finish on' : 'Refined finish off';

    testWidgets('$finish: on, rows the remote is not on have no box',
        (tester) async {
      await pumpHome(tester, oled: true, refined: refined);
      expect(tester.widget<OledBlack>(find.byType(OledBlack).first).on, isTrue);
      await focusRow(tester, '_GroupRow', 'Liga');
      expect(hasBox(tester, '_GroupRow', 'Cup'), isFalse,
          reason: 'an unfocused group row');
      expect(hasBox(tester, '_SelectableRow', 'Favourites'), isFalse,
          reason: 'an unfocused Favourites row');
      expect(hasBox(tester, '_GroupRow', 'Liga'), isTrue,
          reason: 'the focused row keeps its highlight');

      await focusRow(tester, '_SelectableRow', 'Favourites');
      expect(hasBox(tester, '_SelectableRow', 'Favourites'), isTrue,
          reason: 'a focused Favourites row keeps its highlight');
    });

    testWidgets('$finish: off, the rows keep their box', (tester) async {
      await pumpHome(tester, oled: false, refined: refined);
      await focusRow(tester, '_GroupRow', 'Liga');
      expect(hasBox(tester, '_GroupRow', 'Cup'), isTrue);
      // The open row (Favourites here) is selected: without the finish it
      // only has its marker, as before.
      if (refined) {
        expect(hasBox(tester, '_SelectableRow', 'Favourites'), isTrue);
      }
      expect(hasBox(tester, '_GroupRow', 'Liga'), isTrue);
    });
  }

  test('OLED black is kept per viewer', () async {
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService();
    await storage.init();
    await storage.setOledBlack(true);
    expect(storage.getOledBlack(), isTrue);
    await storage.setActiveViewerId('kid');
    expect(storage.getOledBlack(), isFalse);
    await storage.setOledBlack(true);
    await storage.setActiveViewerId(AppConstants.mainViewerId);
    await storage.setOledBlack(false);
    await storage.setActiveViewerId('kid');
    expect(storage.getOledBlack(), isTrue);
  });
}
