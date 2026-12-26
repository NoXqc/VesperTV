// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:convert';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as hash;
import 'package:cryptography/cryptography.dart';

import '../../play_on_tv/play_on_tv_protocol.dart';
import '../family_photo.dart';

/// What a phone and a TV say to each other for Family photos, over the
/// Wi-Fi and through the relay alike (dev-notes/family-photos.md "How a
/// photo travels"). No Flutter, no app services.
///
/// One request ([FamilyEnvelope]) has three parts:
/// - a few open words (Wi-Fi only: which key it is sealed with, the TV's
///   one-time challenge; nothing at all through the relay),
/// - the letter ([FamilyLetter]), sealed for this TV and this one delivery,
/// - the photo, sealed with a key of its own that only the letter tells.
///
/// The TV reads the small letter first and opens the photo only when that
/// phone may send.

/// The TV's own routes for photos, on Play on TV's server.
const String kFamilyPhotosPath = '/vtv-photo/';

/// The largest request the TV and the relay take: an album photo at its
/// largest (1.5 MB) and the letter.
const int kFamilyMaxRequest = 1600 * 1024;

const int kFamilyVersion = 1;

enum FamilyLetterKind {
  /// A photo for the album.
  photo,

  /// "It's me": one of the home's own phones fetches the TV's card, without
  /// sending anything yet.
  card,

  /// Which of my photos got a heart?
  news,
}

/// What a phone says to a TV.
class FamilyLetter {
  const FamilyLetter({
    required this.kind,
    required this.senderKey,
    required this.senderName,
    this.photoId = '',
    this.words = '',
    this.sentAt = 0,
    this.bodyKey,
    this.batch,
  });

  final FamilyLetterKind kind;

  /// The phone's public key (base64url): who it is, whatever way it came.
  final String senderKey;
  final String senderName;

  final String photoId, words;
  final int sentAt;

  /// Opens the photo behind this letter.
  final List<int>? bodyKey;

  /// The photos it was sent with; an older VesperTV doesn't say or read it.
  final FamilyBatch? batch;

  Map<String, Object?> toJson() => {
        'v': kFamilyVersion,
        'q': kind.name,
        'k': senderKey,
        'n': senderName,
        if (photoId.isNotEmpty) 'i': photoId,
        if (words.isNotEmpty) 'w': words,
        if (sentAt > 0) 't': sentAt,
        if (bodyKey != null) 'b': familyB64(bodyKey!),
        if (batch case final batch?) ...{
          'g': batch.id,
          'c': batch.count,
          if (batch.push) 'p': true,
        },
      };

  static FamilyLetter? fromJson(Map<String, Object?>? json) {
    if (json == null || json['k'] is! String || json['n'] is! String) {
      return null;
    }
    final kind =
        FamilyLetterKind.values.where((k) => k.name == json['q']).firstOrNull;
    if (kind == null) return null;
    final photoId = json['i'];
    final body = decodePlayOnTvB64(json['b']);
    if (kind == FamilyLetterKind.photo &&
        (photoId is! String ||
            !FamilyPhoto.validId(photoId) ||
            body == null ||
            body.length != 32)) {
      return null;
    }
    return FamilyLetter(
      kind: kind,
      senderKey: json['k'] as String,
      senderName: familyText(json['n'] as String, 40),
      photoId: photoId is String ? photoId : '',
      words: familyText(
          json['w'] is String ? json['w'] as String : '', FamilyPhoto.maxWords),
      sentAt: json['t'] is num ? (json['t'] as num).toInt() : 0,
      bodyKey: body,
      batch: familyBatch(json['g'], json['c'], push: json['p'] == true),
    );
  }
}

/// A batch from outside, or null when that isn't one.
FamilyBatch? familyBatch(Object? id, Object? count,
        {bool push = false, bool watched = false}) =>
    id is String &&
            FamilyPhoto.validId(id) &&
            count is num &&
            count >= 1 &&
            count <= FamilyBatch.most
        ? FamilyBatch(id, count.toInt(), push: push, watched: watched)
        : null;

/// What the TV made of a letter. [name] is the wire code.
enum FamilyVerdict {
  /// The photo is in the album.
  saved,

  /// It already was.
  duplicate,

  /// A card or news letter, answered.
  ok,

  /// This phone may not send here.
  refused,

  /// Not a photo, or no room for it.
  failed,

  /// One of many, and the album is full: older photos would have to leave.
  full,

  /// The TV is asking about another phone, or has its hands full.
  busy,

  /// No profile chosen there yet.
  notready,

  /// The TV asked its viewer and nobody answered.
  noanswer;

  static FamilyVerdict parse(Object? code) => values
      .firstWhere((v) => v.name == code, orElse: () => FamilyVerdict.failed);

