// When the photos start by themselves: every rule (FamilyShowRules), then the
// starter with the app's own services around it.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/screens/family_photos/family_awake.dart';
import 'package:nox_iptv/screens/family_photos/family_show_starter.dart';
import 'package:nox_iptv/screens/family_photos/family_ui.dart'
    show familyAddRoute;
import 'package:nox_iptv/services/box_in_use.dart';
import 'package:nox_iptv/services/screen_saver_state.dart';
import 'package:nox_iptv/services/sleep_timer.dart';
import 'package:nox_iptv/widgets/pin_pad.dart' show pinPadRoute;

import 'family_photos_fakes.dart';

void main() {
  group('the rules', () {
    FamilyShowRules at(Duration quiet,
            {int idle = 10,
            bool photos = true,
            bool foreground = true,
            bool playing = false,
            bool blocked = false,
            bool showing = false,
            bool asleep = false}) =>
        FamilyShowRules(
            idleMinutes: idle,
            photos: photos,
            foreground: foreground,
            playing: playing,
            blocked: blocked,
            showing: showing,
            asleep: asleep,
            quiet: quiet);
    const min = Duration(minutes: 1);

    test('after its minutes, not before; the TV is held on while it waits', () {
      expect(at(min * 9.9).start, isFalse);
      expect(at(min * 9.9).keepAwake, isTrue);
      expect(at(min * 10).start, isTrue);
      expect(at(min * 10).keepAwake, isFalse);
      expect(at(const Duration(seconds: 30)).keepAwake, isFalse);
    });

    test('two hours at most, waiting and showing together', () {
      expect(at(min * 10).limit, min * 110);
      expect(at(min * 119).start, isTrue);
      expect(at(min * 120).start, isFalse);
      expect(at(min * 120).keepAwake, isFalse);
      expect(at(min * 60, idle: 90).keepAwake, isTrue);
    });

    test('each thing that stops it stops both', () {
      for (final (name, r) in [
        ('off', at(min * 60, idle: 0)),
        ('no photos', at(min * 60, photos: false)),
        ('another app', at(min * 60, foreground: false)),
        ('playing', at(min * 60, playing: true)),
        ('a question', at(min * 60, blocked: true)),
        ('it runs', at(min * 60, showing: true)),
        ('asleep', at(min * 60, asleep: true)),
        ('the clock went back', at(-min)),
      ]) {
        expect(r.start || r.keepAwake, isFalse, reason: name);
      }
    });
  });

  group('the starter', () {
    late Directory folder;
    late List<bool> screen;
    late FamilyAwake awake;
    late DateTime clock;
    late List<Duration> shows;
    Completer<void>? showing;
    late FamilyShowStarter starter;
    final navigator = GlobalKey<NavigatorState>();
    var idle = 10, sleep = 30, on = false;

    setUp(() {
      folder = Directory.systemTemp.createTempSync('family_starter');
      screen = [];
      shows = [];
      on = false;
      idle = 10;
      sleep = 30;
      clock = DateTime(2026, 12, 23, 20);
      ScreenSaver.ended();
      BoxInUse.playerOpen = null;
      BoxInUse.playerScreens = 0;
    });
    tearDown(() {
      BoxInUse.playerOpen = null;
      SleepTimer.instance.debugReset();
      try {
        folder.deleteSync(recursive: true);
      } catch (_) {}
    });

    Future<void> begin(WidgetTester tester,
        {int photos = 2, bool Function()? blocked}) async {
      // Here, not in setUp: its futures belong to the test's own time.
      awake = FamilyAwake(
          set: (v) async {
            screen.add(v);
            on = v;
          },
          isOn: () async => on,
          playing: () => BoxInUse.playerOpen?.call() ?? false);
      await tester.pumpWidget(MaterialApp(
          navigatorKey: navigator,
          home: const Scaffold(
              body: TextField(key: ValueKey('field'), autofocus: false))));
      final album = (await tester
          .runAsync(() => makeAlbum(folder, count: photos, now: clock)))!;
      starter = FamilyShowStarter(
        navigatorKey: navigator,
        afterSleepMinutes: () => sleep,
        idleMinutes: () => idle,
        blocked: blocked,
        album: album,
        awake: awake,
        now: () => clock,
        show: (limit) {
          shows.add(limit);
          return (showing = Completer<void>()).future;
        },
      )..attach();
    }

    /// [by] later, looked at every 15 s as the timer does.
    Future<void> later(WidgetTester tester, Duration by) async {
      final end = clock.add(by);
      while (clock.isBefore(end)) {
        clock = clock.add(FamilyShowStarter.every);
        unawaited(starter.look());
        await tester.pump();
      }
    }

    void end() {
      showing?.complete();
      showing = null;
    }

    testWidgets('nothing plays: held on, then the photos', (tester) async {
      await begin(tester);
      await later(tester, const Duration(minutes: 9));
      expect(shows, isEmpty);
      expect(screen, isNotEmpty);
      expect(screen.toSet(), {true});
      await later(tester, const Duration(minutes: 1, seconds: 15));
      expect(shows, hasLength(1));
      expect(shows.single.inMinutes, inInclusiveRange(109, 110));
      // Not a second one while it runs.
      await later(tester, const Duration(minutes: 5));
      expect(shows, hasLength(1));
      end();
      await tester.pump();
      starter.dispose();
    });

    testWidgets('Add pictures from phone is open: not over its code',
        (tester) async {
      await begin(tester);
      unawaited(navigator.currentState!.push(MaterialPageRoute<void>(
          settings: const RouteSettings(name: familyAddRoute),
          builder: (_) => const Scaffold())));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await later(tester, const Duration(minutes: 30));
      expect(shows, isEmpty);
      navigator.currentState!.pop();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await later(tester, const Duration(minutes: 11));
      expect(shows, hasLength(1));
      end();
      await tester.pump();
      starter.dispose();
    });

    testWidgets(
        'something plays, or the film has just ended: the wait starts '
        'then', (tester) async {
      var plays = true;
      BoxInUse.playerOpen = () => plays;
      await begin(tester);
      await later(tester, const Duration(minutes: 40));
      expect(shows, isEmpty);
      expect(screen, isEmpty);
      plays = false;
      await later(tester, const Duration(minutes: 9));
      expect(shows, isEmpty);
      await later(tester, const Duration(minutes: 2));
      expect(shows, hasLength(1));
      end();
      starter.dispose();
    });

    testWidgets('a question, the PIN pad, Who\'s watching, a keyboard',
        (tester) async {
      var who = false;
      await begin(tester, blocked: () => who);
      await later(tester, const Duration(minutes: 8));
      expect(on, isTrue);
      showDialog<void>(
          context: navigator.currentContext!,
          builder: (_) => const AlertDialog(title: Text('Update?')));
      await tester.pump();
      await later(tester, const Duration(minutes: 5));
      expect(shows, isEmpty);
      expect(on, isFalse, reason: 'the TV may sleep behind a question');
      navigator.currentState!.pop();
      await tester.pump();
      navigator.currentState!.push(MaterialPageRoute<void>(
          settings: const RouteSettings(name: pinPadRoute),
          builder: (_) => const Scaffold()));
      await tester.pump();
      await later(tester, const Duration(minutes: 1));
      expect(shows, isEmpty);
      navigator.currentState!.pop();
      await tester.pumpAndSettle();
      who = true;
      await later(tester, const Duration(minutes: 1));
      expect(shows, isEmpty);
      who = false;
      await tester.showKeyboard(find.byKey(const ValueKey('field')));
      await later(tester, const Duration(minutes: 1));
      expect(shows, isEmpty);
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();
      await later(tester, const Duration(seconds: 15));
      expect(shows, hasLength(1));
      end();
      starter.dispose();
    });

    testWidgets('something else keeps the screen on: it is being looked at',
        (tester) async {
      on = true;
      await begin(tester);
      await later(tester, const Duration(minutes: 30));
      expect(shows, isEmpty);
      expect(screen, isEmpty);
      on = false;
      await later(tester, const Duration(minutes: 11));
      expect(shows, hasLength(1));
      end();
      starter.dispose();
    });

    testWidgets('no photos, or off: no timer, nothing held', (tester) async {
      await begin(tester, photos: 0);
      await later(tester, const Duration(minutes: 30));
      expect(shows, isEmpty);
      expect(screen, isEmpty);
      starter.dispose();
      idle = 0;
      await begin(tester);
      await later(tester, const Duration(minutes: 30));
      expect(shows, isEmpty);
      expect(screen, isEmpty);
      starter.dispose();
    });

    testWidgets('let go two hours after the last key', (tester) async {
      idle = 150; // longer than it may ever wait
      await begin(tester);
      await later(tester, const Duration(minutes: 119));
      expect(on, isTrue);
      await later(tester, const Duration(minutes: 2));
      expect(on, isFalse);
      expect(shows, isEmpty);
      starter.dispose();
    });

    testWidgets('the app put away lets go at once', (tester) async {
      await begin(tester);
      await later(tester, const Duration(minutes: 5));
      expect(on, isTrue);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump();
      expect(on, isFalse);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await later(tester, const Duration(minutes: 9));
      expect(shows, isEmpty, reason: 'back in the app counts as somebody');
      starter.dispose();
    });

    testWidgets('after the Sleep timer: its minutes, then the TV sleeps',
        (tester) async {
      await begin(tester);
      SleepTimer.instance.onStopped!();
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
      expect(shows, [const Duration(minutes: 30)]);
      end();
      await tester.pump();
      // They sleep: the photos don't come back by themselves.
      await later(tester, const Duration(minutes: 60));
      expect(shows, hasLength(1));
      expect(on, isFalse);
      starter.dispose();
    });

    testWidgets('after the Sleep timer with that off: nothing', (tester) async {
      sleep = 0;
      await begin(tester);
      unawaited(starter.sleepTimerStopped());
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
      expect(shows, isEmpty);
      await later(tester, const Duration(minutes: 60));
      expect(shows, isEmpty);
      starter.dispose();
    });
  });

  test('the one switch: never off while a player is open', () async {
    final calls = <bool>[];
    var plays = false;
    final awake = FamilyAwake(
        set: (v) async => calls.add(v),
        isOn: () async => false,
        playing: () => plays);
    awake.hold('a');
    awake.hold('b');
    awake.release('a');
    await awake.settled;
    expect(calls, [true, true]);
    plays = true;
    awake.release('b');
    await awake.settled;
    expect(calls, [true, true], reason: 'the player needs it');
    plays = false;
    awake.hold('a');
    awake.release('a');
    await awake.settled;
    expect(calls.last, isFalse);
    awake.release('a');
    await awake.settled;
    expect(calls.where((v) => !v), hasLength(1));
  });
}
