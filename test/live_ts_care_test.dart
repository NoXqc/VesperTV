import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/services/live_ts_care.dart';
import 'package:nox_iptv/services/playlist_dns.dart';
import 'package:nox_iptv/services/playlist_dns_relay.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'live_ts_maker.dart';

/// Which live channels go to mpv through the relay, and the relay against a
/// provider that hangs up (GitHub #78) or doesn't label its Dolby sound
/// (GitHub #86).
void main() {
  final relay = PlaylistDnsRelay.instance;
  late HttpServer provider;
  late StorageService storage;
  late String base;
  final savedMin = PlaylistDnsRelay.minLiveConnection;
  final savedWaits = PlaylistDnsRelay.liveReopenWaits;
  var connections = 0;
  final ranges = <String?>[];
  late void Function(HttpRequest r, int n) answer;

  setUp(() async {
    PlaylistDns.instance.debugReset();
    await relay.debugReset();
    LiveTsCare.debugReset();
    SharedPreferences.setMockInitialValues({});
    storage = StorageService();
    await storage.init();
    LiveTsCare.init(storage);
    connections = 0;
    ranges.clear();
    provider = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    base = 'http://127.0.0.1:${provider.port}';
    provider.listen((r) {
      ranges.add(r.headers.value('range'));
      answer(r, ++connections);
    });
    PlaylistDnsRelay.minLiveConnection = Duration.zero;
    PlaylistDnsRelay.liveReopenWaits = const [
      Duration.zero,
      Duration(milliseconds: 20),
      Duration(milliseconds: 20),
    ];
  });
  tearDown(() async {
    PlaylistDnsRelay.minLiveConnection = savedMin;
    PlaylistDnsRelay.liveReopenWaits = savedWaits;
    await relay.debugReset();
    LiveTsCare.debugReset();
    await provider.close(force: true);
  });

  Channel live(String path) => Channel(
      id: 'p::xt_live_1',
      rawId: 'xt_live_1',
      playlistId: 'p',
      name: 'One UHD',
      group: 'UK',
      url: '$base$path');

  Future<(String, LiveTsOpen?)> open(Channel c) async {
    LiveTsOpen? open;
    final url = await relay.urlFor(c, c.url, mpv: true, live: (o) => open = o);
    return (url, open);
  }

  Future<Uint8List> read(String url, {Map<String, String>? headers}) async {
    final client = HttpClient();
    try {
      final req = await client.getUrl(Uri.parse(url));
      headers?.forEach(req.headers.set);
      final res = await req.close();
      final out = BytesBuilder();
      await for (final b in res) {
        out.add(b);
      }
      return out.takeBytes();
    } finally {
      client.close(force: true);
    }
  }

  Future<void> send(HttpRequest r, List<int> bytes, {int status = 200}) async {
    r.response.statusCode = status;
    r.response.headers.contentType = ContentType('video', 'mp2t');
    r.response.add(bytes);
    await r.response.close();
  }

  const long = Duration(minutes: 1);

  test('a channel opens straight from the provider until it needs care',
      () async {
    final c = live('/live/u/p/1.ts');
    expect((await open(c)).$1, c.url);
    LiveTsCare.noteEnded(c.url, const Duration(seconds: 4));
    expect((await open(c)).$1, c.url, reason: 'a clip that ended');
    LiveTsCare.noteEnded(c.url, long);
    final (url, care) = await open(c);
    expect(url, startsWith('http://127.0.0.1:'));
    expect(url, isNot(c.url));
    expect(care, isNotNull);
    // A movie, and an engine that isn't mpv.
    expect(await relay.urlFor(c, c.url, mpv: true), c.url);
    expect(await relay.urlFor(c, c.url, live: (_) {}), c.url);
    // Another channel of that server, until a second one was closed.
    final two = live('/live/u/p/2.ts');
    final three = live('/live/u/p/3.ts');
    expect((await open(two)).$1, two.url);
    LiveTsCare.noteEnded(two.url, long);
    expect((await open(three)).$1, isNot(three.url));
    // HLS never: a playlist ends every time.
    LiveTsCare.noteEnded('$base/live/u/p/4.m3u8', long);
    expect(LiveTsCare.wants(Uri.parse('$base/live/u/p/4.m3u8')), isFalse);
  });

  test('a closed channel goes on in the same answer, nothing twice', () async {
    final maker = TsMaker();
    answer = (r, n) => unawaited(switch (n) {
          1 => send(r, maker.seconds(0, 30)),
          2 => send(r, const [], status: 458),
          3 => send(r, maker.seconds(25, 60)),
          _ => send(r, const [], status: 404),
        });
    final c = live('/live/u/p/1.ts');
    LiveTsCare.noteEnded(c.url, long);
    final (url, _) = await open(c);
    final all = packets(await read(url, headers: const {'range': 'bytes=0-'}));
    final times = framesOf(all, 0x100);
    expect(times, [for (var f = 0; f < 60 * 25; f++) f * 3600]);
    expect(connections, 3 + 3, reason: 'then every try failed: it ends');
    expect(ranges, everyElement(isNull));
  });

  test('a short answer never plays in a loop', () async {
    PlaylistDnsRelay.minLiveConnection = const Duration(seconds: 10);
    answer = (r, n) => unawaited(send(r, TsMaker().seconds(0, 30)));
    final c = live('/live/u/p/1.ts');
    LiveTsCare.noteEnded(c.url, long);
    await read((await open(c)).$1);
    expect(connections, 1);
  });

  test('the player moved on: no new connection', () async {
    late LiveTsOpen care;
    answer = (r, n) {
      care.left = true;
      unawaited(send(r, TsMaker().seconds(0, 30)));
    };
    final c = live('/live/u/p/1.ts');
    LiveTsCare.noteEnded(c.url, long);
    final (url, o) = await open(c);
    care = o!;
    await read(url);
    expect(connections, 1);
  });

  test('no audio track: labelled, and remembered without its address',
      () async {
    PlaylistDnsRelay.minLiveConnection = const Duration(seconds: 10);
    answer = (r, n) => unawaited(send(
        r,
        TsMaker(sounds: const [(type: 0x87, pid: 0x101, info: [])])
            .seconds(0, 2)));
    final c = live('/live/user/secret/1.ts');
    expect(LiveTsCare.noteNoSound(c.url), isTrue);
    expect(LiveTsCare.noteNoSound(c.url), isFalse, reason: 'once');
    final all = packets(await read((await open(c)).$1));
    final tables = all.where((p) => p[1] == 0x50 && p[2] == 0);
    expect(tables, isNotEmpty);
    for (final t in tables) {
      expect(entriesOf(t).last.info, [0x05, 4, ...'EAC3'.codeUnits]);
    }
    final saved = storage.getMpvSoundFixes();
    expect(saved, hasLength(1));
    expect(saved.single, isNot(contains('secret')));
    // The next run opens it that way at once.
    LiveTsCare.debugReset();
    LiveTsCare.init(storage);
    expect(LiveTsCare.wants(Uri.parse(c.url)), isTrue);
  });

  test('a channel that really has no sound is asked once', () async {
    PlaylistDnsRelay.minLiveConnection = const Duration(seconds: 10);
    answer =
        (r, n) => unawaited(send(r, TsMaker(sounds: const []).seconds(0, 2)));
    final c = live('/live/u/p/cam.ts');
    expect(LiveTsCare.noteNoSound(c.url), isTrue);
    await read((await open(c)).$1);
    expect(storage.getMpvSoundFixes(), isEmpty);
    expect((await open(c)).$1, c.url, reason: 'straight again');
    expect(LiveTsCare.noteNoSound(c.url), isFalse, reason: 'not asked twice');
  });
}
