// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

/// Free and total bytes of the disk holding [path] (on Windows a UNC share
/// too); (-1, -1) when unknown. Windows: GetDiskFreeSpaceExW; macOS / Linux /
/// iOS / tvOS: statvfs.
(int free, int total) diskSpaceOf(String path) {
  if (Platform.isWindows) return _windows(path);
  if (Platform.isMacOS || Platform.isLinux || Platform.isIOS) {
    return _statvfs(path);
  }
  return (-1, -1);
}

(int, int) _windows(String path) {
  try {
    final fn = DynamicLibrary.open('kernel32.dll').lookupFunction<
        Int32 Function(
            Pointer<Utf16>, Pointer<Uint64>, Pointer<Uint64>, Pointer<Uint64>),
        int Function(Pointer<Utf16>, Pointer<Uint64>, Pointer<Uint64>,
            Pointer<Uint64>)>('GetDiskFreeSpaceExW');
    final dir = path.endsWith('\\') ? path : '$path\\';
    final p = dir.toNativeUtf16(allocator: calloc);
    final free = calloc<Uint64>(), total = calloc<Uint64>();
    final all = calloc<Uint64>();
    try {
      return fn(p, free, total, all) == 0
          ? (-1, -1)
          : (free.value, total.value);
    } finally {
      calloc.free(p);
      calloc.free(free);
      calloc.free(total);
      calloc.free(all);
    }
  } catch (_) {
    return (-1, -1);
  }
}

(int, int) _statvfs(String path) {
  try {
    final statvfs = DynamicLibrary.process().lookupFunction<
        Int32 Function(Pointer<Utf8>, Pointer<Uint8>),
        int Function(Pointer<Utf8>, Pointer<Uint8>)>('statvfs');
    final p = path.toNativeUtf8(allocator: calloc);
    final buf = calloc<Uint8>(512);
    try {
      if (statvfs(p, buf) != 0) return (-1, -1);
      final data = buf.asTypedList(512).buffer.asByteData();
      // Both: f_bsize, f_frsize (unsigned long) first, then f_blocks, f_bfree,
      // f_bavail: 32-bit on Darwin (from 16), 64-bit on 64-bit Linux.
      final frsize = data.getUint64(8, Endian.host);
      final (blocks, avail) = Platform.isLinux
          ? (data.getUint64(16, Endian.host), data.getUint64(32, Endian.host))
          : (data.getUint32(16, Endian.host), data.getUint32(24, Endian.host));
      // Garbage (a wrong layout) and a file system that doesn't say (no
      // blocks at all) read as unknown.
      if (frsize <= 0 || frsize > (1 << 24) || blocks <= 0) return (-1, -1);
      int bytes(int n) => frsize * n < (1 << 50) ? frsize * n : -1;
      return (bytes(avail), bytes(blocks));
    } finally {
      calloc.free(p);
      calloc.free(buf);
    }
  } catch (_) {
    return (-1, -1);
  }
}
