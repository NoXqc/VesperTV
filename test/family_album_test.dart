// Family photos (owner, 2026-12-23): the album on the TV. A photo is only
// ever on the sender's phone and here, so what comes in stays, a heart keeps
// it, and nothing that isn't a photo gets in.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/family_photos/family_album.dart';
import 'package:nox_iptv/services/family_photos/family_photo.dart';

/// The smallest thing with a JPEG's header: start, frame (its size), end.
Uint8List _jpeg({int width = 1920, int height = 1080, int length = 400}) {
  final b = BytesBuilder()
    ..add([0xff, 0xd8])
    ..add([0xff, 0xe0, 0, 4, 1, 2])
    ..add([0xff, 0xc0, 0, 11, 8])
    ..add([height >> 8, height & 255, width >> 8, width & 255])
    ..add([1, 1, 0x11, 0]);
  return (b..add(Uint8List(length - b.length))).toBytes();
}

String _id(int i) => 'photo-${'$i'.padLeft(12, '0')}';

FamilyPhotoDelivery _photo(int i,
        {String name = 'Anna',
        String words = '',
        Uint8List? jpeg,
        FamilyBatch? batch}) =>
    FamilyPhotoDelivery(
        id: _id(i),
        senderKey: 'key-$name',
        senderName: name,
        words: words,
        sentAt: DateTime(2026, 8, 1, 12, i),
        jpeg: jpeg ?? _jpeg(),
        batch: batch);

