import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/image_diagnostics.dart';

/// A refused picture (404) gives its connection back: the picture cache throws
/// on the status without reading the page, and each one left a socket open.
void main() {
  late HttpServer server;
  late Set<int> ports;
  late void Function(HttpRequest request) answer;

  setUp(() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    ports = {};
    server.listen((request) {
      ports.add(request.connectionInfo!.remotePort);
      answer(request);
    });
  });

  String link(String path) => 'http://127.0.0.1:${server.port}/$path';

  /// The server's open connections, once there are [wanted] or after 3 s.
  Future<int> connections(int wanted) async {
    for (var i = 0; i < 60; i++) {
      if (server.connectionsInfo().total == wanted) break;
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    return server.connectionsInfo().total;
  }

  test('refused pictures share one connection', () async {
    answer = (request) => request.response
      ..statusCode = 404
      ..write('<html>${'not here ' * 400}</html>')
      ..close();
    final files = DiagnosticImageFileService();
    for (var i = 0; i < 6; i++) {
      final response = await files.get(link('$i.png'));
      expect(response.statusCode, 404);
      await Future<void>.delayed(const Duration(milliseconds: 60));
    }
    expect(ports.length, lessThan(3));
    expect(await connections(1), 1);
  });

  test('a long page is cut and its connection closed', () async {
    // A bare socket here too: on Linux the HttpServer kept counting the
    // connection the app had cut.
    final raw = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(raw.close);
    final closed = Completer<void>();
    raw.listen((socket) {
      socket.done.ignore();
      void end() {
        socket.destroy();
        if (!closed.isCompleted) closed.complete();
      }

      socket.listen((_) {}, onDone: end, onError: (_) => end());
      // One byte short of what it says: only the app can end this.
      socket
        ..write('HTTP/1.1 404 Not Found\r\nContent-Length: 1048577\r\n\r\n')
        ..add(List.filled(1024 * 1024, 32));
    });
    final response = await DiagnosticImageFileService(
            refusalLimit: const Duration(minutes: 1))
        .get('http://127.0.0.1:${raw.port}/big.png');
    expect(response.statusCode, 404);
    await closed.future.timeout(const Duration(seconds: 5));
  });

  test('a page that never ends holds nobody up and is cut', () async {
    // A bare socket: HttpServer notices a gone client only when it writes.
    final raw = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(raw.close);
    final closed = Completer<void>();
    raw.listen((socket) {
      socket.done.ignore();
      socket.write('HTTP/1.1 503 Busy\r\nContent-Length: 900\r\n\r\nwait');
      void end() {
        socket.destroy();
        if (!closed.isCompleted) closed.complete();
      }

      socket.listen((_) {}, onDone: end, onError: (_) => end());
    });
    final files = DiagnosticImageFileService(
        refusalLimit: const Duration(milliseconds: 300));
    final response = await files.get('http://127.0.0.1:${raw.port}/slow.png');
    expect(response.statusCode, 503);
    expect(closed.isCompleted, isFalse);
    await closed.future.timeout(const Duration(seconds: 5));
  });

  test('a picture that loads is still there to read', () async {
    answer = (request) => request.response
      ..add([1, 2, 3])
      ..close();
    final response = await DiagnosticImageFileService().get(link('ok.png'));
    expect(response.statusCode, 200);
    expect(await response.content.expand((c) => c).toList(), [1, 2, 3]);
  });
}
