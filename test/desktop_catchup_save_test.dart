// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/desktop_recorder.dart';

import 'catchup_copy_test.dart' show media, ts;

/// A provider with an archive, over real connections.
class _Panel {
  late HttpServer server;
  final asked = <String>[];
  final agents = <String?>{};
  int open = 0, mostOpen = 0;
  String text = media(30);
  bool hls = true;

  /// Slows each answer down, so there is a middle to stop in.
  Duration pace = Duration.zero;
  final cuts = <int>[];

  String get url => 'http://127.0.0.1:${server.port}';

  Future<void> start() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      open++;
      if (open > mostOpen) mostOpen = open;
      final path = req.uri.path;
      final range = req.headers.value('range');
      asked.add('$path${range == null ? '' : ' $range'}');
      agents.add(req.headers.value('user-agent'));
      final res = req.response;
      try {
        if (path == '/first') {
          res.statusCode = 302;
          res.headers.set('location', hls ? '/cdn/list.m3u8' : '/file.ts');
          return;
        }
        Uint8List body;
        if (path.endsWith('.m3u8') && hls) {
          body = utf8.encode(text);
          res.headers.set('content-type', 'application/x-mpegurl');
        } else if (RegExp(r'seg(\d+)\.ts$').firstMatch(path) case final m?) {
          final i = int.parse(m.group(1)!);
          body = ts(i * 10, i * 10 + 10);
        } else if (path == '/file.ts') {
          body = ts(0, 300);
        } else if (path == '/movie.mkv') {
          body = Uint8List(6 << 20);
        } else {
          res.statusCode = 404;
          return;
        }
        var from = 0;
        if (range != null) {
          from =
              int.parse(RegExp(r'bytes=(\d+)-').firstMatch(range)!.group(1)!);
          res.statusCode = 206;
          res.headers.set(
              'content-range', 'bytes $from-${body.length - 1}/${body.length}');
        }
        body = Uint8List.sublistView(body, from);
        res.contentLength = body.length;
        if (path.endsWith('.ts') && cuts.isNotEmpty) {
          final socket = await res.detachSocket();
          socket.add(Uint8List.sublistView(body, 0, cuts.removeAt(0)));
          await socket.flush();
          socket.destroy();
          return;
        }
        for (var i = 0; i < body.length; i += 40000) {
          final end = i + 40000 < body.length ? i + 40000 : body.length;
          res.add(Uint8List.sublistView(body, i, end));
          await res.flush();
          if (pace > Duration.zero) await Future<void>.delayed(pace);
        }
      } catch (_) {
        // The recorder let go.
      } finally {
        open--;
        try {
          await res.close();
        } catch (_) {}
      }
    });
  }
}

Future<Map<String, dynamic>> _waitFor(
    File status, bool Function(Map<String, dynamic>) done) async {
  final until = DateTime.now().add(const Duration(seconds: 25));
  while (DateTime.now().isBefore(until)) {
    if (status.existsSync()) {
      try {
        final m = jsonDecode(status.readAsStringSync()) as Map<String, dynamic>;
        if (done(m)) return m;
      } catch (_) {}
    }
    await Future<void>.delayed(const Duration(milliseconds: 30));
  }
  throw TimeoutException('status never matched: '
      '${status.existsSync() ? status.readAsStringSync() : 'none'}');
}

