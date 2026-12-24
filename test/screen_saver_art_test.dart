// The screen saver's pictures of films and shows: whose titles, which never,
// what is asked of TMDB and what isn't.
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nox_iptv/l10n/l10n.dart';
import 'package:nox_iptv/models/archive_models.dart';
import 'package:nox_iptv/models/viewer_profile.dart';
import 'package:nox_iptv/services/archive_cache.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/hub_direct_catalogs.dart';
import 'package:nox_iptv/services/screen_saver_art.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// What each catalog had when it was last read, by its id.
class _Cache extends ArchiveCache {
  _Cache(this.items);
  final Map<String, List<ArchiveMeta>> items;
  @override
  Future<List<ArchiveMeta>> read(String key, ArchiveCatalog c) async =>
      items[c.id] ?? const [];
  @override
  Future<DateTime?> fetchedAt(String key, ArchiveCatalog c) async =>
      DateTime.now();
  @override
  Future<void> write(String k, ArchiveCatalog c, List<ArchiveMeta> i) async {}
}

ArchiveMeta _film(String id, String name,
        {String? wide = 'auto',
        String? poster,
        String? wire,
        List<String> genres = const [],
        ArchiveType type = ArchiveType.movie}) =>
    ArchiveMeta(
        id: id,
        type: type,
        name: name,
        year: '2024',
        genres: genres,
        rating: '7.8',
        posterUrl: poster,
        wireType: wire,
        backgroundUrl:
            wide == 'auto' ? 'https://pictures.example/$id.jpg' : wide);