  static FamilyVerdict of(FamilyPhotoResult r) => switch (r) {
        FamilyPhotoResult.saved => saved,
        FamilyPhotoResult.duplicate => duplicate,
        FamilyPhotoResult.refused => refused,
        FamilyPhotoResult.failed => failed,
        FamilyPhotoResult.full => full,
      };
}

/// Where a TV is reached from now on: given (sealed) to every phone it lets
/// in.
class FamilyCard {
  const FamilyCard({
    required this.id,
    required this.publicKey,
    required this.place,
    required this.name,
    this.kind = 'tv',
  });

  /// The TV's Play on TV id.
  final String id;
  final String publicKey;

  /// Its photo place on the relay ([familyPlace]).
  final String place;
  final String name;
  final String kind;

  Map<String, Object?> toJson() =>
      {'i': id, 'p': publicKey, 'a': place, 'n': name, 'd': kind};

  static FamilyCard? fromJson(Object? json) {
    if (json is! Map ||
        json['i'] is! String ||
        json['p'] is! String ||
        json['a'] is! String ||
        json['n'] is! String) {
      return null;
    }
    if (decodePlayOnTvB64(json['p'])?.length != 32 ||
        !_placeRe.hasMatch(json['a'] as String)) {
      return null;
    }
    return FamilyCard(
      id: json['i'] as String,
      publicKey: json['p'] as String,
      place: json['a'] as String,
      name: familyText(json['n'] as String, 60),
      kind: json['d'] is String ? json['d'] as String : 'tv',
    );
  }

  static final _placeRe = RegExp(r'^[0-9a-f]{32}$');
}

/// The TV's answer.
class FamilyReply {
  const FamilyReply(this.verdict, {this.card, this.hearts, this.room});
  final FamilyVerdict verdict;

  /// With every answer to a phone that is let in: its name or place may
  /// have changed.
  final FamilyCard? card;

  /// News: the photos of this phone with a heart.
  final Set<String>? hearts;

  /// Card: how many photos fit before older ones leave.
  final int? room;

  Map<String, Object?> toJson() => {
        'r': verdict.name,
        if (card != null) 'c': card!.toJson(),
        if (hearts != null) 'h': hearts!.toList(),
        if (room != null) 'm': room,
      };

  static FamilyReply? fromJson(Map<String, Object?>? json) {
    if (json == null || json['r'] is! String) return null;
    final hearts = json['h'];
    return FamilyReply(
      FamilyVerdict.parse(json['r']),
      card: FamilyCard.fromJson(json['c']),
      hearts: hearts is List
          ? {
              for (final h in hearts)
                if (h is String) h,
            }
          : null,
      room: json['m'] is num ? (json['m'] as num).toInt() : null,
    );
  }
}

/// `[version][n16][open words][n16][sealed letter][sealed photo]`.
class FamilyEnvelope {
  FamilyEnvelope({this.open = const {}, required this.letter, this.photo});

  /// Wi-Fi: `m` 'sync' or 'pair', `c` the challenge, `s` the sync's tag, `k`
  /// the phone's public key ('pair').
  final Map<String, Object?> open;
  final Uint8List letter;
  final Uint8List? photo;

  Uint8List pack() {
    final words = utf8.encode(jsonEncode(open));
    final out = BytesBuilder(copy: false)
      ..addByte(kFamilyVersion)
      ..add([words.length >> 8, words.length & 0xff])
      ..add(words)
      ..add([letter.length >> 8, letter.length & 0xff])
      ..add(letter);
    if (photo != null) out.add(photo!);
    return out.takeBytes();
  }

  static FamilyEnvelope? unpack(Uint8List bytes) {
    try {
      if (bytes[0] != kFamilyVersion) return null;
      var at = 1;
      Uint8List part() {
        final n = (bytes[at] << 8) | bytes[at + 1];
        final p = Uint8List.sublistView(bytes, at + 2, at + 2 + n);
        at += 2 + n;
        return p;
      }

      final open = jsonDecode(utf8.decode(part()));
      final letter = part();
      if (open is! Map) return null;
      return FamilyEnvelope(
        open: open.cast<String, Object?>(),
        letter: letter,
        photo:
            at < bytes.length ? Uint8List.sublistView(bytes, at) : Uint8List(0),
      );
    } catch (_) {
      return null;
    }
  }
}

// -------------------------------------------------------------------- seals

/// Where a sealed part belongs: it opens nowhere else.
abstract final class FamilyAad {
  /// A letter over the Wi-Fi to TV [tvId], for its one-time [challenge].
  static String lan(String mode, String tvId, String challenge) =>
      'vtv-photo/lan/$mode/$tvId/$challenge';

