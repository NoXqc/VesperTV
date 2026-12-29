// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'disk_space.dart';
import 'network_share.dart';

/// Where a computer's download or saved programme goes, and what a copy from
/// the network folder is read from ([DesktopRecorder]): a file on this
/// computer (on Windows a share's too, by its `\\host\share` path), or, on
/// Linux, a file in the network folder over SMB ([NetworkShare]).
abstract class SaveFile {
  /// Before anything is asked of the provider: its folder is there, or this
  /// throws (a share that can't be reached).
  Future<void> prepare();

  /// Its length, null when it isn't there.
  Future<int?> length();

  /// Opens it to write to, its folders made: at its end ([append]) or
  /// emptied. [buffered]: pieces may wait in memory for a bigger one, until
  /// [SaveSink.flush].
  Future<SaveSink> write({required bool append, bool buffered = false});

  /// Its bytes from [from] on.
  Stream<List<int>> read(int from);

  /// Free bytes where it is, -1 when unknown.
  Future<int> free();
}

abstract class SaveSink {
  Future<void> add(List<int> data);

  /// What was added is in the file now.
  Future<void> flush();
  Future<void> close();
}

class LocalSaveFile implements SaveFile {
  LocalSaveFile(String path) : _file = File(path);
  final File _file;

  @override
  Future<void> prepare() => _file.parent.create(recursive: true);

  @override
  Future<int?> length() async =>
      await _file.exists() ? await _file.length() : null;

  @override
  Future<SaveSink> write({required bool append, bool buffered = false}) async {
    await _file.parent.create(recursive: true);
    return _LocalSink(await _file.open(
        mode: append ? FileMode.writeOnlyAppend : FileMode.writeOnly));
  }

  @override
  Stream<List<int>> read(int from) => _file.openRead(from);

  @override
  Future<int> free() async => diskSpaceOf(_file.parent.path).$1;
}

class _LocalSink implements SaveSink {
  _LocalSink(this._out);
  final RandomAccessFile _out;

  @override
  Future<void> add(List<int> data) => _out.writeFrom(data);

  @override
  Future<void> flush() async {}

  @override
  Future<void> close() => _out.close();
}

/// A file in the network folder. Whatever goes wrong is a
/// [FileSystemException] with the reason in plain words
/// ([NetworkShare.describe]), so it can't be taken for the provider's.
class ShareSaveFile implements SaveFile {
  ShareSaveFile(this._share, this._url);
  final NetworkShare _share;
  final String _url;

  static Future<T> _said<T>(Future<T> Function() job) async {
    try {
      return await job();
    } catch (e) {
      if (e is FileSystemException) rethrow;
      throw FileSystemException(NetworkShare.describe(e));
    }
  }

  @override
  Future<void> prepare() async => await length();

  @override
  Future<int?> length() => _said(() => _share.lengthOf(_url));

  @override
  Future<SaveSink> write({required bool append, bool buffered = false}) =>
      _said(() async => _ShareSink(
          await _share.openToWrite(_url, append: append),
          buffered ? 256 * 1024 : 0));

  @override
  Stream<List<int>> read(int from) => _share.read(_url, from).handleError(
      (Object e) => throw FileSystemException(NetworkShare.describe(e)));

  @override
  Future<int> free() async {
    try {
      return await _share.freeIn(_url);
    } catch (_) {
      return -1;
    }
  }
}

class _ShareSink implements SaveSink {
  _ShareSink(this._out, this._keep);
  final NetworkWriter _out;

  /// Bytes that may wait: a stream's pieces are small, and each one written
  /// is a trip to the share and back.
  final int _keep;
  final _waiting = BytesBuilder();

  @override
  Future<void> add(List<int> data) async {
    _waiting.add(data);
    if (_waiting.length > _keep) await flush();
  }

  @override
  Future<void> flush() async {
    if (_waiting.isEmpty) return;
    final data = _waiting.takeBytes();
    await ShareSaveFile._said(() => _out.add(data));
  }

  @override
  Future<void> close() async {
    try {
      await flush();
    } finally {
      await _out.close();
    }
  }
}
