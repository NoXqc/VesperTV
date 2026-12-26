// Family photos > Add pictures from phone (owner, 2026-12-24: "someone could
// upload a bunch directly on their tv box"): the TV's page and what a phone's
// browser may do there, over real loopback sockets. The page's own script:
// family_photos_page.test.mjs.
import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nox_iptv/l10n/de.dart';
import 'package:nox_iptv/l10n/el.dart';
import 'package:nox_iptv/l10n/es.dart';
import 'package:nox_iptv/l10n/fr.dart';
import 'package:nox_iptv/l10n/it.dart';
import 'package:nox_iptv/l10n/l10n.dart';
import 'package:nox_iptv/l10n/pl.dart';
import 'package:nox_iptv/l10n/pt.dart';
import 'package:nox_iptv/l10n/uk.dart';
import 'package:nox_iptv/services/family_photos/family_album.dart';
import 'package:nox_iptv/services/family_photos/family_photo.dart';
import 'package:nox_iptv/services/family_photos/family_post.dart';
import 'package:nox_iptv/services/family_photos/transport/family_door.dart';
import 'package:nox_iptv/services/family_photos/transport/family_notes.dart';
import 'package:nox_iptv/services/family_photos/transport/family_relay.dart';
import 'package:nox_iptv/services/family_photos/transport/family_visit_host.dart';
import 'package:nox_iptv/services/family_photos/transport/family_visit_page.dart';
import 'package:nox_iptv/services/family_photos/transport/family_wire.dart';
import 'package:nox_iptv/services/play_on_tv/play_on_tv_protocol.dart';
import 'package:nox_iptv/services/play_on_tv/play_on_tv_receiver.dart';

/// Something with a JPEG's header, [width] x [height].
Uint8List jpeg([int bytes = 3000, int width = 1920, int height = 1080]) =>
    Uint8List(bytes)
      ..setAll(0, [0xff, 0xd8, 0xff, 0xc0, 0, 11, 8])
      ..setAll(7, [height >> 8, height & 255, width >> 8, width & 255])
      ..setAll(11, [1, 1, 17, 0]);

String photoId(int i) => 'web-photo-${'$i'.padLeft(12, '0')}';
const batchId = 'web-batch-000001';

/// A phone's browser with the QR code's link.
class _Browser {
  _Browser(String link)
      : page = Uri.parse(link).removeFragment(),
        key = decodePlayOnTvB64(Uri.parse(link).fragment)!;
  final Uri page;
  List<int> key;

  Future<http.Response> say(String what, Map<String, Object?> words,
      [Uint8List? photo]) async {
    final said = utf8.encode(jsonEncode(words));
    final box = await Chacha20.poly1305Aead().encrypt(
      [said.length >> 8, said.length & 255, ...said, ...?photo],
      secretKey: SecretKey(key),
      aad: utf8.encode('vtv-photo/add/${page.pathSegments.last}/$what'),
    );
    return http.post(page.replace(path: '${page.path}/$what'),
        body: box.concatenation());
  }

  /// Photo [i] of [of]; what the TV said to it.
  Future<Map<String, Object?>> send(int i, int of,
      {String name = 'Anna', Uint8List? photo, String batch = batchId}) async {
    final res = await say(
        'photo',
        {
          'i': photoId(i),
          'n': name,
          's': 'browser-of-$name-0000',
          'b': batch,
          'c': of,
          'l': of - i - 1,
          'x': 0,
        },
        photo ?? jpeg());
    expect(res.statusCode, 200, reason: 'photo $i');
    return (jsonDecode(res.body) as Map).cast();
  }
}

