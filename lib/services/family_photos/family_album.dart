// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../../utils/build_safe_notifier.dart';
import '../app_storage.dart';
import 'family_photo.dart';

/// The album on this TV: the photos as files in the app's own folder, and
/// one small list of what they are. Device only: never synced, transferred
/// or in a backup.
class FamilyAlbum extends ChangeNotifier with BuildSafeNotifier {
  FamilyAlbum(
      {Directory? directory,
      DateTime Function()? now,
      int? keep,
      Future<int> Function()? freeBytes})
      : _directory = directory,
        _now = now ?? DateTime.now,
        _keep = keep ?? defaultKeep,
        _freeBytes = freeBytes ?? AppStorage.freeBytes;

  static FamilyAlbum instance = FamilyAlbum();

  final Directory? _directory;
  final DateTime Function() _now;
  final Future<int> Function() _freeBytes;

  /// A photo as the phone makes it is well under this (1920 px, ~0.4 MB).
  static const maxBytes = 1536 * 1024;
  static const maxSide = 4096;

  static const defaultKeep = 500;
  static const keepChoices = [100, 250, 500, 1000];

  /// How many photos stay. The oldest without a heart leave first.
  int get keep => _keep;
  int _keep;

  /// Storage many photos at once leave free on this TV: a box that runs full
  /// loses its guide and its catalogs first.
  static const spareBytes = 300 * 1024 * 1024;

  /// How many more photos fit before older ones leave, and whether it is the
  /// TV's storage that says so and not [keep].
  Future<({int places, bool lowStorage})> room() async {
    await load();
    final places = _keep > _photos.length ? _keep - _photos.length : 0;
    final free = await _freeBytes();
    if (free < 0) return (places: places, lowStorage: false); // unknown
    final fit = free <= spareBytes ? 0 : (free - spareBytes) ~/ maxBytes;
    return fit < places
        ? (places: fit, lowStorage: true)
        : (places: places, lowStorage: false);
  }

  Directory? _root;
  Future<void>? _loading;
  bool _loaded = false;
  bool get loaded => _loaded;

  List<FamilyPhoto> _photos = const [];

  /// Newest first.
  List<FamilyPhoto> get photos => _photos;
  bool get isEmpty => _photos.isEmpty;
  int get freshCount => _photos.where((p) => p.fresh).length;
  int get bytesUsed => _photos.fold(0, (sum, p) => sum + p.bytes);

  /// Who is in the album, by their newest photo: key and the name on it.
  List<({String key, String name})> get senders {
    final seen = <String>{};
    return [
      for (final p in _photos)
        if (seen.add(p.senderKey)) (key: p.senderKey, name: p.senderName),
    ];
  }

  final _arrived = StreamController<FamilyPhoto>.broadcast();

  /// Each photo that comes in, once it is saved (the pop-up).
  Stream<FamilyPhoto> get arrived => _arrived.stream;

