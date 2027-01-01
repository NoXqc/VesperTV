@TestOn('windows || linux || mac-os')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The search for TVs, compiled as a release is and run: on an iPhone with
/// Sync off it closed the app (TestFlight 1245; mrcurrlyhair, App Store 1512,
/// LOG-C4CUTV). The release compiler read the sync's keys before the check
/// that there is a sync; other tests run uncompiled and never see it
/// (dev-notes/aot-null-check.md). A desktop program has the iPhone's memory
/// layout, so it dies in the same place.
void main() {
  final sdk = Platform.environment['FLUTTER_ROOT'];
  final dart = '$sdk/bin/cache/dart-sdk/bin/dart'
      '${Platform.isWindows ? '.exe' : ''}';

  test('Play on TV: the search ends with Sync off and on', () async {
    final dir = await Directory.systemTemp.createTemp('vtv-aot-');
    addTearDown(() => dir.delete(recursive: true).then((_) {}, onError: (_) {}));
    Future<void> put(String name, String text) async {
      final f = File('${dir.path}/$name');
      await f.parent.create(recursive: true);
      await f.writeAsString(text);
    }

    String app(String path) => File('lib/services/$path')
        .readAsStringSync()
        .replaceAll('package:flutter/foundation.dart', 'foundation.dart');
    // The real files; Flutter itself can't go into a plain program.
    for (final f in ['play_on_tv_sender', 'play_on_tv_protocol']) {
      await put('play/$f.dart', app('play_on_tv/$f.dart'));
    }
    await put('music/music_models.dart', app('music/music_models.dart'));
    await put('play/foundation.dart', '''
void debugPrint(String? line) => print(line);
typedef VoidCallback = void Function();
''');
    await put('play/play_on_tv_receiver.dart', '''
import 'dart:io';
bool isLocalAddress(InternetAddress a) => true;
''');
    await put('play/main.dart', '''
import 'dart:io';
import 'play_on_tv_protocol.dart';
import 'play_on_tv_sender.dart';

Future<void> main(List<String> args) async {
  final keys = args.contains('sync')
      ? await PlayOnTvSyncKeys.fromSecret(List.filled(16, 7))
      : null;
  final tvs = await PlayOnTvSender(
    identity: () =>
        PlayOnTvIdentity.fromSeed('phone', PlayOnTvIdentity.newSeed()),
    name: () => 'Phone',
    syncAccess: () async => keys == null
        ? null
        : PlayOnTvSyncAccess(
            syncId: 'a', token: 'b', deviceId: 'c', keys: keys),
    syncedDevices: () async => const [],
    syncedDevicesOn: (_) async => const [],
    appHeaders: const {},
    probeTargets: () async => [InternetAddress.loopbackIPv4],
  ).targets(onUpdate: (_) {});
  print('finished with \${tvs.length}');
  exit(0);
}
''');
    final exe = '${dir.path}/search.exe';
    final built = await Process.run(dart, [
      'compile',
      'exe',
      '--packages=${File('.dart_tool/package_config.json').absolute.path}',
      '${dir.path}/play/main.dart',
      '-o',
      exe,
    ]);
    expect(built.exitCode, 0, reason: '${built.stdout}${built.stderr}');
    for (final sync in ['off', 'sync']) {
      final run = await Process.run(exe, [sync]);
      expect('${run.stdout}', contains('finished with'),
          reason: 'Sync $sync: ${run.stderr}');
      expect(run.exitCode, 0);
    }
  },
      skip: sdk == null || !File(dart).existsSync()
          ? 'no Dart SDK beside the tests'
          : false,
      timeout: const Timeout(Duration(minutes: 3)));
}
