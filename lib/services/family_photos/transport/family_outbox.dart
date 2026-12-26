// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../family_photo.dart';
import '../family_post.dart';
import 'family_wire.dart' show familyBatch;

/// One photo for one TV, as the phone keeps it until (and after) it arrived.
class FamilyOutboxEntry {
  FamilyOutboxEntry({
    required this.id,
    required this.photoId,
    required this.tvKey,
    required this.tvName,
    this.words = '',
    required this.sentAt,
    DateTime? queuedAt,
    this.state = FamilyPostState.waiting,
    this.heart = false,
    this.batch,
  }) : queuedAt = queuedAt ?? sentAt;

  final String id, photoId, words;
  String tvKey, tvName;
  final DateTime sentAt;

  /// Since when it waits: [sentAt], or the last "try again".
  DateTime queuedAt;
  FamilyPostState state;
  bool heart;

  /// The photos it was sent with.
  final FamilyBatch? batch;

  Map<String, Object?> toJson() => {
        'i': id,
        'p': photoId,
        't': tvKey,
        'n': tvName,
        if (words.isNotEmpty) 'w': words,
        's': sentAt.millisecondsSinceEpoch,
        if (queuedAt != sentAt) 'q': queuedAt.millisecondsSinceEpoch,
        // One cut off half way goes again: the TV knows a photo it has.
        'z': switch (state) {
          FamilyPostState.sending ||
          FamilyPostState.asking =>
            FamilyPostState.waiting.name,
          _ => state.name,
        },
        if (heart) 'l': true,
        if (batch case final batch?) ...{
          'g': batch.id,
          'c': batch.count,
          if (batch.push) 'u': true,
        },
      };

  static FamilyOutboxEntry? fromJson(Object? json) {
    if (json is! Map ||
        json['i'] is! String ||
        json['p'] is! String ||
        json['t'] is! String ||
        json['s'] is! num ||
        !FamilyPhoto.validId(json['p'] as String)) {
      return null;
    }
    DateTime at(Object? v) =>
        DateTime.fromMillisecondsSinceEpoch((v as num).toInt());
    final sentAt = at(json['s']);
    return FamilyOutboxEntry(
      id: json['i'] as String,
      photoId: json['p'] as String,
      tvKey: json['t'] as String,
      tvName: json['n'] is String ? json['n'] as String : 'TV',
      words: json['w'] is String ? json['w'] as String : '',
      sentAt: sentAt,
      queuedAt: json['q'] is num ? at(json['q']) : sentAt,
      state: FamilyPostState.values
              .where((s) => s.name == json['z'])
              .firstOrNull ??
          FamilyPostState.waiting,
      heart: json['l'] == true,
      batch: familyBatch(json['g'], json['c'], push: json['u'] == true),
    );
  }
}

/// The photos on their way, on this phone: one file each and a small list,
/// in the app's own folder. Survives a restart.
class FamilyOutbox {
  FamilyOutbox(this._folder);
  final Future<Directory> Function() _folder;

  Directory? _root;
  List<FamilyOutboxEntry> entries = [];

  String path(String photoId) => '${_root?.path ?? ''}/$photoId.jpg';

  Future<void> load() async {
    try {
      final root = _root = await _folder();
      final list = File('${root.path}/post.json');
      if (!await list.exists()) return;
      final json = jsonDecode(await list.readAsString());
      final read = [
        if (json is List)
          for (final e in json)
            if (FamilyOutboxEntry.fromJson(e) case final entry?) entry,
      ];
      entries = [
        for (final e in read)
          // Its picture is gone (storage cleaned): nothing left to send.
          if (await File(path(e.photoId)).exists()) e,
      ];
      await _sweep(root);
    } catch (e) {
      debugPrint('FamilyPhotos: the photos to send could not be read '
          '(${e.runtimeType})');
    }
  }

  /// Files no entry speaks of (the app closed between the two writes).
  Future<void> _sweep(Directory root) async {
    final used = {for (final e in entries) '${e.photoId}.jpg'};
    await for (final f in root.list()) {
      if (f is! File) continue;
      final name = f.uri.pathSegments.last;
      if (name != 'post.json' && !used.contains(name)) await _delete(f);
    }
  }

  Future<void> addPhoto(String photoId, Uint8List jpeg) async {
    final root = _root ??= await _folder();
    await root.create(recursive: true);
    final file = File(path(photoId));
    final part = File('${file.path}.part');
    await part.writeAsBytes(jpeg, flush: true);
    await part.rename(file.path);
  }

  /// Null when it can't be read any more.
  Future<Uint8List?> photo(String photoId) async {
    try {
      return await File(path(photoId)).readAsBytes();
    } catch (_) {
      return null;
    }
  }

  /// Takes [gone] off the list, and their files once nothing needs them.
  Future<void> drop(Iterable<FamilyOutboxEntry> gone) async {
    final out = gone.toSet();
    if (out.isEmpty) return;
    entries.removeWhere(out.contains);
    await save();
    final used = {for (final e in entries) e.photoId};
    for (final id in {for (final e in out) e.photoId}) {
      if (!used.contains(id)) await _delete(File(path(id)));
    }
  }

  static Future<void> _delete(File f) async {
    try {
      await f.delete();
    } catch (_) {}
  }

  Future<void> _turn = Future.value();

  /// Writes the list as it is by then; one write at a time.
  Future<void> save() => _turn = _turn.then((_) async {
        final root = _root;
        if (root == null) return;
        try {
          await root.create(recursive: true);
          final list = File('${root.path}/post.json');
          final part = File('${list.path}.part');
          await part.writeAsString(
              jsonEncode([for (final e in entries) e.toJson()]),
              flush: true);
          await part.rename(list.path);
        } catch (e) {
          debugPrint('FamilyPhotos: the photos to send could not be saved '
              '(${e.runtimeType})');
        }
      });
}
