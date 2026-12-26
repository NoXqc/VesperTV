// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../../l10n/l10n.dart';
import '../../play_on_tv/play_on_tv_protocol.dart' show randomPlayOnTvId;
import '../family_album.dart';
import '../family_photo.dart';
import '../family_post.dart';
import 'family_wire.dart';

/// Where the page for a phone's browser is, under [kFamilyPhotosPath].
const String kFamilyVisitPath = '${kFamilyPhotosPath}add/';

/// One visit of "Add pictures from phone": a page on this TV's own server
/// that takes many photos from any phone's browser on the same Wi-Fi, while
/// the TV shows its QR code (owner, 2026-12-24: "someone could upload a bunch
/// directly on their tv box").
///
/// - `GET  add/<visit>`: the page (assets/pair/photos.html).
/// - `POST add/<visit>/hello`: how many fit, how many are to come.
/// - `POST add/<visit>/photo`: one photo, made small by the page.
///
/// What a phone says is sealed with [key], which is only in the QR code (after
/// the link's '#', so it never goes over the network): somebody else on the
/// Wi-Fi can neither send photos nor see them. The visit ends with the TV's
/// page, or [life] after anybody used it.
class FamilyVisitHost {
  FamilyVisitHost({
    required this.album,
    required this.tvName,
    required this.address,
    required this.show,
    required DateTime Function() now,
    this.life = const Duration(minutes: 15),
    this.patience = const Duration(seconds: 25),
  }) : _now = now;

  final FamilyAlbum album;
  final String Function() tvName;
  final Future<({String host, int port})?> Function() address;
  final void Function(FamilyVisit state) show;
  final DateTime Function() _now;
  final Duration life;

  /// A phone that says nothing this long, with photos to come, has stopped.
  final Duration patience;

  final String id = randomPlayOnTvId();
  final List<int> key = familyRandom(32);

  /// The page makes photos of 1920 px: nothing larger gets in here.
  static const maxSide = 2048;

  /// Photos being opened and saved or waiting for their turn: the page sends
  /// one after another, so more than a few phones at once is somebody else's
  /// program.
  static const _atOnce = 6;
  static const _perMinute = 600;

  FamilyVisitStage _stage = FamilyVisitStage.opening;
  String _link = '';
  ({int places, bool lowStorage})? _room;
  int _added = 0;
  Timer? _ending, _stalling;
  bool _closed = false, _stalled = false;

  /// What each phone said last about the photos it sends together.
  final _batches = <String, ({int left, int missed})>{};

  /// Photos that came in: one sent again (its answer got lost) is there, also
  /// when the viewer deleted it meanwhile.
  final _taken = <String>{};

  bool get isOpen => !_closed && _stage != FamilyVisitStage.over;

  Future<void> open() async {
    _used();
    _tell();
    await album.load();
    await reached();
    await roomChanged();
    debugPrint('FamilyPhotos: the page for phones is open '
        '(${_stage.name}, room for ${_room?.places})');
  }

  /// This TV's server started, maybe somewhere else than before.
  Future<void> reached() async {
    final at = await address();
    if (!isOpen) return;
    _link = at == null
        ? ''
        : 'http://${at.host}:${at.port}$kFamilyVisitPath$id#${familyB64(key)}';
    _stage = at == null ? FamilyVisitStage.offline : FamilyVisitStage.open;
    _tell();
  }

  Future<void> roomChanged() async {
    final room = await album.room();
    if (_closed) return;
    _room = room;
    _tell();
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _ending?.cancel();
    _stalling?.cancel();
    debugPrint('FamilyPhotos: the page for phones is closed '
        '($_added photos came in)');
  }

  void _used() {
    _ending?.cancel();
    _stalling?.cancel();
    _stalled = false;
    if (_closed) return;
    _stalling = Timer(patience, () {
      _stalled = true;
      _tell();
    });
    _ending = Timer(life, () {
      _stage = FamilyVisitStage.over;
      _batches.clear();
      debugPrint('FamilyPhotos: the code for phones has ended');
      _tell();
    });
  }

  void _tell() {
    if (_closed) return;
    final coming = _batches.values.fold(0, (n, b) => n + b.left);
    show(FamilyVisit(
      _stage,
      link: _link,
      added: _added,
      coming: coming,
      missed: _batches.values.fold(0, (n, b) => n + b.missed),
      stalled: _stalled && coming > 0,
      room: _room?.places,
      lowStorage: _room?.lowStorage ?? false,
    ));
  }

