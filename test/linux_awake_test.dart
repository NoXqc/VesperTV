// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/viewer_profile.dart';
import 'package:nox_iptv/services/app_exit.dart';
import 'package:nox_iptv/services/desktop_tray.dart';
import 'package:nox_iptv/services/linux_awake.dart';
import 'package:nox_iptv/services/music_server/music_server.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Linux: a phone's Vesper Remote keeps the screen on, and the V-Musik server
/// keeps the computer awake while an iPhone / Apple TV plays from it (Windows:
/// desktop_tray_test.dart).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late List<String> asked;
  var refuse = false;

  setUp(() {
    asked = [];
    refuse = false;
    DesktopTray.debugSupported = false;
    LinuxAwake.debugCall = (flags, handle) async {
      asked.add(flags != null ? 'keep $flags' : 'let go $handle');
      if (refuse) throw StateError('no portal');
      return flags == null ? null : 'h$flags';
    };
  });
  tearDown(() async {
    await LinuxAwake.screen.hold(false);
    await LinuxAwake.sleep.hold(false);
    DesktopTray.debugReset();
    DesktopTray.debugSupported = null;
    LinuxAwake.debugCall = null;
  });

  test('a remote connected: the screen stays on until it leaves', () async {
    await DesktopTray.holdScreen(true);
    await DesktopTray.holdScreen(true);
    expect(asked, ['keep 8']);
    await DesktopTray.holdScreen(false);
    await DesktopTray.holdScreen(false);
    expect(asked, ['keep 8', 'let go h8']);
  });

  test('on and off quickly: nothing stays held', () async {
    final a = LinuxAwake.screen.hold(true);
    final b = LinuxAwake.screen.hold(false);
    await a;
    await b;
    expect(asked.where((c) => c.startsWith('keep')).length,
        asked.where((c) => c.startsWith('let go')).length);
  });

  test('a desktop that refuses is asked again the next time', () async {
    refuse = true;
    await LinuxAwake.screen.hold(true);
    refuse = false;
    await LinuxAwake.screen.hold(true);
    expect(asked, ['keep 8', 'keep 8']);
  });

  test(
      'the V-Musik server: awake while someone plays, the window closes as '
      'before', () async {
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService();
    await storage.init();
    final server = MusicServer(
      storage: storage,
      profiles: () => const <ViewerProfile>[],
      catalogFor: (_) => throw UnimplementedError(),
      audio: (_) async => null,
      defaultPort: 0,
    );
    DesktopTray.attach(
        storage: storage, server: server, stopVideo: () async {});
    expect(AppExit.hideInstead, isNull);
    await server.setOn(true);
    await LinuxAwake.sleep.hold(server.listening);
    expect(asked, isEmpty);

    server.lastAudioAt = DateTime.now();
    server.notifyListeners();
    await pumpEventQueue();
    expect(asked, ['keep 4']);

    await server.setOn(false);
    await pumpEventQueue();
    expect(asked, ['keep 4', 'let go h4']);
    DesktopTray.debugReset();
    server.dispose();
  });
}
