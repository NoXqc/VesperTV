import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/vesper_ai/watch_list.dart';
import 'package:nox_iptv/widgets/title_hold_menu.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late StorageService storage;
  final movie = WatchListItem(
      channel: Channel(
          id: 'p::xt_vod_1',
          rawId: 'xt_vod_1',
          playlistId: 'p',
          name: 'Title',
          group: 'Movies',
          url: 'http://x/movie/1.mkv'));

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    storage = StorageService();
    await storage.init();
  });

  /// Opens the menu; the returned future completes when it closes.
  Future<Future<TitleHoldAction?>> open(WidgetTester tester,
      {required bool isFavorite, bool? watched, bool row = false}) async {
    late BuildContext ctx;
    await tester.pumpWidget(Provider<StorageService>.value(
        value: storage,
        child: MaterialApp(home: Scaffold(body: Builder(builder: (c) {
          ctx = c;
          return const SizedBox();
        })))));
    final result = showTitleHoldMenu(ctx,
        title: 'Title',
        isFavorite: isFavorite,
        watchItem: movie,
        watchListRow: row,
        watched: watched);
    await tester.pumpAndSettle();
    return result;
  }

  Future<void> tap(WidgetTester tester, String text) async {
    await tester.tap(find.text(text));
    await tester.pumpAndSettle();
  }

  testWidgets('unwatched movie: watch list + mark as watched', (tester) async {
    final result = await open(tester, isFavorite: false, watched: false);
    expect(find.text('Add to watch list'), findsOneWidget);
    // Owner, 2026-12-30: "Watchlist and favorites are redondant".
    expect(find.textContaining('Favourites'), findsNothing);
    expect(find.text('Mark as watched'), findsOneWidget);
    expect(find.text('Mark as unwatched'), findsNothing);
    await tap(tester, 'Mark as watched');
    expect(await result, TitleHoldAction.watched);
    expect(WatchList.instance.load(storage), isEmpty);
  });

  testWidgets('the watch list: on, then off, handled by the menu',
      (tester) async {
    var result = await open(tester, isFavorite: false, watched: false);
    await tap(tester, 'Add to watch list');
    expect(await result, isNull);
    expect(WatchList.instance.contains(storage, movie.id), isTrue);
    expect(find.text('Added to watch list'), findsOneWidget);

    result = await open(tester, isFavorite: false, watched: false);
    expect(find.text('Add to watch list'), findsNothing);
    // Only on the Watch list row itself.
    expect(find.text('Mark as done'), findsNothing);
    await tap(tester, 'Remove from watch list');
    expect(await result, isNull);
    expect(WatchList.instance.contains(storage, movie.id), isFalse);
  });

  testWidgets('a card of the Watch list row: done first, and back',
      (tester) async {
    await WatchList.instance.add(storage, movie);
    var result =
        await open(tester, isFavorite: false, watched: true, row: true);
    expect(tester.getTopLeft(find.text('Mark as done')).dy,
        lessThan(tester.getTopLeft(find.text('Remove from watch list')).dy));
    await tap(tester, 'Mark as done');
    expect(await result, isNull);
    expect(WatchList.instance.load(storage).single.isDone, isTrue);
    result = await open(tester, isFavorite: false, watched: true, row: true);
    await tap(tester, 'Mark as not done');
    expect(WatchList.instance.load(storage).single.isDone, isFalse);
  });

  testWidgets('watched favourite movie: the star comes off + mark as unwatched',
      (tester) async {
    final result = await open(tester, isFavorite: true, watched: true);
    expect(find.text('Add to watch list'), findsOneWidget);
    expect(find.text('Remove from Favourites'), findsOneWidget);
    expect(find.text('Mark as unwatched'), findsOneWidget);
    expect(find.text('Mark as watched'), findsNothing);
    await tap(tester, 'Remove from Favourites');
    expect(await result, TitleHoldAction.favorite);
  });

  testWidgets('show: both episode marks, Cancel returns nothing',
      (tester) async {
    final result = await open(tester, isFavorite: false);
    expect(find.text('Mark every episode watched'), findsOneWidget);
    expect(find.text('Mark every episode unwatched'), findsOneWidget);
    await tap(tester, 'Cancel');
    expect(await result, isNull);
  });
}
