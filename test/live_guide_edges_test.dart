import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/l10n/l10n.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/epg_program.dart';
import 'package:nox_iptv/models/m3u_group.dart';
import 'package:nox_iptv/screens/player_screen.dart';
import 'package:nox_iptv/screens/settings/settings_menu_screen.dart';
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
import 'package:nox_iptv/utils/frost_look.dart';
import 'package:nox_iptv/widgets/guide_fade.dart';
import 'package:nox_iptv/widgets/setting_row.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Guide: Live, the list over the player (owner, 2026-12-24): no outline
/// around the player with Column lines Transparent or Filament's Borderless,
/// and the opt-in fade instead of the dark boxes.
class _Channels extends PlaylistManager {
  _Channels(StorageService storage) : super(storage, CatalogDatabase());

  late final list = [
    for (var i = 1; i <= 9; i++)
      Channel(
          id: 'p::a$i',
          rawId: 'a$i',
          playlistId: 'p',
          name: 'Channel $i',
          group: 'Liga',
          url: 'https://example.com/a$i')
  ];

  @override
  List<Channel> get channels => list;

  @override
  List<M3uGroup> get tvGroups =>
      [M3uGroup(title: 'Liga', playlistId: 'p', channels: list)];

  @override
  List<Channel> visibleChannels(
          {String? playlistId, String? groupTitle, required String category}) =>
      list;
}

class _Guide extends EpgService {
  _Guide(super.storage);

  static const title = 'Misplays of the Month Marathon';

  @override
  List<EpgProgram> getPrograms(String channelId) => [];

  @override
  EpgProgram? getCurrentProgram(String channelId) => EpgProgram(
      channelId: channelId,
      title: title,
      description: 'The funniest plays of the month, one after the other.',
      start: DateTime.now().subtract(const Duration(minutes: 20)),
      stop: DateTime.now().add(const Duration(minutes: 40)));
}

class _Plays extends PlaybackService {
  _Plays(super.storage, super.playlist, this.playing);

  final Channel? playing;

  @override
  Channel? get currentChannel => playing;
}

