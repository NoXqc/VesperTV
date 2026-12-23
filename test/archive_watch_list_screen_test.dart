import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/archive_models.dart';
import 'package:nox_iptv/screens/archive_watch_list_screen.dart';
import 'package:nox_iptv/services/archive_cache.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/vesper_ai/watch_list.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:nox_iptv/utils/poster_look.dart';
import 'package:nox_iptv/widgets/poster_card.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

const _source = ArchiveSource(
    manifestUrl: 'https://source.example/manifest.json',
    name: 'Source',
    catalogs: [
      ArchiveCatalog(type: ArchiveType.movie, id: 'all', name: 'All')
    ]);

void main() {
  testWidgets(
      'Media Hub Watch list: Movies and TV Shows rows, hold = done / remove',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      AppConstants.keyArchiveSources: jsonEncode([_source.toJson()])
    });
    final storage = StorageService();
    await storage.init();
    final service = ArchiveService(storage, cache: _Cache());
    addTearDown(service.dispose);
    final list = WatchList.instance;
    await list.add(
        storage,
        WatchListItem(
            hub: const HubTitle(
                'https://source.example/manifest.json',
                ArchiveMeta(
                    id: 'tt1', type: ArchiveType.movie, name: 'Dune'))));
    await list.add(
        storage,
        WatchListItem(
            hub: const HubTitle(
                'https://source.example/manifest.json',
                ArchiveMeta(
                    id: 'tt2', type: ArchiveType.series, name: 'Severance'))));
    // IPTV entries belong to Movies / TV Shows, not this page.
    expect(list.load(storage), hasLength(2));

    await tester.pumpWidget(MultiProvider(
      providers: [
        Provider.value(value: storage),
        ChangeNotifierProvider.value(value: service),
      ],
      child: const MaterialApp(home: ArchiveWatchListScreen()),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Movies (1)'), findsOneWidget);
    expect(find.text('TV Shows (1)'), findsOneWidget);
    expect(find.text('Dune'), findsOneWidget);
    expect(find.text('Severance'), findsOneWidget);

    // Remote: the first row's card has focus, Down goes to TV Shows.
    final focused = FocusManager.instance.primaryFocus;
    expect(focused?.debugLabel, 'hub-watch-movie-0');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'hub-watch-show-0');

    // Long press = hold OK: a menu now, Mark as done first (a hold no longer
    // takes the title off at once).
    expect(find.byIcon(Icons.check_circle), findsNothing);
    await tester.longPress(find.text('Severance'));
    await tester.pumpAndSettle();
    expect(find.text('Mark as done'), findsOneWidget);
    expect(find.text('Remove from watch list'), findsOneWidget);
    await tester.tap(find.text('Mark as done'));
    await tester.pumpAndSettle();
    // Still on the list, with the watched check.
    expect(find.text('Severance'), findsOneWidget);
    expect(find.byIcon(Icons.check_circle), findsOneWidget);
    expect(list.load(storage).map((i) => (i.title, i.isDone)),
        [('Dune', false), ('Severance', true)]);

    // Again: Mark as not done is offered; Remove takes it off.
    await tester.longPress(find.text('Severance'));
    await tester.pumpAndSettle();
    expect(find.text('Mark as not done'), findsOneWidget);
    await tester.tap(find.text('Remove from watch list'));
    await tester.pumpAndSettle();
    expect(find.text('Severance'), findsNothing);
    expect(find.text('TV Shows (1)'), findsNothing);
    expect(list.load(storage).map((i) => i.title), ['Dune']);
  });

  // uzumaki (Discord, 2026-12-22): down to the TV Shows, back up: the remote
  // was on a movie cut by the top of the screen.
  testWidgets('back up from the TV Shows: the movies are whole again',
      (tester) async {
    tester.view.physicalSize = const Size(960, 400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({
      AppConstants.keyArchiveSources: jsonEncode([_source.toJson()])
    });
    final storage = StorageService();
    await storage.init();
    final service = ArchiveService(storage, cache: _Cache());
    addTearDown(service.dispose);
    for (final (id, type) in [
      ('own:1', ArchiveType.movie),
      ('own:2', ArchiveType.series)
    ]) {
      await WatchList.instance.add(
          storage,
          WatchListItem(
              hub: HubTitle('https://source.example/manifest.json',
                  ArchiveMeta(id: id, type: type, name: 'Title $id'))));
    }
    await tester.pumpWidget(MultiProvider(
      providers: [
        Provider.value(value: storage),
        ChangeNotifierProvider.value(value: service),
      ],
      child: const MaterialApp(home: ArchiveWatchListScreen()),
    ));
    await tester.pumpAndSettle();
    final title = find.text('Movies (1)');
    final top = tester.getTopLeft(title).dy;
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'hub-watch-show-0');
    final moved = title.evaluate().isEmpty || tester.getTopLeft(title).dy < top;
    expect(moved, isTrue, reason: 'the page scrolled down');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'hub-watch-movie-0');
    expect(tester.getTopLeft(title).dy, top);
    expect(tester.takeException(), isNull);
  });

  // Owner photo, 2026-12-23 (his cards: size 130 %, width +10 %): the row cut
  // the top off the focused movie, its frame and its tags.
  for (final (name, look) in const [
    ('the usual cards', PosterLook()),
    ('bigger, wider cards', PosterLook(sizeStep: 6, widthStep: 8)),
    ('the biggest cards', PosterLook(sizeStep: 8, heightStep: 12)),
  ]) {
    testWidgets('the focused card is whole on every side: $name',
        (tester) async {
      tester.view.physicalSize = const Size(960, 540);
      tester.view.devicePixelRatio = 1;
      PosterLook.current = look;
      addTearDown(tester.view.reset);
      addTearDown(() => PosterLook.current = PosterLook.standard);
      SharedPreferences.setMockInitialValues({
        AppConstants.keyArchiveSources: jsonEncode([_source.toJson()])
      });
      final storage = StorageService();
      await storage.init();
      final service = ArchiveService(storage, cache: _Cache());
      addTearDown(service.dispose);
      for (var i = 0; i < 12; i++) {
        await WatchList.instance.add(
            storage,
            WatchListItem(
                hub: HubTitle(
                    'https://source.example/manifest.json',
                    ArchiveMeta(
                        id: 'own:$i',
                        type: ArchiveType.movie,
                        name: 'Movie $i'))));
      }
      await tester.pumpWidget(MultiProvider(
        providers: [
          Provider.value(value: storage),
          ChangeNotifierProvider.value(value: service),
        ],
        child: const MaterialApp(home: ArchiveWatchListScreen()),
      ));
      await tester.pumpAndSettle();

      void whole(int i) {
        expect(FocusManager.instance.primaryFocus?.debugLabel,
            'hub-watch-movie-$i');
        final card = FocusManager.instance.primaryFocus!.context!
            .findAncestorWidgetOfExactType<PosterCard>()!;
        final poster = find
            .descendant(
                of: find.byWidget(card), matching: find.byType(Container))
            .first;
        final box = tester.renderObject<RenderBox>(poster);
        // As drawn: with the zoom.
        final drawn = MatrixUtils.transformRect(
            box.getTransformTo(null), Offset.zero & box.size);
        expect(drawn.height, greaterThan(box.size.height * 1.09),
            reason: 'zoomed');
        // Every clip above it lets all of it through.
        RenderObject child = box;
        for (var up = box.parent; up != null; up = up.parent) {
          // A custom clip only says its own box there: ask it.
          final clip = up is RenderClipRect && up.clipper != null
              ? up.clipper!.getClip(up.size)
              : up.describeApproximatePaintClip(child);
          if (clip != null) {
            final seen =
                MatrixUtils.transformRect(up.getTransformTo(null), clip);
            final cut = '$up cuts card $i: $drawn in $seen';
            expect(seen.top, lessThanOrEqualTo(drawn.top), reason: cut);
            expect(seen.left, lessThanOrEqualTo(drawn.left), reason: cut);
            expect(seen.right, greaterThanOrEqualTo(drawn.right), reason: cut);
          }
          child = up;
        }
        // And it stays clear of the row's title.
        expect(
            drawn.top,
            greaterThanOrEqualTo(
                tester.getBottomLeft(find.text('Movies (12)')).dy));
      }

      whole(0);
      for (var i = 1; i < 12; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pumpAndSettle();
        whole(i);
      }
      for (var i = 10; i >= 0; i--) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
        await tester.pumpAndSettle();
        whole(i);
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('Down from a card far to the right lands in the TV Shows',
      (tester) async {
    tester.view.physicalSize = const Size(960, 540);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({
      AppConstants.keyArchiveSources: jsonEncode([_source.toJson()])
    });
    final storage = StorageService();
    await storage.init();
    final service = ArchiveService(storage, cache: _Cache());
    addTearDown(service.dispose);
    for (final type in [ArchiveType.movie, ArchiveType.series]) {
      for (var i = 0; i < 20; i++) {
        await WatchList.instance.add(
            storage,
            WatchListItem(
                hub: HubTitle(
                    'https://source.example/manifest.json',
                    ArchiveMeta(
                        id: 'own:${type.name}$i',
                        type: type,
                        name: '${type.name} $i'))));
      }
    }
    await tester.pumpWidget(MultiProvider(
      providers: [
        Provider.value(value: storage),
        ChangeNotifierProvider.value(value: service),
      ],
      child: const MaterialApp(home: ArchiveWatchListScreen()),
    ));
    await tester.pumpAndSettle();
    for (var i = 0; i < 19; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
    }
    expect(
        FocusManager.instance.primaryFocus?.debugLabel, 'hub-watch-movie-19');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'hub-watch-show-19');
    expect(tester.takeException(), isNull);
  });
}
