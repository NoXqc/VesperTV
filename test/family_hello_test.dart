// "Hey superstar, Anna sent you a photo." (owner, 2026-12-23): over whatever
// plays, never over another question, never taking a press meant for
// something else.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/screens/family_photos/family_hello.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/family_photos/family_album.dart';
import 'package:nox_iptv/services/family_photos/family_photo.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 1 x 1, a real one.
final _jpeg = Uint8List.fromList([
  0xff, 0xd8, 0xff, 0xe0, 0, 4, 1, 2, //
  0xff, 0xc0, 0, 11, 8, 0, 9, 0, 16, 1, 1, 0x11, 0, 0, 0,
]);

void main() {
  late Directory folder;
  late FamilyAlbum album;
  late AppPreferences prefs;
  late GlobalKey<NavigatorState> nav;
  late FamilyHello hello;
  late List<String> looked;
  var allowed = true, pressed = 0, n = 0;

  setUp(() async {
    SharedPreferences.setMockInitialValues({'layout_mode': 'tv'});
    final storage = StorageService();
    await storage.init();
    prefs = AppPreferences(storage);
    await prefs.init();
    folder = await Directory.systemTemp.createTemp('family_hello');
    album = FamilyAlbum(directory: folder);
    await album.load();
    nav = GlobalKey<NavigatorState>();
    looked = [];
    allowed = true;
    pressed = 0;
    hello = FamilyHello(
        navigatorKey: nav,
        allowed: () => allowed,
        lookNow: (p) => looked.add(p.id),
        album: album);
  });
  tearDown(() async {
    hello.dispose();
    prefs.dispose();
    try {
      await folder.delete(recursive: true);
    } catch (_) {
      // Windows: the picture on screen still holds its file.
    }
  });

  Future<void> pump(WidgetTester tester) {
    hello.attach(); // here: its timer is the test's
    return tester.pumpWidget(ChangeNotifierProvider<AppPreferences>.value(
        value: prefs,
        child: MaterialApp(
            navigatorKey: nav,
            home: Scaffold(
                body: Center(
                    child: TextButton(
                        autofocus: true,
                        onPressed: () => pressed++,
                        child: const Text('Channel')))))));
  }

  Future<String> arrives(WidgetTester tester,
      {String from = 'Anna', String words = '', FamilyBatch? batch}) async {
    final id = 'photo-${'${n++}'.padLeft(12, '0')}';
    final r = await tester.runAsync(() => album.take(FamilyPhotoDelivery(
        id: id,
        senderKey: from,
        senderName: from,
        words: words,
        sentAt: DateTime(2026, 8),
        batch: batch,
        jpeg: _jpeg)));
    expect(r, FamilyPhotoResult.saved);
    return id;
  }

  Future<void> looks(WidgetTester tester) async {
    await tester.pump(FamilyHello.every);
    await tester.pump(const Duration(milliseconds: 400));
  }

  final card = find.byType(FamilyHelloCard);

  testWidgets('says who, shows the words; Look now opens that photo',
      (tester) async {
    await pump(tester);
    final id = await arrives(tester, words: 'First day at the beach!');
    await looks(tester);
    expect(find.text('Anna sent you a photo.'), findsOneWidget);
    expect(find.text('“First day at the beach!”'), findsOneWidget);
    // An OK that was already on its way answers nothing.
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(card, findsOneWidget);
    await tester.pump(FamilyHello.deaf);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(card, findsNothing);
    expect(looked, [id]);
    expect(pressed, 0);
  });

  testWidgets('Later, and Back, leave it new and give the remote back',
      (tester) async {
    await pump(tester);
    await arrives(tester);
    await looks(tester);
    await tester.pump(FamilyHello.deaf);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(card, findsNothing);
    await arrives(tester);
    await looks(tester);
    expect(card, findsOneWidget);
    await nav.currentState!.maybePop();
    await tester.pumpAndSettle();
    expect(card, findsNothing);
    expect(looked, isEmpty);
    expect(album.freshCount, 2);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    expect(pressed, 1);
  });

  testWidgets('nobody answers: it leaves, once', (tester) async {
    await pump(tester);
    await arrives(tester);
    await looks(tester);
    expect(card, findsOneWidget);
    await tester.pump(FamilyHello.stays);
    await tester.pumpAndSettle();
    expect(card, findsNothing);
    await looks(tester);
    expect(card, findsNothing);
    expect(album.freshCount, 1);
  });

  testWidgets('waits for another question, for a profile, then says it once',
      (tester) async {
    await pump(tester);
    showDialog<void>(
        context: nav.currentContext!, builder: (_) => const Text('Ask'));
    await tester.pumpAndSettle();
    await arrives(tester);
    await arrives(tester);
    await arrives(tester, from: 'Grandpa');
    await looks(tester);
    expect(card, findsNothing);
    nav.currentState!.pop();
    allowed = false;
    await looks(tester);
    expect(card, findsNothing);
    allowed = true;
    await looks(tester);
    expect(find.text('Grandpa and Anna sent you 3 photos.'), findsOneWidget);
    await tester.pump(FamilyHello.stays);
    await tester.pumpAndSettle();
  });

  testWidgets('many at once: one pop-up, when the last one is there',
      (tester) async {
    await pump(tester);
    const batch = FamilyBatch('batch-0000000001', 6);
    for (var i = 0; i < 6; i++) {
      expect(card, findsNothing, reason: 'after $i');
      await arrives(tester, batch: batch);
      // Seconds apart: a phone on a slow Wi-Fi.
      if (i < 5) {
        await looks(tester);
        await looks(tester);
      }
    }
    await looks(tester);
    expect(find.text('Anna sent you 6 photos.'), findsOneWidget);
    await tester.pump(FamilyHello.stays);
    await tester.pumpAndSettle();
    await looks(tester);
    expect(card, findsNothing);
  });

  testWidgets('the phone is gone half way: what came is said, once',
      (tester) async {
    await pump(tester);
    const batch = FamilyBatch('batch-0000000001', 9);
    await arrives(tester, batch: batch);
    await arrives(tester, batch: batch);
    await tester.pump(const Duration(seconds: 28));
    expect(card, findsNothing);
    await tester.pump(const Duration(seconds: 6));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Anna sent you 2 photos.'), findsOneWidget);
    await tester.pump(FamilyHello.stays);
    await tester.pumpAndSettle();
  });

  testWidgets('added at this TV with its code: no pop-up at all',
      (tester) async {
    await pump(tester);
    const batch = FamilyBatch('batch-0000000001', 2, watched: true);
    await arrives(tester, batch: batch);
    await arrives(tester, batch: batch);
    await tester.pump(const Duration(minutes: 1));
    expect(card, findsNothing);
    expect(album.freshCount, 2, reason: 'new in the album all the same');
    // Somebody else's, meanwhile, is said.
    await arrives(tester, from: 'Mom');
    await looks(tester);
    expect(find.text('Mom sent you a photo.'), findsOneWidget);
    await tester.pump(FamilyHello.stays);
    await tester.pumpAndSettle();
  });

  testWidgets('looked at or deleted meanwhile: nothing to say', (tester) async {
    await pump(tester);
    allowed = false;
    final a = await arrives(tester), b = await arrives(tester);
    await tester.runAsync(() async {
      await album.seen(a);
      await album.delete(b);
    });
    allowed = true;
    await looks(tester);
    expect(card, findsNothing);
  });

  test('its lines', () {
    FamilyPhoto p(String name) => FamilyPhoto(
        id: 'photo-000000000000',
        senderKey: name,
        senderName: name,
        sentAt: DateTime(2026),
        receivedAt: DateTime(2026),
        width: 1,
        height: 1,
        bytes: 1);
    String line(List<String> names) =>
        FamilyHelloCard.line([for (final n in names) p(n)]);
    expect(line(['Anna']), 'Anna sent you a photo.');
    expect(line(['Anna', 'Anna']), 'Anna sent you 2 photos.');
    expect(line(['A', 'B', 'C', 'A']), '4 new photos from your family.');
    expect(FamilyHelloCard.greetings,
        contains(FamilyHelloCard.greetingFor(p('Anna'))));
  });
}
