// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/desktop_recorder.dart';
import 'package:nox_iptv/services/disk_space.dart';
import 'package:nox_iptv/services/network_files.dart';
import 'package:nox_iptv/services/network_share.dart';
import 'package:nox_iptv/services/recording_service.dart';

import 'catchup_copy_test.dart' show media, ts;
import 'fake_smb.dart';

/// Linux (owner, 2026-12-29: "Add all new features to Linux"): downloads and
/// saved programmes as on Windows, the network folder over SMB instead of
/// Windows' own share paths. [DesktopRecorder] takes that way with a
/// [NetworkShare], on any host.
///
/// Live part: VESPER_SMB_TEST=host:port (see smb2_client_test.dart).
final _live = Platform.environment['VESPER_SMB_TEST'];

final _body = Uint8List.fromList(
    List<int>.generate(6 * 1024 * 1024 + 123, (i) => (i * 31) & 0xff));

/// A provider: a movie (with Range), and a programme as a segment list.
Future<HttpServer> _provider(List<String?> ranges) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((req) async {
    final range = req.headers.value('range');
    ranges.add(range);
    final res = req.response;
    var body = _body;
    if (req.uri.path == '/list.m3u8') {
      body = utf8.encode(media(30));
      res.headers.set('content-type', 'application/x-mpegurl');
    } else if (RegExp(r'seg(\d+)\.ts$').firstMatch(req.uri.path)
        case final m?) {
      final i = int.parse(m.group(1)!);
      body = ts(i * 10, i * 10 + 10);
    }
    final from = range == null
        ? 0
        : int.parse(RegExp(r'bytes=(\d+)-').firstMatch(range)!.group(1)!);
    if (range != null) {
      res.statusCode = 206;
      res.headers.set(
          'content-range', 'bytes $from-${body.length - 1}/${body.length}');
    }
    res.contentLength = body.length - from;
    try {
      // In pieces, as a network brings it.
      for (var i = from; i < body.length; i += 50000) {
        res.add(Uint8List.sublistView(
            body, i, i + 50000 < body.length ? i + 50000 : body.length));
        await res.flush();
      }
      await res.close();
    } catch (_) {}
  });
  return server;
}