void main() {
  late Directory disk;
  late FamilyAlbum album;
  late FamilyDoor door;
  late PlayOnTvReceiver receiver;
  late DateTime now;
  var on = true, free = -1;
  final relayed = <String>[], log = <String>[];
  final print = debugPrint;

  setUp(() async {
    HttpOverrides.global = null;
    L10n.code = 'en';
    disk = Directory.systemTemp.createTempSync('vesper-visit-');
    now = DateTime(2026, 12, 24, 20);
    on = true;
    free = -1;
    relayed.clear();
    log.clear();
    debugPrint = (String? line, {int? wrapWidth}) => log.add(line ?? '');
    album = FamilyAlbum(
        directory: Directory('${disk.path}/album'),
        now: () => now,
        freeBytes: () async => free);
    final identity = PlayOnTvIdentity.fromSeed('tv-1', List.filled(32, 7));
    door = FamilyDoor(now: () => now)
      ..askAllow = ((_) async => fail('the TV asked about a phone'))
      ..wire(FamilyDoorNeeds(
        notes: _Notes(),
        album: album,
        enabled: () => on,
        identity: () => identity,
        name: () => 'Living room',
        accesses: () async => const [],
        relay: FamilyRelay(client: MockClient((r) async {
          relayed.add(r.url.path);
          return http.Response('', 503);
        })),
        address: () async =>
            receiver.running ? (host: '127.0.0.1', port: receiver.port!) : null,
        page: () async => FamilyVisitPage.pageIn(
            File('assets/pair/photos.html').readAsStringSync(), tr, L10n.code),
      ));
    receiver = PlayOnTvReceiver(
      identity: () => identity,
      name: () => 'Living room',
      trust: _Trust(),
      syncAccess: () async => null,
      handler: (m, {required via}) async =>
          const PlayOnTvAnswer(PlayOnTvResult.playing),
      askAllow: (_) async => fail('Play on TV asked'),
      appHeaders: const {},
      discoveryPort: 0,
      httpPort: 0,
      bindAddress: InternetAddress.loopbackIPv4,
      log: (_) {},
    )
      ..photos = door
      // Play on TV itself is off: photos alone open the server.
      ..playing = () => false;
    await receiver.start();
  });

  tearDown(() async {
    door.closeVisit();
    await receiver.stop();
    debugPrint = print;
    L10n.code = 'en';
    disk.deleteSync(recursive: true);
  });

  Future<_Browser> visit() async {
    await door.openVisit();
    expect(door.visit.value!.stage, FamilyVisitStage.open);
    return _Browser(door.visit.value!.link);
  }

  test('the page is there while the TV shows its code, and only then',
      () async {
    final b = await visit();
    expect(b.key, hasLength(32));
    var res = await http.get(b.page);
    expect(res.statusCode, 200);
    expect(res.headers['content-type'], contains('text/html'));
    // Nothing from anywhere else, and no form that sends anything itself.
    expect(res.headers['content-security-policy'], contains("default-src"));
    expect(res.body, contains('type="file"'));
    expect(
        res.body, isNot(contains(Uri.parse(door.visit.value!.link).fragment)),
        reason: 'the key is only in the QR code');
    // Another visit's address, and one with more behind it.
    expect(
        (await http.get(b.page.replace(path: '${kFamilyVisitPath}other')))
            .statusCode,
        410);
    expect(
        (await http.get(b.page.replace(path: '${b.page.path}/hello')))
            .statusCode,
        404);
    expect((await http.delete(b.page)).statusCode, 405);

    door.closeVisit();
    expect(door.visit.value, isNull);
    res = await http.get(b.page);
    expect(res.statusCode, 410);
    expect(res.body, contains('This code has ended'));
    expect((await b.say('hello', {})).statusCode, 410);
    expect((await b.say('photo', {'i': photoId(1)}, jpeg())).statusCode, 410);
    expect(album.isEmpty, isTrue);
  });

  test('Family photos off: no page, no route, and an open one ends', () async {
    final b = await visit();
    on = false;
    await door.enabledChanged();
    expect(door.visit.value, isNull);
    // Without photos nothing keeps the server: Play on TV is off too.
    expect((await http.get(b.page)).statusCode, 404);
    expect((await b.say('hello', {})).statusCode, 404);
    await door.openVisit();
    expect(door.visit.value!.stage, FamilyVisitStage.offline);
    expect((await http.get(b.page)).statusCode, 404);
  });

  test('a bunch: all there, in order, counted; nothing leaves the Wi-Fi',
      () async {
    final b = await visit();
    final seen = <(int, int)>[];
    door.visit.addListener(() {
      final v = door.visit.value!;
      seen.add((v.added, v.coming));
    });
    final told = <FamilyPhoto>[];
    album.arrived.listen(told.add);
    final hello = await b.say('hello', {});
    expect(jsonDecode(hello.body), {'tv': 'Living room', 'room': 500});
    for (var i = 0; i < 30; i++) {
      final said = await b.send(i, 30);
      expect((said['r'], said['room']), ('saved', 500 - i - 1));
    }
    expect(album.photos, hasLength(30));
    expect(album.photos.first.id, photoId(29));
    expect({for (final p in album.photos) p.senderName}, {'Anna'});
    expect(album.freshCount, 30, reason: 'new in the album');
    expect(album.senders.single.key, 'web:browser-of-Anna-0000');
    expect(seen, containsAllInOrder([(1, 29), (15, 15), (30, 0)]));
    await Future<void>.delayed(Duration.zero);
    expect(told, hasLength(30));
    expect(told.every((p) => p.batch!.watched), isTrue,
        reason: 'the TV that shows the code has no pop-up');
    expect(relayed, isEmpty);
    final text = log.join('\n');
    expect(text, isNot(contains('Anna')));
    expect(text, isNot(contains(b.page.pathSegments.last)));
  });

  test('sent again after a lost answer: once in the album', () async {
    final b = await visit();
    expect((await b.send(0, 2))['r'], 'saved');
    expect((await b.send(0, 2))['r'], 'duplicate');
    // Deleted on the TV meanwhile: it doesn't come back either.
    await album.delete(photoId(0));
    expect((await b.send(0, 2))['r'], 'duplicate');
    expect(album.isEmpty, isTrue);
    expect(door.visit.value!.added, 1);
  });

  test('without the code nobody sends: nothing said to them, nothing saved',
      () async {
    final b = await visit();
    final key = b.key;
    b.key = List.filled(32, 1);
    expect((await b.say('photo', {'i': photoId(1)}, jpeg())).statusCode, 403);
    expect((await b.say('hello', {})).statusCode, 403);
    final open = await http.post(b.page.replace(path: '${b.page.path}/photo'),
        body: jpeg());
    expect((open.statusCode, open.body), (403, ''));
    // The key of one visit doesn't open the next.
    await door.openVisit();
    final next = _Browser(door.visit.value!.link)..key = key;
    expect(next.page, isNot(b.page));
    expect((await next.say('hello', {})).statusCode, 403);
    expect((await http.get(b.page)).statusCode, 410);
    expect(album.isEmpty, isTrue);
    expect(door.visit.value!.added, 0);
  });

  test('what is no small photo stays out, and the next one goes on', () async {
    final b = await visit();
    expect((await b.send(0, 9, photo: jpeg(3000, 4000, 3000)))['r'], 'failed',
        reason: 'the TV never decodes a camera\'s photo');
    expect((await b.send(1, 9, photo: Uint8List(500)))['r'], 'failed');
    final large =
        await b.say('photo', {'i': photoId(2)}, jpeg(kFamilyMaxRequest + 1000));
    expect(large.statusCode, 413);
    // An id is a file name there.
    final res = await b.say(
        'photo', {'i': '../../shared_prefs/x', 'b': batchId, 'c': 1}, jpeg());
    expect(jsonDecode(res.body)['r'], 'failed');
    expect(
        jsonDecode((await b.say('photo', {'i': photoId(3)}, jpeg())).body)['r'],
        'failed',
        reason: 'only as one of a batch');
    expect(album.isEmpty, isTrue);
    expect((await b.send(4, 9))['r'], 'saved');
  });

  test('a full album: the rest stays on the phone, nothing is pushed out',
      () async {
    album.setKeep(3);
    await album.take(FamilyPhotoDelivery(
        id: photoId(900),
        senderKey: 'mom',
        senderName: 'Mom',
        sentAt: DateTime(2020),
        jpeg: jpeg()));
    final b = await visit();
    expect(door.visit.value!.room, 2);
    expect((await b.send(0, 4))['room'], 1);
    expect((await b.send(1, 4))['room'], 0);
    final said = await b.send(2, 4);
    expect((said['r'], said['room']), ('full', 0));
    expect({for (final p in album.photos) p.senderName}, {'Mom', 'Anna'});
    // More room, made on the TV: the page hears it by itself.
    await album.setKeep(100);
    door.visitRoomChanged();
    await _until(() => door.visit.value!.room == 97);
    expect(jsonDecode((await b.say('hello', {})).body)['room'], 97);
    expect((await b.send(2, 4))['r'], 'saved');
  });

  test('a TV low on storage takes what fits beside its own things', () async {
    free = FamilyAlbum.spareBytes + 2 * FamilyAlbum.maxBytes;
    final b = await visit();
    expect((door.visit.value!.room, door.visit.value!.lowStorage), (2, true));
    free = FamilyAlbum.spareBytes;
    final said = await b.send(0, 2);
    expect((said['r'], said['low']), ('full', true));
    expect(album.isEmpty, isTrue);
  });

  test('photos the phone couldn\'t read are told on the TV', () async {
    final b = await visit();
    await b.say('hello', {'b': batchId, 'c': 3, 'l': 0, 'x': 2});
    final v = door.visit.value!;
    expect((v.added, v.coming, v.missed), (0, 0, 2));
  });

  test('two phones at once', () async {
    final a = await visit();
    final b = _Browser(door.visit.value!.link);
    await Future.wait([
      () async {
        for (var i = 10; i < 15; i++) {
          await a.send(i, 15);
        }
      }(),
      () async {
        for (var i = 20; i < 25; i++) {
          await b.send(i, 25, name: 'Bo', batch: 'web-batch-000002');
        }
      }(),
    ]);
    await _until(() => album.photos.length == 10);
    expect({for (final s in album.senders) s.name}, {'Anna', 'Bo'});
  });

  test('the TV moved to another port: the code says the new one', () async {
    await visit();
    final before = door.visit.value!.link;
    await receiver.stop();
    await receiver.start();
    await _until(() =>
        Uri.parse(door.visit.value!.link).port == receiver.port &&
        door.visit.value!.link != before);
    expect(Uri.parse(door.visit.value!.link).path, Uri.parse(before).path,
        reason: 'the same visit');
  });

  test('a phone that stops is noticed; a code nobody uses ends', () async {
    final states = <FamilyVisit>[];
    final host = FamilyVisitHost(
      album: album,
      tvName: () => 'TV',
      address: () async => (host: '10.0.0.2', port: 5),
      show: states.add,
      now: () => now,
      life: const Duration(milliseconds: 300),
      patience: const Duration(milliseconds: 60),
    );
    await host.open();
    Future<(int, Map<String, Object?>?)> hello(int left) async {
      final said =
          utf8.encode(jsonEncode({'b': batchId, 'c': 9, 'l': left, 'x': 0}));
      final box = await Chacha20.poly1305Aead().encrypt(
          [0, said.length, ...said],
          secretKey: SecretKey(host.key),
          aad: utf8.encode(FamilyAad.visit(host.id, 'hello')));
      return host.answer('hello', box.concatenation());
    }

    await hello(8);
    expect((states.last.coming, states.last.stalled), (8, false));
    await _until(() => states.last.stalled);
    await hello(7);
    expect(states.last.stalled, isFalse, reason: 'it is back');
    await _until(() => states.last.stage == FamilyVisitStage.over);
    expect(states.last.coming, 0);
    expect((await hello(6)).$1, 410);
    host.close();
  });

  test('its words: all listed, all translated', () {
    final html = File('assets/pair/photos.html').readAsStringSync();
    final script = html.substring(html.indexOf('<script>'));
    final used = <String>{};
    for (final m in RegExp(r'''\bt\((?:'((?:[^'\\]|\\.)+)'|"([^"]+)")''')
        .allMatches(script)) {
      used.add(m[1] ?? m[2]!);
    }
    for (final m in RegExp(
            r'''\btp\([^,]+,\s*(?:'([^']+)'|"([^"]+)"),\s*(?:'([^']+)'|"([^"]+)")\)''')
        .allMatches(script)) {
      used
        ..add(m[1] ?? m[2]!)
        ..add(m[3] ?? m[4]!);
    }
    final listed = {
      for (final s in FamilyVisitPage.strings)
        if (!s.contains('#')) s,
    };
    expect(used, listed);
    for (final (code, map) in [
      ('fr', kFr),
      ('es', kEs),
      ('it', kIt),
      ('el', kEl),
      ('de', kDe),
      ('pl', kPl),
      ('uk', kUk),
      ('pt', kPt),
    ]) {
      for (final s in FamilyVisitPage.strings) {
        final needed = !s.endsWith('#few') || const {'pl', 'uk'}.contains(code);
        if (needed) expect(map[s], isNotNull, reason: '$code: $s');
      }
    }
    L10n.code = 'de';
    final page = FamilyVisitPage.pageIn(html, tr, 'de');
    expect(page, contains('"Choose photos":"Fotos auswählen"'));
    expect(page, contains('const LANG = "de"'));
    // No text can end the script it stands in.
    expect(FamilyVisitPage.pageIn(html, (s) => '</script>$s', 'de'),
        isNot(contains('</script>Your')));
  });
}

Future<void> _until(bool Function() done) async {
  final sw = Stopwatch()..start();
  while (!done()) {
    if (sw.elapsed > const Duration(seconds: 15)) fail('it never happened');
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

class _Notes implements FamilyNotes {
  final map = <String, String>{};
  @override
  String? read(String name) => map[name];
  @override
  Future<void> write(String name, String? value) async =>
      value == null ? map.remove(name) : map[name] = value;
}

class _Trust implements PlayOnTvTrust {
  @override
  List<PlayOnTvAllowed> load() => const [];
  @override
  Future<void> save(List<PlayOnTvAllowed> allowed) async {}
}
