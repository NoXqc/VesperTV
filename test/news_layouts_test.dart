// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

// Owner, 2027-01-01 (photos of a reader app and of our News tab): "a new
// news layout", and ours "with all the option at the top should be
// collapsible too to clean up the top of the screen".
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/screens/news/news_full.dart';
import 'package:nox_iptv/screens/news/news_screen.dart';
import 'package:nox_iptv/screens/news/news_story_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/news/news_bank.dart';
import 'package:nox_iptv/services/news/news_groups.dart';
import 'package:nox_iptv/services/news/news_service.dart';
import 'package:nox_iptv/services/news/news_story.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _bank = '''{"version": 1, "countries": {"CA": {"name": "Canada",
 "lang": "en", "outlets": [
  {"id": "cbc", "name": "CBC News", "feeds": {"top": "https://cbc.test/top",
    "world": "https://cbc.test/world", "tech": "https://cbc.test/tech"}},
  {"id": "ctv", "name": "CTV News", "feeds": {"top": "https://ctv.test/top",
    "world": "https://ctv.test/world"}},
  {"id": "sport", "name": "Sport One", "feeds": {"top": "https://sp.test/top",
    "sports": "https://sp.test/sports"}}],
 "regions": {"QC": {"name": "Québec", "outlets": [
  {"id": "lp", "name": "La Presse", "feeds": {"top": "https://lp.test/top"}}
 ]}}}}}''';

String _rss(List<(String, String, Duration)> items) => '<rss><channel>'
    '${items.map((i) => '<item><title>${i.$1}</title><link>${i.$2}</link>'
        '<description>More inside.</description><pubDate>'
        '${_rfc(DateTime.now().toUtc().subtract(i.$3))}</pubDate></item>').join()}'
    '</channel></rss>';

String _rfc(DateTime t, [String zone = '+0000']) {
  const m = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', //
    'Oct', 'Nov', 'Dec'
  ];
  String two(int n) => n.toString().padLeft(2, '0');
  return 'Fri, ${two(t.day)} ${m[t.month - 1]} ${t.year} '
      '${two(t.hour)}:${two(t.minute)}:${two(t.second)} $zone';
}

const _quake = 'Strong earthquake shakes northern Japan overnight';

Future<String?> _feeds(String url) async => switch (url) {
      'https://cbc.test/top' => _rss([
          (
            'City council passes budget',
            'https://cbc.test/b',
            const Duration(minutes: 5)
          ),
          (_quake, 'https://cbc.test/q', const Duration(minutes: 50)),
        ]),
      'https://ctv.test/top' => _rss([
          (
            'Earthquake shakes northern Japan',
            'https://ctv.test/q',
            const Duration(minutes: 40)
          ),
        ]),
      'https://cbc.test/world' => _rss([
          ('World one', 'https://cbc.test/w1', const Duration(hours: 1)),
          ('World two', 'https://cbc.test/w2', const Duration(hours: 2)),
        ]),
      'https://cbc.test/tech' => _rss([]),
      'https://sp.test/sports' => _rss([
          ('Cup final tonight', 'https://sp.test/s', const Duration(hours: 3)),
        ]),
      _ => _rss([]),
    };

NewsStory _s(String outlet, String title, DateTime at, {String? image}) =>
    NewsStory(
        outletId: outlet,
        title: title,
        link: 'https://$outlet.test/${title.hashCode}',
        imageUrl: image,
        published: at);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late NewsService news;
  late AppPreferences prefs;
  final asked = <String>[];

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService();
    await storage.init();
    prefs = AppPreferences(storage);
    await prefs.init();
    asked.clear();
    news = NewsService(storage)
      ..debugSetBank(NewsBank.parse(_bank)!)
      ..debugFetch = (url) {
        asked.add(url);
        return _feeds(url);
      };
    await news.setPrefs(const NewsPrefs(countries: ['CA'], regions: ['CA:QC']));
    NewsStoryScreen.debugChannels = const [];
  });
  tearDown(() => NewsStoryScreen.debugChannels = null);

  String? focused() => FocusManager.instance.primaryFocus?.debugLabel;

  Future<void> show(WidgetTester tester,
      {Size size = const Size(960, 540)}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ChangeNotifierProvider.value(
        value: prefs, child: MaterialApp(home: NewsScreen(service: news))));
    await tester.pumpAndSettle();
  }

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pumpAndSettle();
  }

  group('the list: filters fold', () {
    testWidgets('one line at the top; Up opens them, Down folds them',
        (tester) async {
      await show(tester);
      expect(focused(), 'news-list');
      expect(find.text('CTV News'), findsNothing, reason: 'no outlet chips');
      expect(find.text('World'), findsNothing, reason: 'no topic chips');
      expect(
          tester.widget<Text>(find.byKey(const ValueKey('news-choice'))).data,
          'Québec, Canada  ·  Top stories');
      final folded = tester.getTopLeft(find.byType(ListView)).dy;

      await press(tester, LogicalKeyboardKey.arrowUp);
      expect(focused(), 'news-topics');
      expect(find.text('CTV News'), findsOneWidget);
      expect(tester.getTopLeft(find.byType(ListView)).dy,
          greaterThan(folded + 100));

      await press(tester, LogicalKeyboardKey.arrowRight); // World
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(focused(), 'news-list');
      expect(find.text('CTV News'), findsNothing);
      expect(
          tester.widget<Text>(find.byKey(const ValueKey('news-choice'))).data,
          'Québec, Canada  ·  World');
      expect(find.text('World one'), findsWidgets);
    });

    testWidgets('the Filters button, for a mouse or a finger', (tester) async {
      await show(tester);
      await tester.tap(find.text('Filters'));
      await tester.pumpAndSettle();
      expect(find.text('CTV News'), findsOneWidget);
      await tester.tap(find.text('La Presse'));
      await tester.pumpAndSettle();
      expect(find.text('La Presse'), findsWidgets, reason: 'still open');
      await tester.tap(find.text('Filters'));
      await tester.pumpAndSettle();
      expect(
          tester.widget<Text>(find.byKey(const ValueKey('news-choice'))).data,
          contains('La Presse'));
    });

    testWidgets('OK on a topic goes to the stories without opening one',
        (tester) async {
      await show(tester);
      await press(tester, LogicalKeyboardKey.arrowUp);
      await press(tester, LogicalKeyboardKey.select);
      expect(focused(), 'news-list');
      expect(find.byType(NewsStoryScreen), findsNothing);
      await press(tester, LogicalKeyboardKey.select);
      expect(find.byType(NewsStoryScreen), findsOneWidget);
    });

    testWidgets('the release of the OK that opened News opens no story',
        (tester) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.select);
      await show(tester);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(find.byType(NewsStoryScreen), findsNothing);
    });

    testWidgets('a narrow phone: the filters behind an icon', (tester) async {
      await news.setLayout(NewsService.fullPicture);
      await show(tester, size: const Size(400, 860));
      expect(find.byType(NewsFullPage), findsNothing, reason: 'the list');
      expect(find.text('CTV News'), findsNothing);
      await tester.tap(find.byIcon(Icons.tune));
      await tester.pumpAndSettle();
      expect(find.text('CTV News'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('Full picture', () {
    setUp(() => news.setLayout(NewsService.fullPicture));

    Finder words() => find.byKey(const ValueKey('news-words'));
    Finder inWords(String text) =>
        find.descendant(of: words(), matching: find.textContaining(text));

    testWidgets('one card per event, most sources first; the words say where',
        (tester) async {
      await show(tester);
      expect(focused(), 'news-list');
      // The newest story is the budget, but two outlets have the earthquake.
      expect(find.text('2 sources'), findsOneWidget);
      expect(inWords('Earthquake shakes northern Japan'), findsOneWidget);
      expect(inWords('Also at CBC News'), findsOneWidget);
      expect(find.text('City council passes budget'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the remote: cards, rows, the buttons above', (tester) async {
      await show(tester);
      await press(tester, LogicalKeyboardKey.arrowRight);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      expect(inWords('City council passes budget'), findsOneWidget);
      // The end of the row: nothing moves.
      await press(tester, LogicalKeyboardKey.arrowRight);
      await press(tester, LogicalKeyboardKey.arrowDown);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      expect(inWords('World one'), findsOneWidget);
      // Tech has nothing: the next row is Sports.
      await press(tester, LogicalKeyboardKey.arrowDown);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      expect(inWords('Cup final tonight'), findsOneWidget);
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(focused(), 'news-list');
      // Back up: the first row kept its place.
      await press(tester, LogicalKeyboardKey.arrowUp);
      await press(tester, LogicalKeyboardKey.arrowUp);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      expect(inWords('City council passes budget'), findsOneWidget);
      await press(tester, LogicalKeyboardKey.arrowUp);
      expect(focused(), 'news-header');
      expect(find.text('Filters'), findsOneWidget);
      // OK opens the filters in the words' place; Down through them folds.
      await press(tester, LogicalKeyboardKey.select);
      expect(words(), findsNothing);
      expect(find.text('CTV News'), findsWidgets);
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(focused(), 'news-regions');
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(focused(), 'news-outlets');
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(focused(), 'news-list');
      expect(words(), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('an outlet: only its topics have a row', (tester) async {
      await show(tester);
      await press(tester, LogicalKeyboardKey.arrowUp);
      await press(tester, LogicalKeyboardKey.select);
      await press(tester, LogicalKeyboardKey.arrowDown);
      await press(tester, LogicalKeyboardKey.arrowDown);
      await press(tester, LogicalKeyboardKey.arrowRight); // CBC News
      await press(tester, LogicalKeyboardKey.arrowDown);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      expect(find.byKey(const ValueKey('news-row-world')), findsOneWidget);
      expect(find.byKey(const ValueKey('news-row-sports')), findsNothing);
      expect(find.text('2 sources'), findsNothing, reason: 'CBC alone');
      expect(inWords('City council passes budget'), findsOneWidget);
    });

    testWidgets('only the rows near the remote are read', (tester) async {
      await show(tester);
      expect(asked, contains('https://cbc.test/world'));
      // Top, world, tech are near; tech turned out empty, so sports came up.
      asked.clear();
      await press(tester, LogicalKeyboardKey.arrowUp);
      await press(tester, LogicalKeyboardKey.arrowRight); // Refresh
      await press(tester, LogicalKeyboardKey.select);
      expect(asked, contains('https://cbc.test/top'));
      expect(tester.takeException(), isNull);
    });

    testWidgets('OK = the story, with the other outlet\'s one press away',
        (tester) async {
      await show(tester);
      await press(tester, LogicalKeyboardKey.select);
      expect(find.byType(NewsStoryScreen), findsOneWidget);
      expect(find.text('Also at'), findsOneWidget);
      await tester.ensureVisible(find.byKey(const ValueKey('news-also-0')));
      await tester.tap(find.byKey(const ValueKey('news-also-0')));
      await tester.pumpAndSettle();
      expect(find.text(_quake), findsOneWidget);
      // Back goes to News, not to the first outlet's page.
      final NavigatorState nav = tester.state(find.byType(Navigator).first);
      nav.pop();
      await tester.pumpAndSettle();
      expect(find.byType(NewsStoryScreen), findsNothing);
      expect(focused(), 'news-list');
    });

    testWidgets('hold OK hides the outlet', (tester) async {
      await show(tester);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.select);
      await tester.pump(const Duration(milliseconds: 700));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(news.prefs.hiddenOutlets, {'ctv'});
      expect(find.byType(NewsStoryScreen), findsNothing);
    });

    testWidgets('a mouse: a press shows a story, again opens it',
        (tester) async {
      await show(tester);
      final card = find.text('City council passes budget');
      await tester.tap(card);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      expect(inWords('City council passes budget'), findsOneWidget);
      expect(find.byType(NewsStoryScreen), findsNothing);
      await tester.tap(find.text('City council passes budget').last);
      await tester.pumpAndSettle();
      expect(find.byType(NewsStoryScreen), findsOneWidget);
    });

    for (final size in const [
      Size(960, 540),
      Size(1920, 1080),
      Size(2560, 1440),
      Size(1024, 768),
    ]) {
      testWidgets(
          'nothing cut or overflowing at ${size.width.toInt()}x'
          '${size.height.toInt()}, larger text too', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = 1.5;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await show(tester, size: size);
        expect(tester.takeException(), isNull);
        expect(tester.getBottomLeft(words()).dy,
            lessThan(tester.getTopLeft(find.text('Top stories')).dy));
        expect(tester.getBottomLeft(find.byKey(const ValueKey('news-rows'))).dy,
            lessThanOrEqualTo(size.height));
        await press(tester, LogicalKeyboardKey.arrowUp);
        await press(tester, LogicalKeyboardKey.select);
        expect(tester.takeException(), isNull);
      });
    }

    test('room for it: TVs, computers, tablets', () {
      expect(newsFullFits(const Size(960, 540)), isTrue);
      expect(newsFullFits(const Size(900, 420)), isFalse, reason: 'a phone');
      expect(newsFullFits(const Size(620, 890)), isFalse);
    });
  });

  group('one story, several outlets', () {
    final now = DateTime.utc(2027, 1, 1, 12);
    DateTime ago(int minutes) => now.subtract(Duration(minutes: minutes));

    test('the newest with a picture leads; most sources first', () {
      final groups = groupStories([
        _s('a', 'Budget vote tonight in Ottawa', ago(1)),
        _s('a', 'Storm knocks out power across Quebec', ago(5)),
        _s('b', 'Storm knocks out power in Quebec', ago(9), image: 'https://p'),
        _s('c', 'Quebec storm knocks out power', ago(30)),
      ], now: now);
      expect(groups, hasLength(2));
      expect(groups.first.sources, 3);
      expect(groups.first.lead.outletId, 'b');
      expect(groups.first.others.map((s) => s.outletId), ['a', 'c']);
      expect(groups.last.sources, 1);
    });

    test('one outlet twice, or a day apart, stays two cards', () {
      final groups = groupStories([
        _s('a', 'Storm knocks out power across Quebec', ago(5)),
        _s('a', 'Storm knocks out power in Quebec again', ago(9)),
        _s('b', 'Storm knocks out power in Quebec', ago(60 * 30)),
      ], now: now);
      expect(groups, hasLength(3));
    });

    test('Google News repeats the outlets: never another source', () {
      final groups = groupStories([
        _s('gnews-ca', 'Storm knocks out power in Quebec - CBC', ago(4)),
        _s('a', 'Storm knocks out power across Quebec', ago(5)),
        _s('gnews-ca', 'Only Google has this headline', ago(6)),
      ], now: now);
      expect(groups, hasLength(2));
      expect(groups.first.lead.outletId, 'a');
      expect(groups.first.sources, 1);
      expect(groups.last.lead.outletId, 'gnews-ca');
    });

    test('Breaking news stays on top', () {
      final pinned = _s('d', 'Something very big happened', ago(50));
      final groups = groupStories(
          [
            _s('a', 'Storm knocks out power across Quebec', ago(5)),
            _s('b', 'Storm knocks out power in Quebec', ago(9)),
            pinned,
          ],
          now: now,
          pinned: {pinned.key});
      expect(groups.first.lead, pinned);
    });
  });

  // 2027-01-01: CTV and CP24 write the UTC time as "-0400", Le Journal de
  // Québec has sponsored pieces dated next October: all "just now", on top.
  group('a feed ahead of the clock', () {
    final now = DateTime.utc(2027, 1, 1, 15, 5);
    List<NewsStory> read(List<String> dates) => NewsFeedParser.parse(
        '<rss><channel>${[
          for (final (i, d) in dates.indexed)
            '<item><title>Story $i</title><link>https://x/$i</link>'
                '<pubDate>$d</pubDate></item>'
        ].join()}</channel></rss>',
        outletId: 'x',
        now: now);

    test('UTC written as -0400: the whole feed moves back', () {
      final s = read([
        'Fri, 01 Jan 2027 14:59:44 -0400',
        'Fri, 01 Jan 2027 14:30:00 -0400',
        'Fri, 01 Jan 2027 13:19:16 -0400',
        'Fri, 01 Jan 2027 06:00:00 -0400',
      ]);
      expect(s[0].published, DateTime.utc(2027, 1, 1, 14, 59, 44));
      expect(s[2].published, DateTime.utc(2027, 1, 1, 13, 19, 16));
      expect(s[3].published, DateTime.utc(2027, 1, 1, 6),
          reason: 'not four hours too new beside the others');
    });

    test('dated months ahead: no time, so last; the others untouched', () {
      final s = read([
        'Fri, 29 Oct 2027 10:00:00 EDT',
        'Fri, 01 Jan 2027 09:00:00 EST',
      ]);
      expect(s[0].published, isNull);
      expect(s[1].published, DateTime.utc(2027, 1, 1, 14));
    });

    test('a right feed stays as it is, a few minutes ahead too', () {
      final s = read([
        'Fri, 01 Jan 2027 10:08:00 -0500',
        'Fri, 01 Jan 2027 09:00:00 -0500',
      ]);
      expect(s[0].published, DateTime.utc(2027, 1, 1, 15, 8));
      expect(s[1].published, DateTime.utc(2027, 1, 1, 14));
    });

    test('Atom too', () {
      final s = NewsFeedParser.parse(
          '<feed><entry><title>A</title><link href="https://x/a"/>'
          '<updated>2027-01-01T14:50:00-04:00</updated></entry></feed>',
          outletId: 'x',
          now: now);
      expect(s.single.published, DateTime.utc(2027, 1, 1, 14, 50));
    });
  });
}
