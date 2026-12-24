// One photo over the whole screen: the remote, hearts, Delete, and what a
// tall photo or a phone looks like.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/screens/family_photos/family_photo_view.dart';
import 'package:nox_iptv/screens/family_photos/family_picture.dart';
import 'package:nox_iptv/services/family_photos/family_album.dart';

import 'family_photos_fakes.dart';

final now = DateTime.now();

const left = LogicalKeyboardKey.arrowLeft,
    right = LogicalKeyboardKey.arrowRight,
    up = LogicalKeyboardKey.arrowUp,
    down = LogicalKeyboardKey.arrowDown,
    ok = LogicalKeyboardKey.select;

void main() {
  late Directory folder;
  final navigator = GlobalKey<NavigatorState>();
  setUpAll(loadShotFonts);
  setUp(() => folder = Directory.systemTemp.createTempSync('family_view'));
  tearDown(() {
    try {
      folder.deleteSync(recursive: true);
    } catch (_) {}
  });

  Future<FamilyAlbum> album(WidgetTester tester,
          {int count = 6, int fresh = 3, List<String>? words}) async =>
      (await tester.runAsync(() => makeAlbum(folder,
          count: count,
          fresh: fresh,
          words: words ?? const ['First day at the beach!', '', 'For you'],
          now: now)))!;

  /// Opens the page over an empty one; what it closed with lands in [closed].
  Future<List<String?>> open(WidgetTester tester, Route<String> route,
      {Size size = const Size(960, 540),
      double text = 1,
      bool tv = true,
      dynamic Function(dynamic)? set}) async {
    final closed = <String?>[];
    await showPage(tester, const Scaffold(body: SizedBox.expand()),
        navigator: navigator,
        size: size,
        text: text,
        tv: tv,
        set: set == null ? null : (p) => set(p));
    navigator.currentState!.push(route).then(closed.add);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await settleImages(tester);
    return closed;
  }

  Route<String> all(FamilyAlbum a, {int at = 0, bool kids = false}) =>
      FamilyPhotoView.route(
          album: a,
          ids: [for (final p in a.photos) p.id],
          at: a.photos[at].id,
          kids: kids);

  Future<void> press(WidgetTester tester, List<LogicalKeyboardKey> keys) async {
    for (final k in keys) {
      await tester.sendKeyEvent(k);
      await tester.pump();
    }
    await settleImages(tester, rounds: 12);
  }

  String lit(WidgetTester tester) => tester
      .widgetList<Semantics>(find.byType(Semantics))
      .where((s) => s.properties.focused == true)
      .map((s) => s.properties.label)
      .join('|');

  testWidgets('as drawn: words, who and when, which of how many',
      (tester) async {
    final a = await album(tester);
    await open(tester, all(a));
    expect(find.text('First day at the beach!'), findsOneWidget);
    expect(find.textContaining('From Anna · '), findsOneWidget);
    expect(find.textContaining('1 of 6'), findsOneWidget);
    expect(lit(tester), 'Send a heart');
    await shot(tester, 'photo');
  });

  testWidgets('arrows turn, stop at both ends; every one looked at is seen',
      (tester) async {
    final a = await album(tester);
    await open(tester, all(a));
    expect(a.freshCount, 2);
    await press(tester, [left]);
    expect(find.textContaining('1 of 6'), findsOneWidget);
    await press(tester, [right]);
    await press(tester, [right]);
    expect(find.textContaining('3 of 6'), findsOneWidget);
    expect(a.freshCount, 0);
    await press(tester, [right, right, right, right, right]);
    expect(find.textContaining('6 of 6'), findsOneWidget);
  });

  testWidgets('OK sends a heart and takes it back; Down is Album, Delete',
      (tester) async {
    final a = await album(tester);
    final closed = await open(tester, all(a, at: 1));
    final id = a.photos[1].id;
    await press(tester, [ok]);
    expect(a.byId(id)!.heart, isTrue);
    expect(lit(tester), 'Heart sent');
    await press(tester, [ok]);
    expect(a.byId(id)!.heart, isFalse);
    await press(tester, [down]);
    expect(lit(tester), 'Album');
    await press(tester, [right]);
    expect(lit(tester), 'Delete');
    await press(tester, [right]);
    expect(lit(tester), 'Delete');
    await press(tester, [up]);
    expect(lit(tester), 'Send a heart');
    expect(find.textContaining('2 of 6'), findsOneWidget);
    await press(tester, [down, ok]);
    await tester.pumpAndSettle();
    expect(closed, [id]);
  });

  testWidgets('Delete asks first, then the next photo is there',
      (tester) async {
    final a = await album(tester);
    await open(tester, all(a, at: 1));
    final gone = a.photos[1].id, next = a.photos[2].id;
    await press(tester, [down, right, ok]);
    await tester.pumpAndSettle();
    expect(find.text('Delete this photo?'), findsOneWidget);
    await shot(tester, 'photo_delete');
    // Cancel is where the remote is.
    await press(tester, [ok]);
    await tester.pumpAndSettle();
    expect(a.byId(gone), isNotNull);
    await press(tester, [ok]);
    await tester.pumpAndSettle();
    await press(tester, [down, ok]);
    await tester.pumpAndSettle();
    await settleImages(tester, rounds: 12);
    expect(a.byId(gone), isNull);
    expect(find.textContaining('2 of 5'), findsOneWidget);
    expect(a.byId(next)!.fresh, isFalse);
    expect(lit(tester), 'Send a heart');
  });

  testWidgets('the last one deleted closes the page', (tester) async {
    final a = await album(tester, count: 1);
    final closed = await open(tester, all(a));
    a.delete(a.photos.single.id);
    await settleImages(tester, rounds: 12);
    await tester.pumpAndSettle();
    expect(closed, [null]);
  });

  testWidgets('a Kids profile has no Delete', (tester) async {
    final a = await album(tester);
    await open(tester, all(a, kids: true));
    expect(find.text('Delete'), findsNothing);
    await press(tester, [down, right]);
    expect(lit(tester), 'Album');
  });

  testWidgets('Look now: only the new ones, and Album goes where it is told',
      (tester) async {
    final a = await album(tester);
    var albums = 0;
    final route = FamilyPhotoView.newOnes(a,
        at: a.photos[1].id, onAlbum: () => albums++)!;
    await open(tester, route);
    expect(find.textContaining('2 of 3 new'), findsOneWidget);
    await press(tester, [down, ok]);
    expect(albums, 1);
  });

  testWidgets('at most two pictures in memory, none after it closes',
      (tester) async {
    final a = await album(tester);
    await open(tester, all(a));
    var most = 0;
    for (var i = 0; i < 5; i++) {
      await tester.sendKeyEvent(right);
      for (var f = 0; f < 6; f++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 15)));
        await tester.pump(const Duration(milliseconds: 40));
        if (FamilyPicture.alive > most) most = FamilyPicture.alive;
      }
    }
    expect(most, 2);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await settleImages(tester);
    expect(FamilyPicture.alive, 0);
  });

  testWidgets('a tall photo is whole, over its own soft copy', (tester) async {
    final file = File('${folder.path}/tall.jpg');
    await tester.runAsync(() async {
      await file.writeAsBytes(samplePhoto(2));
      final tall = (await FamilyPicture.load(file,
          box: const Size(960, 540), crop: 0.17))!;
      expect(tall.ground, isNotNull);
      tall.dispose();
      await file.writeAsBytes(samplePhoto(0));
      final wide = (await FamilyPicture.load(file,
          box: const Size(960, 540), crop: 0.17))!;
      expect(wide.ground, isNull);
      wide.dispose();
    });
    final a = await album(tester);
    await open(tester, all(a, at: 2));
    await shot(tester, 'photo_tall');
  });

  testWidgets('it fits: phones, large text, long words, every look',
      (tester) async {
    final a = await album(tester, count: 4, fresh: 1, words: [
      'We were at the beach all day long and Emma found a shell that is bigger than her hand, look how proud she is!! xxx Grandma'
    ]);
    for (final (name, size, text, tv) in [
      ('photo_phone', const Size(390, 844), 1.0, false),
      ('photo_phone_large', const Size(360, 640), 2.0, false),
      ('photo_sideways', const Size(844, 390), 1.0, false),
      ('photo_large_text', const Size(960, 540), 1.6, true),
    ]) {
      await open(tester, all(a), size: size, text: text, tv: tv);
      expect(tester.takeException(), isNull, reason: name);
      await shot(tester, name);
      await tester.pumpWidget(const SizedBox());
    }
    for (final (name, set) in looks) {
      await open(tester, all(a, at: 1), set: (p) => set(p));
      expect(tester.takeException(), isNull, reason: name);
      await shot(tester, 'photo_$name');
      await tester.pumpWidget(const SizedBox());
    }
  });
}
