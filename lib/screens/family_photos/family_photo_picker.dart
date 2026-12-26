// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';

import '../../utils/desktop_platform.dart';

/// A photo the viewer chose: a file, ours to delete ([temporary]: the copy a
/// phone's picker made) or theirs.
class PickedPhoto {
  const PickedPhoto(this.path, {this.temporary = false});
  final String path;
  final bool temporary;

  Future<void> done() async {
    if (!temporary) return;
    try {
      await File(path).delete();
    } catch (_) {}
  }
}

/// This device has no way to choose a photo (a TV box without a picker).
class NoPhotoPicker implements Exception {}

/// The system's own photo picker: no permission to read the gallery is ever
/// asked for, only the chosen photos come (Android's photo picker, an
/// iPhone's PHPicker, a computer's file dialog). Channel
/// `vespertv/family_photos`: FamilyPhotoPicker.kt, `VesperPhotoPicker` in
/// ios/Runner/AppDelegate.swift.
class FamilyPhotoPicker {
  FamilyPhotoPicker._();

  static const channel = MethodChannel('vespertv/family_photos');

  /// At most this many at once.
  static const most = 50;

  static Future<List<PickedPhoto>> pick() async {
    if (Platform.isAndroid || isIosTarget) {
      try {
        final paths =
            await channel.invokeListMethod<String>('pick', {'max': most});
        return [
          for (final p in paths ?? const <String>[])
            PickedPhoto(p, temporary: true),
        ];
      } on MissingPluginException {
        throw NoPhotoPicker();
      } on PlatformException catch (e) {
        if (e.code == 'NO_PICKER') throw NoPhotoPicker();
        rethrow;
      }
    }
    if (!isDesktop) throw NoPhotoPicker();
    final files = await openFiles(acceptedTypeGroups: const [
      XTypeGroup(
        label: 'Photos',
        extensions: [
          'jpg',
          'jpeg',
          'png',
          'webp',
          'heic',
          'heif',
          'gif',
          'bmp'
        ],
        mimeTypes: ['image/*'],
        uniformTypeIdentifiers: ['public.image'],
      ),
    ]);
    return [for (final f in files.take(most)) PickedPhoto(f.path)];
  }
}
