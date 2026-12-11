// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/screens/walkthrough/walkthrough_card.dart';
import 'package:nox_iptv/screens/walkthrough/walkthrough_coach.dart';
import 'package:nox_iptv/screens/walkthrough/walkthrough_screen.dart';
import 'package:nox_iptv/screens/walkthrough/walkthrough_step.dart';
import 'package:nox_iptv/screens/walkthrough/walkthrough_steps.dart';
import 'package:nox_iptv/screens/walkthrough/walkthrough_store.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:nox_iptv/utils/route_observer.dart';
import 'package:nox_iptv/widgets/vesper_keyboard.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A plain page: its id as the title, Next / Skip / Back / Finish / Open.
class _Page extends WalkthroughStep {
  const _Page(this.id, this.section, {this.onlyIf});

  @override
  final String id;

  @override
  final String section;

  /// Shown only when this answer is true.
  final String? onlyIf;

  @override
  bool available(BuildContext context, WalkthroughAnswers answers) =>
      onlyIf == null || answers[onlyIf!] == true;

  @override
  Widget build(BuildContext context, WalkthroughHost host) => WalkthroughCard(
        title: 'Page $id',
        body: 'Body of $id',
        actions: [
          WalkthroughAction('Next', host.next, primary: true),
          WalkthroughAction('Skip', host.skipSection),
          WalkthroughAction('Back', host.back),
          WalkthroughAction('Finish', host.finish),
          WalkthroughAction('Yes please', () {
            host.answers['wanted'] = true;
            host.next();
          }),
          WalkthroughAction(
              'Open',
              () => host.openScreen<void>(
                  MaterialPageRoute<void>(
                      builder: (_) => const Scaffold(
                          body: Center(child: Text('The real screen')))),
                  coach: 'Coach for $id')),
        ],
      );
}

