// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nox_iptv/services/family_photos/family_album.dart';
import 'package:nox_iptv/services/family_photos/family_photo.dart';
import 'package:nox_iptv/services/family_photos/family_post.dart';
import 'package:nox_iptv/services/family_photos/transport/family_door.dart';
import 'package:nox_iptv/services/family_photos/transport/family_notes.dart';
import 'package:nox_iptv/services/family_photos/transport/family_post_service.dart';
import 'package:nox_iptv/services/family_photos/transport/family_relay.dart';
import 'package:nox_iptv/services/family_photos/transport/family_wire.dart';
import 'package:nox_iptv/services/play_on_tv/play_on_tv_protocol.dart';
import 'package:nox_iptv/services/play_on_tv/play_on_tv_receiver.dart';
import 'package:nox_iptv/services/play_on_tv/play_on_tv_sender.dart';

/// Family photos from a phone to a TV: real loopback sockets for the Wi-Fi
/// (the TV's server, the UDP probe), a made-up relay for everywhere else.
void main() {
  final homeSecret = List<int>.generate(16, (i) => i * 3);
  final otherSecret = List<int>.generate(16, (i) => 255 - i);

  Future<PlayOnTvSyncAccess> access(List<int> secret, String device) async =>
      PlayOnTvSyncAccess(
          syncId: 'sync-${secret.first}',
          token: 'token',
          deviceId: device,
          keys: await PlayOnTvSyncKeys.fromSecret(secret));

  late Directory disk;
  late _Relay relay;
  late DateTime now;
  final log = <String>[];
  final print = debugPrint;

  setUp(() {
    HttpOverrides.global = null;
    disk = Directory.systemTemp.createTempSync('vesper-family-');
    relay = _Relay();
    now = DateTime(2026, 12, 23, 20);
    log.clear();
    debugPrint = (String? line, {int? wrapWidth}) => log.add(line ?? '');
  });

  /// Nothing happens at the very same moment.
  DateTime clock() => now = now.add(const Duration(milliseconds: 1));

  final open = <Future<void> Function()>[];
  tearDown(() async {
    for (final close in open.reversed) {
      await close();
    }
    open.clear();
    relay.close();
    debugPrint = print;
    try {
      disk.deleteSync(recursive: true);
    } catch (_) {}
  });

  Future<_Tv> tv(
      {String name = 'Living room',
      int seed = 7,
      List<PlayOnTvSyncAccess> syncs = const [],
      bool playing = true,
      bool listening = true}) async {
    final t = _Tv(name, seed, syncs, relay, clock, disk)..playing = playing;
    await t.start(listening: listening);
    open.add(t.stop);
    return t;
  }

  _Phone phone(
      {String name = 'Anna',
      int seed = 9,
      List<PlayOnTvSyncAccess> syncs = const [],
      List<PlayOnTvSyncedDevice> devices = const [],
      required List<_Tv> near}) {
    final p = _Phone(name, seed, syncs, devices, near, relay, clock, disk);
    open.add(() async => p.post.hidden());
    return p;
  }

  group('on the Wi-Fi', () {
    test('a phone of the same sync sends at once, both ways are sealed',
        () async {
      final home = await access(homeSecret, 'tv-device-0001');
      final t = await tv(syncs: [home]);
      final p = phone(
          syncs: [await access(homeSecret, 'phone-device-01')], near: [t]);
      await p.post.lookForTvs();
      final found = p.post.tvs.single;
      expect((found.name, found.reach, found.own, found.known),
          ('Living room', FamilyTvReach.wifi, true, true));

      await p.post
          .send(_photo(400000), words: 'At the beach!\n', to: [found.key]);
      await p.settled();
      expect(p.post.posted.single.state, FamilyPostState.arrived);
      expect(t.asked, isEmpty);
      final got = t.album.photos.single;
      expect((got.senderName, got.words, got.bytes),
          ('Anna', 'At the beach!', 400000));
      expect(got.senderKey, p.identity.publicKeyText);
      expect(t.door.senders.single.own, isTrue);
      expect(File(p.post.posted.single.preview).existsSync(), isTrue);

      // The page alone brought the TV's card (its place on the relay).
      expect(jsonDecode(p.notes.map['tvs']!)[0]['a'], t.place);
      // Nothing personal in the log.
      final text = log.join('\n');
      for (final secret in [
        'Anna',
        'beach',
        'Living',
        t.place,
        got.senderKey
      ]) {
        expect(text, isNot(contains(secret)));
      }
      expect(text, contains('FamilyPhotos: a photo over the Wi-Fi'));
    });

    test('many at once: room first, nothing pushed out unasked', () async {
      final t = await tv(syncs: [await access(homeSecret, 'tv-device-0001')]);
      final mine = [await access(homeSecret, 'phone-device-01')];
      final p = phone(syncs: mine, near: [t]);
      await t.album.setKeep(4);
      await p.post.lookForTvs();
      final to = [p.post.tvs.single.key];
      for (final words in ['old 1', 'old 2']) {
        await p.post.send(_photo(3000), words: words, to: to);
        await p.settled();
      }
      expect(await p.post.roomOn(to), {to.single: 2});
      expect(await p.post.roomOn(['nobody']), isEmpty);

      const batch = FamilyBatch('batch-of-four-0001', 4);
      for (var i = 0; i < 4; i++) {
        await p.post.send(_photo(3000 + i), to: to, batch: batch);
      }
      await p.settled();
      List<String> old() => [
            for (final p in t.album.photos)
              if (p.words.isNotEmpty) p.words,
          ];
      expect(t.album.photos, hasLength(4));
      expect(old(), ['old 2', 'old 1'], reason: 'nobody said they may go');
      Map<FamilyPostState, int> states(FamilyPost post) => {
            for (final s in FamilyPostState.values)
              if (post.posted.where((e) => e.batch != null && e.state == s)
                  case final some when some.isNotEmpty)
                s: some.length,
          };
      expect(states(p.post),
          {FamilyPostState.arrived: 2, FamilyPostState.full: 2});
      expect({for (final e in p.post.posted) e.batch}, {batch.id, null});

      // The app starts again, the TV has more room, Try again: all there.
      final q = phone(syncs: mine, near: [t]);
      await q.post.lookForTvs();
      expect(states(q.post),
          {FamilyPostState.arrived: 2, FamilyPostState.full: 2});
      await t.album.setKeep(100);
      await q.post.retry();
      await q.settled();
      expect(states(q.post), {FamilyPostState.arrived: 4});
      expect(t.album.photos, hasLength(6));

      // "Send all": the oldest leave, as with one photo.
      await t.album.setKeep(6);
      const all = FamilyBatch('batch-of-two-00001', 2, push: true);
      for (var i = 0; i < 2; i++) {
        await q.post.send(_photo(5000 + i), to: to, batch: all);
      }
      await q.settled();
      expect(t.album.photos, hasLength(6));
      expect(old(), isEmpty);
      expect(q.post.posted.where((e) => e.state != FamilyPostState.arrived),
          isEmpty);
    });

    test('how much fits is not asked where it would ask the viewer', () async {
      final t = await tv();
      final p = phone(near: [t]);
      await p.post.lookForTvs();
      final key = p.post.tvs.single.key;
      expect(p.post.tvs.single.known, isFalse);
      expect(await p.post.roomOn([key]), isEmpty);
      expect(t.asked, isEmpty);
    });

    test('anyone else is asked for once; being allowed to play is no yes',
        () async {
      final t = await tv(syncs: [await access(homeSecret, 'tv-device-0001')]);
      t.playAllowed.add(PlayOnTvAllowed(
          key: (await PlayOnTvIdentity.fromSeed('p', List.filled(32, 9)))
              .publicKeyText,
          name: 'Anna',
          since: now));
      final p = phone(
          syncs: [await access(otherSecret, 'phone-device-02')], near: [t]);
      t.answer = true;
      await p.post.lookForTvs();
      expect(p.post.tvs.single.known, isFalse);
      expect(t.asked, isEmpty, reason: 'looking never asks');
      final key = p.post.tvs.single.key;
      await p.post.send(_photo(), to: [key]);
      await p.settled();
      expect(t.asked, ['Anna']);
      expect(p.post.posted.single.state, FamilyPostState.arrived);
      expect((p.post.tvs.single.known, p.post.tvs.single.own), (true, false));
      await p.post.send(_photo(), to: [key]);
      await p.settled();
      expect(t.asked, hasLength(1));
      expect(t.album.photos, hasLength(2));
      expect(t.door.senders.single.own, isFalse);
    });

    test('no = refused, not asked again for 10 minutes, then asked', () async {
      final t = await tv();
      final p = phone(near: [t]);
      t.answer = false;
      await p.post.lookForTvs();
      final key = p.post.tvs.single.key;
      await p.post.send(_photo(), to: [key]);
      await p.post.send(_photo(), to: [key]);
      await p.settled();
      expect(p.post.posted.map((e) => e.state),
          everyElement(FamilyPostState.refused));
      expect(t.asked, hasLength(1));
      await p.post.retry();
      await p.settled();
      expect(t.asked, hasLength(1));
      now = now.add(const Duration(minutes: 11));
      t.answer = true;
      await p.post.retry();
      await p.settled();
      expect(t.asked, hasLength(2));
      expect(t.album.photos, hasLength(2));
    });

    test('nobody answers, another question, no profile yet: it waits',
        () async {
      final t = await tv();
      final p = phone(near: [t]);
      await p.post.lookForTvs();
      final key = p.post.tvs.single.key;
      Future<FamilyPostState> tried() async {
        await p.post.retry();
        await p.settled();
        return p.post.posted.single.state;
      }

      t.ready = false;
      await p.post.send(_photo(), to: [key]);
      await p.settled();
      expect(t.asked, isEmpty);
      expect(p.post.posted.single.state, FamilyPostState.waiting);
      t.ready = true;
      t.otherQuestion = true;
      expect(await tried(), FamilyPostState.waiting);
      expect(t.asked, isEmpty);
      t.otherQuestion = false;
      t.answer = null;
      expect(await tried(), FamilyPostState.waiting);
      expect(t.asked, hasLength(1));
      t.answer = true;
      expect(await tried(), FamilyPostState.arrived);
    });

    test('the phone says "asking" while the TV asks', () async {
      final t = await tv();
      final p = phone(near: [t]);
      final yes = t.pending = Completer<bool?>();
      await p.post.lookForTvs();
      await p.post.send(_photo(), to: [p.post.tvs.single.key]);
      await _until(() => p.post.posted.single.state == FamilyPostState.asking);
      expect(t.door.asking, isTrue);
      yes.complete(true);
      await p.settled();
      expect(p.post.posted.single.state, FamilyPostState.arrived);
    });

    test('five questions in 10 minutes at most', () async {
      final t = await tv();
      t.answer = false;
      for (var i = 0; i < 7; i++) {
        final p = phone(seed: 20 + i, near: [t]);
        await p.post.lookForTvs();
        await p.post.send(_photo(), to: [p.post.tvs.single.key]);
        await p.settled();
      }
      expect(t.asked, hasLength(5));
    });

    test('taken off the list: refused, own or not, until a code', () async {
      final t = await tv(syncs: [await access(homeSecret, 'tv-device-0001')]);
      final own = phone(
          syncs: [await access(homeSecret, 'phone-device-01')], near: [t]);
      final friend = phone(name: 'Bo', seed: 11, near: [t]);
      t.answer = true;
      for (final p in [own, friend]) {
        await p.post.lookForTvs();
        await p.post.send(_photo(), to: [p.post.tvs.single.key]);
        await p.settled();
      }
      expect(t.door.senders.map((s) => s.name), ['Anna', 'Bo'],
          reason: 'own devices first');
      expect(t.asked, ['Bo']);
      for (final s in [...t.door.senders]) {
        await t.door.remove(s.key);
      }
      expect(t.door.senders, isEmpty);
      // Also after the TV started again.
      await t.restart();
      for (final p in [own, friend]) {
        await p.post.send(_photo(), to: [p.post.tvs.single.key]);
        await p.settled();
        expect(p.post.posted.first.state, FamilyPostState.refused);
        await p.post.lookForTvs();
      }
      expect(t.asked, ['Bo']);
      expect(t.door.senders, isEmpty, reason: 'looking lets nobody back in');
      expect(t.album.photos, hasLength(2), reason: 'their photos stay');

      // A code lets one in again, and what was refused goes.
      await t.door.openInvite();
      final joined = own.post.join(t.door.invite.value!.code);
      await _until(
          () => t.door.invite.value?.stage == FamilyInviteStage.asking);
      await t.door.answerInvite(true);
      expect(await joined, FamilyJoinResult.joined);
      await own.settled();
      expect(own.post.posted.map((e) => e.state),
          everyElement(FamilyPostState.arrived));
    });

    test('a copied message, a made-up challenge, another TV: nothing',
        () async {
      final home = await access(homeSecret, 'tv-device-0001');
      final t = await tv(syncs: [home]);
      final base = 'http://127.0.0.1:${t.port}$kFamilyPhotosPath';
      final me = await PlayOnTvIdentity.fromSeed('p', List.filled(32, 9));
      final bodyKey = familyRandom(32);
      final photoId = randomPlayOnTvId();
      Future<Uint8List> message(String challenge,
              {String tvId = 'tv-7'}) async =>
          FamilyEnvelope(
            open: {
              'm': 'sync',
              'c': challenge,
              's': home.keys.tagFor('tv-7'),
            },
            letter: await sealFamilyJson(
                home.keys.key,
                FamilyLetter(
                        kind: FamilyLetterKind.photo,
                        senderKey: me.publicKeyText,
                        senderName: 'Anna',
                        photoId: photoId,
                        sentAt: 1,
                        bodyKey: bodyKey)
                    .toJson(),
                FamilyAad.lan('sync', tvId, challenge)),
            photo: await sealFamilyPhoto(bodyKey, _photo(), photoId),
          ).pack();
      Future<String> hello() async =>
          jsonDecode((await http.get(Uri.parse('${base}hello'))).body)['c'];
      Future<int> post(List<int> body) async =>
          (await http.post(Uri.parse('${base}send'), body: body)).statusCode;

      final c = await hello();
      final body = await message(c);
      expect(await post(body), 200);
      expect(await post(body), 409, reason: 'each challenge is good once');
      expect(await post(await message('made-up-challenge-1')), 409);
      expect(await post(await message(await hello(), tvId: 'tv-8')), 403);
      expect(await post(utf8.encode('hello')), 400);
      expect(await post(Uint8List(kFamilyMaxRequest + 1)), 413);
      final old = await hello();
      now = now.add(const Duration(minutes: 2));
      expect(await post(await message(old)), 409);
      expect(t.album.photos, hasLength(1));

      // Deleted on the TV: the same photo again is known, and stays gone.
      await t.album.delete(photoId);
      expect(await post(await message(await hello())), 200);
      expect(t.album.photos, isEmpty);
    });

    test('Play on TV off: photos come, nothing else answers', () async {
      final t = await tv(playing: false);
      final base = 'http://127.0.0.1:${t.port}';
      expect(
          (await http.get(Uri.parse('$base/vtv-play/hello'))).statusCode, 404);
      expect(
          (await http.get(Uri.parse('$base${kFamilyPhotosPath}hello')))
              .statusCode,
          200);
      final p = phone(near: [t]);
      expect(await p.probe(PlayOnTvBeacon.playProbe), isEmpty,
          reason: 'not in Play on TV\'s list');
      t.answer = true;
      await p.post.lookForTvs();
      await p.post.send(_photo(), to: [p.post.tvs.single.key]);
      await p.settled();
      expect(t.album.photos, hasLength(1));
    });

    test('Family photos off: Play on TV answers, photos don\'t', () async {
      final t = await tv();
      t.on = false;
      final base = 'http://127.0.0.1:${t.port}';
      expect(
          (await http.get(Uri.parse('$base/vtv-play/hello'))).statusCode, 200);
      expect(
          (await http.get(Uri.parse('$base${kFamilyPhotosPath}hello')))
              .statusCode,
          404);
      final p = phone(near: [t]);
      expect(await p.probe(PlayOnTvBeacon.playProbe), hasLength(1));
      await p.post.lookForTvs();
      expect(p.post.tvs, isEmpty);
    });

    test('a computer never lists itself, and an own TV shows while off',
        () async {
      final t = await tv(syncs: [await access(homeSecret, 'tv-device-0001')]);
      final p = phone(syncs: [
        await access(homeSecret, 'pc-device-0001')
      ], devices: const [
        PlayOnTvSyncedDevice(slot: 's1', name: 'Living room', kind: 'tv'),
        PlayOnTvSyncedDevice(
            slot: 's2',
            name: 'Bedroom',
            kind: 'tv',
            receiverId: 'tv-2',
            features: [kFamilyPhotosFeature]),
        // Family photos is off there (off to start): nothing would arrive.
        PlayOnTvSyncedDevice(
            slot: 's6', name: 'Kitchen', kind: 'tv', receiverId: 'tv-6'),
        PlayOnTvSyncedDevice(slot: 's3', name: 'Old PC', kind: 'computer'),
        PlayOnTvSyncedDevice(slot: 's4', name: 'Pixel', kind: 'phone'),
        PlayOnTvSyncedDevice(
            slot: 's5',
            name: 'Me',
            kind: 'computer',
            receiverId: 'phone-9',
            features: [kFamilyPhotosFeature]),
      ], near: [
        t
      ]);
      await p.post.lookForTvs();
      expect(p.post.tvs.map((t) => (t.name, t.reach, t.own)), [
        ('Living room', FamilyTvReach.wifi, true),
        ('Bedroom', FamilyTvReach.off, true),
      ]);
      // The one on the Wi-Fi and its place on the sync are one TV.
      await p.post.lookForTvs();
      expect(p.post.tvs, hasLength(2));
    });
  });

  // Owner, 2026-12-24: "I can't see on my phone the heart I sent back from
  // the box": it was asked for every 10 minutes at most.
  group('hearts by themselves', () {
    Future<(_Tv, _Phone, List<(String, int)>)> sent() async {
      final t = await tv();
      final p = phone(near: [t]);
      final told = <(String, int)>[];
      p.post
        ..fast = true
        ..onHearts = (tv, n) => told.add((tv, n));
      t.answer = true;
      await p.post.lookForTvs();
      for (var i = 0; i < 2; i++) {
        await p.post.send(_photo(), to: [p.post.tvs.single.key]);
      }
      await p.settled();
      return (t, p, told);
    }

    Future<void> pass(Duration time) async {
      now = now.add(time);
      await Future<void>.delayed(const Duration(milliseconds: 400));
    }

    test('a photo has just arrived: its heart comes, told once', () async {
      final (t, p, told) = await sent();
      await t.album.setHeart(t.album.photos.first.id, true);
      now = now.add(const Duration(seconds: 1));
      await _until(() => told.isNotEmpty);
      expect(told, [('Living room', 1)]);
      expect(p.post.posted.where((e) => e.heart), hasLength(1));
      await pass(const Duration(seconds: 1));
      expect(told, hasLength(1));
      expect(log.where((l) => l.contains('news')), isEmpty,
          reason: 'a question every few seconds would fill the log');
    });

    test('later only while the page is open, never behind another app',
        () async {
      final (t, p, told) = await sent();
      now = now.add(const Duration(minutes: 16));
      await pass(const Duration(seconds: 1));
      for (final photo in [...t.album.photos]) {
        await t.album.setHeart(photo.id, true);
      }
      await pass(const Duration(seconds: 1));
      expect(told, isEmpty);
      p.post.hidden();
      p.post.watched = true;
      await pass(const Duration(seconds: 1));
      expect(told, isEmpty);
      p.post.watched = false;
      p.post.watched = true;
      p.post.resume();
      await _until(() => told.isNotEmpty);
      expect(told, [('Living room', 2)]);
      // Taken back while the page is open: gone, and nothing said.
      await t.album.setHeart(t.album.photos.first.id, false);
      now = now.add(const Duration(seconds: 1));
      await _until(() => p.post.posted.where((e) => e.heart).length == 1);
      expect(told, hasLength(1));
      p.post.watched = false;
      await t.album.setHeart(t.album.photos.first.id, true);
      await pass(const Duration(seconds: 1));
      expect(told, hasLength(1));
    });
  });

  group('waiting', () {
    test('the TV is off, then on: it goes by itself, also after a restart',
        () async {
      final home = await access(homeSecret, 'tv-device-0001');
      final t = await tv(syncs: [home]);
      final mine = [await access(homeSecret, 'phone-device-01')];
      final p = phone(syncs: mine, near: [t]);
      await p.post.lookForTvs();
      final key = p.post.tvs.single.key;
      await t.receiver.stop();
      await p.post.send(_photo(3000), words: 'later', to: [key]);
      await p.settled();
      expect(p.post.posted.single.state, FamilyPostState.waiting);
      expect(p.post.ticking, isTrue);
      p.post.hidden();
      expect(p.post.ticking, isFalse, reason: 'nothing runs in the background');

      // The app starts again: the photo and the TV are still known.
      final q = phone(syncs: mine, near: [t]);
      expect(q.post.tvs.single.key, key);
      await q.post.lookForTvs();
      expect(q.post.posted.single.words, 'later');
      expect(q.post.tvs.single.key, key);
      expect(q.post.tvs.single.reach, FamilyTvReach.off);

      await t.start();
      q.post.resume();
      await _until(() => q.post.posted.single.state == FamilyPostState.arrived);
      expect(t.album.photos.single.words, 'later');
      await q.settled();
      expect(q.post.ticking, isFalse, reason: 'nothing waits any more');
    });

    test('retried while VesperTV is in front, and only then', () async {
      final t = await tv(syncs: [await access(homeSecret, 'tv-device-0001')]);
      final p = phone(
          syncs: [await access(homeSecret, 'phone-device-01')], near: [t]);
      await p.post.lookForTvs();
      await t.receiver.stop();
      await p.post.send(_photo(), to: [p.post.tvs.single.key]);
      await p.settled();
      await t.start();
      p.post.fast = true;
      // The next minute's try (40 ms in this test).
      p.post.hidden();
      p.post.resume();
      await _until(() => p.post.posted.single.state == FamilyPostState.arrived);
    });

    test('30 days without its TV: given up; try again starts over', () async {
      final t = await tv(syncs: [await access(homeSecret, 'tv-device-0001')]);
      final mine = [await access(homeSecret, 'phone-device-01')];
      final p = phone(syncs: mine, near: [t]);
      await p.post.lookForTvs();
      await t.receiver.stop();
      await p.post.send(_photo(), to: [p.post.tvs.single.key]);
      await p.settled();
      now = now.add(const Duration(days: 31));
      final q = phone(syncs: mine, near: [t]);
      await q.post.lookForTvs();
      expect(q.post.posted.single.state, FamilyPostState.failed);
      expect(q.post.ticking, isFalse);
      await t.start();
      await q.post.retry();
      await q.settled();
      expect(q.post.posted.single.state, FamilyPostState.arrived);
    });

    test('forget and leave take the file along', () async {
      final a = await tv();
      final b = await tv(name: 'Cabin', seed: 8);
      final p = phone(near: [a, b]);
      a.answer = b.answer = true;
      await p.post.lookForTvs();
      final keys = [for (final t in p.post.tvs) t.key];
      expect(keys, hasLength(2));
      await a.receiver.stop();
      await b.receiver.stop();
      await p.post.send(_photo(), to: keys);
      await p.settled();
      final file = File(p.post.posted.first.preview);
      expect(p.post.posted.map((e) => e.photoId).toSet(), hasLength(1),
          reason: 'one photo, one file, two TVs');
      await p.post.forget(p.post.posted.first.id);
      expect(p.post.posted, hasLength(1));
      expect(file.existsSync(), isTrue);
      await p.post.leave(p.post.posted.single.tvKey);
      expect(p.post.posted, isEmpty);
      expect(file.existsSync(), isFalse);
    });

    test('not a photo: failed, and the next one still goes', () async {
      final t = await tv();
      t.answer = true;
      final p = phone(near: [t]);
      await p.post.lookForTvs();
      final key = p.post.tvs.single.key;
      await p.post.send(Uint8List.fromList(List.filled(500, 1)), to: [key]);
      await p.post.send(_photo(), to: [key]);
      await p.settled();
      expect(p.post.posted.map((e) => e.state).toSet(),
          {FamilyPostState.arrived, FamilyPostState.failed});
      expect(t.album.photos, hasLength(1));
    });
  });

  group('from elsewhere', () {
    /// A phone let in at home, now away from it.
    Future<(_Tv, _Phone)> away() async {
      final t = await tv();
      final p = phone(near: [t]);
      t.answer = true;
      await p.post.lookForTvs();
      await p.post.send(_photo(), to: [p.post.tvs.single.key]);
      await p.settled();
      p.near.clear();
      await _until(() => t.door.polling && relay.polls(t.place) == 1);
      return (t, p);
    }

    test('nothing polls until somebody is let in', () async {
      final t = await tv();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(t.door.polling, isFalse);
      expect(relay.requests, isEmpty);
      t.answer = true;
      final p = phone(near: [t]);
      await p.post.lookForTvs();
      expect(t.door.polling, isFalse);
      await p.post.send(_photo(), to: [p.post.tvs.single.key]);
      await p.settled();
      await _until(() => t.door.polling);
      // VesperTV leaves the screen; Family photos turned off.
      await t.receiver.stop();
      expect(t.door.polling, isFalse);
      await t.start();
      expect(t.door.polling, isTrue);
      t.on = false;
      await t.door.enabledChanged();
      expect(t.door.polling, isFalse);
    });

    test('through the relay: sealed, answered, no name on it', () async {
      final (t, p) = await away();
      await p.post.lookForTvs();
      expect(p.post.tvs.single.reach, FamilyTvReach.away);
      await p.post.send(_photo(200000),
          words: 'From the train', to: [p.post.tvs.single.key]);
      await p.settled();
      expect(p.post.posted.first.state, FamilyPostState.arrived);
      expect(t.album.photos.first.words, 'From the train');
      final passed = relay.passed.last;
      final text = latin1.decode(passed);
      for (final s in ['Anna', 'train', p.identity.publicKeyText, 'tv-7']) {
        expect(text, isNot(contains(s)));
      }
      expect(t.asked, hasLength(1), reason: 'only the first time, at home');

      // The same bytes again: the TV knows the photo.
      final before = t.album.photos.length;
      final (sent, _) = await FamilyRelay(client: relay.client)
          .send(t.place, relay.ids.last, passed);
      expect(sent, FamilySent.answered);
      expect(t.album.photos, hasLength(before));
      // Under another message id it doesn't even open.
      final (_, bytes) = await FamilyRelay(client: relay.client)
          .send(t.place, randomPlayOnTvId(), passed);
      expect(bytes, hasLength(1));
    });

    test('a stranger, a removed phone: no question, no photo', () async {
      final (t, p) = await away();
      final other = phone(name: 'Eve', seed: 66, near: []);
      // Knows the place somehow, never let in.
      other.notes.map['tvs'] = p.notes.map['tvs']!;
      await other.post.lookForTvs();
      await other.post.send(_photo(), to: [other.post.tvs.single.key]);
      await other.settled();
      expect(other.post.posted.single.state, FamilyPostState.refused);
      final keep = phone(name: 'Bo', seed: 11, near: [t]);
      await keep.post.lookForTvs();
      await keep.post.send(_photo(), to: [keep.post.tvs.single.key]);
      await keep.settled();
      final count = t.album.photos.length;
      await t.door.remove(p.identity.publicKeyText);
      await p.post.send(_photo(), to: [p.post.tvs.single.key]);
      await p.settled();
      expect(p.post.posted.first.state, FamilyPostState.refused);
      expect(t.album.photos, hasLength(count));
      expect(t.asked, hasLength(2), reason: 'never asked through the relay');
    });

    test('the TV closed: nothing is uploaded; open again: it goes', () async {
      final (t, p) = await away();
      await t.receiver.stop();
      relay.forget(t.place);
      final uploads = relay.passed.length;
      await p.post.send(_photo(), to: [p.post.tvs.single.key]);
      await p.settled();
      expect(p.post.posted.first.state, FamilyPostState.waiting);
      expect(relay.passed, hasLength(uploads));
      await t.start();
      await _until(() => relay.polls(t.place) > 0);
      now = now.add(const Duration(minutes: 2));
      p.post.resume();
      await _until(() => p.post.posted.first.state == FamilyPostState.arrived);
    });

    test('hearts come back, for the sender only, not asked for in a row',
        () async {
      final (t, p) = await away();
      final bo = phone(name: 'Bo', seed: 11, near: [t]);
      await bo.post.lookForTvs();
      await bo.post.send(_photo(), to: [bo.post.tvs.single.key]);
      await bo.settled();
      for (final photo in t.album.photos) {
        await t.album.setHeart(photo.id, true);
      }
      now = now.add(const Duration(minutes: 3));
      p.post.resume();
      await _until(() => p.post.posted.single.heart);
      expect(relay.passed.last.length, lessThan(2000));
      final asked = relay.passed.length;
      p.post.resume();
      await p.post.lookForTvs();
      await p.settled();
      expect(relay.passed, hasLength(asked));
      expect(bo.post.posted.single.heart, isFalse, reason: 'it hasn\'t asked');
      await t.album.setHeart(p.post.posted.single.photoId, false);
      now = now.add(const Duration(minutes: 3));
      p.post.resume();
      await _until(() => !p.post.posted.single.heart);
    });

    test('a server without the photo part: the Wi-Fi only, asked once',
        () async {
      relay.gone = true;
      final t = await tv();
      t.answer = true;
      final p = phone(near: [t]);
      await p.post.lookForTvs();
      await p.post.send(_photo(), to: [p.post.tvs.single.key]);
      await p.settled();
      expect(p.post.posted.single.state, FamilyPostState.arrived);
      await _until(() => !t.door.polling);
      await p.post.lookForTvs();
      await p.settled();
      final asked = relay.requests.length;
      expect(asked, lessThanOrEqualTo(2),
          reason: 'the TV once, the phone once');
      await p.post.send(_photo(), to: [p.post.tvs.single.key]);
      await p.settled();
      await t.receiver.stop();
      await t.start();
      await p.post.lookForTvs();
      await t.door.openInvite();
      expect(t.door.invite.value!.stage, FamilyInviteStage.unavailable);
      expect(await p.post.join('123456'), FamilyJoinResult.unavailable);
      expect(relay.requests, hasLength(asked));
    });
  });

  group('with a code', () {
    test('both show the same number, the viewer says yes, photos go', () async {
      final t = await tv();
      final p = phone(near: []);
      await t.door.openInvite();
      final shown = t.door.invite.value!;
      expect(shown.stage, FamilyInviteStage.waiting);
      expect(shown.code, matches(r'^\d{6}$'));
      expect(shown.expiresAt!.difference(now).inSeconds,
          inInclusiveRange(598, 600));
      String? tvName, check;
      final joined = p.post.join(
          '${shown.code.substring(0, 3)} ${shown.code.substring(3)}',
          onCheck: (n, c) => (tvName, check) = (n, c));
      await _until(() =>
          t.door.invite.value!.stage == FamilyInviteStage.asking &&
          check != null);
      final asking = t.door.invite.value!;
      expect((asking.name, tvName), ('Anna', 'Living room'));
      expect(asking.check, check);
      expect(check, matches(r'^\d{4}$'));
      expect(t.door.asking, isTrue, reason: 'Play on TV asks nobody meanwhile');
      expect(t.door.senders, isEmpty);
      await t.door.answerInvite(true);
      expect(await joined, FamilyJoinResult.joined);
      await _until(() => t.door.invite.value!.stage == FamilyInviteStage.done);
      t.door.closeInvite();
      expect(t.door.invite.value, isNull);
      final there = p.post.tvs.single;
      expect((there.name, there.known, there.reach),
          ('Living room', true, FamilyTvReach.away));
      await _until(() => relay.polls(t.place) > 0);
      await p.post.send(_photo(), to: [there.key]);
      await p.settled();
      expect(t.album.photos, hasLength(1));
      expect(t.asked, isEmpty);
    });

    test('a wrong code, a no, a closed page, a cancel', () async {
      final t = await tv();
      final p = phone(near: []);
      expect(await p.post.join('12'), FamilyJoinResult.wrongCode);
      expect(relay.requests, isEmpty, reason: 'not a code at all');
      await t.door.openInvite();
      final code = t.door.invite.value!.code;
      final wrong = code == '000000' ? '111111' : '000000';
      expect(await p.post.join(wrong), FamilyJoinResult.wrongCode);
      expect(t.door.invite.value!.stage, FamilyInviteStage.waiting);

      var joined = p.post.join(code);
      await _until(
          () => t.door.invite.value!.stage == FamilyInviteStage.asking);
      await t.door.answerInvite(false);
      expect(await joined, FamilyJoinResult.refused);
      await _until(() => t.door.invite.value!.stage == FamilyInviteStage.over);
      expect(await p.post.join(code), FamilyJoinResult.wrongCode,
          reason: 'a code is good once');

      await t.door.openInvite();
      joined = p.post.join(t.door.invite.value!.code);
      await _until(
          () => t.door.invite.value!.stage == FamilyInviteStage.asking);
      t.door.closeInvite();
      expect(await joined, FamilyJoinResult.noAnswer);

      await t.door.openInvite();
      joined = p.post.join(t.door.invite.value!.code);
      await _until(
          () => t.door.invite.value!.stage == FamilyInviteStage.asking);
      p.post.cancelJoin();
      expect(await joined, FamilyJoinResult.noAnswer);
      await _until(() => t.door.invite.value!.stage == FamilyInviteStage.over);
      expect(t.door.senders, isEmpty);
      expect(p.post.tvs, isEmpty);
    });
  });
}

