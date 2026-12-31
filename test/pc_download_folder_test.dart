// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/recording_service.dart';

/// Save downloads to on Windows: a folder picked with Choose a folder… is
/// listed as its own place; these decide whether it already is one.
void main() {
  test('one folder spelled two ways is the same place', () {
    // Windows' rules, also when a Linux computer runs this (GitHub's tests);
    // Linux' own: linux_downloads_test.
    bool same(String a, String b) =>
        RecordingService.samePlace(a, b, windows: true);
    expect(
        same(r'C:\Users\me\Videos\VesperTV', r'c:\users\me\videos\vespertv\'),
        isTrue);
    expect(same('D:/Movies', r'D:\Movies'), isTrue);
    expect(same(r'D:\Movies', r'D:\Movies 2'), isFalse);
  });

  test('a network address is never a chosen folder', () {
    expect(RecordingService.isNetworkPath('smb://nas/share/films'), isTrue);
    expect(RecordingService.isNetworkPath(r'\\nas\share'), isTrue);
    expect(RecordingService.isNetworkPath(r'D:\Movies'), isFalse);
  });
}
