// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/foundation.dart';

/// What the pages of Family photos ask of the way a photo travels: the TV's
/// side ([FamilyPhotoDoor]) and the phone's ([FamilyPhotoPost]). How it
/// travels (the Wi-Fi, the relay's memory, sealed) is theirs alone.

// ------------------------------------------------------------------- the TV

/// Someone whose photos this TV takes.
class FamilySender {
  const FamilySender({
    required this.key,
    required this.name,
    this.own = false,
    required this.since,
  });

  /// The phone's public key (`FamilyPhoto.senderKey`).
  final String key;
  final String name;

  /// One of this home's own devices (on the same sync), not let in by hand.
  final bool own;
  final DateTime since;
}

enum FamilyInviteStage {
  /// The code is on screen, nobody typed it yet.
  waiting,

  /// A phone typed it: "Let {name} send photos to this TV?", with [check] on
  /// both screens.
  asking,

  /// Let in.
  done,

  /// Ten minutes went by, or the answer was no: a new code is needed.
  over,

  /// VesperTV's server can't be reached: only phones on this Wi-Fi can be
  /// let in now.
  unavailable,
}

class FamilyInvite {
  const FamilyInvite(
    this.stage, {
    this.code = '',
    this.expiresAt,
    this.name = '',
    this.check = '',
  });
  final FamilyInviteStage stage;

  /// Six digits.
  final String code;
  final DateTime? expiresAt;
  final String name;

  /// Four digits, the same on the phone.
  final String check;
}

/// The TV's side: takes photos while VesperTV is open and hands them to
/// `FamilyAlbum.take`.
abstract interface class FamilyPhotoDoor implements Listenable {
  /// Everyone let in, own devices first.
  List<FamilySender> get senders;

  /// Their photos stay in the album; a new one is refused until they are let
  /// in again.
  Future<void> remove(String senderKey);

  /// The code page: null when it is closed.
  ValueListenable<FamilyInvite?> get invite;
  Future<void> openInvite();

  /// The viewer's answer to [FamilyInviteStage.asking].
  Future<void> answerInvite(bool allow);
  void closeInvite();
}

// ---------------------------------------------------------------- the phone

enum FamilyTvReach {
  /// On this Wi-Fi, VesperTV open.
  wifi,

  /// Open somewhere else, reached through the relay.
  away,

  /// VesperTV isn't open there: the photo waits on the phone.
  off,
}

/// A TV this phone can send to.
class FamilyTv {
  const FamilyTv({
    required this.key,
    required this.name,
    this.reach = FamilyTvReach.off,
    this.own = false,
    this.known = true,
  });
  final String key;
  final String name;
  final FamilyTvReach reach;

  /// On this phone's own sync.
  final bool own;

  /// False: seen on this Wi-Fi, asks its viewer the first time.
  final bool known;
}

enum FamilyPostState {
  /// On the phone, until that TV is on.
  waiting,
  sending,

  /// The TV asks its viewer whether this phone may send.
  asking,
  arrived,

  /// The TV doesn't take this phone's photos.
  refused,

  /// It can't be sent (the photo itself, or the TV has no room).
  failed,
}

/// One photo on its way to one TV, or there.
class FamilyPosted {
  const FamilyPosted({
    required this.id,
    required this.photoId,
    required this.tvKey,
    required this.tvName,
    this.words = '',
    required this.sentAt,
    required this.state,
    this.heart = false,
    required this.preview,
  });
  final String id;
  final String photoId, tvKey, tvName, words;
  final DateTime sentAt;
  final FamilyPostState state;

  /// Somebody there sent a heart back.
  final bool heart;

  /// The photo as it was made for the TV, a file on this phone.
  final String preview;
}

enum FamilyJoinResult { joined, wrongCode, refused, noAnswer, unavailable }

/// The phone's side.
abstract interface class FamilyPhotoPost implements Listenable {
  /// The name on the photos ("From Anna"): the profile's until it's changed.
  String get name;

  /// Somebody chose it; false = it is only what the phone is called
  /// ("Pixel 9"), which says little on a family's TV.
  bool get named;
  Future<void> setName(String name);

  /// Known TVs at once, then who is on. [lookForTvs] searches again.
  List<FamilyTv> get tvs;
  bool get looking;
  Future<void> lookForTvs();

  /// [jpeg]: made with `FamilyPhotoMaker`. Returns as soon as it is saved on
  /// this phone; [posted] tells the rest.
  Future<void> send(
    Uint8List jpeg, {
    String words = '',
    required Iterable<String> to,
  });

  /// Newest first: everything on its way, and what arrived in 30 days.
  List<FamilyPosted> get posted;

  /// The page with [posted] is open: hearts are asked for every few seconds.
  set watched(bool value);
  Future<void> retry();

  /// Takes one off the list (still waiting: it won't be sent).
  Future<void> forget(String postedId);

  /// Types a TV's code. [onCheck]: the four digits to compare, while that TV
  /// asks its viewer.
  Future<FamilyJoinResult> join(
    String code, {
    void Function(String tvName, String check)? onCheck,
  });
  void cancelJoin();

  /// This phone doesn't send to that TV any more.
  Future<void> leave(String tvKey);
}