const _steps = [
  _Page('a', 'start'),
  _Page('b1', 'mid'),
  _Page('b2', 'mid'),
  _Page('c', 'extra', onlyIf: 'wanted'),
  _Page('d', 'finish'),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late MemoryWalkthroughStore store;
  late int finished;
  late int left;

  Future<void> pump(WidgetTester tester,
      {Map<String, Object?>? saved,
      List<WalkthroughStep> steps = _steps}) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    store = MemoryWalkthroughStore(saved);
    finished = 0;
    left = 0;
    await tester.pumpWidget(MaterialApp(
      navigatorObservers: [appRouteObserver, WalkthroughCoach.observer],
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => Navigator.of(context).push(
                  WalkthroughScreen.route(
                      store: store,
                      steps: steps,
                      onFinished: () => finished++,
                      onLeft: () => left++)),
              child: const Text('App'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('App'));
    await tester.pumpAndSettle();
  }

  Future<void> tapAction(WidgetTester tester, String label) async {
    await tester.tap(find.widgetWithText(InkWell, label).first);
    await tester.pumpAndSettle();
  }

  WalkthroughScreenState host(WidgetTester tester) =>
      tester.state<WalkthroughScreenState>(find.byType(WalkthroughScreen));

  testWidgets('starts on the first page, Next walks on and is saved',
      (tester) async {
    await pump(tester);
    expect(find.text('Page a'), findsOneWidget);
    expect(store.progress?['step'], 'a');
    await tapAction(tester, 'Next');
    expect(find.text('Page b1'), findsOneWidget);
    expect(store.progress?['step'], 'b1');
    expect(store.progress?['history'], ['a']);
    // The progress line: section of the page, its place among those shown
    // (c is left out: no answer yet).
    expect(find.textContaining('mid · 2 / 4'), findsOneWidget);
  });

  testWidgets('a restart resumes on the saved page with its answers',
      (tester) async {
    await pump(tester, saved: {
      'step': 'b2',
      'history': ['a', 'b1'],
      'answers': {'wanted': true},
    });
    expect(find.text('Page b2'), findsOneWidget);
    expect(host(tester).answers['wanted'], true);
    // The answer from before the restart shows c.
    await tapAction(tester, 'Next');
    expect(find.text('Page c'), findsOneWidget);
    // Back walks the saved history.
    await tapAction(tester, 'Back');
    await tapAction(tester, 'Back');
    expect(find.text('Page b1'), findsOneWidget);
  });

  testWidgets('a saved page that no longer exists falls on the first one',
      (tester) async {
    await pump(tester, saved: {
      'step': 'gone',
      'history': ['zz']
    });
    expect(find.text('Page a'), findsOneWidget);
  });

  testWidgets('Skip this part passes the rest of the section', (tester) async {
    await pump(tester);
    await tapAction(tester, 'Next');
    expect(find.text('Page b1'), findsOneWidget);
    await tapAction(tester, 'Skip');
    // b2 is the same section; c is not shown (no answer): d.
    expect(find.text('Page d'), findsOneWidget);
    await tapAction(tester, 'Back');
    expect(find.text('Page b1'), findsOneWidget);
  });

  testWidgets('an answer shows a page that was left out', (tester) async {
    await pump(tester, saved: {
      'step': 'b2',
      'history': ['a', 'b1']
    });
    await tapAction(tester, 'Yes please');
    expect(find.text('Page c'), findsOneWidget);
    expect((store.progress?['answers'] as Map)['wanted'], true);
  });

  testWidgets('Next past the last page ends it: progress cleared, route gone',
      (tester) async {
    await pump(tester, saved: {
      'step': 'd',
      'history': ['a']
    });
    await tapAction(tester, 'Next');
    expect(find.byType(WalkthroughScreen), findsNothing);
    expect(find.text('App'), findsOneWidget);
    expect(store.progress, isNull);
    expect(finished, 1);
  });

  testWidgets('finish ends it from any page', (tester) async {
    await pump(tester);
    await tapAction(tester, 'Finish');
    expect(find.byType(WalkthroughScreen), findsNothing);
    expect(store.progress, isNull);
    expect(finished, 1);
  });

  testWidgets('Back on the first page asks; Stay stays, Leave ends it',
      (tester) async {
    await pump(tester);
    await tapAction(tester, 'Back');
    expect(find.text('Leave the walkthrough?'), findsOneWidget);
    await tester.tap(find.text('Stay'));
    await tester.pumpAndSettle();
    expect(find.text('Page a'), findsOneWidget);
    expect(store.progress, isNotNull);

    // The remote's Back (the system's back) asks too.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Leave the walkthrough?'), findsOneWidget);
    await tester.tap(find.text('Leave'));
    await tester.pumpAndSettle();
    expect(find.byType(WalkthroughScreen), findsNothing);
    expect(store.progress, isNull);
  });

  testWidgets('system Back on a later page = the page before', (tester) async {
    await pump(tester);
    await tapAction(tester, 'Next');
    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
    await nav.maybePop();
    await tester.pumpAndSettle();
    expect(find.text('Page a'), findsOneWidget);
    expect(find.byType(WalkthroughScreen), findsOneWidget);
  });

  testWidgets('the first action has the focus', (tester) async {
    await pump(tester);
    final focused = FocusManager.instance.primaryFocus?.context;
    expect(focused, isNotNull);
    expect(
        find.descendant(
            of: find.byKey(const ValueKey('walkthrough-action-0')),
            matching: find.byWidget(focused!.widget)),
        findsOneWidget);
  });

  testWidgets(
      'openScreen: coach line over the screen, never focused, gone '
      'when it closes', (tester) async {
    await pump(tester);
    await tapAction(tester, 'Open');
    expect(find.text('The real screen'), findsOneWidget);
    expect(find.text('Coach for a'), findsOneWidget);
    expect(WalkthroughCoach.showing, 'Coach for a');
    expect(
        tester
            .widget<Offstage>(find
                .ancestor(
                    of: find.byKey(const ValueKey('walkthrough-coach')),
                    matching: find.byType(Offstage))
                .first)
            .offstage,
        isFalse);
    // A page over the coached screen hides the line.
    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
    nav.push(MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('On top'))));
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<Offstage>(find
                .ancestor(
                    of: find.byKey(const ValueKey('walkthrough-coach'),
                        skipOffstage: false),
                    matching: find.byType(Offstage, skipOffstage: false))
                .first)
            .offstage,
        isTrue);
    nav.pop();
    await tester.pumpAndSettle();
    expect(find.text('Coach for a'), findsOneWidget);
    nav.pop();
    await tester.pumpAndSettle();
    expect(find.text('Coach for a'), findsNothing);
    expect(WalkthroughCoach.showing, isNull);
    expect(find.text('Page a'), findsOneWidget);
  });

  testWidgets('a walkthrough with nothing to show ends at once',
      (tester) async {
    await pump(tester, steps: const [_Page('x', 'extra', onlyIf: 'never')]);
    expect(find.byType(WalkthroughScreen), findsNothing);
    expect(finished, 1);
  });

  test('the app list: unique ids, sections in order, ends on finish', () {
    final steps = walkthroughSteps();
    final ids = steps.map((s) => s.id).toList();
    expect(ids.toSet().length, ids.length);
    expect(ids.first, 'welcome');
    expect(ids.last, 'finish');
    const order = [
      'start',
      'playlist',
      'groups',
      'guide',
      'look',
      'profile',
      'home',
      'sports',
      'hub',
      'music',
      'devices',
      'finish'
    ];
    final sections = steps.map((s) => order.indexOf(s.section)).toList();
    expect(sections.every((i) => i >= 0), isTrue);
    for (var i = 1; i < sections.length; i++) {
      expect(sections[i] >= sections[i - 1], isTrue, reason: ids[i]);
    }
  });

  group('saved on the device only', () {
    late StorageService storage;
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      storage = StorageService();
      await storage.init();
    });

    test('the store keeps and clears the progress', () async {
      final s = StorageWalkthroughStore(storage);
      expect(WalkthroughScreen.hasProgress(storage), isFalse);
      await s.save({
        'step': 'playlist',
        'history': ['welcome'],
        'answers': {'setupProfile': true}
      });
      expect(WalkthroughScreen.hasProgress(storage), isTrue);
      expect(s.load()?['step'], 'playlist');
      expect((s.load()?['answers'] as Map)['setupProfile'], true);
      await s.clear();
      expect(WalkthroughScreen.hasProgress(storage), isFalse);
    });

    test('never in a transfer, a backup or sync', () async {
      await StorageWalkthroughStore(storage).save({'step': 'groups'});
      expect(
          storage.exportForTransfer().containsKey(AppConstants.keyWalkthrough),
          isFalse);
      expect(storage.exportForBackup().containsKey(AppConstants.keyWalkthrough),
          isFalse);
      expect(storage.exportForSync().containsKey(AppConstants.keyWalkthrough),
          isFalse);
    });
  });

  test('launch: asked on a fresh install only, resumed when left part-way', () {
    WalkthroughLaunch choice(
            {bool progress = false,
            bool playlists = false,
            bool music = false,
            bool sync = false}) =>
        WalkthroughScreen.launchChoice(
            hasProgress: progress,
            hasPlaylists: playlists,
            musicOnly: music,
            syncLinkPending: sync);
    expect(choice(), WalkthroughLaunch.ask);
    // Playlists there (finished, left, or never asked): nothing.
    expect(choice(playlists: true), WalkthroughLaunch.none);
    // V-Musik only, or a scanned sync link bringing the playlists.
    expect(choice(music: true), WalkthroughLaunch.none);
    expect(choice(sync: true), WalkthroughLaunch.none);
    // A restart in the middle: back on its page, no question.
    expect(choice(progress: true), WalkthroughLaunch.resume);
    expect(choice(progress: true, playlists: true), WalkthroughLaunch.resume);
  });

  group('Apple TV (App Review: Menu at the top level)', () {
    tearDown(() => debugWalkthroughAppleTv = null);

    testWidgets('Menu on the first page leaves at once, no dialog',
        (tester) async {
      debugWalkthroughAppleTv = true;
      await pump(tester);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Leave the walkthrough?'), findsNothing);
      expect(find.byType(WalkthroughScreen), findsNothing);
      expect(store.progress, isNull);
      expect((left, finished), (1, 0));
    });

    testWidgets('Menu on a later page = the page before', (tester) async {
      debugWalkthroughAppleTv = true;
      await pump(tester);
      await tapAction(tester, 'Next');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Page a'), findsOneWidget);
    });

    testWidgets(
        'elsewhere the first page still asks; Leave = onLeft, '
        'Done = onFinished', (tester) async {
      debugWalkthroughAppleTv = false;
      await pump(tester);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Leave the walkthrough?'), findsOneWidget);
      await tester.tap(find.text('Leave'));
      await tester.pumpAndSettle();
      expect((left, finished), (1, 0));

      await pump(tester);
      await tapAction(tester, 'Finish');
      expect((left, finished), (0, 1));
    });

    testWidgets('progress line and buttons clear of the TV edge at 960x540',
        (tester) async {
      debugWalkthroughAppleTv = true;
      await pump(tester);
      tester.view.physicalSize = const Size(960, 540);
      await tester.pumpAndSettle();
      final line = tester.getRect(find.textContaining('Welcome · 1 /'));
      expect(line.top, greaterThanOrEqualTo(30));
      final lastButton =
          tester.getRect(find.byKey(const ValueKey('walkthrough-action-5')));
      expect(lastButton.bottom, lessThanOrEqualTo(540 - 30));
      expect(tester.takeException(), isNull);
    });

    testWidgets('the coach pill too', (tester) async {
      debugWalkthroughAppleTv = true;
      await pump(tester);
      await tapAction(tester, 'Open');
      expect(
          tester.getRect(find.byKey(const ValueKey('walkthrough-coach'))).top,
          greaterThanOrEqualTo(30));
    });
  });

  testWidgets(
      'the coach line stays up while VesperTV keyboard is open, '
      'and hides under a dialog', (tester) async {
    await pump(tester);
    await tapAction(tester, 'Open');
    final screen = tester.element(find.text('The real screen'));
    Offstage offstage() => tester.widget<Offstage>(find
        .ancestor(
            of: find.byKey(const ValueKey('walkthrough-coach'),
                skipOffstage: false),
            matching: find.byType(Offstage, skipOffstage: false))
        .first);
    VesperKeyboard.open(screen, onDone: () {}, onBack: () {});
    await tester.pumpAndSettle();
    expect(VesperKeyboard.guards(null), isTrue);
    expect(offstage().offstage, isFalse, reason: 'keyboard: still shown');
    VesperKeyboard.closeNow();
    await tester.pumpAndSettle();
    expect(offstage().offstage, isFalse);

    unawaited(showDialog<void>(
        context: screen, builder: (_) => const AlertDialog(title: Text('A'))));
    await tester.pumpAndSettle();
    expect(offstage().offstage, isTrue, reason: 'a dialog: hidden');
    Navigator.of(screen).pop();
    await tester.pumpAndSettle();
    expect(offstage().offstage, isFalse);
  });

  group('Local Network hint', () {
    tearDown(() {
      debugWalkthroughAppleTv = null;
      debugWalkthroughIos = null;
    });

    test('only on Apple TV and iPhone / iPad', () {
      debugWalkthroughAppleTv = false;
      debugWalkthroughIos = false;
      expect(walkthroughLanHint(), isEmpty);
      expect(withWalkthroughLanHint('Line.'), 'Line.');
      debugWalkthroughAppleTv = true;
      expect(walkthroughLanHint(), contains('devices on your network'));
      expect(withWalkthroughLanHint('Line.'),
          'Line. If asked, allow VesperTV to find devices on your network.');
      debugWalkthroughAppleTv = false;
      debugWalkthroughIos = true;
      expect(walkthroughLanHint(), isNotEmpty);
    });
  });
}
