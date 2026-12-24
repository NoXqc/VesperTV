// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

// Settings > Appearance > Look > Page opening: Standard / Slide / Instant
// (interface speed audit, SHELL-2).

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/profile_copy.dart';
import 'package:nox_iptv/screens/player_screen.dart';
import 'package:nox_iptv/screens/settings/settings_menu_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/profile_keys.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:nox_iptv/utils/page_opening.dart';
import 'package:nox_iptv/utils/tv_theme.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _palette = AppConstants.cyberpunkPalettes.first;
final _nav = GlobalKey<NavigatorState>();

ThemeData _theme(PageOpening opening) =>
    tvThemeFor(_palette, false, opening: opening);

/// Two buttons; the remote starts on the first.
class _Page extends StatefulWidget {
  const _Page(this.name);
  final String name;

  @override
  State<_Page> createState() => _PageState();
}

class _PageState extends State<_Page> {
  int taps = 0;

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Column(children: [
          Text('page ${widget.name}'),
          TextButton(
              autofocus: true,
              onPressed: () {},
              child: Text('${widget.name}.first')),
          TextButton(
              onPressed: () => setState(() => taps++),
              child: Text('${widget.name}.second')),
          Text('${widget.name} taps $taps'),
        ]),
      );
}

Future<void> _pumpApp(WidgetTester tester, PageOpening opening) async {
  await tester.pumpWidget(MaterialApp(
      navigatorKey: _nav, theme: _theme(opening), home: const _Page('home')));
  await tester.pumpAndSettle();
}

void _open(String name) => _nav.currentState!
    .push(MaterialPageRoute<void>(builder: (_) => _Page(name)));

/// The text of what the remote is on.
String? _focused() {
  final context = FocusManager.instance.primaryFocus?.context;
  if (context == null) return null;
  String? found;
  void visit(Element e) {
    if (found != null) return;
    if (e.widget case Text(:final data)) {
      found = data;
      return;
    }
    e.visitChildElements(visit);
  }

  context.visitChildElements(visit);
  return found;
}

/// Painted now (an opaque page takes the ones below it off stage).
bool _onStage(String name) => find.text('page $name').evaluate().isNotEmpty;

/// How see-through [name]'s page is: every opacity above it, multiplied.
double _opacity(WidgetTester tester, String name) => tester
    .widgetList<FadeTransition>(find.ancestor(
        of: find.text('page $name'), matching: find.byType(FadeTransition)))
    .fold(1, (v, f) => v * f.opacity.value);

const _ms = Duration(milliseconds: 1);

Future<void> _backSwipe(WidgetTester tester, String method,
    [Map<String, dynamic>? args]) async {
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      'flutter/backgesture',
      const StandardMethodCodec().encodeMethodCall(MethodCall(method, args)),
      (_) {});
}

