// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nox_iptv/models/archive_models.dart';
import 'package:nox_iptv/screens/archive_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/archive_api_service.dart';
import 'package:nox_iptv/services/archive_cache.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/for_you.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:nox_iptv/utils/route_observer.dart';
import 'package:nox_iptv/widgets/hub_full.dart';
import 'package:nox_iptv/widgets/hub_slices.dart';
import 'package:nox_iptv/widgets/poster_card.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// "Recommended for you" and "Because you watched X" in the Media Hub (owner,
/// 2027-01-01: "I didn't see it in the customize row in media hub").
class _Cache extends ArchiveCache {
  @override
  Future<List<ArchiveMeta>> read(
          String sourceKey, ArchiveCatalog catalog) async =>
      const [];

  @override
  Future<DateTime?> fetchedAt(String sourceKey, ArchiveCatalog catalog) async =>
      null;

  @override
  Future<void> write(String sourceKey, ArchiveCatalog catalog,
      List<ArchiveMeta> items) async {}
}

const _addon = ArchiveSource(
  manifestUrl: 'https://addon.example/x/manifest.json',
  name: 'Add-on',
  addonId: 'addon',
  imdbResources: {
    'stream': ['movie', 'series']
  },
  catalogs: [
    ArchiveCatalog(type: ArchiveType.movie, id: 'one', name: 'One'),
    ArchiveCatalog(type: ArchiveType.movie, id: 'two', name: 'Two'),
  ],
);

/// Only lists: nothing plays a suggested title.
const _lists = ArchiveSource(
  manifestUrl: 'https://lists.example/x/manifest.json',
  name: 'Lists',
  addonId: 'lists',
  listOnly: true,
  catalogs: [
    ArchiveCatalog(type: ArchiveType.movie, id: 'one', name: 'One'),
  ],
);

class _Suggestions implements HubSuggestions {
  _Suggestions(this.service);
  final ArchiveService service;
  bool made = true;
  int opened = 0, marked = 0;
  final gone = <String>[];

  ArchiveMeta _m(String name) => ArchiveMeta(
      id: 'tt$name', imdbId: 'tt$name', type: ArchiveType.movie, name: name);

  @override
  ForYouHubTitles hubTitles(ArchiveType type) {
    if (!made || type != ArchiveType.movie) return const ForYouHubTitles();
    List<ArchiveMeta> some(String n) => [
          for (var i = 0; i < 8; i++)
            if (!gone.contains('tt$n$i')) _m('$n$i')
        ];
    return ForYouHubTitles(
        picks: some('Pick'), becauseOf: 'Heat', because: some('Like'));
  }

  @override
  Future<void> hubOpened() async => opened++;

  @override
  Future<void> hubRefuse(String imdb) async {
    gone.add(imdb);
    service.suggestionsChanged();
  }

  @override
  void hubMarked() => marked++;
}

Future<(ArchiveService, StorageService, _Suggestions)> _setUp(
    List<ArchiveSource> sources,
    {Map<String, Object> prefs = const {}}) async {
  SharedPreferences.setMockInitialValues({
    'vesper_hub_look': 'classic',
    'vesper_hub_whats_new_row': false,
    AppConstants.keyArchiveSources:
        jsonEncode([for (final s in sources) s.toJson()]),
    ...prefs,
  });
  final storage = StorageService();
  await storage.init();
  await storage.setHubWhatsNewRow(false);
  final api = ArchiveApiService(client: MockClient((request) async {
    final segs = request.url.pathSegments;
    final at = segs.indexOf('catalog');
    if (at < 0) return http.Response('{}', 404);
    final id = segs[at + 2].split('.json').first;
    return http.Response(
        jsonEncode({
          'metas': [
            for (var i = 0; i < 6; i++)
              {'id': 'tt$id$i', 'type': segs[at + 1], 'name': '$id $i'}
          ]
        }),
        200);
  }));
  final service = ArchiveService(storage, api: api, cache: _Cache());
  final suggestions = _Suggestions(service);
  service.suggestions = suggestions;
  return (service, storage, suggestions);
}

