// The Family photos pages in every language, at large text: nothing runs over
// its edge on a TV or on a small phone.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/screens/family_photos/family_album_screen.dart';
import 'package:nox_iptv/screens/family_photos/family_code_screen.dart';
import 'package:nox_iptv/screens/family_photos/family_photo_view.dart';
import 'package:nox_iptv/screens/family_photos/send_photo_screen.dart';
import 'package:nox_iptv/services/family_photos/family_post.dart';

import 'family_photos_fakes.dart';

void main() {
  late Directory folder;
  setUpAll(loadShotFonts);
  setUp(() => folder = Directory.systemTemp.createTempSync('family_words'));
  tearDown(() {
    imageCache.clear();
    try {
      folder.deleteSync(recursive: true);
    } catch (_) {}
  });

  for (final language in ['fr', 'es', 'it', 'el', 'de', 'pl', 'uk', 'pt']) {
    testWidgets(language, (tester) async {
      final a = (await tester.runAsync(() => makeAlbum(folder,
          count: 8,
          fresh: 2,
          hearts: {1},
          words: const ['', 'We were at the beach all day long, look at her!'],
          now: DateTime.now())))!;
      final file = File('${folder.path}/sent.jpg')
        ..writeAsBytesSync(samplePhoto(0));
      FakePost post() => FakePost(tvs: [
            for (final (i, reach) in FamilyTvReach.values.indexed)
              FamilyTv(key: '$i', name: 'Living room', reach: reach),
            const FamilyTv(
                key: 'new',
                name: 'Hotel',
                reach: FamilyTvReach.wifi,
                known: false),
          ], posted: [
            for (final (i, state) in FamilyPostState.values.indexed)
              FamilyPosted(
                  id: '$i',
                  photoId: '${i ~/ 2}',
                  tvKey: '0',
                  tvName: 'Living room',
                  sentAt: DateTime.now(),
                  state: state,
                  preview: file.path),
          ]);
      Future<void> page(String name, Widget page, Size size, double text,
          {bool tv = false}) async {
        await showPage(tester, page,
            size: size, text: text, language: language, tv: tv);
        await settleImages(tester, rounds: shots == null ? 1 : 8);
        expect(tester.takeException(), isNull, reason: '$language $name');
        await shot(tester, 'words_${language}_$name');
        await tester.pumpWidget(const SizedBox());
      }

      const tv = Size(960, 540), phone = Size(360, 640);
      Widget photo() => FamilyPhotoView(
          album: a, ids: [for (final p in a.photos) p.id], at: photoId(1));
      await page('album',
          FamilyAlbumScreen(album: a, onAdd: () {}, onSettings: () {}), tv, 1.6,
          tv: true);
      await page(
          'album_phone',
          FamilyAlbumScreen(album: a, onAdd: () {}, onSettings: () {}),
          phone,
          2);
      await page('photo', photo(), tv, 1.6, tv: true);
      await page('photo_phone', photo(), phone, 2);
      await page(
          'send', SendPhotoScreen(post: post()), const Size(360, 2400), 2);
      await page(
          'send_wide', SendPhotoScreen(post: post()), const Size(740, 1600), 2);
      await page('code', FamilyCodeScreen(post: post()), phone, 2);

      // The album's top is as high as it gets: still a whole row under it,
      // and the remote reaches it.
      await showPage(
          tester, FamilyAlbumScreen(album: a, onAdd: () {}, onSettings: () {}),
          text: 1.6, language: language);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      final view = tester.getRect(find.byType(ListView));
      final row =
          tester.getRect(find.byKey(ValueKey(photoId(0))).hitTestable().first);
      expect(row.bottom, lessThanOrEqualTo(view.bottom + 6.5));
    });
  }
}