ArchiveSource _source(String host, List<String> catalogs,
        {String? name,
        bool? other,
        bool enabled = true,
        ArchiveType type = ArchiveType.movie}) =>
    ArchiveSource(
        manifestUrl: 'https://$host.example/manifest.json',
        name: name ?? host,
        enabled: enabled,
        otherChoice: other,
        catalogs: [
          for (final c in catalogs) ArchiveCatalog(type: type, id: c, name: c),
        ]);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late StorageService storage;
  late ArchiveService hub;
  late List<String> files; // the pictures asked for
  late List<Uri> asked; // of TMDB
  String? key;
  var clock = DateTime(2026, 12, 24, 20);
  Map<String, Object?>? Function(Uri)? tmdb;
  Set<String> gone = {};

  setUp(() {
    files = [];
    asked = [];
    key = null;
    gone = {};
    tmdb = null;
    L10n.code = 'fr';
    clock = DateTime(2026, 12, 24, 20);
  });
  tearDown(() => L10n.code = 'en');

  Future<ScreenSaverArt> make(
      List<ArchiveSource> sources, Map<String, List<ArchiveMeta>> items,
      {bool Function()? hubShown}) async {
    SharedPreferences.setMockInitialValues({
      AppConstants.keyArchiveSources:
          jsonEncode([for (final s in sources) s.toJson()]),
    });
    storage = StorageService();
    await storage.init();
    hub = ArchiveService(storage, cache: _Cache(items));
    addTearDown(hub.dispose);
    return ScreenSaverArt(
      hub: hub,
      tmdbKey: () => key,
      hubShown: hubShown,
      client: MockClient((r) async {
        asked.add(r.url);
        final answer = tmdb?.call(r.url);
        return http.Response(
            jsonEncode(answer ?? const {}), answer == null ? 404 : 200,
            headers: {'content-type': 'application/json; charset=utf-8'});
      }),
      file: (url) async {
        files.add(url);
        return gone.any(url.contains) ? null : File(url);
      },
      now: () => clock,
      random: Random(1),
    );
  }

  List<String> names(List<SaverTitle> t) =>
      [for (final e in t) e.meta.name]..sort();

  test('the titles of the viewer\'s rows, and which ones never', () async {
    final art = await make([
      _source('films', ['top', 'XXX nights']),
      _source('shows', ['series'], type: ArchiveType.series),
      _source('hidden', ['other'], other: true),
      _source('blue', ['blue'], name: 'Adult Films'),
      _source('off', ['off'], enabled: false),
    ], {
      'top': [
        _film('tt0000001', 'One'),
        _film('two', 'Two', wide: null), // no picture, no IMDb id
        _film('three', 'Three',
            wide: 'https://p.example/3.jpg', poster: 'https://p.example/3.jpg'),
        _film('tt0000004', 'Four', wide: null), // MetaHub's
        _film('five', 'XXX Five'),
        _film('six', 'Six', genres: const ['Erotic']),
        _film('seven', 'Seven', wire: 'porn'),
        _film('scary', 'Scary', genres: const ['Sci-Fi', 'Horror']),
        _film('tt0000001', 'One'),
      ],
      'XXX nights': [_film('eight', 'Eight')],
      'series': [_film('nine', 'Nine', type: ArchiveType.series)],
      'other': [_film('ten', 'Ten')],
      'blue': [_film('eleven', 'Eleven')],
      'off': [_film('twelve', 'Twelve')],
    });
    // Never opened in this run: its saved rows are read.
    final titles = await art.gather();
    expect(names(titles), ['Four', 'Nine', 'One']);
    expect(titles.firstWhere((t) => t.meta.name == 'Four').picture,
        'https://images.metahub.space/background/medium/tt0000004/img');
    expect(titles.first.facts, '2024 · ★ 7.8');
    expect(asked, isEmpty, reason: 'no TMDB key: nothing is asked of it');
    // The first one's picture is there already, no other was read.
    expect(files, hasLength(1));
  });

  test('a genre picked in the Media Hub changes nothing', () async {
    final art = await make([
      _source('films', ['top']),
      _source('hidden', ['other'], other: true),
    ], {
      'top': [_film('one', 'One')],
      'other': [_film('ten', 'Ten')],
    });
    await hub.open();
    await hub.setGenre(ArchiveType.movie, ArchiveService.otherGenre);
    expect(names(await art.gather()), ['One']);
  });

  test('a kids profile: only what a parent turned on, never TMDB', () async {
    final art = await make([
      _source('films', ['top']),
    ], {
      'top': [_film('one', 'One')],
    });
    key = 'k';
    await storage.setViewerProfiles([
      ...storage.getViewerProfiles(),
      ViewerProfile(
          id: 'kid',
          name: 'Kid',
          colorIndex: 1,
          isRestricted: true,
          createdAt: clock),
    ]);
    await storage.setActiveViewerId('kid');
    expect(hub.isKidsProfile, isTrue);
    expect(art.mayHave, isFalse);
    expect(await art.gather(), isEmpty);
    expect(asked, isEmpty);
    expect(files, isEmpty);
  });

  group('TMDB', () {
    Map<String, Object?> title(int id, String type, String name,
            {bool adult = false, List<int> genres = const []}) =>
        {
          'id': id,
          'media_type': type,
          'adult': adult,
          type == 'tv' ? 'name' : 'title': name,
          'release_date': '2026-05-01',
          'backdrop_path': '/$id.jpg',
          'poster_path': '/p$id.jpg',
          'vote_average': 8.1,
          'genre_ids': genres,
        };

    Map<String, Object?>? answer(Uri u) {
      if (u.path != '/3/trending/all/week') return null;
      return {
        'results': u.queryParameters['page'] == '1'
            ? [
                title(1, 'movie', 'Film'),
                title(2, 'tv', 'Show'),
                title(3, 'person', 'Somebody'),
                title(4, 'movie', 'Late', adult: true),
                title(5, 'movie', 'Scary', genres: const [27]),
              ]
            : const [],
      };
    }

    test('without a source: this week\'s films and shows', () async {
      final art = await make(const [], const {});
      expect(art.mayHave, isFalse);
      key = 'secret';
      expect(art.mayHave, isTrue);
      tmdb = answer;
      final titles = await art.gather();
      expect(names(titles), ['Film', 'Show']);
      expect({for (final t in titles) t.source.manifestUrl},
          {HubDirectCatalogs.sourceManifestUrl});
      expect(asked.first.queryParameters['language'], 'fr');
    });

    test('a picture without words, and the logo in the viewer\'s language',
        () async {
      final art = await make(const [], const {});
      key = 'secret';
      tmdb = (u) => u.path.endsWith('/images')
          ? {
              'backdrops': [
                {'file_path': '/words.jpg', 'iso_639_1': 'en'},
                {'file_path': '/clean.jpg', 'iso_639_1': null},
                {'file_path': '/clean2.jpg', 'iso_639_1': null},
              ],
              'logos': [
                {'file_path': '/en.png', 'iso_639_1': 'en'},
                {'file_path': '/fr.svg', 'iso_639_1': 'fr'},
                {'file_path': '/fr.png', 'iso_639_1': 'fr'},
              ],
            }
          : answer(u);
      final titles = await art.gather();
      expect(files.single, contains('/clean.jpg'));
      final first = titles.first;
      await art.logo(first);
      expect(files.last, 'https://image.tmdb.org/t/p/w500/fr.png');
      // Asked once for a title, however often it comes round.
      final before = asked.length;
      await art.picture(first);
      expect(asked, hasLength(before));
    });

    test('beside the Media Hub: a part of them; the same title once', () async {
      final art = await make([
        _source('films', ['top']),
      ], {
        'top': [
          for (var i = 0; i < 60; i++) _film('own$i', 'Own $i'),
        ],
      });
      key = 'secret';
      tmdb = (u) => u.path == '/3/trending/all/week'
          ? {
              'results': [
                for (var i = 0; i < 20; i++)
                  title(100 + i + 20 * int.parse(u.queryParameters['page']!),
                      'movie', 'New $i ${u.queryParameters['page']}'),
              ],
            }
          : null;
      final titles = await art.gather();
      expect(titles, hasLength(ScreenSaverArt.most));
      expect(titles.where((t) => t.meta.name.startsWith('New')),
          hasLength(ScreenSaverArt.popular));
      expect(names(titles).toSet(), hasLength(titles.length));
    });
  });

  test('the Media Hub hidden: none of its titles', () async {
    final art = await make([
      _source('films', ['top']),
    ], {
      'top': [_film('one', 'One')],
    }, hubShown: () => false);
    expect(art.mayHave, isFalse);
    expect(await art.gather(), isEmpty);
  });

  test('a picture that is gone is passed over; none at all = not for an hour',
      () async {
    final art = await make([
      _source('films', ['top']),
    ], {
      'top': [_film('one', 'One'), _film('two', 'Two'), _film('six', 'Six')],
    });
    gone = {'one', 'two'};
    expect((await art.gather()).first.meta.name, 'Six');
    expect(art.mayHave, isTrue);
    gone = {'pictures.example'};
    expect(await art.gather(), isEmpty);
    expect(art.mayHave, isFalse, reason: 'the TV isn\'t kept on for nothing');
    clock = clock.add(const Duration(minutes: 61));
    expect(art.mayHave, isTrue);
    expect(await art.gather(), isEmpty);
    expect(art.mayHave, isFalse);
    art.lookAgain();
    expect(art.mayHave, isTrue);
    // Another key is another look.
    expect(await art.gather(), isEmpty);
    key = 'secret';
    expect(art.mayHave, isTrue);
  });
}
