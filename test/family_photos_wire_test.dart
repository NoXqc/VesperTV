// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nox_iptv/services/family_photos/family_photo.dart';
import 'package:nox_iptv/services/family_photos/transport/family_invite_host.dart';
import 'package:nox_iptv/services/family_photos/transport/family_notes.dart';
import 'package:nox_iptv/services/family_photos/transport/family_relay.dart';
import 'package:nox_iptv/services/family_photos/transport/family_wire.dart';
import 'package:nox_iptv/services/play_on_tv/play_on_tv_protocol.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// What Family photos puts on the wire and on the device
/// (dev-notes/family-photos.md "How a photo travels").
void main() {
  final key = List<int>.generate(32, (i) => i);
  final pub = familyB64(List.filled(32, 5));

  FamilyLetter letter(
          {List<int>? bodyKey, String id = 'photo_id_0123456789'}) =>
      FamilyLetter(
          kind: FamilyLetterKind.photo,
          senderKey: pub,
          senderName: 'Anna',
          photoId: id,
          words: 'Hi',
          sentAt: 1766500000000,
          bodyKey: bodyKey ?? List.filled(32, 1));

  test('a letter keeps what it says, and only a whole one is read', () {
    final back = FamilyLetter.fromJson(
        jsonDecode(jsonEncode(letter().toJson())) as Map<String, Object?>)!;
    expect(
        (back.kind, back.senderKey, back.senderName, back.photoId, back.words),
        (FamilyLetterKind.photo, pub, 'Anna', 'photo_id_0123456789', 'Hi'));
    expect(back.bodyKey, List.filled(32, 1));
    for (final change in <String, Object?>{
      'q': 'delete',
      'k': 5,
      'n': null,
      'i': '../../album.json',
      'b': 'short',
    }.entries) {
      expect(
          FamilyLetter.fromJson(
              {...letter().toJson(), change.key: change.value}),
          isNull,
          reason: change.key);
    }
    expect(FamilyLetter.fromJson(null), isNull);
    final long = FamilyLetter.fromJson(
        {...letter().toJson(), 'n': 'A\nB${'x' * 90}', 'w': 'é' * 900})!;
    expect(long.senderName, hasLength(40));
    expect(long.senderName, startsWith('A Bxx'));
    expect(long.words.runes.length, lessThan(300));
  });

  test('photos sent together say so; anything odd is one photo', () {
    FamilyLetter back(Map<String, Object?> change) =>
        FamilyLetter.fromJson(jsonDecode(jsonEncode({
          ...letter().toJson(),
          ...change,
        })) as Map<String, Object?>)!;
    final batch = back(FamilyLetter(
            kind: FamilyLetterKind.photo,
            senderKey: pub,
            senderName: 'Anna',
            bodyKey: List.filled(32, 1),
            batch: const FamilyBatch('batch-0000000001', 34, push: true))
        .toJson()
      ..remove('i'));
    expect((batch.batch!.id, batch.batch!.count, batch.batch!.push),
        ('batch-0000000001', 34, true));
    expect(batch.batch!.watched, isFalse,
        reason: 'only the page on the TV itself keeps a pop-up away');
    expect(letter().toJson().keys, isNot(contains('g')));
    expect(back({}).batch, isNull);
    for (final odd in [
      {'g': '../album.json-000', 'c': 3},
      {'g': 'short', 'c': 3},
      {'g': 'batch-0000000001'},
      {'g': 'batch-0000000001', 'c': 0},
      {'g': 'batch-0000000001', 'c': 5000},
      {'g': 7, 'c': 3},
    ]) {
      expect(back(odd).batch, isNull, reason: '$odd');
    }
    expect(
        FamilyReply.fromJson(
                const FamilyReply(FamilyVerdict.ok, room: 12).toJson())!
            .room,
        12);
    expect(FamilyReply.fromJson({'r': 'full'})!.verdict, FamilyVerdict.full);
  });

  test('an envelope comes apart as it was packed; anything else is nothing',
      () {
    final packed = FamilyEnvelope(
      open: {'m': 'pair', 'c': 'challenge', 'k': pub},
      letter: Uint8List.fromList(List.filled(300, 7)),
      photo: Uint8List.fromList(List.filled(1000, 8)),
    ).pack();
    final back = FamilyEnvelope.unpack(packed)!;
    expect(back.open, {'m': 'pair', 'c': 'challenge', 'k': pub});
    expect(back.letter, List.filled(300, 7));
    expect(back.photo, List.filled(1000, 8));
    for (final bad in [
      <int>[],
      [2, 0, 0, 0, 0],
      [1, 0xff, 0xff, 1],
      [1, 0, 2, 0x5b, 0x5d, 0, 0],
      packed.sublist(0, 60),
    ]) {
      expect(FamilyEnvelope.unpack(Uint8List.fromList(bad)), isNull);
    }
  });

  test('a photo and a letter open with their key, in their place only',
      () async {
    final jpeg = Uint8List.fromList(List.generate(100000, (i) => i & 0xff));
    final sealed = await sealFamilyPhoto(key, jpeg, 'one');
    expect(sealed.length, jpeg.length + 28);
    expect(await openFamilyPhoto(key, sealed, 'one'), jpeg);
    expect(await openFamilyPhoto(key, sealed, 'two'), isNull);
    expect(await openFamilyPhoto(List.filled(32, 9), sealed, 'one'), isNull);
    expect(await openFamilyPhoto(key, Uint8List(20), 'one'), isNull);
    final cut = Uint8List.sublistView(sealed, 0, sealed.length - 1);
    expect(await openFamilyPhoto(key, cut, 'one'), isNull);

    final place = familyPlace('token');
    final json = await sealFamilyJson(
        key, letter().toJson(), FamilyAad.relay(place, 'message-1'));
    expect(await openFamilyJson(key, json, FamilyAad.relay(place, 'message-1')),
        letter().toJson());
    for (final other in [
      FamilyAad.relay(place, 'message-2'),
      FamilyAad.relay(familyPlace('other'), 'message-1'),
      FamilyAad.lan('pair', 'tv', 'message-1'),
      FamilyAad.answer('message-1'),
    ]) {
      expect(await openFamilyJson(key, json, other), isNull);
    }
  });

  test('a card needs a real key and place', () {
    final card = FamilyCard(
        id: 'tv', publicKey: pub, place: familyPlace('t'), name: 'Living room');
    expect(FamilyCard.fromJson(card.toJson())!.toJson(), card.toJson());
    for (final change in {'p': 'x', 'a': '../sync', 'i': 3}.entries) {
      expect(FamilyCard.fromJson({...card.toJson(), change.key: change.value}),
          isNull);
    }
    final reply = FamilyReply.fromJson(jsonDecode(jsonEncode(
        FamilyReply(FamilyVerdict.ok, card: card, hearts: {'a', 'b'})
            .toJson())) as Map<String, Object?>)!;
    expect(
        (reply.verdict, reply.card!.name), (FamilyVerdict.ok, 'Living room'));
    expect(reply.hearts, {'a', 'b'});
    expect(FamilyReply.fromJson({'r': 'a later word'})!.verdict,
        FamilyVerdict.failed);
  });

  test('the four digits depend on both keys and both numbers', () {
    final a = List.filled(16, 1), b = List.filled(16, 2);
    final all = {
      familyCheck(key, a, b),
      familyCheck(key, b, a),
      familyCheck(List.filled(32, 3), a, b),
      familyCheck(key, a, a),
    };
    expect(all, hasLength(4));
    expect(all, everyElement(matches(r'^\d{4}$')));
    expect(familyPromise(a), isNot(familyPromise(b)));
    expect(familyRandom(16), isNot(familyRandom(16)));
  });

  test('a code as people type it', () {
    expect(familyCode('123456'), '123456');
    expect(familyCode(' 123 456 '), '123456');
    expect(familyCode('123-456'), '123456');
    for (final bad in ['', '12345', '1234567', 'abcdef']) {
      expect(familyCode(bad), isNull);
    }
  });

  group('the relay', () {
    FamilyRelay relay(http.Response Function(http.Request) answer) =>
        FamilyRelay(client: MockClient((r) async => answer(r)));
    http.Response no(int code, [String? why]) => http.Response('', code,
        headers: {if (why != null) 'x-photo-error': why});
    final bytes = Uint8List(10);

    test('its refusals are told from a server without photos', () async {
      for (final (code, why, sent) in [
        (409, 'offline', FamilySent.off),
        (504, 'no-answer', FamilySent.noAnswer),
        (503, 'busy', FamilySent.busy),
        (429, 'too-many', FamilySent.busy),
      ]) {
        final r = relay((_) => no(code, why));
        expect((await r.send('p', 'm', bytes)).$1, sent);
        expect(r.gone, isFalse);
      }
      // nginx's own 504 / 502: not the TV's doing.
      for (final code in [502, 504]) {
        final r = relay((_) => no(code));
        expect((await r.send('p', 'm', bytes)).$1, FamilySent.unreachable);
        expect(r.gone, isFalse);
      }
      for (final code in [404, 405, 413]) {
        var asked = 0;
        final r = relay((_) {
          asked++;
          return no(code);
        });
        expect((await r.send('p', 'm', bytes)).$1, FamilySent.unreachable);
        expect(r.gone, isTrue);
        await r.send('p', 'm', bytes);
        await r.on({'p'});
        await r.take('token');
        expect(asked, 1, reason: 'asked again on the next start only');
      }
    });

    test('a photo too large for it is no missing server', () async {
      final r = relay((_) => no(413, 'too-large'));
      await r.send('p', 'm', bytes);
      expect(r.gone, isFalse);
    });

    test('nobody to ask about: nothing asked', () async {
      final r = relay((_) => fail('asked'));
      expect(await r.on(const {}), isEmpty);
    });

    test('an answer larger than the relay takes is never sent', () async {
      // tools/pair_relay/photo_link.py MAX_ANSWER: hearts on the last photos.
      final reply = FamilyReply(FamilyVerdict.ok,
          card: FamilyCard(
              id: 'i' * 22, publicKey: pub, place: familyPlace('t'), name: 'T'),
          hearts: {for (var i = 0; i < 500; i++) randomPlayOnTvId()});
      final sealed = await sealFamilyJson(key, reply.toJson(), 'x');
      expect(sealed.length, lessThan(16 * 1024));
    });
  });

  test('its keys stay on this device: no sync, no Transfer, no backup',
      () async {
    SharedPreferences.setMockInitialValues({
      AppConstants.keyAiProvider: 'anthropic',
      '${AppConstants.keyFamilyPhotosPrefix}on': true,
      '${AppConstants.keyFamilyPhotosPrefix}keep': 200,
    });
    final storage = StorageService();
    await storage.init();
    final notes = StorageFamilyNotes(storage);
    for (final name in [
      'senders',
      'removed',
      'taken',
      'place',
      'tvs',
      'name'
    ]) {
      await notes.write(name, 'value of $name');
      expect(notes.read(name), 'value of $name');
      expect(
          (await SharedPreferences.getInstance())
              .getString('family_photos_dev_$name'),
          'value of $name');
    }
    final out = {
      'Transfer': storage.exportForTransfer(),
      'sync': storage.exportForSync(),
      'backup': storage.exportForBackup(),
    };
    expect(out['Transfer'], contains(AppConstants.keyAiProvider));
    for (final e in out.entries) {
      expect(e.value.keys.where((k) => k.contains('family_photos')), isEmpty,
          reason: e.key);
    }
    await notes.write('name', null);
    expect(notes.read('name'), isNull);
  });
}
