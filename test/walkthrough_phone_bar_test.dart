// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/screens/walkthrough/walkthrough_card.dart';
import 'package:nox_iptv/screens/walkthrough/walkthrough_coach.dart';
import 'package:nox_iptv/screens/walkthrough/walkthrough_screen.dart';
import 'package:nox_iptv/screens/walkthrough/walkthrough_step.dart';
import 'package:nox_iptv/screens/walkthrough/walkthrough_store.dart';
import 'package:nox_iptv/utils/touch_device.dart';

/// The setup walkthrough on a phone (owner, 2026-12-30, iPhone: "The phone
/// walkthrough there is no next or previous", "And the description is cut
/// too"): the coach line is a bar under the opened screen, with Back and
/// Next, and covers nothing of it; every page after the first has a Back.

// The longest real one (German). The test font is twice as wide as a real
// one: more lines than on any phone.
const _long = 'Tippe auf eine Liga, um sie ein- oder auszublenden. Halte sie '
    'gedrückt, um sie zur Lieblingsliga zu machen. Weitere Ligen fügst du aus '
    'der Auswahl hinzu.';

class _Page extends WalkthroughStep {
  const _Page(this.id, {this.goesOn = false, this.nextButton = true});
  @override
  final String id;
  @override
  String get section => id;

  /// Like Group Management's page: the next page when its screen closes.
  final bool goesOn;
  final bool nextButton;

  @override
  Widget build(BuildContext context, WalkthroughHost host) => WalkthroughCard(
        title: 'Page $id',
        body: '',
        actions: [
          WalkthroughAction('On', host.next, primary: true),
          WalkthroughAction('Open', () async {
            await host.openScreen<void>(
                MaterialPageRoute<void>(builder: (_) => const _RealScreen()),
                coach: _long,
                nextButton: nextButton);
            if (goesOn) host.next();
          }),
        ],
      );
}

/// A real page: its title and back arrow at the top, a button at the very
/// bottom, and it refuses a plain Back (Group Management's "Leave?").
class _RealScreen extends StatelessWidget {
  const _RealScreen();
  @override
  Widget build(BuildContext context) => PopScope(
        canPop: false,
        child: Scaffold(
          appBar: AppBar(
              title: const Text('Real title'),
              leading: IconButton(
                  icon: const Icon(Icons.arrow_back),
                  onPressed: () => Navigator.of(context).pop())),
          body: const Column(children: [
            TextField(key: ValueKey('field')),
            Spacer(),
            SizedBox(height: 40, child: Text('Last row')),
          ]),
        ),
      );
}