void main() {
  setUp(() {
    L10n.code = 'en';
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
            'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
            (_) async => const StandardMessageCodec().encodeMessage([null]));
  });

  /// The list's rows: every channel shows the same programme.
  final rows = find.descendant(
      of: find.byType(ListView), matching: find.text(_Guide.title));

  Future<AppPreferences> pumpHome(
      WidgetTester tester, Map<String, Object> saved,
      {bool tv = true, bool plays = false}) async {
    tester.view.physicalSize = const Size(960, 540);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({
      AppConstants.keyShowClock: false,
      AppConstants.keyOledBlack: false,
      ...saved,
    });
    final storage = StorageService();
    await storage.init();
    final prefs = AppPreferences(storage);
    await prefs.init();
    prefs.isTelevision = tv;
    prefs.guideViewMode = 'live';
    prefs.keepGroupsOpen = true;
    final playlist = _Channels(storage);
    final playback =
        _Plays(storage, playlist, plays ? playlist.list.first : null);
    final epg = _Guide(storage);
    final viewers = ViewerProfileService(storage, playlist, playback);
    await tester.pumpWidget(MultiProvider(providers: [
      Provider.value(value: storage),
      ChangeNotifierProvider.value(value: prefs),
      ChangeNotifierProvider<PlaylistManager>.value(value: playlist),
      ChangeNotifierProvider<PlaybackService>.value(value: playback),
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
    return prefs;
  }

  /// The group opened, the remote on its first channel.
  Future<void> openGroup(WidgetTester tester) async {
    // Filament writes the groups in capitals.
    await tester.tap(
        find.textContaining(RegExp(r'^liga$', caseSensitive: false)).first);
    await tester.pumpAndSettle();
    Focus.of(tester.element(rows.first)).requestFocus();
    await tester.pumpAndSettle();
  }

  // The player's pane: the rounded box the list stands in.
  final pane = find.byWidgetPredicate((w) =>
      w is Container &&
      w.clipBehavior == Clip.antiAlias &&
      w.decoration is BoxDecoration &&
      (w.decoration! as BoxDecoration).borderRadius ==
          BorderRadius.circular(16) &&
      w.child is LayoutBuilder);

  double outline(WidgetTester tester) =>
      ((tester.widget<Container>(pane).decoration! as BoxDecoration).border!
              as Border)
          .top
          .color
          .a;

  for (final (what, saved, shown) in <(String, Map<String, Object>, bool)>[
    ('the usual lines', {}, true),
    ('a colour for the lines', {AppConstants.keyColumnLines: 'red'}, true),
    ('Transparent lines', {AppConstants.keyColumnLines: 'none'}, false),
    ('Filament', {AppConstants.keyFilament: 'black'}, true),
    (
      'Filament, Borderless',
      {
        AppConstants.keyFilament: 'black',
        AppConstants.keyFilamentBorderless: true
      },
      false
    ),
    (
      'Filament, Transparent lines',
      {AppConstants.keyFilament: 'black', AppConstants.keyColumnLines: 'none'},
      false
    ),
    (
      'Filament off, its Borderless still saved',
      {AppConstants.keyFilamentBorderless: true},
      true
    ),
  ]) {
    testWidgets('$what: ${shown ? 'an' : 'no'} outline around the player',
        (tester) async {
      await pumpHome(tester, saved);
      expect(pane, findsOneWidget);
      expect(outline(tester), shown ? greaterThan(0.1) : 0);
    });
  }

  // White logos were gone on the white slab.
  testWidgets('Dunes: a logo on the sand keeps its dark ground, in its place',
      (tester) async {
    await pumpHome(tester, {AppConstants.keyDunes: 'black_sun'});
    await openGroup(tester);
    Finder logo(int row) => find
        .descendant(of: find.byType(ListView), matching: find.byIcon(Icons.tv))
        .at(row);
    bool plated(int row) => tester
        .widgetList<DecoratedBox>(find.ancestor(
            of: logo(row), matching: find.byType(DecoratedBox)))
        .any((b) =>
            b.decoration is BoxDecoration &&
            (b.decoration as BoxDecoration).color == DunesLook.blackSun.dark);
    expect(plated(0), isTrue);
    expect(plated(1), isFalse);
    final place = tester.getTopLeft(logo(0));
    Focus.of(tester.element(rows.at(1))).requestFocus();
    await tester.pumpAndSettle();
    expect(plated(0), isFalse);
    expect(plated(1), isTrue);
    expect(tester.getTopLeft(logo(0)), place);
    expect(tester.takeException(), isNull);
  });

  // The same on Filament's cream block, and the programme's name was white on
  // it.
  testWidgets('Filament: the playing row\'s logo and programme can be read',
      (tester) async {
    await pumpHome(tester, {AppConstants.keyFilament: 'black'}, plays: true);
    await openGroup(tester);
    Color programme(int row) => tester
        .widget<RichText>(find.descendant(
            of: rows.at(row), matching: find.byType(RichText)))
        .text
        .style!
        .color!;
    Iterable<BoxDecoration> behindLogo(int row) => tester
        .widgetList<DecoratedBox>(find.ancestor(
            of: find
                .descendant(
                    of: find.byType(ListView), matching: find.byIcon(Icons.tv))
                .at(row),
            matching: find.byType(DecoratedBox)))
        .map((b) => b.decoration)
        .whereType<BoxDecoration>();
    final edge = FilamentGround.black.edge;
    // The remote is on the playing row: no block, light words.
    expect(programme(0).computeLuminance(), greaterThan(0.3));
    expect(behindLogo(0).any((b) => b.color == edge), isFalse);
    Focus.of(tester.element(rows.at(1))).requestFocus();
    await tester.pumpAndSettle();
    expect(programme(0).computeLuminance(), lessThan(0.1));
    expect(behindLogo(0).any((b) => b.color == edge), isTrue);
    expect(programme(2).computeLuminance(), greaterThan(0.3));
    expect(behindLogo(2).any((b) => b.color == edge), isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Frost: a logo on the white tile has a dark ground',
      (tester) async {
    await pumpHome(tester, {AppConstants.keyFrostTheme: true});
    await openGroup(tester);
    bool plated(int row) => tester
        .widgetList<DecoratedBox>(find.ancestor(
            of: find
                .descendant(
                    of: find.byType(ListView), matching: find.byIcon(Icons.tv))
                .at(row),
            matching: find.byType(DecoratedBox)))
        .any((b) =>
            b.decoration is BoxDecoration &&
            (b.decoration as BoxDecoration).color == Frost.onFocus);
    expect(plated(0), isTrue);
    expect(plated(1), isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the picture keeps its place without the outline',
      (tester) async {
    final prefs = await pumpHome(tester, {});
    final inside = find.descendant(of: pane, matching: find.byType(Stack));
    final before = tester.getRect(inside.first);
    prefs.setColumnLines('none');
    await tester.pumpAndSettle();
    expect(outline(tester), 0);
    expect(tester.getRect(inside.first), before);
  });

  testWidgets('the fade replaces both boxes, and can be turned on and off',
      (tester) async {
    final prefs = await pumpHome(tester, {});
    expect(find.byType(GuideListFade), findsNothing);
    expect(find.byType(GuideDetailsFade), findsNothing);
    await openGroup(tester);
    bool boxed(Finder what) => tester
        .widgetList(find.ancestor(
            of: what,
            matching: find.byWidgetPredicate((w) =>
                (w is Container &&
                    w.color == Colors.black.withValues(alpha: 0.62)) ||
                (w is DecoratedBox &&
                    w.decoration is BoxDecoration &&
                    (w.decoration as BoxDecoration).color ==
                        Colors.black.withValues(alpha: 0.62)))))
        .isNotEmpty;
    final details = find.byWidgetPredicate(
        (w) => w.runtimeType.toString() == '_ProgramDetails');
    expect(details, findsOneWidget);
    final place = tester.getRect(details);
    final row = tester.getRect(rows.first);
    expect(boxed(rows.first), isTrue);
    expect(boxed(details), isTrue);

    prefs.setGuideFade(true);
    await tester.pumpAndSettle();
    expect(find.byType(GuideListFade), findsOneWidget);
    expect(find.byType(GuideDetailsFade), findsOneWidget);
    expect(boxed(rows.first), isFalse);
    expect(boxed(details), isFalse);
    // Nothing moved.
    expect(tester.getRect(details), place);
    expect(tester.getRect(rows.first), row);
    // Neither shade reaches past the player; the details' one is under the
    // list (it starts before the list's end) and whole behind the details.
    final player = tester.getRect(pane);
    final list = tester.getRect(find.byType(GuideListFade));
    expect(list.left, closeTo(player.left + 1.5, 0.01));
    expect(list.right, lessThanOrEqualTo(player.right));
    final corner = tester.getRect(find.byType(GuideDetailsFade));
    expect(corner.right, closeTo(player.right - 1.5, 0.01));
    expect(corner.bottom, closeTo(player.bottom - 1.5, 0.01));
    expect(corner.left, lessThan(place.left - 80));
    expect(corner.top, lessThan(place.top - 80));
    final order = tester
        .widget<Stack>(
            find.descendant(of: pane, matching: find.byType(Stack)).first)
        .children
        .cast<Positioned>()
        .toList();
    final listAt = order.indexWhere((p) => p.width == 380);
    expect(order.indexWhere((p) => p.width == GuideListFade.width),
        lessThan(listAt));
    expect(
        order.indexWhere((p) => p.height == 190 + 12 + GuideDetailsFade.above),
        inInclusiveRange(1, listAt - 1));

    prefs.setGuideFade(false);
    await tester.pumpAndSettle();
    expect(find.byType(GuideListFade), findsNothing);
    expect(boxed(rows.first), isTrue);
    expect(boxed(details), isTrue);
    expect(tester.takeException(), isNull);
  });

  // Owner (2026-12-25, the fade on their phone): "it looks well but the focus
  // doesn't": the row's box ended hard on the picture.
  for (final (look, saved) in <(String, Map<String, Object>)>[
    ('Standard', {}),
    ('Refined finish', {AppConstants.keyRefinedFinish: true}),
    ('Quiet', {AppConstants.keyFocusStyle: 'quiet'}),
    ('Vesper theme', {AppConstants.keyDeepBlue: true}),
    ('Frost', {AppConstants.keyFrostTheme: true}),
    ('Filament', {AppConstants.keyFilament: 'black'}),
    ('Dunes', {AppConstants.keyDunes: 'night_tan'}),
  ]) {
    testWidgets('$look: with the fade no row\'s box ends on the picture',
        (tester) async {
      final prefs = await pumpHome(tester, saved, plays: true);
      await openGroup(tester);
      // The remote on the second row, the first one plays.
      Focus.of(tester.element(rows.at(1))).requestFocus();
      await tester.pumpAndSettle();
      Finder tile(int i) => find
          .ancestor(
              of: rows.at(i),
              matching: find.byWidgetPredicate(
                  (w) => w.runtimeType.toString() == '_SelectableRow'))
          .first;
      Decoration box(int i) => tester
          .widget<Container>(find
              .descendant(of: tile(i), matching: find.byType(Container))
              .first)
          .decoration!;
      List<Rect> places() =>
          [for (var i = 0; i < 4; i++) tester.getRect(tile(i))];
      BorderSide side(int i) => (tester
              .widget<Material>(find
                  .descendant(of: tile(i), matching: find.byType(Material))
                  .first)
              .shape! as RoundedRectangleBorder)
          .side;
      // Filament's flare around what the remote is on asks this.
      bool flareFades() =>
          FadingRow.of(FocusManager.instance.primaryFocus!.context!);
      final before = places();
      expect(flareFades(), isFalse);
      prefs.setGuideFade(true);
      await tester.pumpAndSettle();
      expect(places(), before);
      expect(flareFades(), isTrue);
      // Dunes keeps its sand (loose at the end already), Quiet's playing
      // row its bar at the left.
      if (look != 'Dunes') {
        expect((box(1) as RowFade).fill, isNotNull);
        if (look != 'Quiet') expect(box(0), isA<RowFade>());
        // The others: nothing, or Filament's line, going too.
        expect(box(2),
            look == 'Filament' ? isA<RowFade>() : const BoxDecoration());
      }
      for (final i in [0, 1, 2]) {
        expect(side(i), BorderSide.none, reason: 'row $i');
      }
      prefs.setGuideFade(false);
      await tester.pumpAndSettle();
      expect(places(), before);
      expect(box(1), isNot(isA<RowFade>()));
      expect(tester.takeException(), isNull);
    });
  }

  test('a row\'s box: whole at the left, gone at the right edge', () async {
    const size = Size(364, 50);
    Future<int Function(int, int)> alphaOf(RowFade look) async {
      final recorder = ui.PictureRecorder();
      look.createBoxPainter().paint(
          Canvas(recorder), Offset.zero, const ImageConfiguration(size: size));
      final image = await recorder.endRecording().toImage(364, 50);
      final data =
          (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
      return (x, y) => data.getUint8((y * 364 + x) * 4 + 3);
    }

    const gold = Color(0xFFFFA938);
    final row = await alphaOf(
        const RowFade(fill: Color(0xFF000000), outline: gold, outlineWidth: 2.5));
    for (final y in [1, 25]) {
      expect(row(60, y), 255);
      expect(row(240, y), inExclusiveRange(60, 230));
      expect(row(363, y), lessThan(4));
      // No step anywhere: that would be an edge again.
      for (var x = 20; x < 363; x++) {
        expect((row(x + 1, y) - row(x, y)).abs(), lessThan(5), reason: '$x,$y');
      }
    }
    // A light tile holds behind its dark words.
    final tile = await alphaOf(
        const RowFade(fill: Color(0xFFFFFFFF), tail: RowFade.shortTail));
    expect(tile((364 - RowFade.clear).toInt(), 25), greaterThan(245));
    expect(tile(363, 25), lessThan(4));
  });

  for (final tv in [true, false]) {
    testWidgets(
        'full screen icon over the playing channel: ${tv ? 'none on a TV box, '
            'Right opens the player' : 'there to tap'}', (tester) async {
      await pumpHome(tester, {}, tv: tv, plays: true);
      final icon =
          find.descendant(of: pane, matching: find.byIcon(Icons.fullscreen));
      expect(icon, tv ? findsNothing : findsOneWidget);
      if (!tv) return;
      await openGroup(tester);
      // What the icon did, from the remote.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(PlayerScreen), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  }

  test('the list\'s shade: as dark as the box under the names, then gone', () {
    for (var x = 0.0; x <= 300; x += 10) {
      expect(GuideListFade.alphaAt(x), greaterThanOrEqualTo(0.62),
          reason: '$x');
    }
    expect(GuideListFade.alphaAt(360), greaterThan(0.5));
    expect(GuideListFade.alphaAt(0), greaterThan(0.9));
    expect(GuideListFade.alphaAt(GuideListFade.width), 0);
    // No step anywhere: that would be an edge again.
    for (var x = 1.0; x <= GuideListFade.width; x++) {
      expect((GuideListFade.alphaAt(x) - GuideListFade.alphaAt(x - 1)).abs(),
          lessThan(0.005),
          reason: '$x');
      expect(GuideListFade.alphaAt(x),
          lessThanOrEqualTo(GuideListFade.alphaAt(x - 1) + 1e-9));
    }
  });

  testWidgets('the details\' shade comes in from the left and the top',
      (tester) async {
    const size = Size(300, 200);
    final recorder = ui.PictureRecorder();
    const CornerFade(left: 100, top: 80, color: Colors.black, alpha: 0.72)
        .createBoxPainter()
        .paint(Canvas(recorder), Offset.zero,
            const ImageConfiguration(size: size));
    final bytes = (await tester.runAsync(() async {
      final image = await recorder.endRecording().toImage(300, 200);
      return image.toByteData();
    }))!;
    double at(int x, int y) => bytes.getUint8((y * 300 + x) * 4 + 3) / 255;
    expect(at(0, 199), lessThan(0.02));
    expect(at(299, 0), lessThan(0.02));
    expect(at(299, 199), closeTo(0.72, 0.02));
    expect(at(150, 120), closeTo(0.72, 0.02));
    expect(at(50, 199), closeTo(0.36, 0.03));
    expect(at(299, 40), closeTo(0.36, 0.03));
  });

  testWidgets('the switch is there with the Live guide only, off',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService();
    await storage.init();
    final prefs = AppPreferences(storage);
    await prefs.init();
    addTearDown(prefs.dispose);
    expect(prefs.guideFade, isFalse);
    await tester.pumpWidget(ChangeNotifierProvider.value(
        value: prefs,
        child: const MaterialApp(
            home: SettingsCategoryScreen(categoryId: 'appearance'))));
    await tester.pumpAndSettle();
    final row =
        find.widgetWithText(SettingRow, 'Fade the guide into the picture');
    expect(row, findsNothing);
    prefs.setGuideViewMode('live');
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(row, 200,
        scrollable: find.byType(Scrollable).last);
    await tester.pumpAndSettle();
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(prefs.guideFade, isTrue);
    expect(storage.getGuideFade(), isTrue);
    await tester.pumpWidget(const SizedBox());
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