void main() {
  group('the Videos folder', () {
    String dir(String? text, {String? data}) => DesktopRecorder.linuxVideosDir(
        home: '/home/me', userDirs: text, flatpakData: data);

    test('as the desktop names it', () {
      expect(
          dir('# a comment\n'
              'XDG_DOCUMENTS_DIR="\$HOME/Documents"\n'
              'XDG_VIDEOS_DIR="\$HOME/Vidéos"\n'),
          '/home/me/Vidéos/VesperTV');
      expect(dir('XDG_VIDEOS_DIR="/mnt/big disk/Films/"\n'),
          '/mnt/big disk/Films/VesperTV');
      expect(dir(r'XDG_VIDEOS_DIR="$HOME/My \"Videos\""'),
          '/home/me/My "Videos"/VesperTV');
    });

    test('none: ~/Videos', () {
      expect(dir(null), '/home/me/Videos/VesperTV');
      expect(dir('XDG_MUSIC_DIR="\$HOME/Music"'), '/home/me/Videos/VesperTV');
      expect(dir('#XDG_VIDEOS_DIR="\$HOME/Old"'), '/home/me/Videos/VesperTV');
      // Turned off: the home folder itself.
      expect(dir('XDG_VIDEOS_DIR="\$HOME/"'), '/home/me/Videos/VesperTV');
    });

    test(
        'a Flatpak: the real folder, else its own storage, never a folder '
        'in memory', () {
      const own = '/home/me/.var/app/app.vespertv.VesperTV/data';
      expect(dir('XDG_VIDEOS_DIR="/home/me/Videos"\n', data: own),
          '/home/me/Videos/VesperTV');
      expect(dir('XDG_DOCUMENTS_DIR="/home/me/Documents"\n', data: own),
          '$own/Videos');
      expect(dir(null, data: own), '$own/Videos');
    });
  });

  test('one folder or two: Linux tells upper and lower case apart', () {
    bool same(String a, String b) =>
        RecordingService.samePlace(a, b, windows: false);
    expect(same('/mnt/Films/', '/mnt/Films'), isTrue);
    expect(same('/mnt/Films', '/mnt/films'), isFalse);
  });

  test('free space of a real folder; unknown for one that is not there', () {
    final (free, total) = diskSpaceOf(Directory.systemTemp.path);
    expect(free, greaterThan(0));
    expect(total, greaterThanOrEqualTo(free));
    if (!Platform.isWindows) {
      expect(diskSpaceOf('/not/there/at/all'), (-1, -1));
    }
  });

  group('the network folder', () {
    late Directory dir;
    late FakeNas nas;
    late DesktopRecorder recorder;
    late HttpServer provider;
    late List<String?> ranges;
    const base = 'smb://nas/Media/VesperTV';

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('linux-downloads');
      nas = FakeNas();
      recorder = DesktopRecorder(
          videosDir: dir.path,
          share: NetworkShare(connect: (place, login) => nas.connect()));
      await recorder.invoke('policy', {'speed': 'none', 'streams': {}});
      await recorder.invoke('networkFolder', {
        'config': jsonEncode({
          'host': 'nas',
          'share': 'Media',
          'folder': 'VesperTV',
          'user': 'me',
          'password': 'secret',
        })
      });
      provider = await _provider(ranges = []);
    });
    tearDown(() async {
      await recorder.invoke('schedule', {'items': '[]'});
      await Future<void>.delayed(const Duration(milliseconds: 100));
      await provider.close(force: true);
      await dir.delete(recursive: true);
    });

    Map<String, Object?> item(
            {String? url, required String path, String kind = 'download'}) =>
        {
          'id': 'x1',
          'kind': kind,
          'url': url ?? 'http://127.0.0.1:${provider.port}/movie.mkv',
          'path': path,
          'statusPath': '${dir.path}/status/x1.status',
          'startAt': DateTime.now().millisecondsSinceEpoch - 1000,
          'endAt': 0,
          'account': '',
          'maxConnections': 1,
          'minFreeBytes': 1 << 30,
          if (kind == 'catchup') 'durationSec': 300,
          'details': '{"title":"A film"}',
        };

    Future<Map<String, dynamic>> run(Map<String, Object?> item,
        {String until = 'done'}) async {
      await recorder.invoke('schedule', {
        'items': jsonEncode([item])
      });
      final f = File('${dir.path}/status/x1.status');
      final end = DateTime.now().add(const Duration(seconds: 25));
      while (DateTime.now().isBefore(end)) {
        try {
          final m = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
          if (m['state'] == until) return m;
        } catch (_) {}
        await Future<void>.delayed(const Duration(milliseconds: 30));
      }
      throw TimeoutException(
          f.existsSync() ? f.readAsStringSync() : 'no status');
    }

    /// The details are written just after `done`.
    Future<void> settled() async {
      for (var i = 0; i < 100 && nas.files.length < 2; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    }

    test('a movie goes there, its folder made, its details beside it',
        () async {
      final m = await run(item(path: '$base/Films/A film.mkv'));
      expect(m['bytes'], _body.length);
      expect(nas.files[r'VesperTV\Films\A film.mkv'], _body);
      await settled();

      // The Recordings page of any device finds it, with its title.
      final list = await recorder.invoke('networkList', {}) as Map;
      final files = [
        for (final f in jsonDecode(list['files'] as String) as List)
          NetworkFile.fromJson(f as Map)!
      ];
      expect(files.single.path, '$base/Films/A film.mkv');
      expect(files.single.title, 'A film');

      expect(await recorder.invoke('deleteFile', {'path': files.single.path}),
          isTrue);
      expect(nas.files.keys.where((k) => k.endsWith('.mkv')), isEmpty);
    });

    test('the share goes away in the middle: it carries on from there',
        () async {
      nas.breaksAfter.add(2500000);
      await run(item(path: '$base/film.mkv'));
      expect(nas.files[r'VesperTV\film.mkv'], _body);
      expect(nas.connections, greaterThan(1));
      expect(ranges, [null, 'bytes=2500000-']);
    });

    test('no room on the NAS: it says so, nothing is written', () async {
      nas.free = 1 << 30;
      final m = await run(item(path: '$base/film.mkv'), until: 'failed');
      expect(m['error'], 'Not enough storage space');
      expect(nas.files, isEmpty);
    });

    test('a past programme is saved there too, over a lost connection',
        () async {
      nas.breaksAfter.add(300000);
      final m = await run(item(
          url: 'http://127.0.0.1:${provider.port}/list.m3u8',
          path: '$base/Show.ts',
          kind: 'catchup'));
      expect(nas.files[r'VesperTV\Show.ts'], ts(0, 300));
      expect(m['short'], 0);
    });

    test('a copy from there to this computer, from where it stopped', () async {
      nas
        ..folders.add('VesperTV')
        ..files[r'VesperTV\film.mkv'] = _body;
      final to = File('${dir.path}/film.mkv');
      await to.writeAsBytes(_body.sublist(0, 1000000));
      await run(item(url: '$base/film.mkv', path: to.path));
      expect(await to.readAsBytes(), _body);
      expect(ranges, isEmpty);
    });

    test('Test makes the folder and leaves nothing in it', () async {
      final r = await recorder.invoke('testNetworkFolder', {
        'config': jsonEncode(
            {'host': 'nas', 'share': 'Media', 'folder': 'New/Folder'})
      }) as Map;
      expect(r['ok'], isTrue);
      expect(r['free'], nas.free);
      expect(nas.folders, {'New', r'New\Folder'});
      expect(nas.files, isEmpty);
    });

    test('its folder is not there yet: an empty list, no error', () async {
      final list = await recorder.invoke('networkList', {}) as Map;
      expect(list['error'], isNull);
      expect(jsonDecode(list['files'] as String), isEmpty);
    });

    test('playing from it goes through the local player server', () async {
      nas
        ..folders.add('VesperTV')
        ..files[r'VesperTV\film.mkv'] = _body;
      final url = await recorder.invoke('playUrl', {'path': '$base/film.mkv'})
          as String;
      expect(url, startsWith('http://127.0.0.1:'));
      expect(await recorder.invoke('playUrl', {'path': '/home/me/a.mkv'}),
          '/home/me/a.mkv');
    });
  });

  group('live Samba', () {
    test('a movie and a programme saved, listed, copied back, deleted',
        () async {
      final dir = await Directory.systemTemp.createTemp('linux-live');
      final provider = await _provider([]);
      final recorder =
          DesktopRecorder(videosDir: dir.path, share: NetworkShare());
      final folder = 'Saved${DateTime.now().millisecondsSinceEpoch}/Éa b';
      final config = jsonEncode({
        'host': _live,
        'share': 'Media',
        'folder': folder,
        'user': 'vesper',
        'password': 'test1234',
      });
      final base = 'smb://$_live/Media/$folder';
      addTearDown(() async {
        await recorder.invoke('schedule', {'items': '[]'});
        await recorder.invoke('networkFolder', {'config': null});
        await provider.close(force: true);
        await dir.delete(recursive: true);
      });
      await recorder.invoke('policy', {'speed': 'none', 'streams': {}});
      final t =
          await recorder.invoke('testNetworkFolder', {'config': config}) as Map;
      expect(t['ok'], isTrue, reason: '${t['error']}');
      expect(t['free'] as int, greaterThan(0));
      await recorder.invoke('networkFolder', {'config': config});

      Future<void> run(String id, String kind, String url, String path) async {
        await recorder.invoke('schedule', {
          'items': jsonEncode([
            {
              'id': id,
              'kind': kind,
              'url': url,
              'path': path,
              'statusPath': '${dir.path}/status/$id.status',
              'startAt': 1,
              'account': '',
              'durationSec': kind == 'catchup' ? 300 : 0,
              'minFreeBytes': 0,
              'details': '{"title":"$id"}',
            }
          ])
        });
        final f = File('${dir.path}/status/$id.status');
        for (var i = 0; i < 1000; i++) {
          try {
            if ((jsonDecode(f.readAsStringSync()) as Map)['state'] == 'done') {
              await Future<void>.delayed(const Duration(milliseconds: 300));
              return;
            }
          } catch (_) {}
          await Future<void>.delayed(const Duration(milliseconds: 30));
        }
        throw TimeoutException(
            f.existsSync() ? f.readAsStringSync() : 'no status');
      }

      final web = 'http://127.0.0.1:${provider.port}';
      await run('film', 'download', '$web/movie.mkv', '$base/film.mkv');
      await run('show', 'catchup', '$web/list.m3u8', '$base/Shows/Émission.ts');

      final list = await recorder.invoke('networkList', {}) as Map;
      expect(list['error'], isNull);
      final files = {
        for (final f in jsonDecode(list['files'] as String) as List)
          (f as Map)['name']: NetworkFile.fromJson(f)!
      };
      expect(files.keys, {'film.mkv', 'Émission.ts'});
      expect(files['film.mkv']!.title, 'film');
      expect(files['Émission.ts']!.title, 'show');

      await run(
          'back1', 'download', files['film.mkv']!.path, '${dir.path}/back.mkv');
      await run('back2', 'download', files['Émission.ts']!.path,
          '${dir.path}/back.ts');
      expect(await File('${dir.path}/back.mkv').readAsBytes(), _body);
      expect(await File('${dir.path}/back.ts').readAsBytes(), ts(0, 300));

      for (final f in files.values) {
        expect(await recorder.invoke('deleteFile', {'path': f.path}), isTrue);
      }
      final after = await recorder.invoke('networkList', {}) as Map;
      expect(jsonDecode(after['files'] as String), isEmpty);
    });

    test('a folder this user may not write to says so', () async {
      final share = NetworkShare();
      final t = await share.test({
        'host': _live,
        'share': 'Media',
        'folder': 'VesperTV',
        'user': 'vesper',
        'password': 'nope',
      }, save: true);
      expect(t['error'],
          'Wrong user name or password, or no access to this folder');
    });
  }, skip: _live == null ? 'set VESPER_SMB_TEST=host:port' : false);
}
