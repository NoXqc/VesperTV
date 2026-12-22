import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/xtream_api_service.dart';

/// pjilca69 (Reddit, 2026-12-22): Add Playlist > Xtream showed "Failed to add
/// playlist: FormatUnexpected character (at character 1) <!doctype html>".
void main() {
  Future<Object?> login(String body) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((r) {
      r.response.headers.contentType = ContentType.html;
      r.response.write(body);
      r.response.close();
    });
    try {
      await XtreamApiService(
              server: 'http://127.0.0.1:${server.port}',
              username: 'someone',
              password: 'secret',
              playlistId: 'p')
          .authenticate();
      return null;
    } catch (e) {
      return e;
    }
  }

  test('a web page: plain words and the page\'s own title', () async {
    final e = await login('\n<!doctype html>\n<html><head>'
        '<title>Welcome to\n nginx!</title></head><body>Hi</body></html>');
    expect(e, isA<XtreamWebPageError>());
    expect('$e', startsWith('Exception: A web page came back'));
    expect('$e', endsWith(' ["Welcome to nginx!"]'));
    expect('$e', isNot(contains('secret')));
    expect('$e', isNot(contains('character')));
  });

  test('a page without a title: just the words', () async {
    final e = await login('<html></html>');
    expect('$e', endsWith('blocking the connection.'));
  });

  test('a real answer sent as text/html still signs in', () async {
    expect(
        await login('{"user_info":{"auth":1,"status":"Active"},'
            '"server_info":{}}'),
        isNull);
  });
}
