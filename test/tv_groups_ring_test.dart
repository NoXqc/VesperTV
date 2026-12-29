// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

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
import 'package:nox_iptv/utils/dunes.dart';
import 'package:nox_iptv/utils/filament.dart';
import 'package:nox_iptv/utils/focus_look.dart';
import 'package:nox_iptv/utils/frost_look.dart';
import 'package:nox_iptv/utils/oled_black.dart';
import 'package:nox_iptv/utils/refined_finish.dart';
import 'package:nox_iptv/utils/row_glide.dart';
import 'package:nox_iptv/utils/vesper_sky.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Down held in the groups, in every look: one highlight, still, in the
/// middle (owner, 2026-12-29: "does the glide fix apply to all themes?").
class _Groups extends PlaylistManager {
  _Groups(StorageService storage) : super(storage, CatalogDatabase());

  late final all = [
    for (var i = 1; i <= 60; i++)
      Channel(
          id: 'p::c$i',
          rawId: 'c$i',
          playlistId: 'p',
          name: 'Channel $i',
          group: 'Group $i',
          url: 'https://example.com/$i')
  ];

  @override
  List<Channel> get channels => all;

  @override
  List<M3uGroup> get tvGroups => [
        for (final c in all)
          M3uGroup(title: c.group, playlistId: 'p', channels: [c])
      ];

  @override
  List<Channel> visibleChannels(
          {String? playlistId, String? groupTitle, required String category}) =>
      [
        for (final c in all)
          if (groupTitle == null || c.group == groupTitle) c
      ];
}

class _NoGuide extends EpgService {
  _NoGuide(super.storage);

  @override
  List<EpgProgram> getPrograms(String channelId) => [];
}

void main() {
  var now = Duration.zero;
  setUp(() {
    RowGlide.debugJumps = false;
    now = Duration.zero;
    RowGlide.clock = () => now;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
            'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
            (_) async => const StandardMessageCodec().encodeMessage([null]));
  });
  tearDown(() => RowGlide.debugJumps = true);

  Future<void> pumpHome(WidgetTester tester, Map<String, Object> look) async {
    tester.view.physicalSize = const Size(960, 540);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({
      AppConstants.keyShowClock: false,
      AppConstants.keyOledBlack: false,
      ...look,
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
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    await tester.pump(const Duration(seconds: 1));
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

  final row =
      find.byWidgetPredicate((w) => w.runtimeType.toString() == '_GroupRow');
  final ring =
      find.byWidgetPredicate((w) => w.runtimeType.toString() == '_RowRing');
  Finder name(int i) =>
      find.descendant(of: row, matching: find.textContaining(
          RegExp('^group $i\$', caseSensitive: false)));

  /// The width of the ring a row draws around itself (0 = none).
  double sideOf(WidgetTester tester, int i) {
    final material = tester.widget<PhysicalShape>(find
        .ancestor(of: name(i), matching: find.byType(PhysicalShape))
        .first);
    final shape = (material.clipper as ShapeBorderClipper).shape
        as RoundedRectangleBorder;
    return shape.side.style == BorderStyle.none ? 0 : shape.side.width;
  }

  Future<void> hold(WidgetTester tester, int steps,
      [VoidCallback? each]) async {
    for (var i = 0; i < steps; i++) {
      now += const Duration(milliseconds: 50);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      for (final ms in [25, 25]) {
        await tester.pump(Duration(milliseconds: ms));
        each?.call();
      }
    }
  }

  for (final (what, look, isOn) in <(
    String,
    Map<String, Object>,
    bool Function(BuildContext)
  )>[
    ('Standard', {}, (c) => !OledBlack.of(c) && !VesperSky.isOn(c)),
    ('OLED black', {AppConstants.keyOledBlack: true}, OledBlack.of),
    ('Refined finish', {AppConstants.keyRefinedFinish: true}, RefinedFinish.of),
    ('Quiet', {AppConstants.keyFocusStyle: 'quiet'}, FocusLook.of),
    ('Eclipse', {AppConstants.keyPaletteId: 'eclipse'}, FocusLook.rimOf),
    ('Frost', {AppConstants.keyFrostTheme: true}, FrostScope.of),
    ('Vesper', {AppConstants.keyDeepBlue: true}, VesperSky.isOn),
    ('Filament', {AppConstants.keyFilament: 'black'}, Filament.isOn),
    ('Dunes', {AppConstants.keyDunes: 'night_tan'}, Dunes.isOn),
  ]) {
    testWidgets('$what: the ring stands still, the names run through it',
        (tester) async {
      await pumpHome(tester, look);
      expect(isOn(tester.element(name(1).first)), isTrue);
      Focus.of(tester.element(name(1).first)).requestFocus();
      await tester.pump(const Duration(seconds: 1));
      await hold(tester, 14);
      final places = <Rect>{};
      await hold(tester, 10, () {
        // Behind the rows and over them, at one place.
        expect(ring, findsNWidgets(2));
        for (final e in ring.evaluate()) {
          final r = tester.getRect(find.byWidget(e.widget));
          places.add(Rect.fromLTRB(r.left.roundToDouble(),
              r.top.roundToDouble(), r.right.roundToDouble(),
              r.bottom.roundToDouble()));
        }
        // No row has one of its own meanwhile.
        for (var i = 10; i <= 25; i++) {
          if (name(i).evaluate().isNotEmpty) {
            expect(sideOf(tester, i), 0, reason: 'Group $i');
          }
        }
      });
      expect(places, hasLength(1));
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 25));
      }
      // Landed: the row's own again, at the same place.
      expect(ring, findsNothing);
      final landed = tester.getRect(find
          .ancestor(of: name(25), matching: row)
          .first);
      expect(landed.top, closeTo(places.single.top, 1));
      expect(landed.height, closeTo(places.single.height, 1));
      expect(tester.takeException(), isNull);
      // A light may still be on its way (Filament, Dunes).
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 20));
    });
  }
}
