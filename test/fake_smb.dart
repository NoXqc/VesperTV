// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:nox_iptv/services/smb/smb2_client.dart';

/// A shared folder in memory: what is on the NAS, whoever is connected.
class FakeNas {
  final files = <String, Uint8List>{};
  final folders = <String>{};
  int free = 100 << 30;

  /// The connection breaks after this many more bytes written (each number
  /// once), as a NAS going to sleep.
  final breaksAfter = <int>[];
  int connections = 0;

  Future<Smb2Client> connect() async {
    connections++;
    return _FakeSmb(this);
  }
}

class _Handle implements SmbHandle {
  _Handle(this.path, this.size);
  final String path;

  @override
  final int size;

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _FakeSmb implements Smb2Client {
  _FakeSmb(this.nas);
  final FakeNas nas;
  bool _gone = false;

  static final _missing = SmbException('open', status: 0xC0000034);

  void _alive() {
    if (_gone) throw const SocketException('Connection reset by peer');
  }

  @override
  bool get isClosed => _gone;
  @override
  int get dialect => 0x0210;
  @override
  int get readChunk => 65536;
  @override
  int get writeChunk => 65536;

  @override
  Future<void> makeFolders(String path) async {
    _alive();
    var made = '';
    for (final part in path.split(r'\').where((p) => p.isNotEmpty)) {
      made = made.isEmpty ? part : '$made\\$part';
      nas.folders.add(made);
    }
  }

  @override
  Future<bool> folderExists(String path) async => nas.folders.contains(path);

  @override
  Future<SmbHandle> openFile(String path) async {
    _alive();
    final f = nas.files[path];
    if (f == null) throw _missing;
    return _Handle(path, f.length);
  }

  @override
  Future<SmbHandle> openToWrite(String path, {bool append = false}) async {
    _alive();
    final folder =
        path.contains(r'\') ? path.substring(0, path.lastIndexOf(r'\')) : '';
    if (folder.isNotEmpty && !nas.folders.contains(folder)) throw _missing;
    if (!append || nas.files[path] == null) nas.files[path] = Uint8List(0);
    return _Handle(path, nas.files[path]!.length);
  }

  @override
  Future<void> write(SmbHandle h, int offset, List<int> data) async {
    _alive();
    final path = (h as _Handle).path;
    var part = data;
    if (nas.breaksAfter.isNotEmpty) {
      if (data.length >= nas.breaksAfter.first) {
        part = data.sublist(0, nas.breaksAfter.removeAt(0));
        _gone = true;
      } else {
        nas.breaksAfter.first -= data.length;
      }
    }
    final old = nas.files[path]!;
    nas.files[path] = Uint8List(max(old.length, offset + part.length))
      ..setRange(0, old.length, old)
      ..setRange(offset, offset + part.length, part);
    _alive();
  }

  @override
  Future<Uint8List> read(SmbHandle h, int offset, int length) async {
    _alive();
    final f = nas.files[(h as _Handle).path]!;
    return Uint8List.sublistView(
        f, min(offset, f.length), min(offset + length, f.length));
  }

  @override
  Future<List<SmbEntry>> list(String path) async {
    _alive();
    final under = path.isEmpty ? '' : '$path\\';
    bool here(String p) =>
        p.startsWith(under) &&
        p.length > under.length &&
        !p.substring(under.length).contains(r'\');
    return [
      for (final d in nas.folders.where(here))
        SmbEntry(
            name: d.substring(under.length),
            size: 0,
            modified: DateTime(2026),
            directory: true),
      for (final f in nas.files.entries.where((f) => here(f.key)))
        SmbEntry(
            name: f.key.substring(under.length),
            size: f.value.length,
            modified: DateTime(2026),
            directory: false),
    ];
  }

  @override
  Future<bool> delete(String path) async => nas.files.remove(path) != null;

  @override
  Future<({int free, int total})?> space() async =>
      (free: nas.free, total: 200 << 30);

  @override
  Future<void> closeFile(SmbHandle h) async {}

  @override
  Future<void> close() async => _gone = true;

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}
