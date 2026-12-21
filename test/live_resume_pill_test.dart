// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/screens/settings/settings_catalog.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/remote_buttons.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/widgets/live_resume_hint.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'native_live_zap_test.dart' show ZapStorage;
import 'wide_guide_back_test.dart' show GuidePlaylist;

/// Owner (a TV photo of the pill over the guide, 2026-12-11): "The resume
/// pill can we make it smaller and add the option to move it. Middle bottom.
/// Bottom right".
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late StorageService storage;
  late PlaybackService playback;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    storage = ZapStorage();
    await storage.init();
    RemoteButtons.instance.attach(storage);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
            'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
            (_) async => const StandardMessageCodec().encodeMessage([null]));
    playback = PlaybackService(storage, GuidePlaylist(storage));
    LiveResumeHint.pillEnabled.value = true;
    LiveResumeHint.pillPlace.value = 'middle';
    LiveResumeHint.holdRight.value = true;
    LiveResumeHint.resumeArrow.value = ResumeArrow.holdRight;
    LiveResumeHint.inLiveGuide.value = false;
  });
  tearDown(() {
    LiveResumeHint.holdRight.value = true;
    LiveResumeHint.resumeArrow.value = ResumeArrow.holdRight;
    LiveResumeHint.inLiveGuide.value = false;
    LiveResumeHint.pillEnabled.value = true;
    LiveResumeHint.pillPlace.value = 'middle';
    playback.dispose();
  });

  Finder pill() => find.byType(ResumePill);
  Rect pillRect(WidgetTester tester) => tester.getRect(pill());

  Future<Rect> pump(WidgetTester tester,
      {Size size = const Size(960, 540),
      String name = 'Test channel',
      EdgeInsets padding = EdgeInsets.zero}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.view.padding = FakeViewPadding(
        left: padding.left,
        right: padding.right,
        top: padding.top,
        bottom: padding.bottom);
    addTearDown(tester.view.reset);
    playback.setPendingResumeChannel(Channel(
        id: 'p::one',
        rawId: 'one',
        playlistId: 'p',
        name: name,
        group: 'g',
        url: 'https://example.com/live'));
    final key = GlobalKey<NavigatorState>();
    await tester.pumpWidget(ChangeNotifierProvider<PlaybackService>.value(
      value: playback,
      child: MaterialApp(
        navigatorKey: key,
        builder: (context, child) =>
            Stack(children: [child!, LiveResumeHint(navigatorKey: key)]),
        home: const Scaffold(body: SizedBox.expand()),
      ),
    ));
    await tester.pump();
    return pillRect(tester);
  }

  // Add Playlist's File row (2026-12-13): test/add_playlist_file_test.dart.
  test('what ends the hold on Right', () {
    KeyEvent down(LogicalKeyboardKey k) => KeyDownEvent(
        physicalKey: PhysicalKeyboardKey.arrowRight,
        logicalKey: k,
        timeStamp: Duration.zero);
    KeyEvent up(LogicalKeyboardKey k) => KeyUpEvent(
        physicalKey: PhysicalKeyboardKey.arrowRight,
        logicalKey: k,
        timeStamp: Duration.zero);
    const right = LogicalKeyboardKey.arrowRight;
    expect(endsResumeHold(up(right)), isTrue);
    expect(endsResumeHold(down(LogicalKeyboardKey.arrowDown)), isTrue);
    // Another key let go while Right is held, and Right's own repeats.
    expect(endsResumeHold(up(LogicalKeyboardKey.arrowDown)), isFalse);
    expect(
        endsResumeHold(const KeyRepeatEvent(
            physicalKey: PhysicalKeyboardKey.arrowRight,
            logicalKey: right,
            timeStamp: Duration.zero)),
        isFalse);
  });

  testWidgets('the default is the bottom middle, 24 px up', (tester) async {
    final r = await pump(tester);
    expect(storage.getResumePillPlace(), 'middle');
    expect(r.center.dx, closeTo(480, 0.6));
    expect(r.bottom, 540 - 24);
    expect(find.text('Test channel'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('bottom right and bottom left: 24 px from the edge',
      (tester) async {
    LiveResumeHint.pillPlace.value = 'right';
    var r = await pump(tester);
    expect(r.right, 960 - 24);
    expect(r.bottom, 540 - 24);
    // It moves at once, no restart.
    LiveResumeHint.pillPlace.value = 'left';
    await tester.pump();
    r = pillRect(tester);
    expect(r.left, 24);
    expect(r.bottom, 540 - 24);
    LiveResumeHint.pillPlace.value = 'middle';
    await tester.pump();
    expect(pillRect(tester).center.dx, closeTo(480, 0.6));
  });

  testWidgets('inside the safe area (a notch, a home indicator)',
      (tester) async {
    LiveResumeHint.pillPlace.value = 'right';
    final r = await pump(tester,
        size: const Size(844, 390),
        padding: const EdgeInsets.fromLTRB(47, 0, 47, 21));
    expect(r.right, 844 - 47 - 24);
    expect(r.bottom, 390 - 21 - 24);
  });

  testWidgets('a portrait phone keeps its 104 px clearance', (tester) async {
    for (final place in ['middle', 'right', 'left']) {
      LiveResumeHint.pillPlace.value = place;
      final r = await pump(tester, size: const Size(390, 844));
      expect(r.bottom, 844 - 104, reason: place);
    }
  });

  testWidgets('smaller than before: about 70 % of the first pill',
      (tester) async {
    final r = await pump(tester);
    // The first pill, laid out the same way in the same test font: 14 x 8
    // padding, a 1.5 px border, a 10 px dot, a 13 px name over an 11 px
    // line with a 14 px arrow, 320 px wide at most.
    await tester.pumpWidget(MaterialApp(
        home: Center(
            child: Material(
                child: Container(
      key: const ValueKey('old'),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
          border: Border.all(color: Colors.amber, width: 1.5),
          borderRadius: BorderRadius.circular(20)),
      child: const Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(Icons.circle, size: 10),
        SizedBox(width: 8),
        Column(mainAxisSize: MainAxisSize.min, children: [
          Text('Test channel', style: TextStyle(fontSize: 13)),
          Row(mainAxisSize: MainAxisSize.min, children: [
            Text('Hold ', style: TextStyle(fontSize: 11)),
            Icon(Icons.keyboard_arrow_right, size: 14),
            Text(' to resume', style: TextStyle(fontSize: 11)),
          ]),
        ]),
      ]),
    )))));
    final old = tester.getSize(find.byKey(const ValueKey('old')));
    expect(r.height, lessThan(old.height * 0.85),
        reason: 'new ${r.height} against ${old.height}');
    expect(r.width, lessThan(old.width * 0.85),
        reason: 'new ${r.width} against ${old.width}');
  });

  testWidgets('a long channel name never overflows', (tester) async {
    final name = 'A very long channel name ' * 12;
    for (final size in [
      const Size(960, 540),
      const Size(360, 640),
      const Size(1280, 720)
    ]) {
      for (final place in ['middle', 'right', 'left']) {
        LiveResumeHint.pillPlace.value = place;
        final r = await pump(tester, size: size, name: name);
        expect(tester.takeException(), isNull, reason: '$size $place');
        expect(r.width, lessThanOrEqualTo(240 + 60), reason: '$size $place');
        expect(r.left, greaterThanOrEqualTo(0));
        expect(r.right, lessThanOrEqualTo(size.width));
      }
    }
  });

  testWidgets('the tap still resumes, the hint line is whole', (tester) async {
    await pump(tester);
    expect(find.text('Hold '), findsOneWidget);
    expect(find.text(' to resume'), findsOneWidget);
    expect(find.byIcon(Icons.keyboard_arrow_right), findsOneWidget);
  });

  // Owner, 2026-12-20: users find holding Right not intuitive; a remote
  // button can resume instead, and the hold can be turned off.
  test('Hold Right to resume: on by default, stored', () async {
    expect(storage.getHoldRightResume(), isTrue);
    await storage.setHoldRightResume(false);
    expect(storage.getHoldRightResume(), isFalse);
  });

  testWidgets('hold off: the pill names the channel without the hold hint',
      (tester) async {
    LiveResumeHint.holdRight.value = false;
    await pump(tester);
    expect(find.text('Test channel'), findsOneWidget);
    expect(find.text('Hold '), findsNothing);
    expect(find.byIcon(Icons.keyboard_arrow_right), findsNothing);
  });

  testWidgets('hold off: holding Right opens nothing', (tester) async {
    LiveResumeHint.holdRight.value = false;
    await pump(tester);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 200));
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowRight);
    }
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    // A pushed player would be a second page (and fail without providers).
    expect(find.byType(Scaffold), findsOneWidget);
  });

  test('a remote button with nothing on screen to resume does nothing', () {
    expect(LiveResumeHint.resumeNow(), isFalse);
  });

  test('the place is stored; anything unknown reads as the middle', () async {
    expect(storage.getResumePillPlace(), 'middle');
    await storage.setResumePillPlace('right');
    expect(storage.getResumePillPlace(), 'right');
    await storage.setResumePillPlace('left');
    expect(storage.getResumePillPlace(), 'left');
    await storage.setResumePillPlace('sideways');
    expect(storage.getResumePillPlace(), 'middle');
  });

  group('the setting', () {
    Future<SettingsChoice?> row(WidgetTester tester) async {
      final prefs = AppPreferences(storage);
      await prefs.init();
      addTearDown(prefs.dispose);
      late List<SettingsCategory> categories;
      await tester.pumpWidget(MultiProvider(
        providers: [
          Provider.value(value: storage),
          ChangeNotifierProvider.value(value: prefs),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Builder(builder: (context) {
              categories =
                  SettingsCatalog(context, refresh: () {}).build().toList();
              return const SizedBox();
            }),
          ),
        ),
      ));
      for (final c in categories) {
        for (final i in c.items) {
          if (i is SettingsChoice && i.id == 'resume_pill_place') return i;
        }
      }
      return null;
    }

    testWidgets('shown with the reminder on: three places, middle first',
        (tester) async {
      await storage.setShowResumePill(true);
      final choice = await row(tester);
      expect(choice, isNotNull);
      expect([for (final o in choice!.options) o.value],
          ['middle', 'right', 'left']);
      expect(choice.selected, 'middle');
      choice.onPick('right');
      await tester.pump();
      expect(LiveResumeHint.pillPlace.value, 'right');
      expect(storage.getResumePillPlace(), 'right');
    });

    testWidgets('hidden while the reminder is off', (tester) async {
      await storage.setShowResumePill(false);
      expect(await row(tester), isNull);
    });
  });

  group('Resume preview channel to full screen (arrow remapper)', () {
    test('defaults to hold_right, persists, and syncs with Hold Right toggle',
        () async {
      expect(storage.getResumeArrow(), 'hold_right');
      await storage.setResumeArrow('hold_left');
      expect(storage.getResumeArrow(), 'hold_left');
      expect(storage.getHoldRightResume(), isTrue);

      await storage.setHoldRightResume(false);
      expect(storage.getResumeArrow(), 'off');

      await storage.setHoldRightResume(true);
      expect(storage.getResumeArrow(), 'hold_right');

      await storage.setResumeArrow('right');
      expect(storage.getResumeArrow(), 'right');
      expect(storage.getHoldRightResume(), isTrue);

      await storage.setResumeArrow('back');
      expect(storage.getResumeArrow(), 'back');
      expect(storage.getHoldRightResume(), isTrue);
    });

    testWidgets('pill hint follows holdLeft, click right, and guide-only Back',
        (tester) async {
      LiveResumeHint.resumeArrow.value = ResumeArrow.holdLeft;
      await pump(tester);
      expect(find.text('Hold '), findsOneWidget);
      expect(find.byIcon(Icons.keyboard_arrow_left), findsOneWidget);
      expect(find.text(' to resume'), findsOneWidget);

      LiveResumeHint.resumeArrow.value = ResumeArrow.right;
      await tester.pump();
      expect(find.text('Press '), findsOneWidget);
      expect(find.byIcon(Icons.keyboard_arrow_right), findsOneWidget);
      expect(find.text(' to resume'), findsOneWidget);

      // Back only advertises "Press Back to resume" while inside the live guide.
      LiveResumeHint.resumeArrow.value = ResumeArrow.back;
      LiveResumeHint.inLiveGuide.value = false;
      await tester.pump();
      expect(find.text('Back'), findsNothing);
      expect(find.text(' to resume'), findsNothing);

      LiveResumeHint.inLiveGuide.value = true;
      await tester.pump();
      expect(find.text('Press '), findsOneWidget);
      expect(find.text('Back'), findsOneWidget);
      expect(find.text(' to resume'), findsOneWidget);
    });

    testWidgets('click arrow does not hijack while clickSuppressed is active',
        (tester) async {
      LiveResumeHint.resumeArrow.value = ResumeArrow.right;
      final release = LiveResumeHint.suppressClickWhileMounted();
      addTearDown(release);
      await pump(tester);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(find.byType(Scaffold), findsOneWidget);
    });

    testWidgets(
        'Remote setting warns only for navigation/fast-scroll arrows, never for full-screen player arrows or Back',
        variant: TargetPlatformVariant.only(TargetPlatform.android),
        (tester) async {
      final prefs = AppPreferences(storage);
      await prefs.init();
      prefs.isTelevision = true;
      addTearDown(prefs.dispose);
      late SettingsChoice resumeChoice;

      await tester.pumpWidget(MultiProvider(
        providers: [
          Provider.value(value: storage),
          ChangeNotifierProvider.value(value: prefs),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Builder(builder: (context) {
              final categories =
                  SettingsCatalog(context, refresh: () {}).build().toList();
              for (final c in categories) {
                for (final i in c.items) {
                  if (i is SettingsChoice && i.id == 'resume_preview_arrow') {
                    resumeChoice = i;
                  }
                }
              }
              return const SizedBox();
            }),
          ),
        ),
      ));

      expect(resumeChoice.selected, 'hold_right');
      expect(
          [for (final o in resumeChoice.options) o.value],
          [
            'hold_right',
            'hold_left',
            'hold_up',
            'hold_down',
            'right',
            'left',
            'up',
            'down',
            'back',
            'off',
          ]);
      // Hold Right carries 'Default'; Back carries 'In the live guide only'; others have no subtitle.
      expect(resumeChoice.options.first.subtitle, 'Default');
      expect(
          resumeChoice.options
              .firstWhere((o) => o.value == 'back')
              .subtitle,
          'In the live guide only');
      expect(
          resumeChoice.options
              .where((o) => o.value != 'hold_right' && o.value != 'back')
              .every((o) => o.subtitle == null),
          isTrue);

      // Hold Left, Hold Right (even though Hold Right in player = Sources), Back, and Off save with no warning.
      resumeChoice.onPick('hold_left');
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(storage.getResumeArrow(), 'hold_left');
      expect(LiveResumeHint.resumeArrow.value, ResumeArrow.holdLeft);

      resumeChoice.onPick('hold_right');
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(storage.getResumeArrow(), 'hold_right');

      resumeChoice.onPick('back');
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(storage.getResumeArrow(), 'back');
      expect(LiveResumeHint.resumeArrow.value, ResumeArrow.back);

      resumeChoice.onPick('off');
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(storage.getResumeArrow(), 'off');

      // Picking 'right' (click navigation arrow) warns and asks to confirm.
      resumeChoice.onPick('right');
      await tester.pumpAndSettle();
      expect(find.text('Navigation button'), findsOneWidget);
      expect(find.textContaining('navigate menus and the guide'), findsOneWidget);

      // Cancel keeps 'off'.
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(storage.getResumeArrow(), 'off');

      // Confirm saves 'right'.
      resumeChoice.onPick('right');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirm'));
      await tester.pumpAndSettle();
      expect(storage.getResumeArrow(), 'right');
      expect(LiveResumeHint.resumeArrow.value, ResumeArrow.right);

      // Picking 'hold_down' (fast-scroll arrow) warns about scrolling lists.
      resumeChoice.onPick('hold_down');
      await tester.pumpAndSettle();
      expect(find.text('Navigation button'), findsOneWidget);
      expect(find.textContaining('scrolls quickly through lists'), findsOneWidget);
      await tester.tap(find.text('Confirm'));
      await tester.pumpAndSettle();
      expect(storage.getResumeArrow(), 'hold_down');
      expect(LiveResumeHint.resumeArrow.value, ResumeArrow.holdDown);
    });
  });
}