void main() {
  List<String> titles(ArchiveService s, [ArchiveType t = ArchiveType.movie]) =>
      [for (final r in s.rows(t)) r.title];

  test('both rows first, kept where the viewer puts them', () async {
    final (service, _, made) = await _setUp([_addon]);
    await service.open();
    await pumpEventQueue();
    expect(made.opened, 1);
    expect(titles(service),
        ['Recommended for you', 'Because you watched Heat', 'One', 'Two']);
    expect(titles(service, ArchiveType.series), isEmpty);
    final rows = service.rows(ArchiveType.movie);
    expect(rows.first.suggested, isTrue);
    expect(rows.first.labelAt(0), 'Trakt');

    // Every row in order but these, as a viewer's from before.
    await service.moveRow(ArchiveType.movie, rows.last.key, -1);
    expect(titles(service),
        ['Recommended for you', 'Because you watched Heat', 'Two', 'One']);
    await service.moveRow(ArchiveType.movie, rows.first.key, 1);
    await service.moveRow(ArchiveType.movie, rows.first.key, 1);
    expect(titles(service),
        ['Because you watched Heat', 'Two', 'Recommended for you', 'One']);
    await service.setRowFlag(rows[1].key, 'hidden', true);
    expect(titles(service), ['Two', 'Recommended for you', 'One']);
    expect(
        [
          for (final r in service.rows(ArchiveType.movie, includeHidden: true))
            r.title
        ],
        contains('Because you watched Heat'),
        reason: 'Customize rows shows it again');
    await service.renameRow(rows.first.key, 'For us');
    expect(titles(service), ['Two', 'For us', 'One']);
    expect(service.rows(ArchiveType.movie)[1].suggested, isTrue);
    // A whole list: nothing more to ask for.
    await service.loadMore(service.rows(ArchiveType.movie)[1]);
    expect(service.rows(ArchiveType.movie)[1].items, hasLength(8));
    service.dispose();
  });

  test('a viewer who ordered the rows before finds them on top', () async {
    final (service, storage, made) = await _setUp([_addon]);
    made.made = false;
    await service.open();
    await pumpEventQueue();
    await service.moveRow(
        ArchiveType.movie, service.rows(ArchiveType.movie).last.key, -1);
    expect(titles(service), ['Two', 'One']);
    made.made = true;
    expect(titles(service),
        ['Recommended for you', 'Because you watched Heat', 'Two', 'One']);
    expect(storage.getArchiveOptionsJson('rows'), isNot(contains('for_you')));
    service.dispose();
  });

  test('not without something to play them, nor with a genre', () async {
    final (lists, _, made) = await _setUp([_lists]);
    await lists.open();
    await pumpEventQueue();
    expect(lists.suggests, isFalse);
    expect(made.opened, 0, reason: 'nothing is asked for them');
    expect(titles(lists), ['One']);
    lists.dispose();

    final (service, _, _) = await _setUp([_addon]);
    await service.open();
    await pumpEventQueue();
    await service.setGenre(ArchiveType.movie, 'Action');
    expect(titles(service), isNot(contains('Recommended for you')));
    service.dispose();
  });

  test('never on a kids profile', () async {
    final (service, storage, _) = await _setUp([_addon], prefs: {
      AppConstants.keyViewerProfiles: jsonEncode([
        {'id': 'kid', 'name': 'Kid', 'isRestricted': true}
      ]),
      AppConstants.keyActiveViewerId: 'kid',
    });
    expect(storage.getActiveViewerId(), 'kid');
    expect(service.isKidsProfile, isTrue);
    for (final s in service.sources) {
      await service.setEnabled(s, true);
    }
    expect(service.enabledSources, isNotEmpty);
    expect(service.suggests, isFalse);
    service.dispose();
  });

  test('a title from them has a source for the history and the watch list',
      () async {
    final (service, _, _) = await _setUp([_addon]);
    expect(service.titleSource(ArchiveService.suggestedSource.manifestUrl),
        isNotNull);
    service.dispose();
  });

  Future<(ArchiveService, _Suggestions)> show(WidgetTester tester,
      {String look = 'classic',
      bool made = true,
      bool iptvOnly = false}) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final (service, storage, suggestions) =
        await _setUp(iptvOnly ? const [] : [_addon], prefs: {
      'vesper_hub_look': look,
      if (iptvOnly) 'vesper_hub_iptv_sources': true,
    });
    if (iptvOnly) service.iptvStreams = (a, b, c) async => const [];
    suggestions.made = made;
    final prefs = AppPreferences(storage);
    await prefs.init();
    prefs.isTelevision = true;
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<ArchiveService>.value(value: service),
        Provider<StorageService>.value(value: storage),
        ChangeNotifierProvider<AppPreferences>.value(value: prefs),
      ],
      child: MaterialApp(
          navigatorObservers: [appRouteObserver],
          theme: ThemeData.dark(),
          home: const ArchiveScreen()),
    ));
    await tester.pumpAndSettle();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
      service.dispose();
    });
    return (service, suggestions);
  }

  Finder card(String title) => find.byWidgetPredicate((w) =>
      w is PosterCard && w.title == title ||
      w is HubSliceCard && w.meta.name == title ||
      w is HubFullCard && w.label == title);
  String? focused(WidgetTester tester) {
    final c = FocusManager.instance.primaryFocus?.context;
    return c?.findAncestorWidgetOfExactType<PosterCard>()?.title ??
        c?.findAncestorWidgetOfExactType<HubSliceCard>()?.meta.name ??
        c?.findAncestorWidgetOfExactType<HubFullCard>()?.label;
  }

  void hold(WidgetTester tester, String title) =>
      switch (tester.widget(card(title).first)) {
        final PosterCard c => c.onToggleFavorite!(),
        final HubSliceCard c => c.onHold!(),
        final HubFullCard c => c.onHold!(),
        _ => fail('no card'),
      };

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
  }

  /// Down until the remote is on [title].
  Future<void> reach(WidgetTester tester, String title) async {
    for (var i = 0; i < 8 && focused(tester) != title; i++) {
      await press(tester, LogicalKeyboardKey.arrowDown);
    }
    expect(focused(tester), title);
  }

  testWidgets('no source but the playlists: the rows, not "Add a source"',
      (tester) async {
    final (service, made) = await show(tester, look: 'slices', iptvOnly: true);
    expect(service.sources, isEmpty);
    expect(find.text('Add a source'), findsNothing);
    await reach(tester, 'Pick0');
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(focused(tester), 'Like0');
    made.made = false;
    service.suggestionsChanged();
    await tester.pumpAndSettle();
    expect(find.text('Add a source'), findsOneWidget);
  });

  for (final look in ['classic', 'slices', 'full']) {
    testWidgets('$look: the rows, and Not interested with the remote',
        (tester) async {
      final (_, made) = await show(tester, look: look);
      await reach(tester, 'Pick0');
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(focused(tester), 'Pick1');
      hold(tester, 'Pick1');
      await tester.pumpAndSettle();
      expect(find.text('Not interested'), findsOneWidget);
      await tester.tap(find.text('Not interested'));
      await tester.pumpAndSettle();
      expect(made.gone, ['ttPick1']);
      expect(card('Pick1'), findsNothing);
      expect(focused(tester), 'Pick2', reason: 'the next one is there');
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(find.text('Pick1'), findsNothing,
          reason: 'nor as the picture on top');
      // It opens / its picture shows, as when the remote came to it.
      switch (look) {
        case 'slices':
          expect(tester.widget<HubSliceCard>(card('Pick2').first).open, isTrue);
        case 'full':
          expect(
              tester
                  .widget<HubFullStage>(find.byType(HubFullStage))
                  .shown
                  .value
                  ?.name,
              'Pick2');
        default:
          expect(find.text('Pick2'), findsWidgets);
      }
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(focused(tester), startsWith('Like'));
      // Any other row's title has no such entry.
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(focused(tester), startsWith('one '));
      hold(tester, focused(tester)!);
      await tester.pumpAndSettle();
      expect(find.text('Not interested'), findsNothing);
    });

    testWidgets('$look: the last of a row sent away', (tester) async {
      await show(tester, look: look);
      await reach(tester, 'Pick0');
      for (var i = 0; i < 7; i++) {
        await press(tester, LogicalKeyboardKey.arrowRight);
      }
      expect(focused(tester), 'Pick7');
      hold(tester, 'Pick7');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Not interested'));
      await tester.pumpAndSettle();
      expect(focused(tester), 'Pick6');
      await press(tester, LogicalKeyboardKey.arrowLeft);
      expect(focused(tester), 'Pick5');
    });

    testWidgets('$look: made while the remote is lower, it stays there',
        (tester) async {
      final (service, made) = await show(tester, look: look, made: false);
      await reach(tester, 'two 0');
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(focused(tester), 'two 1');
      made.made = true;
      service.suggestionsChanged();
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(focused(tester), 'two 1');
      await press(tester, LogicalKeyboardKey.arrowUp);
      expect(focused(tester), startsWith('one '));
      await press(tester, LogicalKeyboardKey.arrowUp);
      expect(focused(tester), startsWith('Like'));
      await press(tester, LogicalKeyboardKey.arrowUp);
      expect(focused(tester), startsWith('Pick'));
    });
  }
}