  /// Reads the album once; every other call waits for it.
  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    try {
      final root = _root = _directory ??
          Directory(
            '${(await getApplicationSupportDirectory()).path}'
            '/family_photos',
          );
      final index = File('${root.path}/album.json');
      if (await index.exists()) {
        final json = jsonDecode(await index.readAsString());
        if (json is List) {
          final read = [
            for (final e in json)
              if (FamilyPhoto.fromJson(e) case final p?) p,
          ];
          // A photo whose file is gone (storage cleaned) isn't shown.
          _photos = [
            for (final p in read)
              if (await _file(p.id).exists()) p,
          ];
        }
      }
    } catch (e) {
      debugPrint(
        'FamilyPhotos: the album could not be read '
        '(${e.runtimeType})',
      );
      // The next photo writes the list again: keep what could not be read.
      try {
        await File('${_root!.path}/album.json')
            .rename('${_root!.path}/album.json.bad');
      } catch (_) {}
    }
    _loaded = true;
    debugPrint(
      'FamilyPhotos: ${_photos.length} photos, '
      '${bytesUsed ~/ (1024 * 1024)} MB, $freshCount new',
    );
    notifyListeners();
  }

  File _file(String id) => File('${_root!.path}/$id.jpg');

  /// The photo's file. Only after [load].
  File file(FamilyPhoto p) => _file(p.id);

  FamilyPhoto? byId(String id) => _photos.where((p) => p.id == id).firstOrNull;

  /// Saves one at a time, in the order they came.
  Future<void> _turn = Future.value();
  Future<T> _inTurn<T>(Future<T> Function() body) {
    final done = _turn.then((_) => body());
    _turn = done.then((_) {}, onError: (Object _) {});
    return done;
  }

  Future<FamilyPhotoResult> take(FamilyPhotoDelivery d) async {
    await load();
    return _inTurn(() async {
      if (!FamilyPhoto.validId(d.id)) return FamilyPhotoResult.failed;
      if (byId(d.id) != null) return FamilyPhotoResult.duplicate;
      final size = jpegSize(d.jpeg);
      if (size == null ||
          d.jpeg.length > maxBytes ||
          size.width > maxSide ||
          size.height > maxSide) {
        debugPrint(
          'FamilyPhotos: not a photo this TV takes '
          '(${d.jpeg.length} bytes)',
        );
        return FamilyPhotoResult.failed;
      }
      final batch = d.batch;
      if (batch != null) {
        final (:places, :lowStorage) = await room();
        // Nobody's older photos make up for a TV that runs out of storage.
        if (places == 0 && (lowStorage || !batch.push)) {
          return FamilyPhotoResult.full;
        }
      }
      final target = _file(d.id);
      final part = File('${target.path}.part');
      try {
        await target.parent.create(recursive: true);
        await part.writeAsBytes(d.jpeg, flush: true);
        await part.rename(target.path);
      } catch (e) {
        debugPrint('FamilyPhotos: saving failed (${e.runtimeType})');
        try {
          if (await part.exists()) await part.delete();
        } catch (_) {}
        return FamilyPhotoResult.failed;
      }
      final photo = FamilyPhoto(
        id: d.id,
        senderKey: d.senderKey,
        senderName: _short(d.senderName, 40),
        words: _short(d.words, FamilyPhoto.maxWords),
        sentAt: d.sentAt,
        receivedAt: _now(),
        width: size.width,
        height: size.height,
        bytes: d.jpeg.length,
        batch: batch,
      );
      _photos = [photo, ..._photos];
      await _trim(justIn: photo.id);
      await _write();
      batch == null ? notifyListeners() : _tellSoon();
      _arrived.add(photo);
      return FamilyPhotoResult.saved;
    });
  }

  /// One of many photos: whoever shows the album (Home, the grid) draws it
  /// again twice a second at most, not for each of them.
  static const _tellEvery = Duration(milliseconds: 500);
  DateTime? _toldAt;
  Timer? _telling;

  void _tellSoon() {
    if (_telling != null) return;
    final now = DateTime.now();
    final since = _toldAt == null ? _tellEvery : now.difference(_toldAt!);
    if (since >= _tellEvery || since.isNegative) {
      _toldAt = now;
      return notifyListeners();
    }
    _telling = Timer(_tellEvery - since, () {
      _telling = null;
      _toldAt = DateTime.now();
      notifyListeners();
    });
  }

  /// One line, no control characters, whole letters (an emoji is never cut).
  static String _short(String text, int max) {
    final clean = text.replaceAll(RegExp(r'[\x00-\x1f\x7f]+'), ' ').trim();
    final runes = clean.runes;
    return runes.length <= max
        ? clean
        : '${String.fromCharCodes(runes.take(max - 1)).trimRight()}…';
  }

  Future<void> seen(String id) => _change(id, (p) => p.copyWith(fresh: false));

  Future<void> setHeart(String id, bool on) =>
      _change(id, (p) => p.copyWith(heart: on, fresh: false));

  Future<void> _change(
    String id,
    FamilyPhoto Function(FamilyPhoto) with_,
  ) async {
    await load();
    return _inTurn(() async {
      final i = _photos.indexWhere((p) => p.id == id);
      if (i < 0) return;
      final next = with_(_photos[i]);
      if (next.heart == _photos[i].heart && next.fresh == _photos[i].fresh) {
        return;
      }
      _photos = [..._photos]..[i] = next;
      notifyListeners();
      await _write();
    });
  }

  Future<void> delete(String id) async {
    await load();
    return _inTurn(() async {
      final p = byId(id);
      if (p == null) return;
      _photos = [
        for (final q in _photos)
          if (q.id != id) q,
      ];
      notifyListeners();
      await _write();
      await _remove(id);
    });
  }

  Future<void> setKeep(int count) async {
    _keep = count;
    await load();
    return _inTurn(() async {
      final before = _photos.length;
      await _trim();
      if (_photos.length != before) await _write();
      notifyListeners();
    });
  }

  /// Too many: the oldest without a heart leave first, then the oldest.
  /// [justIn] stays: in an album full of hearts it would be the only one
  /// without.
  Future<void> _trim({String? justIn}) async {
    final over = _photos.length - _keep;
    if (over <= 0) return;
    final oldest = _photos.reversed.toList();
    final leaving = [
      ...oldest.where((p) => !p.heart && p.id != justIn),
      ...oldest.where((p) => p.heart),
    ].take(over).map((p) => p.id).toSet();
    _photos = [
      for (final p in _photos)
        if (!leaving.contains(p.id)) p,
    ];
    for (final id in leaving) {
      await _remove(id);
    }
  }

  Future<void> _remove(String id) async {
    try {
      final f = _file(id);
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }

  /// Each photo's line in the list, made once: with 500 photos the whole
  /// list for each new one is a stutter on a slow box.
  static final _lines = Expando<String>();

  Future<void> _write() async {
    try {
      final index = File('${_root!.path}/album.json');
      await index.parent.create(recursive: true);
      final part = File('${index.path}.part');
      await part.writeAsString(
        '[${_photos.map((p) => _lines[p] ??= jsonEncode(p.toJson())).join(',')}]',
        flush: true,
      );
      await part.rename(index.path);
    } catch (e) {
      debugPrint(
        'FamilyPhotos: the album could not be saved '
        '(${e.runtimeType})',
      );
    }
  }

  @override
  void dispose() {
    _telling?.cancel();
    unawaited(_arrived.close());
    super.dispose();
  }

  /// A JPEG's width and height from its header, null when it isn't one:
  /// nothing is decoded on the TV before the engine shows it.
  static ({int width, int height})? jpegSize(Uint8List b) {
    if (b.length < 4 || b[0] != 0xff || b[1] != 0xd8) return null;
    var i = 2;
    while (i + 9 < b.length) {
      if (b[i] != 0xff) return null;
      final marker = b[i + 1];
      if (marker == 0xff) {
        i++;
        continue;
      }
      // Start of frame: every coding but the tables' own markers.
      if (marker >= 0xc0 &&
          marker <= 0xcf &&
          marker != 0xc4 &&
          marker != 0xc8 &&
          marker != 0xcc) {
        final h = b[i + 5] << 8 | b[i + 6], w = b[i + 7] << 8 | b[i + 8];
        return w > 0 && h > 0 ? (width: w, height: h) : null;
      }
      if (marker == 0xda || marker == 0xd9) return null;
      final length = b[i + 2] << 8 | b[i + 3];
      if (length < 2) return null;
      i += 2 + length;
    }
    return null;
  }
}
