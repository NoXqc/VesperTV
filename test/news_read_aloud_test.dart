// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/screens/news/news_reader_screen.dart';
import 'package:nox_iptv/screens/news/news_settings_category.dart';
import 'package:nox_iptv/screens/settings/settings_catalog.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/news/news_reader.dart';
import 'package:nox_iptv/services/news/news_service.dart';
import 'package:nox_iptv/services/news/news_speech.dart';
import 'package:nox_iptv/services/news/news_story.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/vesper_ai/voice_input.dart';
import 'package:nox_iptv/utils/route_observer.dart';
import 'package:nox_iptv/widgets/news_read_button.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// News "Read it" (Kal-el23, Discord): a story read aloud.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('split', () {
    test('cut after sentence ends, never empty, all under the max', () {
      const sentence = 'The council voted on the new bridge today. ';
      final article = List.filled(220, sentence).join(); // ~9500 chars
      expect(article.length, greaterThan(9000));
      final parts = NewsSpeech.split(article);
      expect(parts.length, greaterThanOrEqualTo(3));
      for (final p in parts) {
        expect(p.length, lessThanOrEqualTo(NewsSpeech.maxPart));
        expect(p.trim(), isNotEmpty);
        expect(p.endsWith('.'), isTrue, reason: 'cut at a sentence end');
      }
      // Nothing lost but the spaces between parts.
      expect(parts.join(' ').replaceAll(' ', '').length,
          article.trim().replaceAll(' ', '').length);
    });

    test('short text = one part; blank = none', () {
      expect(NewsSpeech.split('Hello. World!'), ['Hello. World!']);
      expect(NewsSpeech.split('   \n  '), isEmpty);
    });

    test('no sentence end: at a word, else hard', () {
      final words = List.filled(50, 'word').join(' ');
      final parts = NewsSpeech.split(words, max: 40);
      expect(parts.every((p) => p.length <= 40 && !p.contains('  ')), isTrue);
      expect(parts.every((p) => !p.startsWith('ord')), isTrue);
      final hard = NewsSpeech.split('x' * 100, max: 40);
      expect(hard.map((p) => p.length), [40, 40, 20]);
    });

    test('a quote after the full stop stays with its sentence', () {
      final parts =
          NewsSpeech.split('${'a' * 30} said "No." Then ${'b' * 30}.', max: 50);
      expect(parts.first, endsWith('"No."'));
    });
  });

  test("the outlet's language, else the country's, else the app's", () {
    expect(NewsSpeech.languageFor('de', 'en'), 'de');
    expect(NewsSpeech.languageFor('', 'fr'), 'fr');
    expect(NewsSpeech.languageFor(null, null), VoiceInput.language);
    // The app's own locale when it's that language (en -> en-US).
    expect(NewsSpeech.languageFor('en', null), VoiceInput.language);
  });

  group('the button', () {
    final calls = <MethodCall>[];
    setUp(() {
      calls.clear();
      VoiceInput.debugNative = true;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('vespertv/voice'),
              (call) async {
        calls.add(call);
        return null;
      });
    });
    tearDown(() async {
      await NewsSpeech.instance.stop('test');
      NewsSpeech.instance.debugReset();
      VoiceInput.debugNative = null;
    });

    Future<void> pump(WidgetTester tester) => tester.pumpWidget(MaterialApp(
          navigatorObservers: [appRouteObserver],
          home: Scaffold(
            body: NewsReadButton(
                storyKey: 's1', text: () => 'Hello there.', lang: 'en'),
          ),
        ));

    testWidgets('Read it -> Stop reading -> back when the device is done',
        (tester) async {
      await pump(tester);
      expect(find.text('Read it'), findsOneWidget);
      await tester.tap(find.text('Read it'));
      await tester.pump();
      expect(find.text('Stop reading'), findsOneWidget);
      final call = calls.firstWhere((c) => c.method == 'speakNews');
      final id = (call.arguments as Map)['id'] as int;
      expect((call.arguments as Map)['parts'], ['Hello there.']);
      // An old reading's end changes nothing.
      NewsSpeech.instance.debugSpeech('finished news ${id - 1}');
      await tester.pump();
      expect(find.text('Stop reading'), findsOneWidget);
      NewsSpeech.instance.debugSpeech('finished news $id');
      await tester.pump();
      expect(find.text('Read it'), findsOneWidget);
    });

    testWidgets('Stop reading stops the device', (tester) async {
      await pump(tester);
      await tester.tap(find.text('Read it'));
      await tester.pump();
      await tester.tap(find.text('Stop reading'));
      await tester.pump();
      expect(calls.last.method, 'stopSpeaking');
      expect(find.text('Read it'), findsOneWidget);
    });

    testWidgets('a page opening over it (a player) stops the reading',
        (tester) async {
      await pump(tester);
      await tester.tap(find.text('Read it'));
      await tester.pump();
      final nav = tester.state<NavigatorState>(find.byType(Navigator));
      nav.push(MaterialPageRoute<void>(builder: (_) => const SizedBox()));
      await tester.pumpAndSettle();
      expect(NewsSpeech.instance.reading.value, isNull);
      expect(calls.last.method, 'stopSpeaking');
    });

    testWidgets('leaving the page stops it', (tester) async {
      await pump(tester);
      await tester.tap(find.text('Read it'));
      await tester.pump();
      await tester.pumpWidget(const SizedBox());
      expect(NewsSpeech.instance.reading.value, isNull);
    });
  });

  group('reading speed', () {
    final calls = <MethodCall>[];
    late StorageService storage;

    setUp(() async {
      calls.clear();
      SharedPreferences.setMockInitialValues({});
      storage = StorageService();
      await storage.init();
      VoiceInput.debugNative = true;
      NewsSpeech.debugSupportsSpeed = true;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('vespertv/voice'),
              (call) async {
        calls.add(call);
        return null;
      });
    });

    tearDown(() async {
      await NewsSpeech.instance.stop('test');
      NewsSpeech.instance.debugReset();
      VoiceInput.debugNative = null;
    });

    test('rate reaches speakNews and persists on this device', () async {
      await NewsSpeech.instance.setRate(2.0, storage: storage);
      expect(storage.getNewsReadSpeed(), 2.0);

      // Fresh attachment loads the saved device speed.
      NewsSpeech.instance.debugReset();
      NewsSpeech.debugSupportsSpeed = true;
      NewsSpeech.instance.attachStorage(storage);
      expect(NewsSpeech.instance.rate.value, 2.0);

      await NewsSpeech.instance.start('s1', 'Hello there.', lang: 'en');
      final call = calls.firstWhere((c) => c.method == 'speakNews');
      expect((call.arguments as Map)['rate'], 2.0);
    });

    test('changing speed mid-story carries on from the part being read',
        () async {
      final p0 =
          'Headline about the new bridge. ${'First part sentence. ' * 12}';
      final p1 = 'Second section starts here. ${'Middle sentence. ' * 14}';
      final p2 = 'Third section continues. ${'Later sentence. ' * 14}';
      final p3 = 'Final section wraps up. ${'Closing sentence. ' * 14}';
      final text = '$p0\n$p1\n$p2\n$p3';

      await NewsSpeech.instance.start('s-long', text, lang: 'en');
      final firstCall = calls.firstWhere((c) => c.method == 'speakNews');
      final firstArgs = firstCall.arguments as Map;
      final firstId = firstArgs['id'] as int;
      final firstParts = (firstArgs['parts'] as List).cast<String>();
      expect(firstParts.length, greaterThanOrEqualTo(4));
      expect(firstArgs['rate'], 1.0);

      // Native reports progress to part index 2.
      NewsSpeech.instance.debugSpeech('part news $firstId 2');

      // Change speed to 3x -> resumes from part 2, not part 0 (title).
      await NewsSpeech.instance.setRate(3.0, storage: storage);
      final speakCalls = calls.where((c) => c.method == 'speakNews').toList();
      expect(speakCalls, hasLength(2));
      final secondArgs = speakCalls[1].arguments as Map;
      final secondId = secondArgs['id'] as int;
      expect(secondId, greaterThan(firstId));
      expect(secondArgs['rate'], 3.0);
      expect(secondArgs['parts'], firstParts.sublist(2));

      // Old utterance's flush/cancel event must not stop the new reading.
      NewsSpeech.instance.debugSpeech('cancelled news $firstId');
      expect(NewsSpeech.instance.reading.value, 's-long');

      // Advance one more part inside the resumed slice (index 2 + 1 = 3),
      // then switch to 4x -> resumes from part 3.
      NewsSpeech.instance.debugSpeech('part news $secondId 1');
      await NewsSpeech.instance.setRate(4.0, storage: storage);
      final thirdArgs =
          calls.where((c) => c.method == 'speakNews').last.arguments as Map;
      expect(thirdArgs['rate'], 4.0);
      expect(thirdArgs['parts'], firstParts.sublist(3));
    });

    testWidgets(
        'speed button sits beside Stop reading and opens picker without stopping',
        (tester) async {
      await tester.pumpWidget(Provider<StorageService>.value(
        value: storage,
        child: MaterialApp(
          navigatorObservers: [appRouteObserver],
          home: Scaffold(
            body: NewsReadButton(
                storyKey: 's1', text: () => 'Hello there.', lang: 'en'),
          ),
        ),
      ));

      expect(find.byKey(const ValueKey('news-read-speed')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('news-read-aloud')));
      await tester.pump();

      expect(find.text('Stop reading'), findsOneWidget);
      expect(find.byKey(const ValueKey('news-read-speed')), findsOneWidget);
      expect(find.text('1x'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('news-read-speed')));
      await tester.pumpAndSettle();

      // Opening the dialog must not stop reading.
      expect(NewsSpeech.instance.reading.value, 's1');
      expect(find.text('Reading speed'), findsOneWidget);
      expect(find.byKey(const ValueKey('news-speed-2.0')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('news-speed-2.0')));
      await tester.pumpAndSettle();

      expect(NewsSpeech.instance.reading.value, 's1');
      expect(storage.getNewsReadSpeed(), 2.0);
      expect(find.text('2x'), findsOneWidget);
      final lastSpeak =
          calls.where((c) => c.method == 'speakNews').last.arguments as Map;
      expect(lastSpeak['rate'], 2.0);

      await tester.tap(find.byKey(const ValueKey('news-read-aloud')));
      await tester.pump();
      expect(find.byKey(const ValueKey('news-read-speed')), findsNothing);
    });

    testWidgets('the story ends under the open picker: Read it has the remote',
        (tester) async {
      await tester.pumpWidget(Provider<StorageService>.value(
          value: storage,
          child: MaterialApp(
              navigatorObservers: [appRouteObserver],
              home: Scaffold(
                  body: NewsReadButton(
                      storyKey: 's1',
                      text: () => 'Hello there.',
                      lang: 'en')))));
      InkWell ink(String key) => tester.widget<InkWell>(find.descendant(
          of: find.byKey(ValueKey(key)), matching: find.byType(InkWell)));
      ink('news-read-aloud').focusNode!.requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      ink('news-read-speed').focusNode!.requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('news-speed-3.0')), findsOneWidget);

      final speech = NewsSpeech.instance;
      speech.debugSpeech('finished news ${speech.debugId}');
      await tester.pumpAndSettle();
      final spoken = calls.where((c) => c.method == 'speakNews').length;
      await tester.tap(find.byKey(const ValueKey('news-speed-3.0')));
      await tester.pumpAndSettle();
      expect(storage.getNewsReadSpeed(), 3.0);
      expect(calls.where((c) => c.method == 'speakNews').length, spoken,
          reason: 'the story is over: nothing is read again');
      expect(find.byKey(const ValueKey('news-read-speed')), findsNothing);
      expect(ink('news-read-aloud').focusNode!.hasFocus, isTrue);
    });

    testWidgets('fits a narrow phone with a large font', (tester) async {
      await storage.setNewsReadSpeed(0.75);
      await tester.pumpWidget(Provider<StorageService>.value(
          value: storage,
          child: MaterialApp(
              navigatorObservers: [appRouteObserver],
              home: MediaQuery(
                  data: const MediaQueryData(
                      size: Size(320, 640), textScaler: TextScaler.linear(1.3)),
                  child: Scaffold(
                      body: Center(
                          child: SizedBox(
                              width: 288,
                              child: NewsReadButton(
                                  storyKey: 's1',
                                  text: () => 'Hello there.',
                                  lang: 'en'))))))));
      await tester.tap(find.byKey(const ValueKey('news-read-aloud')));
      await tester.pump();
      expect(find.text('0.75x'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'NewsReaderScreen remote Left / Right: text > Stop reading > speed and back',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(960, 540));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final news = NewsService(storage);
      final prefs = AppPreferences(storage);
      await prefs.init();
      final story = NewsStory(
        outletId: 'x',
        title: 'Headline',
        link: '',
        summary: 'Summary text for reader focus test.',
      );

      await tester.pumpWidget(MultiProvider(
        providers: [
          Provider<StorageService>.value(value: storage),
          ChangeNotifierProvider<AppPreferences>.value(value: prefs),
        ],
        child: MaterialApp(
          navigatorObservers: [appRouteObserver],
          home: NewsReaderScreen(story: story, service: news),
        ),
      ));
      await tester.pumpAndSettle();

      bool hasFocus(Key key) {
        final ink = tester.widget<InkWell>(find.descendant(
          of: find.byKey(key),
          matching: find.byType(InkWell),
        ));
        return ink.focusNode?.hasFocus ?? false;
      }

      // Start on article text; Right moves to Read it.
      expect(hasFocus(const ValueKey('news-read-aloud')), isFalse);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(hasFocus(const ValueKey('news-read-aloud')), isTrue);

      // Start reading so Stop reading + speed button are both visible.
      await tester.tap(find.byKey(const ValueKey('news-read-aloud')));
      await tester.pump();
      expect(find.byKey(const ValueKey('news-read-speed')), findsOneWidget);

      // Right moves from Stop reading to speed.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(hasFocus(const ValueKey('news-read-speed')), isTrue);

      // Left moves back from speed to Stop reading.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      expect(hasFocus(const ValueKey('news-read-aloud')), isTrue);

      // Left again returns to the article text.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      expect(hasFocus(const ValueKey('news-read-aloud')), isFalse);
      expect(hasFocus(const ValueKey('news-read-speed')), isFalse);
    });

    // GitHub #58: "the audio immediately stops when I scroll down the
    // article" (the page's list drops the rows scrolled away).
    testWidgets('scrolling down the article keeps reading; leaving stops it',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(400, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final paragraph = List.filled(
              12, 'The council voted on the new bridge late last night.')
          .join(' ');
      NewsReader.debugFetch = (url) async => (
            '<html><body><article>${'<p>$paragraph</p>' * 30}'
                '</article></body></html>',
            'text/html'
          );
      addTearDown(() => NewsReader.debugFetch = null);
      final prefs = AppPreferences(storage);
      await prefs.init();
      final story = NewsStory(
          outletId: 'x',
          title: 'Headline',
          link: 'https://example.com/a',
          summary: 'Summary.');
      await tester.pumpWidget(MultiProvider(
        providers: [
          Provider<StorageService>.value(value: storage),
          ChangeNotifierProvider<AppPreferences>.value(value: prefs),
        ],
        child: MaterialApp(
          navigatorObservers: [appRouteObserver],
          home: NewsReaderScreen(story: story, service: NewsService(storage)),
        ),
      ));
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 600)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('news-read-aloud')));
      await tester.pump();
      expect(NewsSpeech.instance.reading.value, isNotNull);
      final list = find.byKey(const ValueKey('news-reader-scroll'));
      final scroll = tester.widget<ListView>(list).controller!;
      for (var i = 0; i < 8; i++) {
        await tester.drag(list, const Offset(0, -700));
        await tester.pumpAndSettle();
      }
      expect(scroll.offset, greaterThan(3000));
      expect(NewsSpeech.instance.reading.value, isNotNull);
      expect(calls.where((c) => c.method == 'stopSpeaking'), isEmpty);
      // Back at the top: Stop reading is there and works.
      scroll.jumpTo(0);
      await tester.pumpAndSettle();
      expect(find.text('Stop reading'), findsOneWidget);
      scroll.jumpTo(scroll.position.maxScrollExtent);
      await tester.pumpAndSettle();
      // Leaving the article stops it, scrolled down or not.
      await tester.pumpWidget(const SizedBox());
      expect(NewsSpeech.instance.reading.value, isNull);
      expect(calls.last.method, 'stopSpeaking');
    });

    test('Settings > News shows Reading speed only when supportsSpeed is true',
        () async {
      final news = NewsService(storage);
      final prefs = AppPreferences(storage);
      await prefs.init();

      NewsSpeech.debugSupportsSpeed = true;
      final withSpeed = newsSettingsCategory(prefs, news, () {});
      final items = withSpeed.sections.expand((s) => s.items).toList();
      final speedItem = items.whereType<SettingsChoice>().firstWhere(
            (i) => i.id == 'news_read_speed',
          );
      expect(speedItem.options.map((o) => o.label).toList(),
          ['0.75x', '1x', '1.25x', '1.5x', '2x', '3x', '4x']);

      NewsSpeech.debugSupportsSpeed = false;
      final withoutSpeed = newsSettingsCategory(prefs, news, () {});
      final itemsOff = withoutSpeed.sections.expand((s) => s.items).toList();
      expect(itemsOff.any((i) => i.id == 'news_read_speed'), isFalse);
    });
  });

  group('background reading (Android phones)', () {
    final calls = <MethodCall>[];
    late StorageService storage;
    late AppPreferences prefs;

    setUp(() async {
      calls.clear();
      SharedPreferences.setMockInitialValues({});
      storage = StorageService();
      await storage.init();
      prefs = AppPreferences(storage);
      await prefs.init();
      VoiceInput.debugNative = true;
      NewsSpeech.debugSupportsSpeed = true;
      NewsSpeech.debugSupportsBackground = true;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('vespertv/voice'),
              (call) async {
        calls.add(call);
        return null;
      });
    });

    tearDown(() async {
      await NewsSpeech.instance.stop('test');
      NewsSpeech.instance.debugReset();
      VoiceInput.debugNative = null;
    });

    test('phone keeps reading when the app leaves the screen; TV box stops',
        () async {
      NewsSpeech.instance.attachStorage(storage);
      NewsSpeech.instance.setTelevision(false);
      await NewsSpeech.instance.start(
        's-phone',
        'Secret phone headline. Body text.',
        lang: 'en',
        title: 'Secret phone headline',
        stopLabel: 'Stop',
        channelName: 'News',
      );
      final phoneCall = calls.lastWhere((c) => c.method == 'speakNews');
      final phoneArgs = phoneCall.arguments as Map;
      expect(phoneArgs['background'], isTrue);
      expect(phoneArgs['title'], 'Secret phone headline');
      expect(phoneArgs['stopLabel'], 'Stop');
      expect(phoneArgs['channelName'], 'News');

      // Leaving the app on a phone keeps reading (no stopSpeaking).
      NewsSpeech.instance.debugAppHide();
      expect(NewsSpeech.instance.reading.value, 's-phone');
      expect(calls.where((c) => c.method == 'stopSpeaking'), isEmpty);

      // Turning the switch off on a phone stops when the app leaves.
      await NewsSpeech.instance.setBackground(false, storage: storage);
      expect(storage.getNewsReadBackground(), isFalse);
      NewsSpeech.instance.debugAppHide();
      expect(NewsSpeech.instance.reading.value, isNull);
      expect(calls.where((c) => c.method == 'stopSpeaking'), hasLength(1));

      // On a TV box, reading always stops when leaving the screen and never
      // asks native for background service.
      await NewsSpeech.instance.setBackground(true, storage: storage);
      NewsSpeech.instance.setTelevision(true);
      await NewsSpeech.instance.start(
        's-tv',
        'TV headline. Body text.',
        lang: 'en',
        title: 'TV headline',
      );
      final tvArgs =
          calls.lastWhere((c) => c.method == 'speakNews').arguments as Map;
      expect(tvArgs['background'], isFalse);

      NewsSpeech.instance.debugAppHide();
      expect(NewsSpeech.instance.reading.value, isNull);
      expect(calls.where((c) => c.method == 'stopSpeaking'), hasLength(2));
    });

    testWidgets(
        'on a phone with background on, opening another page still stops reading',
        (tester) async {
      prefs.isTelevision = false;
      await tester.pumpWidget(MultiProvider(
        providers: [
          Provider<StorageService>.value(value: storage),
          ChangeNotifierProvider<AppPreferences>.value(value: prefs),
        ],
        child: MaterialApp(
          navigatorObservers: [appRouteObserver],
          home: Scaffold(
            body: NewsReadButton(
              storyKey: 's-bg',
              title: 'Top Story',
              text: () => 'Top Story. Details here.',
              lang: 'en',
            ),
          ),
        ),
      ));

      await tester.tap(find.byKey(const ValueKey('news-read-aloud')));
      await tester.pump();
      expect(NewsSpeech.instance.reading.value, 's-bg');
      final speakArgs =
          calls.lastWhere((c) => c.method == 'speakNews').arguments as Map;
      expect(speakArgs['background'], isTrue);
      expect(speakArgs['title'], 'Top Story');

      // Leaving the app keeps reading...
      NewsSpeech.instance.debugAppHide();
      await tester.pump();
      expect(NewsSpeech.instance.reading.value, 's-bg');

      // ...but pushing another page (e.g. a player) still stops it.
      final nav = tester.state<NavigatorState>(find.byType(Navigator));
      nav.push(MaterialPageRoute<void>(builder: (_) => const SizedBox()));
      await tester.pumpAndSettle();
      expect(NewsSpeech.instance.reading.value, isNull);
      expect(calls.last.method, 'stopSpeaking');
    });

    test('Settings > News shows background switch on phones only, on by default',
        () async {
      final news = NewsService(storage);
      prefs.isTelevision = false;
      final phoneCat = newsSettingsCategory(prefs, news, () {});
      final phoneItems = phoneCat.sections.expand((s) => s.items).toList();
      final bgToggle = phoneItems.whereType<SettingsToggle>().firstWhere(
            (i) => i.id == 'news_read_background',
          );
      expect(bgToggle.value, isTrue);

      bgToggle.onChanged(false);
      await Future<void>.delayed(Duration.zero);
      expect(storage.getNewsReadBackground(), isFalse);

      prefs.isTelevision = true;
      final tvCat = newsSettingsCategory(prefs, news, () {});
      final tvItems = tvCat.sections.expand((s) => s.items).toList();
      expect(tvItems.any((i) => i.id == 'news_read_background'), isFalse);
    });

    test('never logs the story words or headline', () async {
      final logged = <String>[];
      final oldPrint = debugPrint;
      debugPrint = (String? message, {int? wrapWidth}) {
        if (message != null) logged.add(message);
      };
      addTearDown(() => debugPrint = oldPrint);

      NewsSpeech.instance.attachStorage(storage);
      NewsSpeech.instance.setTelevision(false);
      await NewsSpeech.instance.start(
        's-priv',
        'Confidential headline. Private article body.',
        lang: 'en',
        title: 'Confidential headline',
      );
      await NewsSpeech.instance.setRate(2.0, storage: storage);
      NewsSpeech.instance.debugAppHide();
      await NewsSpeech.instance.stop('done');

      final joined = logged.join('\n');
      expect(joined, isNot(contains('Confidential')));
      expect(joined, isNot(contains('Private article')));
    });
  });
}
