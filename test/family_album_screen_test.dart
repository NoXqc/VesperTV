// The album on the TV: walked with the remote, whole rows only, filters, a
// Kids profile, an empty album, and the themes and sizes it has to fit.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/screens/family_photos/family_album_screen.dart';
import 'package:nox_iptv/screens/family_photos/family_photo_view.dart';
import 'package:nox_iptv/services/family_photos/family_album.dart';
import 'package:nox_iptv/services/family_photos/family_photo.dart';

import 'family_photos_fakes.dart';

final now = DateTime.now();

void main() {
  late Directory folder;
  setUpAll(loadShotFonts);
  setUp(() => folder = Directory.systemTemp.createTempSync('family_album'));
  tearDown(() {
    imageCache.clear();
    try {
      folder.deleteSync(recursive: true);
    } catch (_) {} // Windows: a picture still being read
  });

  Future<FamilyAlbum> album(WidgetTester tester,
          {int count = 8,
          int fresh = 3,
          Set<int> hearts = const {},
          List<String> names = const [
            'Anna',
            'Anna',
            'Mom',
            'Uncle Joe'
          ]}) async =>
      (await tester.runAsync(() => makeAlbum(folder,
          count: count,
          fresh: fresh,
          hearts: hearts,
          names: names,
          words: const ['First day at the beach!', '', 'For you'],
          now: now)))!;

  /// The one thing the remote is on, by what a screen reader says.
  String lit(WidgetTester tester) {
    final on = tester
        .widgetList<Semantics>(find.byType(Semantics))
        .where((s) => s.properties.focused == true)
        .map((s) => s.properties.label)
        .toList();
    return on.length == 1 ? on.single! : '$on';
  }

  Future<void> press(WidgetTester tester, List<LogicalKeyboardKey> keys) async {
    for (final k in keys) {
      await tester.sendKeyEvent(k);
      await tester.pump();
    }
  }

  const left = LogicalKeyboardKey.arrowLeft,
      right = LogicalKeyboardKey.arrowRight,
      up = LogicalKeyboardKey.arrowUp,
      down = LogicalKeyboardKey.arrowDown,
      ok = LogicalKeyboardKey.select;

  testWidgets('as drawn: four in a row, NEW, the first one lit',
      (tester) async {
    final a = await album(tester);
    await showPage(tester, FamilyAlbumScreen(album: a, onSettings: () {}));
    await settleImages(tester);
    expect(find.text('8 photos on this TV'), findsOneWidget);
    expect(find.text('NEW'), findsNWidgets(3));
    expect(lit(tester), startsWith('Anna · today'));
    final tiles = [
      for (var i = 0; i < 8; i++)
        tester.getRect(find.byKey(ValueKey(photoId(i)))),
    ];
    expect(tiles.take(4).map((r) => r.top).toSet(), hasLength(1));
    expect(tiles[4].top, greaterThan(tiles[0].bottom));
    await shot(tester, 'album');
  });

  testWidgets('the remote: rows end where they end, up through the filters',
      (tester) async {
    final a = await album(tester, count: 6, fresh: 0, hearts: {4});
    var settings = 0;
    await showPage(
        tester, FamilyAlbumScreen(album: a, onSettings: () => settings++));
    await press(tester, [left]);
    expect(lit(tester), 'Anna · today, First day at the beach!');
    await press(tester, [right, right, right, right]);
    expect(lit(tester), startsWith('Uncle Joe'));
    // Two photos in the second row: Down goes to its last one.
    await press(tester, [down]);
    final second = lit(tester);
    expect(second, startsWith('Anna · '));
    expect(second, isNot(contains('today')));
    await press(tester, [down, right]);
    expect(lit(tester), second);
    await press(tester, [up, up]);
    expect(lit(tester), 'Everyone');
    await press(tester, [right, right, right, right, right]);
    expect(lit(tester), 'Hearts');
    await press(tester, [ok]);
    await tester.pump();
    expect(find.text('1 photo on this TV'), findsOneWidget);
    expect(lit(tester), 'Hearts');
    await press(tester, [up]);
    expect(lit(tester), 'Start the show');
    await press(tester, [right, right]);
    expect(lit(tester), 'Settings');
    await press(tester, [ok]);
    expect(settings, 1);
    await press(tester, [down]);
    expect(lit(tester), 'Hearts');
    await press(tester, [down]);
    expect(lit(tester), startsWith('Anna'));
  });

  testWidgets('never half a row, wherever the remote is', (tester) async {
    final a = await album(tester, count: 23, fresh: 0);
    for (final (size, text) in [
      (const Size(960, 540), 1.0),
      (const Size(960, 540), 1.6),
      (const Size(1280, 720), 1.0),
      (const Size(1920, 1080), 1.0),
      (const Size(844, 390), 1.0),
    ]) {
      await showPage(tester, FamilyAlbumScreen(album: a, onSettings: () {}),
          size: size, text: text);
      await tester.pump();
      final list = find.byType(ListView);
      for (var step = 0; step < 14; step++) {
        final view = tester.getRect(list);
        final tiles = [
          for (var i = 0; i < 23; i++)
            if (find.byKey(ValueKey(photoId(i))).evaluate().isNotEmpty)
              tester.getRect(find.byKey(ValueKey(photoId(i)))),
        ];
        final whole = tiles.where((r) =>
            r.top >= view.top - 0.1 && r.bottom - 6 <= view.bottom + 0.1);
        expect(whole, isNotEmpty, reason: '$size $text step $step');
        // The ring's room around a photo is empty: what counts is inside it.
        for (final r in tiles.map((r) => r.deflate(6))) {
          final seen = r.intersect(view);
          expect(seen.height <= 0.6 || (seen.height - r.height).abs() < 0.6,
              isTrue,
              reason: '$size $text step $step: $r in $view');
        }
        await press(tester, [step < 7 ? down : up]);
        await tester.pump();
      }
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('a new photo on top leaves the remote on the same one',
      (tester) async {
    final a = await album(tester, fresh: 0);
    await showPage(tester, FamilyAlbumScreen(album: a));
    await press(tester, [right, right]);
    expect(lit(tester), startsWith('Mom · today'));
    await tester.runAsync(() => a.take(FamilyPhotoDelivery(
        id: 'photo-that-just-came-in',
        senderKey: 'key-Zoe',
        senderName: 'Zoe',
        sentAt: now,
        jpeg: samplePhoto(1))));
    await tester.pump();
    await tester.pump();
    expect(find.text('9 photos on this TV'), findsOneWidget);
    expect(lit(tester), startsWith('Mom · today'));
    // On the photo and as a filter.
    expect(find.text('Zoe'), findsNWidgets(2));
  });

  testWidgets('two phones of one person are one filter; one person has none',
      (tester) async {
    final a = await album(tester, count: 2, names: const ['Anna']);
    await showPage(tester, FamilyAlbumScreen(album: a));
    expect(find.text('Everyone'), findsNothing);
    await tester.runAsync(() => a.take(FamilyPhotoDelivery(
        id: 'photo-from-the-other-phone',
        senderKey: 'another-key',
        senderName: 'anna ',
        sentAt: now,
        jpeg: samplePhoto(1))));
    await tester.pump();
    expect(find.text('Everyone'), findsNothing);
    await tester.runAsync(() => a.setHeart(photoId(0), true));
    await tester.pump();
    expect(find.text('Hearts'), findsOneWidget);
  });

  testWidgets('OK opens the photo, Back comes home to the last one looked at',
      (tester) async {
    final a = await album(tester);
    await showPage(tester, FamilyAlbumScreen(album: a));
    await press(tester, [ok]);
    await tester.pumpAndSettle();
    expect(find.byType(FamilyPhotoView), findsOneWidget);
    await press(tester, [right, right]);
    await settleImages(tester, rounds: 30);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(FamilyPhotoView), findsNothing);
    expect(lit(tester), startsWith('Mom · today'));
    expect(a.freshCount, 0);
  });

  testWidgets('Add pictures from phone: between the show and Settings',
      (tester) async {
    final a = await album(tester);
    var adds = 0;
    await showPage(tester,
        FamilyAlbumScreen(album: a, onAdd: () => adds++, onSettings: () {}));
    await press(tester, [up, up, right]);
    expect(lit(tester), 'Add pictures from phone');
    double middle(String text) => tester.getCenter(find.text(text)).dy;
    expect(middle('Settings'), closeTo(middle('Family photos'), 6),
        reason: 'one line, as long as it fits');
    await press(tester, [ok]);
    expect(adds, 1);
    await press(tester, [right, right]);
    expect(lit(tester), 'Settings');
    await shot(tester, 'album_add');
    // Nothing there yet: it is what the remote starts on.
    final none = (await tester.runAsync(() =>
        makeAlbum(Directory('${folder.path}/none'), count: 0, now: now)))!;
    await tester.pumpWidget(const SizedBox());
    await showPage(tester,
        FamilyAlbumScreen(album: none, onAdd: () => adds++, onSettings: () {}));
    expect(lit(tester), 'Add pictures from phone');
    expect(middle('Settings'), closeTo(middle('Family photos'), 6));
    await press(tester, [ok]);
    expect(adds, 2);
    await shot(tester, 'album_add_empty');
  });

  testWidgets('a Kids profile has no Settings and adds nothing',
      (tester) async {
    final a = await album(tester);
    await showPage(
        tester,
        FamilyAlbumScreen(
            album: a, onAdd: () {}, onSettings: () {}, kids: true));
    expect(find.text('Settings'), findsNothing);
    expect(find.text('Add pictures from phone'), findsNothing);
    expect(find.text('Start the show'), findsOneWidget);
  });

  testWidgets('an empty album says how the first one comes', (tester) async {
    final a = await album(tester, count: 0);
    var settings = 0;
    await showPage(
        tester, FamilyAlbumScreen(album: a, onSettings: () => settings++));
    expect(find.text('No photos yet'), findsOneWidget);
    expect(find.text('Start the show'), findsNothing);
    expect(lit(tester), 'Settings');
    await press(tester, [ok]);
    expect(settings, 1);
    await shot(tester, 'album_empty');
    await showPage(
        tester, FamilyAlbumScreen(album: a, onSettings: () {}, kids: true));
    expect(find.textContaining('Settings'), findsNothing);
  });

  testWidgets('it fits: phones, large text, long names, every look',
      (tester) async {
    final a = await album(tester, count: 14, hearts: {
      1,
      5
    }, names: const [
      'Anna',
      'Grandmother Wilhelmina from Rotterdam',
      'Uncle Joe',
      'Mom'
    ]);
    for (final (name, size, text, tv) in [
      ('album_phone', const Size(390, 844), 1.0, false),
      ('album_phone_large', const Size(360, 640), 2.0, false),
      ('album_sideways', const Size(844, 390), 1.3, false),
      ('album_large_text', const Size(960, 540), 1.6, true),
      ('album_computer', const Size(1600, 900), 1.0, true),
    ]) {
      await showPage(
          tester, FamilyAlbumScreen(album: a, onAdd: () {}, onSettings: () {}),
          size: size, text: text, tv: tv);
      await settleImages(tester, rounds: 14);
      expect(tester.takeException(), isNull, reason: name);
      await shot(tester, name);
      await tester.pumpWidget(const SizedBox());
    }
    for (final (name, set) in looks) {
      await showPage(tester, FamilyAlbumScreen(album: a, onSettings: () {}),
          set: set);
      await settleImages(tester, rounds: 3);
      await press(tester, [right]);
      expect(tester.takeException(), isNull, reason: name);
      await shot(tester, 'album_$name');
      await press(tester, [up]);
      await tester.pump();
      await shot(tester, 'album_${name}_filter');
      await tester.pumpWidget(const SizedBox());
    }
  });
}
