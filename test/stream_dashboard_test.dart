import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/services/stream_dashboard/stream_dashboard.dart';
import 'package:nox_iptv/services/stream_dashboard/stream_history.dart';
import 'package:video_player_hdr/video_player_hdr.dart';

/// The stream dashboard on a phone (owner, 2026-12-19): a 60-minute ring
/// per player, filled only while a phone looks or the overlay is on, and a
/// LAN page behind a token.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('StreamHistory', () {
    test('keeps the last hour, in order', () {
      final h = StreamHistory();
      for (var s = 0; s <= 3700; s++) {
        h.add(StreamSample(atMs: s * 1000, bytes: 1));
      }
      expect(h.sampleCount, 3601, reason: '60 min + the newest second');
      expect(h.samplesSince(3698000).map((s) => s.atMs), [3699000, 3700000]);
      h.add(const StreamSample(atMs: 3700000)); // the same moment again
      expect(h.sampleCount, 3601);
    });

    test('events past the hour go, and at most maxEvents are kept', () {
      final h = StreamHistory(maxEvents: 3);
      for (var i = 0; i < 5; i++) {
        h.note(StreamEvent(i * 1000, StreamEventKind.rebuffer, '$i'));
      }
      expect(h.eventsSince(0).map((e) => e.text), ['2', '3', '4']);
      h.add(const StreamSample(atMs: 3600 * 1000 + 3500));
      expect(h.eventsSince(-1).map((e) => e.text), ['4']);
    });

    test('longest wait for data: seconds in a row with nothing arriving', () {
      final h = StreamHistory();
      final bytes = [5, 5, 0, 0, 0, 5, 0, 5];
      for (var i = 0; i < bytes.length; i++) {
        h.add(StreamSample(atMs: 100000 + i * 1000, bytes: bytes[i]));
      }
      expect(h.longestWaitMs(), 3000);
      // Older than the window: not counted.
      expect(h.longestWaitMs(window: const Duration(seconds: 2)), 1000);
    });
  });

  group('collecting', () {
    final dash = StreamDashboard.instance;
    late VideoPlayerHdrController controller;
    late Map<String, Object?> stats;
    var t = 1000000;

    setUp(() async {
      await dash.debugReset();
      StreamDashboard.debugSupported = true;
      controller =
          VideoPlayerHdrController.networkUrl(Uri.parse('http://x/live.ts'));
      final ch = Channel(
          id: 'p::1',
          rawId: '1',
          playlistId: 'p',
          name: 'Sportsnet 4K',
          group: 'Sports',
          url: 'http://provider.example:8080/live/user/secret/1.ts');
      dash.mainPlayer = () => DashboardPlayer(
          key: 'main',
          channel: ch,
          controller: controller,
          playlistName: 'Home');
      dash.now = () => t;
      stats = {
        'nowMs': 0,
        'bytes': 0,
        'bufferedMs': 8000,
        'rebuffers': 0,
        'rebufferMs': 0,
        'reconnects': 0,
        'tsSplices': 0,
        'width': 1920,
        'height': 1080,
        'frameRate': 50.0,
        'mime': 'video/avc',
      };
      dash.readStats = (_) async => Map.of(stats);
    });

    tearDown(() async {
      StreamDashboard.debugSupported = null;
      await dash.debugReset();
    });

    Future<void> second({int bytes = 2500000}) async {
      t += 1000;
      stats['nowMs'] = (stats['nowMs'] as int) + 1000;
      stats['bytes'] = (stats['bytes'] as int) + bytes;
      await dash.tick();
    }

    test('nothing is read while no phone looks and the overlay is off',
        () async {
      await second();
      expect(dash.historyOf('main'), isNull);
    });

    test('counters become timeline marks; no address in anything shown',
        () async {
      dash.overlayOn = () => true;
      await second();
      await second();
      stats['rebuffers'] = 1;
      stats['rebufferMs'] = 1400;
      stats['reconnects'] = 1;
      stats['tsSplices'] = 2;
      await second(bytes: 0);
      stats['width'] = 3840;
      stats['height'] = 2160;
      await second();
      final h = dash.historyOf('main')!;
      final kinds = [for (final e in h.eventsSince(0)) e.kind];
      expect(kinds, [
        StreamEventKind.channel,
        StreamEventKind.rebuffer,
        StreamEventKind.reconnect,
        StreamEventKind.splice,
        StreamEventKind.picture,
      ]);
      expect(h.eventsSince(0)[1].text, '1.4 s');
      expect(h.sampleCount, 4);
      expect(h.samplesSince(0)[2].bytes, 0);
      final state = jsonEncode(dash.state('main', 0));
      expect(state, contains('Sportsnet 4K'));
      expect(state, contains('Home'));
      expect(state, contains('3840×2160'));
      expect(state, isNot(contains('provider.example')));
      expect(state, isNot(contains('secret')));
    });

    test('note() adds a mark only while collecting', () async {
      dash.note(StreamEventKind.freeze, 'stuck');
      dash.overlayOn = () => true;
      await second();
      dash.note(StreamEventKind.freeze, 'stuck 3s');
      final events = dash.historyOf('main')!.eventsSince(0);
      expect(events.map((e) => e.kind),
          [StreamEventKind.channel, StreamEventKind.freeze]);
    });
  });

  group('the page on the Wi-Fi', () {
    final dash = StreamDashboard.instance;
    HttpOverrides? overrides;

    setUp(() async {
      // flutter_test answers every HttpClient request with a 400: a real
      // client for the TV's own server.
      overrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = overrides);
      await dash.debugReset();
      StreamDashboard.debugSupported = true;
    });

    tearDown(() async {
      StreamDashboard.debugSupported = null;
      await dash.debugReset();
    });

    Future<(int, String)> get(String path, {String? token}) async {
      final port = Uri.parse(dash.address!).port;
      final client = HttpClient();
      try {
        final req = await client.get('127.0.0.1', port, path);
        if (token != null) req.headers.set('x-dash-token', token);
        final res = await req.close();
        return (res.statusCode, await utf8.decodeStream(res));
      } finally {
        client.close(force: true);
      }
    }

    test('the page, then the state only with the token; Stop closes it',
        () async {
      await dash.start();
      expect(dash.running, isTrue);
      expect(dash.qrUrl, contains('/#${dash.token}'));
      expect(dash.token, hasLength(32));
      final (pageStatus, page) = await get('/');
      expect(pageStatus, 200);
      expect(page, contains('"title":"Stream dashboard"'));
      expect(page, isNot(contains('/*DASH_WORDS*/')));
      expect((await get('/api/state')).$1, 401);
      expect((await get('/api/state', token: 'wrong')).$1, 401);
      final (ok, body) = await get('/api/state?since=0', token: dash.token);
      expect(ok, 200);
      expect(jsonDecode(body), containsPair('players', isEmpty));
      expect(dash.watching, isTrue, reason: 'a phone asked');
      expect((await get('/api/other', token: dash.token)).$1, 404);
      await dash.stop();
      expect(dash.running, isFalse);
      expect(dash.qrUrl, isNull);
    });

    test('a word can never end the page script', () {
      final html = StreamDashboard.page(
          "<script>const W = /*DASH_WORDS*/{}; const L = /*DASH_LANG*/'en';</script>");
      expect(html, isNot(contains('/*DASH')));
      expect('</'.allMatches(html).length, 1,
          reason: 'only the real </script>');
    });
  });
}
