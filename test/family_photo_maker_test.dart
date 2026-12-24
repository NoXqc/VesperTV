// The photo that travels: upright, small, and nothing in it but the picture.
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:nox_iptv/screens/family_photos/family_photo_maker.dart';
import 'package:nox_iptv/services/family_photos/family_album.dart';

import 'family_photos_fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('family_maker'));
  tearDown(() => folder.deleteSync(recursive: true));

  Future<Uint8List?> make(List<int> bytes) {
    final f = File('${folder.path}/in')..writeAsBytesSync(bytes);
    return FamilyPhotoMaker.fromFile(f.path);
  }

  bool has(Uint8List jpeg, String text) =>
      String.fromCharCodes(jpeg).contains(text);

  test('a camera photo: 1920 on its long side, no place, no camera', () async {
    final photo = img.decodeJpg(makePhoto(4000, 3000))!;
    photo.exif.imageIfd['Make'] = 'SecretCamera';
    photo.exif.gpsIfd['GPSLatitudeRef'] = 'N';
    final camera = img.encodeJpg(photo);
    expect(has(camera, 'Exif'), isTrue);
    expect(has(camera, 'SecretCamera'), isTrue);
    final made = (await make(camera))!;
    final out = img.decodeJpg(made)!;
    expect((out.width, out.height), (1920, 1440));
    expect(has(made, 'Exif'), isFalse);
    expect(has(made, 'SecretCamera'), isFalse);
    expect(made.length, lessThanOrEqualTo(FamilyPhotoMaker.maxBytes));
  });

  test('held upright: turned the way it is seen', () async {
    // Red on the left, blue on the right, and the camera's note "turn it a
    // quarter clockwise": red is on top then.
    final photo = img.Image(width: 400, height: 200);
    img.fill(photo, color: img.ColorRgb8(20, 40, 220));
    img.fillRect(photo,
        x1: 0, y1: 0, x2: 199, y2: 199, color: img.ColorRgb8(220, 40, 20));
    photo.exif.imageIfd.orientation = 6;
    final out = img.decodeJpg((await make(img.encodeJpg(photo)))!)!;
    expect((out.width, out.height), (200, 400));
    final top = out.getPixel(100, 60), under = out.getPixel(100, 340);
    expect(top.r, greaterThan(180));
    expect(top.b, lessThan(80));
    expect(under.b, greaterThan(180));
    expect(under.r, lessThan(80));
  });

  test('a small one stays small', () async {
    final out = img.decodeJpg((await make(makePhoto(300, 500)))!)!;
    expect((out.width, out.height), (300, 500));
  });

  test('grain everywhere still fits', () async {
    final r = Random(1), photo = img.Image(width: 1920, height: 1920);
    for (final p in photo) {
      p
        ..r = r.nextInt(256)
        ..g = r.nextInt(256)
        ..b = r.nextInt(256);
    }
    final made = (await make(img.encodeJpg(photo, quality: 95)))!;
    expect(made.length, lessThanOrEqualTo(FamilyPhotoMaker.maxBytes));
    expect(FamilyPhotoMaker.maxBytes, lessThanOrEqualTo(FamilyAlbum.maxBytes));
    expect(img.decodeJpg(made), isNotNull);
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('a cut-out gets white paper', () async {
    final photo = img.Image(width: 80, height: 80, numChannels: 4);
    img.fill(photo, color: img.ColorRgba8(0, 0, 0, 0));
    img.fillRect(photo,
        x1: 0, y1: 0, x2: 39, y2: 79, color: img.ColorRgba8(200, 30, 30, 255));
    final out = img.decodeJpg((await make(img.encodePng(photo)))!)!;
    expect(out.getPixel(70, 40).g, greaterThan(245));
    expect(out.getPixel(10, 40).r, greaterThan(180));
    expect(out.getPixel(10, 40).g, lessThan(70));
  });

  test('not a photo: nothing', () async {
    expect(await make('this is a text'.codeUnits), isNull);
    expect(await make(const []), isNull);
    expect(await FamilyPhotoMaker.fromFile('${folder.path}/none'), isNull);
  });
}
