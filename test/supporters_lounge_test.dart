import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nox_iptv/screens/settings/settings_menu_screen.dart';
import 'package:nox_iptv/screens/settings/supporters_lounge_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/device_memory_service.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/supporters_lounge.dart';
import 'package:nox_iptv/utils/app_store.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:nox_iptv/widgets/setting_row.dart';
import 'package:nox_iptv/widgets/release_notes_view.dart';
import 'package:nox_iptv/widgets/supporter_tag.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The relay's lounge (tools/pair_relay/lounge.py), as far as the app sees it.
class _Server {
  String kind = 'founder';
  String name = 'Etherune';
  bool wall = false;
  String? refuse;
  int refuseStatus = 403;
  bool down = false;

  /// More supporters on the wall than a TV page holds.
  int crowd = 0;
  final messages = <Map<String, Object?>>[];
  final requests = <http.Request>[];

  void say(String from, String text) => messages.add({
        'n': messages.length + 1,
        'from': from,
        'text': text,
        'at': 1798600000 + messages.length * 60,
      });

  Future<http.Response> call(http.Request r) async {
    requests.add(r);
    if (down) throw http.ClientException('no route');
    if (r.url.path == '/api/lounge/wall' && r.method == 'GET') {
      return _json({
        'moderators': [
          {'name': 'Mia', 'since': '2026-12'}
        ],
        'founders': [
          {'name': 'Etherune', 'since': '2026-12'}
        ],
        'supporters': [
          {'name': 'Zoë', 'since': '2026-12'},
          for (var i = 1; i <= crowd; i++)
            {'name': 'Fan $i', 'since': '2026-12'},
        ],
      });
    }
    if (refuse != null) {
      return http.Response('', refuseStatus,
          headers: {'x-lounge-error': refuse!});
    }
    if (r.headers['X-Lounge-Code'] != '7K2QM4XD') {
      return http.Response('', 403, headers: {'x-lounge-error': 'code'});
    }
    if (r.url.path == '/api/lounge/say') {
      final body = jsonDecode(utf8.decode(r.bodyBytes)) as Map;
      say('me', body['text'] as String);
      return _json({'n': messages.length, 'at': 1}, 201);
    }
    if (r.url.path == '/api/lounge/wall') {
      wall = (jsonDecode(r.body) as Map)['show'] == true;
      return http.Response('', 204);
    }
    final after = int.parse(r.url.queryParameters['after'] ?? '0');
    return _json({
      'kind': kind,
      'name': name,
      'since': '2026-12',
      'wall': wall,
      'last': messages.length,
      'messages': [
        for (final m in messages)
          if ((m['n']! as int) > after) m
      ],
    });
  }

  static http.Response _json(Object body, [int status = 200]) =>
      http.Response.bytes(utf8.encode(jsonEncode(body)), status,
          headers: {'content-type': 'application/json'});
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final lounge = SupportersLounge.instance;
  late _Server server;
  late SharedPreferences prefs;
  late StorageService storage;

  setUp(() async {
    PackageInfo.setMockInitialValues(
        appName: 'VesperTV',
        packageName: 'x',
        version: '1.0.80',
        buildNumber: '1600',
        buildSignature: '');
    SharedPreferences.setMockInitialValues({});
    storage = StorageService();
    await storage.init();
    prefs = await SharedPreferences.getInstance();
    server = _Server();
    SupportersLounge.debugClient = MockClient(server.call);
    debugAppStoreBuild = false;
    lounge.debugReset();
    lounge.load(prefs);
  });

  tearDown(() {
    SupportersLounge.debugClient = null;
    debugAppStoreBuild = null;
    lounge.debugReset();
  });

  /// As after a restart: only what is saved is left.
  void restart() {
    lounge.debugReset();
    lounge.load(prefs);
  }