void main() {
  late Directory dir;
  late DesktopRecorder recorder;
  late _Panel panel;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('desktop-catchup');
    recorder = DesktopRecorder(videosDir: dir.path);
    await recorder.invoke('policy', {'speed': 'none', 'streams': {}});
    panel = _Panel();
    await panel.start();
  });
  tearDown(() async {
    await recorder.invoke('schedule', {'items': '[]'});
    await Future<void>.delayed(const Duration(milliseconds: 100));
    await panel.server.close(force: true);
    await dir.delete(recursive: true);
  });

  Map<String, Object?> save(String link,
          {String id = 'cu1', int span = 300, String alt = ''}) =>
      {
        'id': id,
        'kind': 'catchup',
        'url': '${panel.url}$link',
        if (alt.isNotEmpty) 'alt': '${panel.url}$alt',
        'path': '${dir.path}/$id.ts',
        'statusPath': '${dir.path}/status/$id.status',
        'startAt': DateTime.now().millisecondsSinceEpoch - 1000,
        'endAt': 0,
        'account': 'acc',
        'maxConnections': 1,
        'durationSec': span,
        'minFreeBytes': 0,
        'headers': {'User-Agent': 'Playlist agent'},
      };
  Map<String, Object?> movie({String id = 'dl1'}) => {
        'id': id,
        'kind': 'download',
        'url': '${panel.url}/movie.mkv',
        'path': '${dir.path}/$id.mkv',
        'statusPath': '${dir.path}/status/$id.status',
        'startAt': DateTime.now().millisecondsSinceEpoch - 5000,
        'endAt': 0,
        'account': 'acc',
        'maxConnections': 1,
        'minFreeBytes': 0,
      };
  Future<void> send(List<Map<String, Object?>> items) =>
      recorder.invoke('schedule', {'items': jsonEncode(items)});
  File status([String id = 'cu1']) => File('${dir.path}/status/$id.status');
  File file([String id = 'cu1']) => File('${dir.path}/$id.ts');

  test('a list behind a redirect: the whole programme, the playlist agent',
      () async {
    await send([save('/first')]);
    final m = await _waitFor(status(), (m) => m['state'] == 'done');
    expect(await file().readAsBytes(), ts(0, 300));
    expect(m['bytes'], ts(0, 300).length);
    expect(m['total'], m['bytes']);
    expect(m['sec'], 300);
    expect(m['short'], 0);
    expect(panel.mostOpen, 1);
    expect(panel.agents, {'Playlist agent'});
    // How far it got holds no link: the status file is no place for a login.
    expect(status().readAsStringSync(), isNot(contains('http')));
  });

  test('refused .m3u8, then a .ts that is cut: Range from there', () async {
    panel
      ..hls = false
      ..cuts.add(200000);
    await send([save('/nothing.m3u8', alt: '/file.ts')]);
    final m = await _waitFor(status(), (m) => m['state'] == 'done');
    expect(await file().readAsBytes(), ts(0, 300));
    expect(m['short'], 0);
    expect(
        panel.asked, ['/nothing.m3u8', '/file.ts', '/file.ts bytes=200000-']);
  });

  test('refused: says why, nothing is kept', () async {
    panel.hls = false;
    await send([save('/nothing.m3u8', alt: '/nothing.ts')]);
    final m = await _waitFor(status(), (m) => m['state'] == 'failed');
    expect(m['error'], 'This programme is not available in catch-up.');
    expect(m['bytes'], 0);
  });

  test('shorter than the programme: kept, with the seconds missing', () async {
    await send([save('/list.m3u8', span: 900)]);
    final m = await _waitFor(status(), (m) => m['state'] == 'done');
    expect(await file().readAsBytes(), ts(0, 300));
    expect(m['short'], 600);
  });

  test('waits for the only connection, gives it back at once, carries on',
      () async {
    panel.pace = const Duration(milliseconds: 20);
    await recorder.invoke('policy', {
      'speed': 'none',
      'streams': {'acc': 1}
    });
    await send([save('/list.m3u8')]);
    final paused = await _waitFor(status(), (m) => m['state'] == 'paused');
    expect(paused['note'], 'connection');
    expect(panel.asked, isEmpty);

    await recorder.invoke('policy', {'speed': 'none', 'streams': {}});
    await _waitFor(status(), (m) => m['state'] == 'downloading');
    while (panel.asked.length < 4) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    // The player opens a channel of the same playlist.
    await recorder.invoke('policy', {
      'speed': 'none',
      'streams': {'acc': 1}
    });
    final watch = Stopwatch()..start();
    await recorder.invoke('yield', {'account': 'acc'});
    expect(watch.elapsedMilliseconds, lessThan(2000));
    await _waitFor(status(), (m) => m['state'] == 'paused');
    final then = panel.asked.length;
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(panel.asked.length, then);

    panel.pace = Duration.zero;
    await recorder.invoke('policy', {'speed': 'none', 'streams': {}});
    final m = await _waitFor(status(), (m) => m['state'] == 'done');
    expect(await file().readAsBytes(), ts(0, 300));
    expect(m['short'], 0);
  });

  test('stopped, then the app closed: the rest is saved later', () async {
    panel.pace = const Duration(milliseconds: 20);
    await send([save('/list.m3u8')]);
    while (panel.asked.length < 6) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    await recorder.invoke('stop', {'id': 'cu1'});
    final m = await _waitFor(status(), (m) => m['state'] == 'stopped');
    expect(m['short'], greaterThan(60));
    final part = await file().length();
    expect(part, greaterThan(0));

    panel.pace = Duration.zero;
    recorder = DesktopRecorder(videosDir: dir.path);
    await recorder.invoke('policy', {'speed': 'none', 'streams': {}});
    await send([save('/list.m3u8')]);
    await _waitFor(status(), (m) => m['state'] == 'done');
    expect(await file().readAsBytes(), ts(0, 300));
  });

  test('no room: it fails before it starts, or keeps what fits', () async {
    panel.hls = false;
    await send([save('/file.ts')..['maxBytes'] = 1000]);
    final m = await _waitFor(status(), (m) => m['state'] == 'failed');
    expect(m['error'], 'Bigger than the space left for recordings');
  });

  test('on one connection a replay goes before a movie, which carries on',
      () async {
    panel.pace = const Duration(milliseconds: 10);
    await send([movie()]);
    await _waitFor(status('dl1'), (m) => m['state'] == 'downloading');
    while (!panel.asked.contains('/movie.mkv')) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    panel.pace = Duration.zero;
    await send([movie(), save('/list.m3u8')]);
    await _waitFor(status(), (m) => m['state'] == 'done');
    expect(await file().readAsBytes(), ts(0, 300));
    final m = await _waitFor(status('dl1'), (m) => m['state'] == 'done');
    expect(m['bytes'], 6 << 20);
    expect(panel.mostOpen, 1);
  });
}