/// A JPEG as far as the album looks: its header, then anything.
Uint8List _photo([int bytes = 2000]) => Uint8List(bytes)
  ..setAll(0, [0xff, 0xd8, 0xff, 0xc0, 0, 11, 8, 4, 0x38, 7, 0x80, 1, 1, 17, 0])
  ..setAll(bytes - 40, List.generate(40, (i) => i));

Future<void> _until(bool Function() done) async {
  final sw = Stopwatch()..start();
  while (!done()) {
    if (sw.elapsed > const Duration(seconds: 15)) fail('it never happened');
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

class _Notes implements FamilyNotes {
  _Notes([Map<String, String>? map]) : map = map ?? {};
  final Map<String, String> map;
  @override
  String? read(String name) => map[name];
  @override
  Future<void> write(String name, String? value) async =>
      value == null ? map.remove(name) : map[name] = value;
}

class _Tv {
  _Tv(this.name, this.seed, this.syncs, this.relay, this.now, this.disk);
  final String name;
  final int seed;
  final List<PlayOnTvSyncAccess> syncs;
  final _Relay relay;
  final DateTime Function() now;
  final Directory disk;

  bool on = true, playing = true, ready = true, otherQuestion = false;
  bool? answer;
  Completer<bool?>? pending;
  final asked = <String>[];
  final playAllowed = <PlayOnTvAllowed>[];
  final notes = _Notes();
  late final album =
      FamilyAlbum(directory: Directory('${disk.path}/album-$seed'), now: now);
  late FamilyDoor door;
  late PlayOnTvReceiver receiver;
  int udpPort = 0, httpPort = 0;
  int? get port => receiver.port;
  String get place => familyPlace(notes.map['place']!);

  void _door() {
    final identity =
        PlayOnTvIdentity.fromSeed('tv-$seed', List.filled(32, seed));
    door = FamilyDoor(now: now)
      ..ready = (() => ready)
      ..askAllow = (name) {
        asked.add(name);
        return pending?.future ?? Future.value(answer);
      }
      ..wire(FamilyDoorNeeds(
        notes: notes,
        album: album,
        enabled: () => on,
        identity: () => identity,
        name: () => name,
        accesses: () async => syncs,
        relay: FamilyRelay(client: relay.client),
        otherQuestion: () => otherQuestion,
      ));
    receiver = PlayOnTvReceiver(
      identity: () => identity,
      name: () => name,
      trust: _Trust(playAllowed),
      syncAccess: () async => syncs.firstOrNull,
      handler: (m, {required via}) async =>
          const PlayOnTvAnswer(PlayOnTvResult.playing),
      askAllow: (_) async => fail('Play on TV asked'),
      appHeaders: const {},
      discoveryPort: udpPort,
      httpPort: httpPort,
      bindAddress: InternetAddress.loopbackIPv4,
      log: (_) {},
    )
      ..photos = door
      ..playing = () => playing;
  }

  Future<void> start({bool listening = true}) async {
    if (udpPort == 0) {
      final s = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
      udpPort = s.port;
      s.close();
      final t = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      httpPort = t.port;
      await t.close();
      _door();
    }
    if (listening) await receiver.start();
  }

  Future<void> restart() async {
    await receiver.stop();
    _door();
    await receiver.start();
  }

  Future<void> stop() async {
    door.closeInvite();
    await receiver.stop();
  }
}

class _Trust implements PlayOnTvTrust {
  _Trust(this.list);
  final List<PlayOnTvAllowed> list;
  @override
  List<PlayOnTvAllowed> load() => list;
  @override
  Future<void> save(List<PlayOnTvAllowed> allowed) async => list
    ..clear()
    ..addAll(allowed);
}

/// The post with a minute that can be short.
class _Post extends FamilyPost {
  _Post({super.now});
  bool fast = false;
  @override
  Duration get retryEvery =>
      fast ? const Duration(milliseconds: 40) : const Duration(minutes: 1);
  @override
  Duration get heartsEvery =>
      fast ? const Duration(milliseconds: 40) : const Duration(seconds: 10);
}

class _Phone {
  _Phone(
      this.name,
      int seed,
      List<PlayOnTvSyncAccess> syncs,
      List<PlayOnTvSyncedDevice> devices,
      List<_Tv> near,
      _Relay relay,
      DateTime Function() now,
      Directory disk)
      : near = [...near],
        notes = _notesOf.putIfAbsent('${disk.path}/$seed', _Notes.new) {
    final id = PlayOnTvIdentity.fromSeed('phone-$seed', List.filled(32, seed));
    unawaited(id.then((i) => identity = i));
    post = _Post(now: now)
      ..wire(FamilyPostNeeds(
        notes: notes,
        folder: () async => Directory('${disk.path}/out-$seed'),
        identity: () => id,
        defaultName: () => name,
        accesses: () async => syncs,
        devicesOn: (_) async => devices,
        discover: () => probe(PlayOnTvBeacon.photoProbe),
        relay: FamilyRelay(client: relay.client),
        client: _HomeClient(this.near),
      ));
  }

  /// A phone made again with the same seed is the same phone, restarted.
  static final _notesOf = <String, _Notes>{};

  final String name;
  final _Notes notes;

  /// The TVs on this phone's Wi-Fi.
  final List<_Tv> near;
  late final _Post post;
  late PlayOnTvIdentity identity;

  Future<List<PlayOnTvTv>> probe(String what) async => [
        for (final t in near)
          ...await PlayOnTvSender(
            identity: () async => identity,
            name: () => name,
            syncAccess: () async => null,
            syncedDevices: () async => const [],
            appHeaders: const {},
            discoveryPort: t.udpPort,
            probeTargets: () async => [InternetAddress.loopbackIPv4],
            log: (_) {},
          ).discover(wait: const Duration(milliseconds: 250), probe: what),
      ];

  /// Nothing is being sent or asked.
  Future<void> settled() async {
    var quiet = 0;
    await _until(() {
      final busy = post.busy;
      quiet = busy ? 0 : quiet + 1;
      return quiet > 8;
    });
  }
}

/// Reaches the TVs on the phone's Wi-Fi and nothing else.
class _HomeClient extends http.BaseClient {
  _HomeClient(this.near);
  final List<_Tv> near;
  final _http = http.Client();

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      near.any((t) => t.port == request.url.port)
          ? _http.send(request)
          : throw const SocketException('not on this Wi-Fi');
}

/// tools/pair_relay/photo_link.py and the code sessions of assist_link.py,
/// in a few lines.
class _Relay {
  late final client = MockClient(_answer);
  final requests = <String>[];
  final passed = <Uint8List>[];
  final ids = <String>[];
  bool gone = false, _closed = false;

  final _waiting = <String, List<Completer<(String, Uint8List)?>>>{};
  final _answers = <String, Completer<Uint8List>>{};

  /// TVs whose poll is held right now.
  int polls(String place) => _waiting[place]?.length ?? 0;
  void forget(String place) {
    for (final c in _waiting.remove(place) ?? const []) {
      c.complete(null);
    }
  }

  void close() {
    _closed = true;
    [..._waiting.keys].forEach(forget);
    for (final s in _sessions.values) {
      s.over = true;
    }
  }

  http.Response _no(int code, String why) =>
      http.Response('', code, headers: {'x-photo-error': why});

  Future<http.Response> _answer(http.Request r) async {
    final path = r.url.path;
    requests.add('${r.method} $path');
    if (gone) return http.Response('', r.method == 'GET' ? 404 : 405);
    if (_closed) return http.Response('', 503);
    final what = path.substring('/api/photo/'.length);
    if (what == 'take') {
      final place = familyPlace(r.headers['X-Photo-Token']!);
      final c = Completer<(String, Uint8List)?>();
      for (final old in _waiting[place] ?? const []) {
        old.complete(null);
      }
      _waiting[place] = [c];
      final got = await c.future;
      if (got == null) return http.Response('', 204);
      return http.Response.bytes(got.$2, 200,
          headers: {'x-photo-message': got.$1});
    }
    if (what == 'answer') {
      final c = _answers.remove(r.headers['X-Photo-Message']);
      if (c == null) return _no(404, 'late');
      c.complete(r.bodyBytes);
      return http.Response('', 204);
    }
    if (what.startsWith('to/')) {
      final id = r.headers['X-Photo-Message']!;
      // The TV is between two polls: a moment.
      final place = what.substring(3);
      for (var i = 0; i < 50 && polls(place) == 0; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      final tv = _waiting.remove(place);
      if (tv == null) return _no(409, 'offline');
      passed.add(r.bodyBytes);
      ids.add(id);
      final answer = _answers[id] = Completer<Uint8List>();
      tv.single.complete((id, r.bodyBytes));
      return http.Response.bytes(await answer.future, 200);
    }
    if (what == 'on') {
      return http.Response(
          jsonEncode({
            'on': [
              for (final p in jsonDecode(r.body)['p'] as List)
                if (polls(p as String) > 0) p,
            ]
          }),
          200);
    }
    return _code(r, what);
  }

  // The code sessions.
  final _sessions = <String, _Session>{};
  int _next = 0;

  Future<http.Response> _code(http.Request r, String what) async {
    http.Response no(int code, String why) =>
        http.Response('', code, headers: {'x-assist-error': why});
    if (what == 'open') {
      final n = ++_next;
      final s = _Session('${700000 + n}', jsonDecode(r.body)['pk'] as String);
      _sessions[n.toRadixString(16).padLeft(32, '0')] = s;
      return http.Response(
          jsonEncode({
            'code': s.code,
            'sid': _sessions.keys.last,
            'token': 'host-$n',
          }),
          200);
    }
    if (what == 'join') {
      final body = jsonDecode(r.body) as Map;
      final e = _sessions.entries
          .where((e) => !e.value.over && e.value.code == body['code'])
          .firstOrNull;
      if (e == null) return no(404, 'no-code');
      e.value
        ..code = ''
        ..guestKey = body['pk'] as String
        ..toHost.add('');
      return http.Response(
          jsonEncode({'sid': e.key, 'token': 'guest', 'pk': e.value.hostKey}),
          200);
    }
    final [sid, call] = what.split('/');
    final s = _sessions[sid]!;
    final host = r.headers['X-Assist-Token']!.startsWith('host');
    switch (call) {
      case 'send':
        if (s.over) return no(410, 'ended');
        (host ? s.toGuest : s.toHost)
            .add(base64Url.encode(r.bodyBytes).replaceAll('=', ''));
        return http.Response('', 204);
      case 'end':
        s.over = true;
        return http.Response('', 204);
      case 'poll':
        final after = int.parse(r.url.queryParameters['after']!);
        final mine = host ? s.toHost : s.toGuest;
        for (var i = 0; i < 500 && mine.length <= after && !s.over; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        return http.Response(
            jsonEncode({
              'next': mine.length,
              'm': mine.sublist(after),
              'peer': s.guestKey != null,
              'ended': s.over,
              if (host && s.guestKey != null) 'pk': s.guestKey,
            }),
            200);
    }
    return no(404, 'no-session');
  }
}

class _Session {
  _Session(this.code, this.hostKey);
  String code;
  final String hostKey;
  String? guestKey;
  bool over = false;
  final toHost = <String>[], toGuest = <String>[];
}