  group('the code', () {
    test('any way of typing it counts', () {
      for (final typed in [
        'VESPER-7K2Q-M4XD',
        'vesper 7k2q m4xd',
        ' 7k2qm4xd ',
        'vesper7k2qm4xd'
      ]) {
        expect(SupportersLounge.plain(typed), '7K2QM4XD', reason: typed);
      }
      expect(SupportersLounge.shown('7K2QM4XD'), 'VESPER-7K2Q-M4XD');
    });

    test('a right code unlocks, and a restart without internet keeps it',
        () async {
      expect(await lounge.unlock('vesper-7k2q-m4xd'), isNull);
      expect(lounge.kind, SupporterKind.founder);
      server.down = true;
      restart();
      expect(lounge.unlocked, isTrue);
      expect(lounge.name, 'Etherune');
      expect(lounge.since, DateTime(2026, 12));
      expect(await lounge.look(), LoungeProblem.offline);
      expect(lounge.unlocked, isTrue);
    });

    test('a wrong or half code stays locked; half never asks the server',
        () async {
      expect(await lounge.unlock('7K2Q'), LoungeProblem.code);
      expect(server.requests, isEmpty);
      expect(await lounge.unlock('VESPER-AAAA-AAAA'), LoungeProblem.code);
      expect(lounge.unlocked, isFalse);
      expect(prefs.getString(AppConstants.keySupporter), isNull);
    });

    test('only "turned off" locks it again', () async {
      await lounge.unlock('7K2QM4XD');
      for (final (error, status) in [
        ('code', 403),
        ('broken', 503),
        ('devices', 409),
        ('too-many', 429)
      ]) {
        server
          ..refuse = error
          ..refuseStatus = status;
        await lounge.look();
        expect(lounge.unlocked, isTrue, reason: error);
      }
      server
        ..refuse = 'off'
        ..refuseStatus = 410;
      expect(await lounge.look(), LoungeProblem.off);
      expect(lounge.unlocked, isFalse);
      expect(lounge.problem, LoungeProblem.off, reason: 'the page says why');
      restart();
      expect(lounge.unlocked, isFalse);
    });

    test('an answer that is no lounge answer locks nothing', () async {
      await lounge.unlock('7K2QM4XD');
      SupportersLounge.debugClient =
          MockClient((_) async => http.Response('<html>gone</html>', 410));
      expect(await lounge.look(), LoungeProblem.offline);
      expect(lounge.unlocked, isTrue);
    });

    test('a supporter made a founder later is one here too', () async {
      server.kind = 'supporter';
      await lounge.unlock('7K2QM4XD');
      expect(lounge.kind, SupporterKind.supporter);
      server.kind = 'founder';
      await lounge.look();
      restart();
      expect(lounge.kind, SupporterKind.founder);
    });

    test('never on an App Store build, even with a synced code', () async {
      await lounge.unlock('7K2QM4XD');
      debugAppStoreBuild = true;
      expect(SupportersLounge.available, isFalse);
      expect(lounge.unlocked, isFalse);
      expect(lounge.kind, isNull);
      final asked = server.requests.length;
      await lounge.look();
      expect(server.requests.length, asked);
    });
  });

  test('the code goes to the other devices; the device\'s own id never does',
      () async {
    await lounge.unlock('7K2QM4XD');
    final id = prefs.getString(AppConstants.keyLoungeDevice)!;
    final sent = jsonEncode(storage.exportForTransfer());
    expect(sent, contains(AppConstants.keySupporter));
    expect(sent, isNot(contains(id)));
    expect(sent, isNot(contains(AppConstants.keyLoungeDevice)));
  });

  group('the chat', () {
    test('says it, with the version and the device', () async {
      await lounge.unlock('7K2QM4XD');
      expect(await lounge.say('  Bigger clock, s\'il vous plaît  '), isNull);
      final sent = jsonDecode(utf8.decode(server.requests
          .firstWhere((r) => r.url.path == '/api/lounge/say')
          .bodyBytes)) as Map;
      expect(sent['text'], "Bigger clock, s'il vous plaît");
      expect(sent['app'], startsWith('VesperTV 1.0.80+1600'));
      expect(lounge.messages.single.mine, isTrue);
      expect(lounge.unread, 0);
    });

    test('an answer counts as new until the page shows it', () async {
      await lounge.unlock('7K2QM4XD');
      server.say('nox', 'Done, in the next build');
      await lounge.look();
      expect(lounge.unread, 1);
      restart();
      await lounge.look();
      expect(lounge.unread, 1, reason: 'still new after a restart');
      lounge.reading = true;
      expect(lounge.unread, 0);
      lounge.reading = false;
      restart();
      await lounge.look();
      expect(lounge.unread, 0);
    });

    test('old answers aren\'t new on a device that just joined', () async {
      server.say('nox', 'Hello');
      await lounge.unlock('7K2QM4XD');
      expect(lounge.messages, hasLength(1));
      expect(lounge.unread, 0);
    });

    test('nothing sent = said, and the text stays with the viewer', () async {
      await lounge.unlock('7K2QM4XD');
      server.down = true;
      expect(await lounge.say('x'), LoungeProblem.offline);
      expect(lounge.messages, isEmpty);
    });
  });