  /// A letter left at [place] on the relay as message [id].
  static String relay(String place, String id) => 'vtv-photo/relay/$place/$id';

  /// The TV's answer to challenge / message [id].
  static String answer(String id) => 'vtv-photo/answer/$id';

  static String body(String photoId) => 'vtv-photo/body/$photoId';

  /// [what] a phone's browser says to the TV's page [visit].
  static String visit(String visit, String what) =>
      'vtv-photo/add/$visit/$what';
}

Future<Uint8List> sealFamilyJson(
        List<int> key, Map<String, Object?> json, String aad) =>
    sealPlayOnTv(key, utf8.encode(jsonEncode(json)), aad);

Future<Map<String, Object?>?> openFamilyJson(
    List<int> key, List<int> sealed, String aad) async {
  final clear = await openPlayOnTv(key, sealed, aad);
  if (clear == null) return null;
  try {
    final m = jsonDecode(utf8.decode(clear));
    return m is Map ? m.cast<String, Object?>() : null;
  } catch (_) {
    return null;
  }
}

/// Seals the photo with [key] (used once), away from the UI's thread:
/// `[nonce 12][ciphertext][tag 16]`. ChaCha20-Poly1305: in Dart it is 3-4
/// times as fast as AES-GCM, and a TV box is slow.
Future<Uint8List> sealFamilyPhoto(
        List<int> key, Uint8List jpeg, String photoId) =>
    Isolate.run(() async {
      final box = await Chacha20.poly1305Aead().encrypt(jpeg,
          secretKey: SecretKey(key), aad: utf8.encode(FamilyAad.body(photoId)));
      return (BytesBuilder(copy: false)
            ..add(box.nonce)
            ..add(box.cipherText)
            ..add(box.mac.bytes))
          .takeBytes();
    });

/// [sealFamilyPhoto]'s photo, or null.
Future<Uint8List?> openFamilyPhoto(
        List<int> key, Uint8List sealed, String photoId) =>
    openFamilyBox(key, sealed, FamilyAad.body(photoId));

/// `[nonce 12][ciphertext][tag 16]`, ChaCha20-Poly1305, opened away from the
/// UI's thread; null when it doesn't open.
Future<Uint8List?> openFamilyBox(
    List<int> key, Uint8List sealed, String aad) async {
  if (sealed.length <= 28 || sealed.length > kFamilyMaxRequest) return null;
  // A view on the request's bytes would send all of them along.
  final own = Uint8List.fromList(sealed);
  return Isolate.run(() async {
    try {
      final end = own.length - 16;
      final clear = await Chacha20.poly1305Aead().decrypt(
        SecretBox(Uint8List.sublistView(own, 12, end),
            nonce: Uint8List.sublistView(own, 0, 12),
            mac: Mac(Uint8List.sublistView(own, end))),
        secretKey: SecretKey(key),
        aad: utf8.encode(aad),
      );
      return clear is Uint8List ? clear : Uint8List.fromList(clear);
    } catch (_) {
      return null;
    }
  });
}

String familyB64(List<int> bytes) =>
    base64Url.encode(bytes).replaceAll('=', '');

List<int> familyRandom(int bytes) {
  final rng = Random.secure();
  return List<int>.generate(bytes, (_) => rng.nextInt(256));
}

/// A TV's photo place on the relay. Only the TV has the [token]: whoever
/// shows it owns the place, and the relay needs to remember nothing.
String familyPlace(String token) =>
    hash.sha256.convert(ascii.encode(token)).toString().substring(0, 32);

/// The four digits both screens show when a phone joins with a code. Each
/// side adds a random number of its own, the phone's promised ([familyPromise])
/// before it sees the TV's: a server in between can't pick keys until the
/// digits match.
String familyCheck(List<int> key, List<int> phone, List<int> tv) {
  final d = hash.sha256
      .convert([...key, ...phone, ...tv, ...utf8.encode('photo-check')]).bytes;
  return (((d[0] << 16) | (d[1] << 8) | d[2]) % 10000)
      .toString()
      .padLeft(4, '0');
}

String familyPromise(List<int> random) =>
    familyB64(hash.sha256.convert(random).bytes);

/// The label of the key a code's two sides derive (never Remote
/// assistance's).
const String kFamilyInviteLabel = 'vespertv-photo-invite-v1';

/// A name or words from outside: one line, no control characters, at most
/// [max] letters.
String familyText(String text, int max) {
  final clean = text.replaceAll(RegExp(r'[\x00-\x1f\x7f]+'), ' ').trim();
  final runes = clean.runes;
  return runes.length <= max
      ? clean
      : String.fromCharCodes(runes.take(max)).trimRight();
}
