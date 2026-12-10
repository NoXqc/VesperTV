import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/services/tuliprox.dart';
import 'package:nox_iptv/services/xtream_api_service.dart';

/// Tuliprox takes the Player API path out of player_api.php's JSON and sends
/// it as the `X-Tuliprox-Player-Api-Path` header instead, like on its M3U
/// (uzumaki, 2026-12-10). The header comes first; older servers still give
/// `server_info.player_api_path`.
void main() {
  const server = 'https://tv.example.com';
  final channel = Channel(
      id: 'p1::949',
      rawId: '949',
      playlistId: 'p1',
      name: 'UK: Sky Sport News',
      group: 'UK| News',
      url: '$server/live/labuser/labpass/949.ts');

  Future<void> login({String? header, String? jsonPath}) async {
    final api = XtreamApiService(
        server: server,
        username: 'labuser',
        password: 'labpass',
        playlistId: 'p1');
    await http.runWithClient(
        api.authenticate,
        () => MockClient((_) async => http.Response(
                jsonEncode({
                  'user_info': {'auth': 1, 'status': 'Active'},
                  'server_info': {
                    'url': 'tv.example.com',
                    if (jsonPath != null) 'player_api_path': jsonPath,
                  },
                }),
                200,
                headers: {
                  if (header != null) 'x-tuliprox-player-api-path': header,
                })));
  }

  setUp(() => Tuliprox.instance.login.value = null);
  tearDown(() => Tuliprox.instance.noteServer(server, null));

  test('the header alone finds the Player API', () async {
    await login(header: '/ui');
    expect(Tuliprox.instance.refOf(channel)?.base, '$server/ui');
  });

  test('the header wins over the JSON field', () async {
    await login(header: '/ui', jsonPath: '/admin');
    expect(Tuliprox.instance.refOf(channel)?.base, '$server/ui');
  });

  test('an older server: the JSON field', () async {
    await login(jsonPath: '/admin');
    expect(Tuliprox.instance.refOf(channel)?.base, '$server/admin');
  });

  test('neither: forgotten', () async {
    await login(header: '/ui');
    expect(Tuliprox.instance.refOf(channel), isNotNull);
    await login();
    expect(Tuliprox.instance.refOf(channel), isNull);
  });
}