Map<String, dynamic> _swipe(double progress) => {
      'touchOffset': [5.0 + 300 * progress, 300.0],
      'progress': progress,
      'swipeEdge': 0,
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('the theme', () {
    test('Standard is the theme as it was: Flutter\'s own transitions', () {
      expect(PageOpening.standard.transitions, isNull);
      expect(_theme(PageOpening.standard).pageTransitionsTheme,
          const PageTransitionsTheme());
      expect(
          _theme(PageOpening.standard)
              .pageTransitionsTheme
              .builders[TargetPlatform.android],
          isA<PredictiveBackPageTransitionsBuilder>());
      expect(
          identical(tvThemeFor(_palette, false), _theme(PageOpening.standard)),
          isTrue);
    });

    test('only Android\'s transition changes', () {
      final usual = const PageTransitionsTheme().builders;
      for (final opening in [PageOpening.slide, PageOpening.instant]) {
        final builders = opening.transitions!.builders;
        expect(builders.keys.toSet(), usual.keys.toSet());
        for (final platform in usual.keys) {
          platform == TargetPlatform.android
              ? expect(builders[platform], isNot(usual[platform]))
              : expect(builders[platform], usual[platform],
                  reason: '$platform');
        }
      }
    });

    test('a theme comes back the same between builds, one per choice', () {
      for (final opening in PageOpening.values) {
        expect(identical(_theme(opening), _theme(opening)), isTrue);
        expect(identical(opening.transitions, opening.transitions), isTrue);
      }
      expect({for (final o in PageOpening.values) _theme(o)}, hasLength(3));
    });
  });

  // Every page route reads the app's theme, which main.dart builds (it can't
  // be pumped here): read from the source.
  test('main.dart gives the choice to every theme it builds', () {
    final source = File('lib/main.dart').readAsStringSync();
    final uses = RegExp(r'_appTheme\(([^;{]*?)\)[,;]?').allMatches(source);
    final calls = [
      for (final m in uses)
        if (!m.group(1)!.contains('CyberpunkPalette ')) m.group(1)!
    ];
    expect(calls, hasLength(3));
    expect(calls, everyElement(endsWith('.pageOpening')));
    expect(source, contains('final key = (palette, tv, opening);'));
    expect(source, contains('pageTransitionsTheme: opening.transitions,'));
  });

  group('saved', () {
    late StorageService storage;
    late AppPreferences prefs;
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      storage = StorageService();
      await storage.init();
      prefs = AppPreferences(storage);
      await prefs.init();
    });

    test('Standard until chosen; an unknown value is Standard', () async {
      expect(prefs.pageOpening, PageOpening.standard);
      expect(storage.getPageOpening(), isNull);
      await storage.setPageOpening('from a later version');
      await prefs.init();
      expect(prefs.pageOpening, PageOpening.standard);
    });

    test('each profile has its own', () async {
      prefs.setPageOpening(PageOpening.instant);
      await storage.setActiveViewerId('kid');
      prefs.reloadPaletteForViewer();
      expect(prefs.pageOpening, PageOpening.standard);
      prefs.setPageOpening(PageOpening.slide);
      await storage.setActiveViewerId(AppConstants.mainViewerId);
      prefs.reloadPaletteForViewer();
      expect(prefs.pageOpening, PageOpening.instant);
    });

    test('it syncs and is copied like the look settings around it', () {
      expect(isProfileKeyBase(AppConstants.keyPageOpening), isTrue);
      expect(
          copyMainKey(AppConstants.keyPageOpening, {ProfileCopy.home}), isTrue);
    });
  });

  group('a page', () {
    testWidgets('Standard slides and fades for 450 ms', (tester) async {
      await _pumpApp(tester, PageOpening.standard);
      _open('b');
      await tester.pump();
      await tester.pump(_ms * 60);
      // It starts a quarter of the screen (200 px here) to the right.
      expect(tester.getTopLeft(find.text('page b')).dx, greaterThan(100));
      await tester.pump(_ms * 380);
      expect(_onStage('home'), isTrue);
      await tester.pump(_ms * 20);
      await tester.pump();
      expect(_onStage('home'), isFalse);
      expect(_onStage('b'), isTrue);
    });

    testWidgets('Slide: in over the old page, which stays still, and back out',
        (tester) async {
      await _pumpApp(tester, PageOpening.slide);
      final width =
          tester.view.physicalSize.width / tester.view.devicePixelRatio;
      final home = tester.getTopLeft(find.text('page home'));
      // How far to the right page b is; the old one never moves or fades.
      double at() {
        expect(tester.getTopLeft(find.text('page home')), home);
        expect(_opacity(tester, 'home'), 1);
        expect(_opacity(tester, 'b'), 1);
        expect(tester.getTopLeft(find.text('page b')).dy, home.dy);
        return tester.getTopLeft(find.text('page b')).dx - home.dx;
      }

      _open('b');
      await tester.pump();
      expect(_onStage('b'), isFalse);
      // A page that took 300 ms to build still slides, from the edge.
      await tester.pump(_ms * 300);
      expect(at(), closeTo(width, 0.5));
      final steps = <double>[];
      for (var i = 0; i < 7; i++) {
        await tester.pump(_ms * 40);
        steps.add(at());
      }
      expect(steps.first, inExclusiveRange(width * 0.5, width * 0.75));
      for (var i = 1; i < steps.length; i++) {
        expect(steps[i], lessThan(steps[i - 1]));
      }
      expect(steps.last, closeTo(0, 0.5));
      await tester.pump(_ms * 30);
      await tester.pump();
      expect(_onStage('home'), isFalse);
      expect(tester.hasRunningAnimations, isFalse);

      // Back: the page underneath took 150 ms to come up again.
      _nav.currentState!.pop();
      await tester.pump();
      expect(at(), closeTo(0, 0.5));
      await tester.pump(_ms * 150);
      expect(at(), closeTo(0, 0.5));
      await tester.pump(_ms * 40);
      expect(at(), inExclusiveRange(width * 0.25, width * 0.5));
      await tester.pump(_ms * 240);
      expect(at(), closeTo(width, 0.5));
      await tester.pump(_ms * 30);
      await tester.pump();
      expect(find.text('page b', skipOffstage: false), findsNothing);
      expect(_onStage('home'), isTrue);
      expect(tester.hasRunningAnimations, isFalse);
    });

    testWidgets('Slide: Back in the middle turns it round where it is',
        (tester) async {
      await _pumpApp(tester, PageOpening.slide);
      double at() => tester.getTopLeft(find.text('page b')).dx;
      _open('b');
      await tester.pump();
      await tester.pump(_ms * 16);
      await tester.pump(_ms * 100);
      final there = at();
      expect(there, inExclusiveRange(100, 400));
      _nav.currentState!.pop();
      await tester.pump();
      expect(at(), there);
      await tester.pump(_ms * 16);
      expect(at(), there);
      await tester.pump(_ms * 30);
      expect(at(), greaterThan(there));
      await tester.pumpAndSettle();
      expect(find.text('page b', skipOffstage: false), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Slide: a page that takes longer than all of it is just there',
        (tester) async {
      await _pumpApp(tester, PageOpening.slide);
      _open('b');
      await tester.pump();
      await tester.pump(_ms * 900);
      await tester.pump();
      expect(tester.getTopLeft(find.text('page b')).dx, lessThan(400));
      expect(_onStage('home'), isFalse);
    });

    testWidgets('Instant: there in its first frame, gone at once on Back',
        (tester) async {
      await _pumpApp(tester, PageOpening.instant);
      _open('b');
      await tester.pump();
      expect(_onStage('home'), isFalse);
      expect(_onStage('b'), isTrue);
      expect(tester.hasRunningAnimations, isFalse);

      _nav.currentState!.pop();
      await tester.pump();
      expect(find.text('page b', skipOffstage: false), findsNothing);
      expect(_onStage('home'), isTrue);
      expect(tester.hasRunningAnimations, isFalse);
    });

    // Where the remote is in the first frame and once all is still, on the
    // way in, on the way back, and when Back comes in the middle of it.
    Future<List<String?>> focusSteps(
        WidgetTester tester, PageOpening opening) async {
      final steps = <String?>[];
      Future<void> look() async {
        await tester.pump();
        steps.add(_focused());
        await tester.pump(_ms * 600);
        await tester.pump();
        steps.add(_focused());
      }

      await _pumpApp(tester, opening);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      steps.add(_focused());
      _open('b');
      await look();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      _open('c');
      await look();
      await _nav.currentState!.maybePop();
      await look();
      await _nav.currentState!.maybePop();
      await look();
      // Back 50 ms into the opening.
      _open('d');
      await tester.pump();
      await tester.pump(_ms * 50);
      await _nav.currentState!.maybePop();
      await look();
      expect(find.text('page d', skipOffstage: false), findsNothing);
      // Two quick Backs over two pages.
      _open('e');
      _open('f');
      await tester.pump();
      await tester.pump(_ms * 30);
      await _nav.currentState!.maybePop();
      await tester.pump(_ms * 10);
      await _nav.currentState!.maybePop();
      await look();
      // Opened again while the last one is still on its way out.
      _open('g');
      await tester.pump(_ms * 700);
      await _nav.currentState!.maybePop();
      await tester.pump(_ms * 10);
      _open('h');
      await look();
      await _nav.currentState!.maybePop();
      await look();
      expect(_onStage('home'), isTrue);
      expect(tester.takeException(), isNull);
      return steps;
    }

    testWidgets('the remote lands on the same things with every choice',
        (tester) async {
      final standard = await focusSteps(tester, PageOpening.standard);
      expect(standard.first, 'home.second');
      expect(standard.last, 'home.second');
      expect(standard, isNot(contains(null)));
      expect(standard, containsAllInOrder(['b.first', 'c.first', 'b.second']));
      for (final opening in [PageOpening.slide, PageOpening.instant]) {
        await tester.pumpWidget(const SizedBox());
        expect(await focusSteps(tester, opening), standard, reason: opening.id);
      }
    });

    testWidgets('changed while pages are open: they keep their place',
        (tester) async {
      await _pumpApp(tester, PageOpening.standard);
      _open('b');
      await tester.pumpAndSettle();
      await tester.tap(find.text('b.second'));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      for (final opening in [
        PageOpening.instant,
        PageOpening.slide,
        PageOpening.standard,
        PageOpening.instant,
      ]) {
        await tester.pumpWidget(MaterialApp(
            navigatorKey: _nav,
            theme: _theme(opening),
            home: const _Page('home')));
        await tester.pumpAndSettle();
        expect(_focused(), 'b.second', reason: opening.id);
        expect(find.text('b taps 1'), findsOneWidget);
      }
      _nav.currentState!.pop();
      await tester.pumpAndSettle();
      expect(find.text('page b', skipOffstage: false), findsNothing);
      expect(_focused(), 'home.first');
    });
  });

  group('Android\'s back swipe', () {
    testWidgets('Standard: the page follows the finger, then goes or stays',
        (tester) async {
      await _pumpApp(tester, PageOpening.standard);
      _open('b');
      await tester.pumpAndSettle();
      final route = ModalRoute.of(tester.element(find.text('page b')))!;
      for (final commit in [false, true]) {
        await _backSwipe(tester, 'startBackGesture', _swipe(0));
        await tester.pump();
        expect(route.popGestureInProgress, isTrue);
        await _backSwipe(tester, 'updateBackGestureProgress', _swipe(0.35));
        await tester.pump();
        expect(_onStage('home'), isTrue);
        await _backSwipe(
            tester, commit ? 'commitBackGesture' : 'cancelBackGesture');
        await tester.pumpAndSettle();
        expect(_onStage('b'), !commit);
        expect(_onStage('home'), commit);
      }
    });

    for (final opening in [PageOpening.slide, PageOpening.instant]) {
      testWidgets('${opening.id}: a plain Back when the finger lets go',
          (tester) async {
        await _pumpApp(tester, opening);
        _open('b');
        await tester.pumpAndSettle();
        await _backSwipe(tester, 'startBackGesture', _swipe(0));
        await _backSwipe(tester, 'updateBackGestureProgress', _swipe(0.35));
        await tester.pump();
        expect(_onStage('home'), isFalse);
        await _backSwipe(tester, 'cancelBackGesture');
        await tester.pumpAndSettle();
        expect(_onStage('b'), isTrue);
        await _backSwipe(tester, 'startBackGesture', _swipe(0));
        await _backSwipe(tester, 'commitBackGesture');
        await tester.pumpAndSettle();
        expect(find.text('page b', skipOffstage: false), findsNothing);
        expect(_onStage('home'), isTrue);
        expect(tester.takeException(), isNull);
      });
    }
  });

  testWidgets('the player\'s own routes keep their times', (tester) async {
    for (final opening in PageOpening.values) {
      await tester.pumpWidget(const SizedBox());
      await _pumpApp(tester, opening);
      final instant = PlayerPageRoute<void>(
          instant: true, builder: (_) => const _Page('player'));
      _nav.currentState!.push(instant);
      await tester.pumpAndSettle();
      expect(instant.transitionDuration, Duration.zero);
      _nav.currentState!.pop();
      await tester.pumpAndSettle();
      final glide = PlayerGlideRoute<void>(
          from: const Rect.fromLTWH(10, 10, 320, 180),
          builder: (_) => const _Page('player'));
      expect(glide.transitionDuration, const Duration(milliseconds: 700));
      expect(glide.reverseTransitionDuration, PlayerGlideRoute.glide);
      // Only a material route reads the theme's transitions.
      expect(glide, isNot(isA<MaterialRouteTransitionMixin<void>>()));
    }
  });

  group('Settings', () {
    late AppPreferences prefs;

    Future<void> pump(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1920, 6000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      final storage = StorageService();
      await storage.init();
      prefs = AppPreferences(storage);
      await prefs.init();
      await tester.pumpWidget(MultiProvider(
        providers: [
          Provider.value(value: storage),
          ChangeNotifierProvider.value(value: prefs),
        ],
        child: Consumer<AppPreferences>(
            builder: (_, prefs, __) => MaterialApp(
                navigatorKey: _nav,
                theme: _theme(prefs.pageOpening),
                home: const SettingsCategoryScreen(categoryId: 'appearance'))),
      ));
      await tester.pumpAndSettle();
    }

    testWidgets('picked with the remote: the row keeps it, pages follow',
        (tester) async {
      await pump(tester);
      final row = find.widgetWithText(SettingsItemTile, 'Page opening');
      expect(row, findsOneWidget);
      Focus.of(tester.element(find.text('Page opening'))).requestFocus();
      await tester.pumpAndSettle();
      expect(_focused(), 'Page opening');
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(find.text('Slide'), findsOneWidget);
      while (_focused() != 'Instant') {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(prefs.pageOpening, PageOpening.instant);
      expect(_focused(), 'Page opening');
      _open('b');
      await tester.pump();
      expect(_focused(), 'b.first');
      expect(row, findsNothing);
      await _nav.currentState!.maybePop();
      await tester.pump();
      await tester.pump();
      expect(_focused(), 'Page opening');
    });

    testWidgets('not on a computer, an iPhone or an Apple TV', (tester) async {
      await pump(tester);
      expect(find.text('Page opening'), findsNothing);
      expect(find.text('Main tabs'), findsOneWidget);
    },
        variant: const TargetPlatformVariant({
          TargetPlatform.windows,
          TargetPlatform.linux,
          TargetPlatform.macOS,
          TargetPlatform.iOS,
        }));
  });
}