void main() {
  late Directory folder;
  FamilyAlbum album({int keep = 500}) =>
      FamilyAlbum(directory: folder, now: () => DateTime(2026, 9), keep: keep);
  List<String> ids(FamilyAlbum a) => [for (final p in a.photos) p.id];
  File file(int i) => File('${folder.path}/${_id(i)}.jpg');

  setUp(() async =>
      folder = await Directory.systemTemp.createTemp('family_album'));
  tearDown(() => folder.delete(recursive: true));

  test('a photo is saved, told once, and there after a restart', () async {
    final a = album();
    final told = <String>[];
    a.arrived.listen((p) => told.add(p.id));
    expect(await a.take(_photo(1, words: 'First day\nat the beach!')),
        FamilyPhotoResult.saved);
    // The answer was lost and the phone sends it again.
    expect(await a.take(_photo(1)), FamilyPhotoResult.duplicate);
    expect(await a.take(_photo(2, name: 'Grandpa')), FamilyPhotoResult.saved);
    await Future<void>.delayed(Duration.zero);
    expect(told, [_id(1), _id(2)]);
    expect(a.freshCount, 2);

    final b = album();
    await b.load();
    expect(ids(b), [_id(2), _id(1)]);
    expect(b.photos.last.words, 'First day at the beach!');
    expect((b.photos.last.width, b.photos.last.height), (1920, 1080));
    expect([for (final s in b.senders) s.name], ['Grandpa', 'Anna']);
    await b.seen(_id(2));
    await b.setHeart(_id(1), true); // looked at, then
    final c = album();
    await c.load();
    expect(c.freshCount, 0);
    expect(c.byId(_id(1))!.heart, isTrue);
  });

  test('what is not a photo stays out', () async {
    final a = album();
    Future<FamilyPhotoResult> bytes(Uint8List b) => a.take(_photo(1, jpeg: b));
    expect(await bytes(Uint8List.fromList('<html>'.codeUnits)),
        FamilyPhotoResult.failed);
    expect(await bytes(_jpeg(width: 9000)), FamilyPhotoResult.failed);
    expect(await bytes(_jpeg(length: FamilyAlbum.maxBytes + 1)),
        FamilyPhotoResult.failed);
    // An id is a file name here.
    expect(
        await a.take(FamilyPhotoDelivery(
            id: '../../shared_prefs/x',
            senderKey: 'k',
            senderName: 'n',
            sentAt: DateTime(2026),
            jpeg: _jpeg())),
        FamilyPhotoResult.failed);
    expect(a.isEmpty, isTrue);
    expect(folder.listSync(), isEmpty);
  });

  test('full: the oldest without a heart leave, with their files', () async {
    final a = album(keep: 3);
    for (var i = 1; i <= 3; i++) {
      await a.take(_photo(i));
    }
    await a.setHeart(_id(1), true);
    await a.take(_photo(4));
    expect(ids(a), [_id(4), _id(3), _id(1)]);
    expect(file(2).existsSync(), isFalse);
    expect(file(1).existsSync(), isTrue);
    await a.setKeep(1);
    expect(ids(a), [_id(1)]);
    expect(file(4).existsSync(), isFalse);
  });

  test('an album full of hearts still takes the new one', () async {
    final a = album(keep: 2);
    for (var i = 1; i <= 2; i++) {
      await a.take(_photo(i));
      await a.setHeart(_id(i), true);
    }
    expect(await a.take(_photo(3)), FamilyPhotoResult.saved);
    expect(ids(a), [_id(3), _id(2)]);
  });

  test('deleted = the file too; a file that vanished is not shown', () async {
    final a = album();
    for (var i = 1; i <= 3; i++) {
      await a.take(_photo(i));
    }
    await a.delete(_id(3));
    expect(file(3).existsSync(), isFalse);
    file(1).deleteSync();
    final b = album();
    await b.load();
    expect(ids(b), [_id(2)]);
  });

  test('a list that cannot be read is kept aside, not written over', () async {
    File('${folder.path}/album.json').writeAsStringSync('[{"id": "cut o');
    final a = album();
    await a.take(_photo(1));
    expect(ids(a), [_id(1)]);
    expect(File('${folder.path}/album.json.bad').existsSync(), isTrue);
  });

  test('a long name or an emoji is never cut in half', () async {
    final a = album();
    await a.take(_photo(1, name: 'A' * 60, words: '😀' * 200));
    final p = a.photos.single;
    expect(p.senderName.runes.length, 40);
    expect(p.words.runes.length, FamilyPhoto.maxWords);
    expect(p.words, endsWith('😀…'));
  });

  test('many at once push nothing out, unless the sender was told', () async {
    final a = album(keep: 3);
    await a.take(_photo(1));
    await a.take(_photo(2));
    const batch = FamilyBatch('batch-0000000001', 5);
    expect(await a.take(_photo(3, batch: batch)), FamilyPhotoResult.saved);
    expect((await a.room()).places, 0);
    expect(await a.take(_photo(4, batch: batch)), FamilyPhotoResult.full);
    expect(ids(a), [_id(3), _id(2), _id(1)]);
    expect(file(4).existsSync(), isFalse);
    const push = FamilyBatch('batch-0000000002', 5, push: true);
    expect(await a.take(_photo(4, batch: push)), FamilyPhotoResult.saved);
    expect(ids(a), [_id(4), _id(3), _id(2)]);
    // One photo on its own: as ever, the oldest leaves.
    expect(await a.take(_photo(5)), FamilyPhotoResult.saved);
    expect(ids(a), [_id(5), _id(4), _id(3)]);
  });

  test('a TV that runs out of storage: many at once stop in time', () async {
    var free = FamilyAlbum.spareBytes + 3 * FamilyAlbum.maxBytes + 5;
    final a = FamilyAlbum(directory: folder, freeBytes: () async => free);
    expect(await a.room(), (places: 3, lowStorage: true));
    free = FamilyAlbum.spareBytes - 1;
    for (final push in [true, false]) {
      final batch = FamilyBatch('batch-0000000001', 5, push: push);
      expect(await a.take(_photo(1, batch: batch)), FamilyPhotoResult.full);
    }
    free = -1; // unknown: the album's limit alone
    expect(await a.room(), (places: 500, lowStorage: false));
  });

  test('many at once: the pages are told now and then, not for each', () async {
    final a = album();
    await a.load();
    var told = 0;
    a.addListener(() => told++);
    const batch = FamilyBatch('batch-0000000001', 40);
    final sw = Stopwatch()..start();
    for (var i = 1; i <= 40; i++) {
      await a.take(_photo(i, batch: batch));
    }
    expect(told, lessThanOrEqualTo(2 + sw.elapsedMilliseconds ~/ 500));
    await Future<void>.delayed(const Duration(milliseconds: 600));
    final last = told;
    expect(last, greaterThan(0));
    // The last ones are never left out.
    expect(a.photos.length, 40);
    await a.take(_photo(41));
    expect(told, last + 1, reason: 'one on its own at once');
    // The list on disk is whole.
    final b = album();
    await b.load();
    expect(ids(b), ids(a));
  });

  test('photos that come together are all there', () async {
    final a = album();
    await Future.wait([for (var i = 1; i <= 12; i++) a.take(_photo(i))]);
    final b = album();
    await b.load();
    expect(b.photos.length, 12);
  });
}
