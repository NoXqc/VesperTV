import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';

import 'profile_photos.dart';

/// Home's own wallpaper (Settings > Interface > Tabs > Home wallpaper; idea
/// from a Discord user, owner 2026-11-10). One 16:9 JPEG per viewer in app
/// support, never sent anywhere and never part of a transfer or backup
/// (it's a file, not a setting). Home shows it behind the hero whenever the
/// focused card has no art of its own; it replaces the live channels'
/// colour glow (owner: "when wallpaper is used it supersedes the channel
/// banner"). More of them ([files]) for Home > Background > Wallpapers.
class HomeWallpaper {
  HomeWallpaper({this.directory});

  static final instance = HomeWallpaper();

  /// Tests point this at a temporary folder.
  final Directory? directory;

  /// Bumped on every save / removal so a mounted Home reloads it.
  final changes = ValueNotifier<int>(0);

  /// What a phone may send (the phone page already resizes it to 1920 wide)
  /// and what a computer's file picker may hand over.
  static const maxBytes = 15 * 1024 * 1024;
  static const width = 1920, height = 1080;

  Future<Directory> _root() async =>
      directory ??
      Directory('${(await getApplicationSupportDirectory()).path}/wallpapers');

  Future<File> file(String viewerId) async {
    if (!ProfilePhotos.validId(viewerId)) {
      throw const FormatException('Invalid profile id');
    }
    return File('${(await _root()).path}/$viewerId.jpg');
  }

  /// At most this many pictures per viewer (owner, 2026-12-29: a slideshow
  /// "from movies, wallpapers or family photos").
  static const most = 12;

  Future<File> _slot(String viewerId, int n) async {
    final first = await file(viewerId);
    return n == 1
        ? first
        : File('${first.parent.path}/$viewerId.$n.jpg');
  }

  /// The viewer's pictures. The first one is the wallpaper wherever only one
  /// shows (Settings, the Frost theme, Who is watching?).
  Future<List<File>> files(String viewerId) async => [
        for (var n = 1; n <= most; n++)
          if (await (await _slot(viewerId, n)).exists())
            await _slot(viewerId, n),
      ];

  /// The viewer's wallpaper, or null when there is none (or it can't be read).
  Future<Uint8List?> load(String viewerId) async {
    try {
      final f = await file(viewerId);
      if (!await f.exists()) return null;
      final bytes = await f.readAsBytes();
      return bytes.isEmpty ? null : bytes;
    } catch (_) {
      return null;
    }
  }

  Future<bool> exists(String viewerId) async => await load(viewerId) != null;

  /// Any JPEG / PNG -> a 16:9 crop (centre), at most [width] x [height],
  /// JPEG 85. Throws [FormatException] for anything else.
  static Uint8List normalize(Uint8List bytes) {
    final mime = ProfilePhotos.mime(bytes);
    if (bytes.isEmpty || bytes.length > maxBytes || mime == null) {
      throw const FormatException('Invalid picture');
    }
    final img.Decoder decoder =
        mime == 'image/png' ? img.PngDecoder() : img.JpegDecoder();
    final info = decoder.startDecode(bytes);
    if (info == null ||
        info.width <= 0 ||
        info.height <= 0 ||
        info.width * info.height > 40000000) {
      throw const FormatException('Invalid picture dimensions');
    }
    final decoded = decoder.decodeFrame(0);
    if (decoded == null) throw const FormatException('Invalid picture');
    final image = img.bakeOrientation(decoded);
    // Centre crop to 16:9.
    var w = image.width, h = image.height;
    if (w * 9 > h * 16) {
      w = (h * 16 / 9).round();
    } else {
      h = (w * 9 / 16).round();
    }
    final crop = img.copyCrop(
      image,
      x: (image.width - w) ~/ 2,
      y: (image.height - h) ~/ 2,
      width: w,
      height: h,
    );
    final out = w > width
        ? img.copyResize(
            crop,
            width: width,
            height: height,
            interpolation: img.Interpolation.average,
          )
        : crop;
    return Uint8List.fromList(img.encodeJpg(out, quality: 85));
  }

  /// The first picture, in place of the one there.
  Future<void> save(String viewerId, Uint8List bytes) async =>
      _write(await file(viewerId), bytes);

  /// One more picture, and the first: what the viewer just picked shows.
  Future<bool> addFirst(String viewerId, Uint8List bytes) async {
    final target = await _free(viewerId);
    if (target == null) return false;
    await _write(target, bytes);
    await putFirst(viewerId, target);
    return true;
  }

  Future<File?> _free(String viewerId) async {
    for (var n = 1; n <= most; n++) {
      final slot = await _slot(viewerId, n);
      if (!await slot.exists()) return slot;
    }
    return null;
  }

  /// [picture] becomes the first one; the first takes its place.
  Future<void> putFirst(String viewerId, File picture) async {
    final first = await file(viewerId);
    if (first.path == picture.path || !await picture.exists()) return;
    final aside = File('${first.path}.tmp');
    if (await first.exists()) await first.rename(aside.path);
    await picture.rename(first.path);
    if (await aside.exists()) await aside.rename(picture.path);
    changes.value++;
  }

  /// Takes [picture] away; the next one is first when it was.
  Future<void> removeOne(String viewerId, File picture) async {
    if (await picture.exists()) await picture.delete();
    final first = await file(viewerId);
    if (!await first.exists()) {
      final left = await files(viewerId);
      if (left.isNotEmpty) await left.first.rename(first.path);
    }
    changes.value++;
  }

  Future<void> _write(File target, Uint8List bytes) async {
    final normalized = await compute(normalize, bytes);
    await target.parent.create(recursive: true);
    // Only a finished file replaces the old one.
    final pending = File('${target.path}.tmp');
    await pending.writeAsBytes(normalized, flush: true);
    if (await target.exists()) await target.delete();
    await pending.rename(target.path);
    changes.value++;
  }

  /// All of the viewer's pictures.
  Future<void> remove(String viewerId) async {
    for (var n = 1; n <= most; n++) {
      final target = await _slot(viewerId, n);
      if (await target.exists()) await target.delete();
      final pending = File('${target.path}.tmp');
      if (await pending.exists()) await pending.delete();
    }
    changes.value++;
  }
}