const _steps = [
  _Page('a'),
  _Page('b', goesOn: true),
  _Page('c', nextButton: false),
  _Page('d'),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(() => debugTouchDevice = null);

  Future<void> pump(WidgetTester tester,
      {bool touch = true, Size size = const Size(390, 844)}) async {
    debugTouchDevice = touch;
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.view.padding = const FakeViewPadding(top: 47, bottom: 34);
    tester.view.viewPadding = const FakeViewPadding(top: 47, bottom: 34);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData.dark(useMaterial3: true),
      navigatorObservers: [WalkthroughCoach.observer],
      builder: (context, child) => Stack(children: [
        touch ? WalkthroughTouchFrame(child: child!) : child!,
      ]),
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => Navigator.of(context).push(
                  WalkthroughScreen.route(
                      store: MemoryWalkthroughStore(null), steps: _steps)),
              child: const Text('App'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('App'));
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder f) async {
    await tester.tap(f);
    await tester.pumpAndSettle();
  }

  final bar = find.byKey(const ValueKey('walkthrough-coach-bar'));
  final back = find.byKey(const ValueKey('walkthrough-coach-back'));
  final next = find.byKey(const ValueKey('walkthrough-coach-next'));

  for (final size in const [Size(390, 844), Size(360, 640), Size(844, 390)]) {
    testWidgets('$size: the bar covers nothing and shows its whole line',
        (tester) async {
      await pump(tester, size: size);
      expect(bar, findsNothing);
      await tap(tester, find.text('Open'));
      expect(bar, findsOneWidget);
      expect(find.byKey(const ValueKey('walkthrough-coach')), findsNothing,
          reason: 'no pill over the title');
      final top = tester.getRect(bar).top;
      expect(tester.getRect(find.text('Last row')).bottom,
          lessThanOrEqualTo(top));
      expect(tester.getRect(bar).bottom, size.height);
      expect(find.text('Real title').hitTestable(), findsOneWidget);
      expect(find.byIcon(Icons.arrow_back).hitTestable(), findsOneWidget);
      // Not cut: laid out as high as the text needs, all of it in the bar.
      final line = tester.renderObject<RenderBox>(find.text(_long));
      final paragraph = tester.widget<Text>(find.text(_long));
      expect(paragraph.maxLines, isNull);
      expect(tester.getRect(find.text(_long)).bottom,
          lessThanOrEqualTo(tester.getRect(back).bottom + 60));
      expect(line.size.height,
          lessThanOrEqualTo(size.height * 0.28 + 0.01));
      expect(tester.getRect(next).bottom, lessThanOrEqualTo(size.height - 34));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('Next closes the screen and goes on, Back returns to the page',
      (tester) async {
    await pump(tester);
    await tap(tester, find.text('Open'));
    await tap(tester, back);
    expect(find.text('Page a'), findsOneWidget);
    expect(bar, findsNothing);
    await tap(tester, find.text('Open'));
    await tap(tester, next);
    expect(find.text('Page b'), findsOneWidget);
    expect(bar, findsNothing);
    expect(WalkthroughCoach.showing, isNull);
  });

  testWidgets('a page that goes on by itself: Next moves one page, not two; '
      'Back stays', (tester) async {
    await pump(tester);
    await tap(tester, find.text('On'));
    expect(find.text('Page b'), findsOneWidget);
    await tap(tester, find.text('Open'));
    await tap(tester, back);
    expect(find.text('Page b'), findsOneWidget);
    await tap(tester, find.text('Open'));
    await tap(tester, next);
    expect(find.text('Page c'), findsOneWidget);
    // And its own button still works after Back held it once.
    await tap(tester, find.byKey(const ValueKey('walkthrough-back')));
    expect(find.text('Page b'), findsOneWidget);
    await tap(tester, find.text('Open'));
    await tap(tester, back);
    await tap(tester, find.text('On'));
    expect(find.text('Page c'), findsOneWidget);
    // The screen's own arrow: as before, the page goes on.
    await tap(tester, find.byKey(const ValueKey('walkthrough-back')));
    await tap(tester, find.text('Open'));
    await tap(tester, find.byIcon(Icons.arrow_back));
    expect(find.text('Page c'), findsOneWidget);
  });

  testWidgets('a form has Back only', (tester) async {
    await pump(tester);
    await tap(tester, find.text('On'));
    await tap(tester, find.text('On'));
    await tap(tester, find.text('Open'));
    expect(back, findsOneWidget);
    expect(next, findsNothing);
    await tap(tester, back);
    expect(find.text('Page c'), findsOneWidget);
  });

  testWidgets('every page but the first has a Back at the top',
      (tester) async {
    await pump(tester);
    final cardBack = find.byKey(const ValueKey('walkthrough-back'));
    expect(cardBack, findsNothing);
    await tap(tester, find.text('On'));
    expect(cardBack, findsOneWidget);
    await tap(tester, cardBack);
    expect(find.text('Page a'), findsOneWidget);
    expect(cardBack, findsNothing);
  });

  testWidgets('dialog: the bar keeps its place and takes no tap; a page over '
      'the screen or the keyboard: away', (tester) async {
    await pump(tester);
    await tap(tester, find.text('Open'));
    final place = tester.getRect(bar);
    final screen = tester.element(find.text('Real title'));
    unawaited(showDialog<void>(
        context: screen, builder: (_) => const AlertDialog(title: Text('A'))));
    await tester.pumpAndSettle();
    expect(tester.getRect(bar), place);
    expect(next.hitTestable(), findsNothing);
    Navigator.of(screen).pop();
    await tester.pumpAndSettle();
    expect(next.hitTestable(), findsOneWidget);

    unawaited(Navigator.of(screen).push(MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('On top')))));
    await tester.pumpAndSettle();
    expect(bar, findsNothing);
    Navigator.of(screen).pop();
    await tester.pumpAndSettle();
    expect(bar, findsOneWidget);

    // What was typed is still there when the keyboard comes and goes.
    await tester.enterText(find.byKey(const ValueKey('field')), 'typed');
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pumpAndSettle();
    expect(bar, findsNothing);
    tester.view.viewInsets = FakeViewPadding.zero;
    await tester.pumpAndSettle();
    expect(bar, findsOneWidget);
    expect(find.text('typed'), findsOneWidget);
  });

  testWidgets('a TV box keeps the line at the top, without buttons',
      (tester) async {
    await pump(tester, touch: false, size: const Size(960, 540));
    await tap(tester, find.text('On'));
    expect(find.byKey(const ValueKey('walkthrough-back')), findsNothing);
    await tap(tester, find.text('Open'));
    expect(bar, findsNothing);
    expect(find.byKey(const ValueKey('walkthrough-coach')), findsOneWidget);
  });
}
