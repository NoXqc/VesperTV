import 'dart:convert';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/streaming_logos.dart';
import 'package:nox_iptv/services/user_vod_groups.dart';
import 'package:nox_iptv/services/watch_providers.dart';
import 'package:nox_iptv/utils/group_icon.dart';
import 'package:nox_iptv/widgets/group_icon_view.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// An own Movies / TV Shows group's icon (Kal-el23, 2026-12-19): the
/// streaming service's logo by itself, or the viewer's own choice.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late StorageService storage;
  late List<Uri> asked;
  late DateTime now;
  String? key;
  var status = 200;

  Map<String, Object?> entry(String name, String logo, int at) =>
      {'provider_name': name, 'logo_path': logo, 'display_priority': at};

  StreamingLogos make() {
    final providers = WatchProviders(
        apiKey: () => key,
        store: MemoryWatchProviderStore(),
        client: MockClient((r) async {
          asked.add(r.url);
          return http.Response(
              jsonEncode({
                'results': r.url.path.endsWith('/movie')
                    ? [
                        entry('Netflix Standard with Ads', '/ads.jpg', 0),
                        entry('Paramount+ Amazon Channel', '/amz.jpg', 1),
                        entry('Netflix', '/netflix.jpg', 4),
                        entry('Disney Plus', '/disney.jpg', 2),
                        {'provider_name': 'No logo', 'logo_path': null},
                      ]
                    : [entry('Crunchyroll', '/crunchy.jpg', 3)],
              }),
              status);
        }),
        now: () => now,
        sleep: (d) async => now = now.add(d));
    return StreamingLogos(
        storage: storage, providers: providers, now: () => now);
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    storage = StorageService();
    await storage.init();
    asked = [];
    now = DateTime(2026, 12, 20);
    key = 'k';
    status = 200;
  });
  tearDown(() => StreamingLogos.instance = null);

  group('the saved icon', () {
    test('symbols, TMDB logos and web links only', () {
      expect(GroupIcon.clean('sym:star'), 'sym:star');
      expect(GroupIcon.clean('tmdb:/a_B-9.jpg'), 'tmdb:/a_B-9.jpg');
      expect(GroupIcon.clean(' https://x.example/a.png '),
          'https://x.example/a.png');
      for (final bad in [
        null,
        7,
        '',
        'sym:nope',
        'tmdb:/../x.jpg',
        'tmdb:https://x.example/a.jpg',
        'file:///sdcard/a.png',
        'ftp://x.example/a.png',
        'https://${'a' * 600}.com',
      ]) {
        expect(GroupIcon.clean(bad), isNull, reason: '$bad');
      }
    });

    test('kept in the JSON only when chosen, kept by a rename', () {
      final g = UserVodGroups();
      g.movies.create('Netflix', auto: 's', service: 'Netflix');
      final plain = g.encode();
      expect(plain, isNot(contains('"i"')), reason: 'untouched = as before');
      g.movies.named('Netflix')!.icon = 'sym:movie';
      final back = UserVodGroups.decode(g.encode());
      back.movies.rename('Netflix', 'My films');
      final again = UserVodGroups.decode(back.encode());
      expect(again.movies.named('My films')!.icon, 'sym:movie');
      final newer = plain.replaceFirst('"n":', '"i":"future:1","n":');
      expect(UserVodGroups.decode(newer).movies.named('Netflix')!.icon, isNull);
    });

    test('whose logo automatic shows', () {
      final l = UserVodGroups().movies;
      final sorted = l.create('N', auto: 's', service: 'Netflix');
      expect(sorted.logoService, 'Netflix', reason: 'also when renamed');
      expect(l.create('Disney+').logoService, 'Disney+');
      expect(l.create('Other services', auto: 'o').logoService, isNull);
      expect(l.create('Not on one', auto: 'l').logoService, isNull);
    });
  });

  group('the logos', () {
    test('one per brand: the service itself before its variants', () async {
      final logos = make();
      await logos.ensure();
      expect([for (final l in logos.all) l.name],
          ['Paramount+', 'Disney+', 'Crunchyroll', 'Netflix']);
      expect(logos.pathOf('Netflix'), '/netflix.jpg');
      expect(logos.pathOf('disney plus'), '/disney.jpg');
      expect(logos.pathOf('Paramount Plus'), '/amz.jpg',
          reason: 'only a variant is listed: better than none');
      expect(logos.pathOf('Classics'), isNull);
    });

    test('kept 30 days on the device', () async {
      await make().ensure();
      expect(asked, hasLength(2));
      final next = make();
      await next.ensure();
      expect(asked, hasLength(2));
      expect(next.pathOf('Netflix'), '/netflix.jpg');
      now = now.add(const Duration(days: 31));
      await next.ensure();
      expect(asked, hasLength(4));
    });

    test('no key: nothing asked; a refusal: not again for 10 minutes',
        () async {
      key = null;
      final logos = make();
      await logos.ensure();
      expect(asked, isEmpty);
      key = 'k';
      status = 401;
      await logos.ensure();
      await logos.ensure();
      expect(asked, hasLength(1));
      expect(logos.loading, isFalse);
      status = 200;
      now = now.add(const Duration(minutes: 11));
      await logos.ensure();
      expect(logos.pathOf('Netflix'), '/netflix.jpg');
    });

    test('a cache of this device: never transferred or synced', () async {
      await make().ensure();
      expect(storage.getStreamingLogos(), isNotNull);
      expect(storage.exportForTransfer().toString(),
          isNot(contains('netflix.jpg')));
    });
  });

  group('drawn', () {
    Future<void> show(WidgetTester tester, String? icon, String? service) =>
        tester.pumpWidget(MaterialApp(
            home: Center(
                child: GroupIconView(
                    icon: icon,
                    service: service,
                    size: 20,
                    color: Colors.white))));
    String? url(WidgetTester tester) {
      final f = find.byType(CachedNetworkImage);
      return f.evaluate().isEmpty
          ? null
          : tester.widget<CachedNetworkImage>(f).imageUrl;
    }

    testWidgets('automatic: the logo, a bookmark without one', (tester) async {
      final logos = make();
      await tester.runAsync(logos.ensure);
      StreamingLogos.instance = logos;
      await show(tester, null, 'Netflix');
      expect(url(tester), 'https://image.tmdb.org/t/p/w92/netflix.jpg');
      expect(tester.getSize(find.byType(GroupIconView)), const Size(20, 20),
          reason: 'the names stay in line');
      await show(tester, null, 'Classics');
      expect(url(tester), isNull);
      expect(find.byIcon(Icons.bookmarks_rounded), findsOneWidget);
      await show(tester, null, null);
      expect(url(tester), isNull);
    });

    testWidgets('a choice wins over the logo', (tester) async {
      final logos = make();
      await tester.runAsync(logos.ensure);
      StreamingLogos.instance = logos;
      await show(tester, 'sym:grid', 'Netflix');
      expect(url(tester), isNull);
      expect(find.byIcon(Icons.grid_view_rounded), findsOneWidget);
      await show(tester, 'https://x.example/a.png', 'Netflix');
      expect(url(tester), 'https://x.example/a.png');
    });
  });
}
