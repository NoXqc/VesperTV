// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:typed_data';

/// Family photos (owner, 2026-12-23): a phone sends a photo, it arrives on a
/// TV, lives in an album there and doubles as a screen saver. Never kept on
/// VesperTV's server: saved on the sender's phone and on the TV, nowhere
/// else. dev-notes/family-photos.md.
///
/// One photo of the album on this TV.
class FamilyPhoto {
  const FamilyPhoto({
    required this.id,
    required this.senderKey,
    required this.senderName,
    this.words = '',
    required this.sentAt,
    required this.receivedAt,
    required this.width,
    required this.height,
    required this.bytes,
    this.heart = false,
    this.fresh = true,
    this.batch,
  });

  /// Made by the phone (16 random bytes, base64url): the same photo sent
  /// again is known by it.
  final String id;

  /// The phone it came from (its public key), and the name it gave.
  final String senderKey;
  final String senderName;

  /// "First day at the beach!", at most [maxWords] letters. May be empty.
  final String words;
  final DateTime sentAt;
  final DateTime receivedAt;
  final int width, height, bytes;

  /// The viewer sent a heart back: kept when the album is full.
  final bool heart;

  /// Not looked at yet (the NEW tag).
  final bool fresh;

  /// The photos it was sent with. Only on one that has just arrived
  /// (`FamilyAlbum.arrived`), never saved.
  final FamilyBatch? batch;

  static const maxWords = 140;

  FamilyPhoto copyWith({bool? heart, bool? fresh}) => FamilyPhoto(
        id: id,
        senderKey: senderKey,
        senderName: senderName,
        words: words,
        sentAt: sentAt,
        receivedAt: receivedAt,
        width: width,
        height: height,
        bytes: bytes,
        heart: heart ?? this.heart,
        fresh: fresh ?? this.fresh,
      );

  Map<String, Object?> toJson() => {
        'id': id,
        'k': senderKey,
        'n': senderName,
        if (words.isNotEmpty) 't': words,
        's': sentAt.millisecondsSinceEpoch,
        'r': receivedAt.millisecondsSinceEpoch,
        'w': width,
        'h': height,
        'b': bytes,
        if (heart) 'l': true,
        if (fresh) 'f': true,
      };

  static FamilyPhoto? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    if (id is! String || !validId(id)) return null;
    int n(String k) => json[k] is num ? (json[k] as num).toInt() : 0;
    String s(String k) => json[k] is String ? json[k] as String : '';
    return FamilyPhoto(
      id: id,
      senderKey: s('k'),
      senderName: s('n'),
      words: s('t'),
      sentAt: DateTime.fromMillisecondsSinceEpoch(n('s')),
      receivedAt: DateTime.fromMillisecondsSinceEpoch(n('r')),
      width: n('w'),
      height: n('h'),
      bytes: n('b'),
      heart: json['l'] == true,
      fresh: json['f'] == true,
    );
  }

  /// Ids name files: nothing else gets in.
  static bool validId(String id) =>
      RegExp(r'^[A-Za-z0-9_-]{16,64}$').hasMatch(id);
}

/// Photos sent together, "34 photos": one pop-up for all of them, and none of
/// them pushes older photos out of a full album unless whoever sent them was
/// told ([push]).
class FamilyBatch {
  const FamilyBatch(this.id, this.count,
      {this.push = false, this.watched = false});

  /// Made like a photo's id.
  final String id;
  final int count;

  /// The sender chose it: older photos without a heart leave to make room.
  final bool push;

  /// Somebody stands at this TV and sees them come in (its QR code page): no
  /// pop-up at all.
  final bool watched;

  static const most = 1000;
}

/// A photo as it arrives, opened and checked by the door
/// ([FamilyPhotoDoor]), for the album to keep.
class FamilyPhotoDelivery {
  const FamilyPhotoDelivery({
    required this.id,
    required this.senderKey,
    required this.senderName,
    this.words = '',
    required this.sentAt,
    required this.jpeg,
    this.batch,
  });

  final String id, senderKey, senderName, words;
  final DateTime sentAt;
  final Uint8List jpeg;

  /// Null: a photo on its own.
  final FamilyBatch? batch;
}

/// What became of a photo on the TV: the answer the phone gets.
enum FamilyPhotoResult {
  /// In the album.
  saved,

  /// It was already there (sent again after a lost answer): fine too.
  duplicate,

  /// This phone may not send here (removed, or the viewer said no).
  refused,

  /// Not a photo, too large, or the TV has no room for it.
  failed,

  /// One of a [FamilyBatch] that may not push older photos out, and the album
  /// (or the TV's storage) is full.
  full;

  bool get arrived => this == saved || this == duplicate;
}