  // ---------------------------------------------------------------- requests

  int _minute = 0, _hits = 0, _inHand = 0;

  /// Every request to this visit, whoever sends it.
  bool count() {
    final minute = _now().millisecondsSinceEpoch ~/ 60000;
    if (minute != _minute) {
      _minute = minute;
      _hits = 0;
    }
    return ++_hits <= _perMinute;
  }

  /// The status and what to say to a phone that POSTs [sealed] to [what].
  Future<(int, Map<String, Object?>?)> answer(
      String what, Uint8List sealed) async {
    if (!isOpen) return (HttpStatus.gone, null);
    if (what != 'hello' && what != 'photo') return (HttpStatus.notFound, null);
    if (_inHand >= _atOnce) return (HttpStatus.serviceUnavailable, null);
    _inHand++;
    try {
      // One after another: a weak box opens and saves one photo at a time.
      return await _inTurn(() => _answer(what, sealed));
    } finally {
      _inHand--;
    }
  }

  Future<void> _turn = Future.value();
  Future<T> _inTurn<T>(Future<T> Function() body) {
    final done = _turn.then((_) => body());
    _turn = done.then((_) {}, onError: (Object _) {});
    return done;
  }

  Future<(int, Map<String, Object?>?)> _answer(
      String what, Uint8List sealed) async {
    final box = await openFamilyBox(key, sealed, FamilyAad.visit(id, what));
    // Closed while it waited: the phone hears that the code has ended.
    if (!isOpen) return (HttpStatus.gone, null);
    final said = box == null ? null : _words(box);
    if (said == null) {
      debugPrint('FamilyPhotos: a message this visit can\'t open');
      return (HttpStatus.forbidden, null);
    }
    _used();
    final (words, jpeg) = said;
    FamilyPhotoResult? result;
    if (what == 'photo') {
      result = await _take(words, jpeg);
      if (result == FamilyPhotoResult.saved) _added++;
    }
    final batch = words['b'];
    if (batch is String && FamilyPhoto.validId(batch)) {
      int n(String k) => switch (words[k]) {
            final num v => v.toInt().clamp(0, FamilyBatch.most),
            _ => 0,
          };
      if (_batches.length < 40 || _batches.containsKey(batch)) {
        _batches[batch] = (left: n('l'), missed: n('x'));
      }
    }
    final room = _room = await album.room();
    _tell();
    return (
      HttpStatus.ok,
      {
        if (result != null) 'r': result.name,
        'tv': tvName(),
        'room': room.places,
        if (room.lowStorage) 'low': true,
      }
    );
  }

  /// `[n16][words, JSON][photo]`.
  static (Map<Object?, Object?>, Uint8List)? _words(Uint8List box) {
    try {
      final end = 2 + (box[0] << 8 | box[1]);
      final words = jsonDecode(utf8.decode(Uint8List.sublistView(box, 2, end)));
      return words is Map ? (words, Uint8List.sublistView(box, end)) : null;
    } catch (_) {
      return null;
    }
  }

  Future<FamilyPhotoResult> _take(
      Map<Object?, Object?> words, Uint8List jpeg) async {
    String s(String k, int max) =>
        familyText(words[k] is String ? words[k] as String : '', max);
    final photoId = s('i', 64), phone = s('s', 40);
    final batch = familyBatch(words['b'], words['c'], watched: true);
    if (!FamilyPhoto.validId(photoId) || batch == null) {
      return FamilyPhotoResult.failed;
    }
    if (_taken.contains(photoId)) return FamilyPhotoResult.duplicate;
    final size = FamilyAlbum.jpegSize(jpeg);
    if (size == null || size.width > maxSide || size.height > maxSide) {
      return FamilyPhotoResult.failed;
    }
    final name = s('n', 40);
    final result = await album.take(FamilyPhotoDelivery(
      id: photoId,
      // This phone's browser: the same one is known again next time.
      senderKey: 'web:${FamilyPhoto.validId(phone) ? phone : id}',
      senderName: name.isEmpty ? tr('Phone') : name,
      sentAt: _now(),
      jpeg: jpeg,
      batch: batch,
    ));
    if (result.arrived) _taken.add(photoId);
    if (result != FamilyPhotoResult.saved) {
      debugPrint('FamilyPhotos: a photo from the page: ${result.name}');
    }
    return result;
  }
}
