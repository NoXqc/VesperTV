import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/services/ios_pip.dart';
import 'package:nox_iptv/services/playlist_dns.dart';
import 'package:nox_iptv/services/playlist_dns_relay.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  // Discord, LOG-C4CUTV (2026-12-30): a playlist on Google's DNS played full
  // screen, PiP said it couldn't open the channel. Apple's player looked the
  // provider up by the phone's own DNS.
  group('a playlist with a DNS of its own', () {
    final dns = PlaylistDns.instance;
    final relay = PlaylistDnsRelay.instance;
    late HttpServer provider;
    final asked = <String>[], paths = <String>[];

    setUp(() async {
      dns.debugReset();
      await relay.debugReset();
      relay.debugUsed = true;
      asked.clear();
      paths.clear();
      SharedPreferences.setMockInitialValues({});
      final storage = StorageService();
      await storage.init();
      dns
        ..attach(storage)
        ..debugAsk = (service, host) async {
          asked.add('${service.name}:$host');
          return ([InternetAddress.loopbackIPv4], const Duration(minutes: 5));
        }
        ..debugSystemLookup =
            (host) async => throw SocketException('blocked: $host');
      provider = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      provider.listen((r) {
        paths.add(r.uri.path);
        r.response
          ..headers.contentType = ContentType('application', 'x-mpegURL')
          ..write('#EXTM3U\n#EXTINF:6.0,\n/hls/1.ts\n')
          ..close();
      });
    });

    tearDown(() async {
      await provider.close(force: true);
      await relay.debugReset();
      dns.debugReset();
    });

    Channel channel() => Channel(
        id: 'p1::1',
        rawId: '1',
        playlistId: 'p1',
        name: 'One',
        group: 'G',
        url: 'http://provider.test:${provider.port}/live/u/p/1.ts');

    test("Apple's player gets the relay's address, and the provider by it",
        () async {
      await dns.setChoice('p1', PlaylistDnsChoice.google);
      final link = IosPip.urlFor(channel())!;
      expect(link, endsWith('/live/u/p/1.m3u8'));
      final open = await IosPip.openUrlFor(channel(), link);
      expect(open, startsWith('http://127.0.0.1:'));
      expect(open, endsWith('/1.m3u8'), reason: 'Apple goes by the name');
      final client = HttpClient();
      final answer = await (await client.getUrl(Uri.parse(open))).close();
      final text = String.fromCharCodes(await answer.expand((b) => b).toList());
      client.close(force: true);
      expect(answer.statusCode, 200);
      expect(answer.headers.contentType?.mimeType,
          'application/vnd.apple.mpegurl');
      expect(text, contains('#EXTM3U'));
      expect(text, contains('http://127.0.0.1:'),
          reason: 'its segments too');
      expect(paths, ['/live/u/p/1.m3u8']);
      expect(asked, ['google:provider.test']);
    });

    test('System: straight to the provider, as before', () async {
      final link = IosPip.urlFor(channel())!;
      expect(await IosPip.openUrlFor(channel(), link), link);
      expect(asked, isEmpty);
    });
  });

  group('IosPip.linkFor (what Apple\'s player gets)', () {
    test('Xtream live .ts becomes its HLS twin', () {
      expect(
          IosPip.linkFor('http://host:8080/live/user/pass/123.ts', live: true),
          'http://host:8080/live/user/pass/123.m3u8');
    });

    test('Xtream short live link gets /live/ and .m3u8', () {
      expect(IosPip.linkFor('http://host:8080/user/pass/123', live: true),
          'http://host:8080/live/user/pass/123.m3u8');
    });

    test('live HLS stays as it is', () {
      const url = 'https://cdn.example/stream/index.m3u8?token=a';
      expect(IosPip.linkFor(url, live: true), url);
    });

    test('raw TS from another server has no HLS twin', () {
      expect(IosPip.linkFor('http://host/channels/tsn.ts', live: true), isNull);
    });

    test('MKV, AVI and TS files are refused, MP4 and unknown are tried', () {
      expect(
          IosPip.linkFor('https://cdn/x/Movie.2160p.mkv', live: false), isNull);
      expect(IosPip.linkFor('https://cdn/x/movie.AVI', live: false), isNull);
      expect(IosPip.linkFor('http://host/movie/u/p/9.ts', live: false), isNull);
      expect(IosPip.linkFor('http://host/movie/u/p/9.mp4', live: false),
          'http://host/movie/u/p/9.mp4');
      expect(
          IosPip.linkFor('https://store.example/dl/abc?token=1', live: false),
          'https://store.example/dl/abc?token=1');
    });

    test('a link without a scheme is refused', () {
      expect(IosPip.linkFor('not a link', live: false), isNull);
    });
  });
}