  // ------------------------------------------------------------------ pages

  Future<void> pump(WidgetTester tester, Widget page,
      {bool tv = true, Size size = const Size(960, 540)}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final app = AppPreferences(storage);
    await app.init();
    app.isTelevision = tv;
    // A TV box's own sizes too (compact rows and fields).
    DeviceTypeService.television = tv;
    addTearDown(() => DeviceTypeService.television = false);
    await tester.pumpWidget(MultiProvider(
      providers: [
        Provider.value(value: storage),
        ChangeNotifierProvider.value(value: app),
      ],
      child: MaterialApp(theme: ThemeData.dark(), home: page),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  }

  bool focused(WidgetTester tester, Finder f) {
    final at = tester.widget(f);
    return at is TextField
        ? at.focusNode!.hasFocus
        : Focus.of(tester.element(f)).hasFocus;
  }

  /// A TV's field takes no typing before OK (TvTextFieldGate).
  void type(WidgetTester tester, String field, String text) =>
      tester.widget<TextField>(find.byKey(ValueKey(field))).controller!.text =
          text;

  // Owner, 2026-12-30: "to the top on settings. As an incentive".
  testWidgets('Settings: at the very top, and the remote starts where it did',
      (tester) async {
    await pump(tester, const SettingsMenuScreen(),
        tv: true, size: const Size(960, 540));
    final entry = find.widgetWithText(SettingRow, "Supporters' lounge");
    double top(String title) =>
        tester.getTopLeft(find.widgetWithText(SettingRow, title).first).dy;
    expect(entry, findsOneWidget);
    expect(top("Supporters' lounge"), lessThan(top('Search settings')));
    expect(top('Search settings'), lessThan(top('Playlists & sources')));
    bool at(String title) => Focus.of(tester.element(find
            .descendant(
                of: find.widgetWithText(SettingRow, title).first,
                matching: find.text(title))
            .first))
        .hasPrimaryFocus;
    Future<void> press(LogicalKeyboardKey k) async {
      await tester.sendKeyEvent(k);
      await tester.pumpAndSettle();
    }

    await tester.pumpAndSettle();
    expect(at('Playlists & sources'), isTrue);
    await press(LogicalKeyboardKey.arrowUp);
    expect(at('Search settings'), isTrue);
    await press(LogicalKeyboardKey.arrowUp);
    expect(at("Supporters' lounge"), isTrue);
    // Beside it, before anything is opened: the code and what it is.
    expect(find.text('Enter your supporter code'), findsOneWidget);
    expect(find.text('Support VesperTV'), findsOneWidget);
    // And the wall itself, the names on it.
    expect(find.text('Founders wall'), findsOneWidget);
    for (final name in ['Mia', 'Etherune', 'Zoë']) {
      expect(tester.getRect(find.text(name)).bottom, lessThan(540),
          reason: name);
    }
    expect(find.text('A thank-you when VesperTV starts'), findsOneWidget);
    await press(LogicalKeyboardKey.arrowRight);
    expect(at('Enter your supporter code'), isTrue);
    await press(LogicalKeyboardKey.enter);
    expect(find.byKey(const ValueKey('lounge-code')), findsOneWidget);
    expect(tester.takeException(), isNull);
    await close(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('Settings: unlocked, with an answer that waits', (tester) async {
    await lounge.unlock('7K2QM4XD');
    server.say('nox', 'Good one.');
    await tester.runAsync(lounge.look);
    await pump(tester, const SettingsMenuScreen(),
        tv: true, size: const Size(960, 540));
    await tester.pumpAndSettle();
    expect(find.text('1 new'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(find.text('Open the lounge'), findsOneWidget);
    expect(find.text('Enter your supporter code'), findsNothing);
    expect(find.text('A thank-you when VesperTV starts'), findsNothing);
    // Owner's TV, 2026-12-30: Support VesperTV under it, then the names.
    double y(String t) => tester.getTopLeft(find.text(t)).dy;
    expect(y('Open the lounge'), lessThan(y('Support VesperTV')));
    expect(y('Support VesperTV'), lessThan(y('Founders wall')));
    expect(y('Founders wall'), lessThan(y('Mia')));
    // It all fits: nothing for the remote to stop on under the rows.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    final support = FocusManager.instance.primaryFocus;
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus, support);
    expect(tester.takeException(), isNull);
    await close(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('Settings on a phone: the first row, and never on Apple',
      (tester) async {
    await pump(tester, const SettingsMenuScreen(),
        tv: false, size: const Size(390, 844));
    await tester.pumpAndSettle();
    final entry = find.widgetWithText(SettingRow, "Supporters' lounge");
    expect(
        tester.getTopLeft(entry).dy,
        lessThan(tester
            .getTopLeft(find.widgetWithText(SettingRow, 'Search settings'))
            .dy));
    await tester.tap(entry);
    await tester.pumpAndSettle();
    expect(find.text('Enter your supporter code'), findsOneWidget);
    expect(find.text('A thank-you when VesperTV starts'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await close(tester);

    debugAppStoreBuild = true;
    addTearDown(() => debugAppStoreBuild = null);
    await pump(tester, const SettingsMenuScreen(),
        tv: false, size: const Size(390, 844));
    await tester.pumpAndSettle();
    expect(entry, findsNothing);
    await close(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  for (final (what, size, tv) in [
    ('TV', const Size(960, 540), true),
    ('phone', const Size(390, 844), false),
    ('phone on its side', const Size(844, 390), false),
  ]) {
    testWidgets('$what: locked says what it is and that nothing is missing',
        (tester) async {
      await pump(tester, const SupportersLoungeScreen(), tv: tv, size: size);
      expect(
          find.text(
              "You're not missing any features: every one of them is free for everyone."),
          findsOneWidget);
      expect(find.text('For founders and supporters'), findsOneWidget);
      expect(find.byKey(const ValueKey('lounge-code')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await close(tester);
    });

    testWidgets('$what: open, with a long talk', (tester) async {
      await lounge.unlock('7K2QM4XD');
      for (var i = 0; i < 14; i++) {
        server.say(i.isEven ? 'me' : 'nox', 'Message $i ${'word ' * i * 3}');
      }
      await pump(tester, const SupportersLoungeScreen(), tv: tv, size: size);
      // Their own name and kind, and the wall, without opening anything.
      expect(find.text('Etherune'), findsNWidgets(2));
      expect(find.text('Founder'), findsNWidgets(2));
      expect(find.text('Founders wall'), findsOneWidget);
      expect(find.text('Mia'), findsOneWidget);
      expect(find.textContaining('Message 13'), findsOneWidget,
          reason: 'opens on the newest');
      // Owner, 2026-12-30: "the Chat box on the half right. The wall on the
      // left so it's in plain sight".
      final wall = tester.getRect(find.text('Mia'));
      final field = tester.getRect(find.byKey(const ValueKey('lounge-text')));
      if (size.width >= 640) {
        expect(wall.right, lessThan(size.width / 2));
        expect(field.left, greaterThan(size.width / 2));
      } else {
        expect(wall.bottom, lessThan(field.top));
      }
      expect(find.text('From phone'), tv ? findsOneWidget : findsNothing);
      expect(tester.takeException(), isNull);
      expect(lounge.unread, 0);
      await close(tester);
    });
  }

  testWidgets('a code typed in opens the chat, the remote on its field',
      (tester) async {
    await pump(tester, const SupportersLoungeScreen());
    expect(focused(tester, find.byKey(const ValueKey('lounge-code'))), isTrue);
    type(tester, 'lounge-code', 'vesper-aaaa-aaaa');
    // The tests' font is much wider than a TV's.
    await tester.ensureVisible(find.text('Unlock'));
    await tester.pump();
    await tester.tap(find.text('Unlock'));
    await tester.pump();
    await tester.pump();
    expect(find.text("That code isn't right. Check it and try again."),
        findsOneWidget);
    type(tester, 'lounge-code', 'vesper-7k2q-m4xd');
    await tester.ensureVisible(find.text('Unlock'));
    await tester.pump();
    await tester.tap(find.text('Unlock'));
    await tester.pump();
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const ValueKey('lounge-code')), findsNothing);
    expect(focused(tester, find.byKey(const ValueKey('lounge-text'))), isTrue);
    await close(tester);
  });

  testWidgets('the remote: Up scrolls the talk, Down is Send, Left Options',
      (tester) async {
    await lounge.unlock('7K2QM4XD');
    for (var i = 0; i < 20; i++) {
      server.say('nox', 'Message $i');
    }
    await pump(tester, const SupportersLoungeScreen());
    final field = find.byKey(const ValueKey('lounge-text'));
    expect(focused(tester, field), isTrue);
    expect(find.text('Message 0'), findsNothing);
    for (var i = 0; i < 12; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      if (find.text('Message 0').evaluate().isNotEmpty) break;
      expect(focused(tester, field), isTrue,
          reason: 'the talk scrolls, the remote stays');
    }
    expect(find.text('Message 0'), findsOneWidget);
    for (var i = 0; i < 40 && focused(tester, field); i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
    }
    expect(find.text('Message 0'), findsNothing, reason: 'back at the newest');
    expect(focused(tester, find.text('Send')), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(focused(tester, find.text('From phone')), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(focused(tester, find.text('Options')), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(focused(tester, find.text('Send')), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(focused(tester, field), isTrue);
    // From the field straight to the left half.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    await tester.pump();
    // (The wall itself when it is long enough to scroll, as with this font.)
    expect(
        tester
            .getRect(find.byWidgetPredicate(
                (w) => w is Focus && w.focusNode == primaryFocus))
            .right,
        lessThan(480));
    await close(tester);
  });

  testWidgets('sending empties the field; a failure keeps the words',
      (tester) async {
    await lounge.unlock('7K2QM4XD');
    await pump(tester, const SupportersLoungeScreen());
    final field = find.byKey(const ValueKey('lounge-text'));
    type(tester, 'lounge-text', 'A sleep button');
    server.down = true;
    await tester.tap(find.text('Send'));
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const ValueKey('lounge-problem')), findsOneWidget);
    expect(tester.widget<TextField>(field).controller!.text, 'A sleep button');
    server.down = false;
    await tester.tap(find.text('Send'));
    await tester.pump();
    await tester.pump();
    await tester.pump();
    expect(tester.widget<TextField>(field).controller!.text, '');
    expect(find.text('A sleep button'), findsOneWidget);
    expect(find.byKey(const ValueKey('lounge-problem')), findsNothing);
    await close(tester);
  });

  testWidgets('turned off while it is open: locked, and it says why',
      (tester) async {
    await lounge.unlock('7K2QM4XD');
    await pump(tester, const SupportersLoungeScreen());
    server
      ..refuse = 'off'
      ..refuseStatus = 410;
    await tester.pump(const Duration(seconds: 15));
    await tester.pump();
    expect(find.byKey(const ValueKey('lounge-code')), findsOneWidget);
    expect(find.textContaining('turned off'), findsOneWidget);
    await close(tester);
  });

  testWidgets('Options: the wall and the tag', (tester) async {
    await lounge.unlock('7K2QM4XD');
    await pump(tester, const SupportersLoungeScreen());
    await tester.tap(find.text('Options'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('Show my name on the founders wall'));
    await tester.pump();
    await tester.tap(find.text('Show my tag beside the VesperTV name'));
    await tester.pump();
    expect(server.wall, isTrue);
    expect(lounge.onWall, isTrue);
    expect(lounge.showTag, isFalse);
    restart();
    expect(lounge.showTag, isFalse, reason: 'remembered');
    await close(tester);
  });

  testWidgets('a wall longer than the page: the remote scrolls it',
      (tester) async {
    server.crowd = 90;
    await pump(tester, const SettingsMenuScreen(),
        tv: true, size: const Size(960, 540));
    await tester.pumpAndSettle();
    Future<void> press(LogicalKeyboardKey k) async {
      await tester.sendKeyEvent(k);
      await tester.pumpAndSettle();
    }

    await press(LogicalKeyboardKey.arrowUp);
    await press(LogicalKeyboardKey.arrowUp);
    await press(LogicalKeyboardKey.arrowRight);
    await press(LogicalKeyboardKey.arrowDown);
    await press(LogicalKeyboardKey.arrowDown);
    // Many names: smaller than the few of the other tests.
    expect(tester.widget<Text>(find.text('Mia')).style!.fontSize, 14);
    final last = find.text('Fan 90');
    final box = find.byType(ScrollingNotes);
    bool seen() => tester.getRect(box).contains(tester.getCenter(last));
    expect(seen(), isFalse);
    for (var i = 0; i < 40 && !seen(); i++) {
      await press(LogicalKeyboardKey.arrowDown);
    }
    expect(seen(), isTrue);
    expect(tester.getRect(box).bottom, lessThanOrEqualTo(540));
    // And back up to the rows.
    for (var i = 0; i < 40; i++) {
      await press(LogicalKeyboardKey.arrowUp);
    }
    expect(
        find.text('Enter your supporter code').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
    await close(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('the wall: moderators first, and not asked for at each visit',
      (tester) async {
    const page = Scaffold(
        body: SingleChildScrollView(
            child: LoungeFront(locked: false, touch: true)));
    int asked() =>
        server.requests.where((r) => r.url.path.endsWith('/wall')).length;
    await pump(tester, page);
    await tester.pump();
    double y(String t) => tester.getTopLeft(find.text(t)).dy;
    expect(y('Mia'), lessThan(y('Etherune')));
    expect(y('Etherune'), lessThan(y('Zoë')));
    expect(asked(), 1);
    await close(tester);
    await pump(tester, page);
    expect(find.text('Mia'), findsOneWidget, reason: 'there at once');
    expect(asked(), 1);
    await close(tester);
  });

  // -------------------------------------------------------- tag and splash

  testWidgets('the tag: nothing without a code, then the kind, then hidden',
      (tester) async {
    await pump(tester, const Scaffold(body: Center(child: SupporterTag())));
    expect(find.byType(SupporterBadge), findsNothing);
    await tester.runAsync(() => lounge.unlock('7K2QM4XD'));
    await tester.pump();
    expect(find.text('Founder'), findsOneWidget);
    await lounge.setShowTag(false);
    await tester.pump();
    expect(find.byType(SupporterBadge), findsNothing);
  });

  // Owner's TV, 2026-12-30: "I don't see the Moderator tag anywhere". The
  // pill with its clock is about 770 wide on a 960 one.
  testWidgets('beside the top pill: always there, right after it',
      (tester) async {
    server.kind = 'moderator';
    await tester.runAsync(() => lounge.unlock('7K2QM4XD'));
    for (final (width, word, moves) in [
      (500.0, true, false),
      (780.0, true, true),
      (900.0, false, true),
      (960.0, false, true),
    ]) {
      await pump(
          tester,
          Scaffold(
              body: Align(
                  alignment: Alignment.topCenter,
                  child: PillWithSupporterTag(
                      pill: SizedBox(
                          key: const ValueKey('pill'),
                          width: width,
                          height: 60)))));
      final pill = tester.getRect(find.byKey(const ValueKey('pill')));
      final tag = tester.getRect(find.byWidgetPredicate(
          (w) => w is SupporterBadge && w.iconOnly == !word));
      expect(tag.left, pill.right + 10, reason: '$width');
      expect(tag.right, lessThanOrEqualTo(960));
      expect(tag.center.dy, pill.center.dy);
      expect(pill.left, greaterThanOrEqualTo(0));
      expect(pill.height, 60);
      expect(pill.center.dx < 479.9, moves, reason: '$width');
      if (width < 960) expect(pill.width, width);
      expect(tester.takeException(), isNull);
    }
    // Turned off: the pill has the middle and the whole width again.
    await lounge.setShowTag(false);
    await tester.pump();
    expect(tester.getRect(find.byKey(const ValueKey('pill'))),
        const Rect.fromLTWH(0, 0, 960, 60));
  });

  testWidgets('the splash thanks them by name, nobody else', (tester) async {
    await pump(tester, const Scaffold(body: SplashThanks()));
    expect(find.byType(Text), findsNothing);
    await tester.runAsync(() => lounge.unlock('7K2QM4XD'));
    await tester.pump();
    expect(
        find.text(
            'Thank you, Etherune. VesperTV is here because of founders like you.'),
        findsOneWidget);
    server.kind = 'supporter';
    await tester.runAsync(lounge.look);
    await tester.pump();
    expect(find.text('Thank you for supporting VesperTV, Etherune.'),
        findsOneWidget);
    server.kind = 'moderator';
    await tester.runAsync(lounge.look);
    await tester.pump();
    expect(find.text('Moderator'), findsOneWidget);
    expect(
        find.text('Thank you, Etherune, for everything you do for VesperTV.'),
        findsOneWidget);
  });
}
