// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/catchup_copy.dart';

/// A TS recording: 10 clock packets a second, [per] packets each tenth, every
/// packet different, so a repeat or a hole in a file shows.
Uint8List ts(int from, int to, {int per = 3, int clockAt = 0}) {
  final out = BytesBuilder();
  for (var t = from * 10; t < to * 10; t++) {
    for (var k = 0; k < per; k++) {
      final p = Uint8List(188)..fillRange(0, 188, 0xFF);
      p[0] = 0x47;
      p[1] = 0x01; // PID 0x100
      p[2] = 0x00;
      if (k == 0) {
        p[3] = 0x30;
        p[4] = 7;
        p[5] = 0x10;
        final base = (clockAt * 90000 + t * 9000) % (1 << 33);
        p[6] = (base >> 25) & 0xFF;
        p[7] = (base >> 17) & 0xFF;
        p[8] = (base >> 9) & 0xFF;
        p[9] = (base >> 1) & 0xFF;
        p[10] = ((base & 1) << 7) | 0x7E;
        p[11] = 0;
      } else {
        p[3] = 0x10;
      }
      ByteData.sublistView(p).setUint32(20, t * per + k);
      out.add(p);
    }
  }
  return out.takeBytes();
}

/// What the provider does with one request.
typedef Reply = ({
  int code,
  Uint8List body,
  Map<String, String> headers,

  /// The connection drops after this many bytes (null = it doesn't).
  int? cutAt,
});

Reply reply(List<int> body,
        {int code = 200,
        String type = 'video/mp2t',
        bool length = true,
        int? cutAt}) =>
    (
      code: code,
      body: Uint8List.fromList(body),
      headers: {
        'content-type': type,
        if (length) 'content-length': '${body.length}',
      },
      cutAt: cutAt,
    );

Reply list(String text) =>
    reply(utf8.encode(text), type: 'application/vnd.apple.mpegurl');

class Provider {
  final Map<String, Reply Function(int from, int? to)> links = {};
  final asked = <String>[];
  int open = 0, mostOpen = 0;

  /// A file that answers `Range` (or doesn't: [ranges] false).
  void file(String url, Uint8List body,
      {bool ranges = true, bool length = true, List<int> cuts = const []}) {
    final left = [...cuts];
    links[url] = (from, to) {
      if (from > 0 && ranges && from >= body.length) {
        return reply(const [], code: 416);
      }
      final part = from > 0 && ranges || (to != null && ranges)
          ? Uint8List.sublistView(body, from, to == null ? body.length : to + 1)
          : body;
      final r = reply(part,
          code: ranges && (from > 0 || to != null) ? 206 : 200,
          length: length,
          cutAt: left.isEmpty ? null : left.removeAt(0));
      if (ranges && (from > 0 || to != null)) {
        r.headers['content-range'] =
            'bytes $from-${from + part.length - 1}/${body.length}';
      }
      return r;
    };
  }

  Future<CopyAnswer> get(Uri url, {int from = 0, int? to}) async {
    asked.add('$url${from > 0 || to != null ? ' @$from' : ''}');
    final link = links['$url'];
    final r = link == null ? reply(const [], code: 404) : link(from, to);
    open++;
    if (open > mostOpen) mostOpen = open;
    Stream<List<int>> body() async* {
      try {
        final end = r.cutAt ?? r.body.length;
        for (var i = 0; i < end; i += 1000) {
          yield Uint8List.sublistView(
              r.body, i, i + 1000 < end ? i + 1000 : end);
        }
        if (r.cutAt != null) throw const HttpException('Connection reset');
      } finally {
        open--;
      }
    }

    return CopyAnswer(
        code: r.code, url: url, header: (n) => r.headers[n], body: body());
  }
}

/// Runs [links] to the end like the recorder does: again after a drop, on
/// what the file has. [again] after a drop starts from the saved state only
/// (the app was closed).
Future<({Uint8List file, CatchupCopyState state, CatchupCopy copy, int drops})>
    save(Provider at, List<String> links,
        {required int span,
        List<(int, String)> later = const [],
        bool fresh = false,
        Future<void> Function(int n)? tick}) async {
  final file = BytesBuilder();
  var state = CatchupCopyState();
  CatchupCopy make() => CatchupCopy(
      links: links,
      later: later,
      spanSec: span,
      state: state,
      get: at.get,
      tick: tick ?? (_) async {},
      nap: (_) async {});
  var copy = make();
  var drops = 0;
  while (true) {
    try {
      await copy.go(file.length, (d) async => file.add(d));
      return (
        file: file.toBytes(),
        state: state,
        copy: copy,
        drops: drops,
      );
    } on IOException {
      if (++drops > 30) rethrow;
      if (fresh) {
        state = CatchupCopyState()
          ..read(jsonDecode(jsonEncode(state.toJson())) as Map);
        copy = make();
      }
    }
  }
}

const hls = 'http://p/timeshift/u/p/60/2026-12-23:20-00/7.m3u8';
const tsLink = 'http://p/timeshift/u/p/60/2026-12-23:20-00/7.ts';

String media(int n, {int seconds = 10, bool ended = true, String head = ''}) =>
    '#EXTM3U\n#EXT-X-TARGETDURATION:$seconds\n#EXT-X-MEDIA-SEQUENCE:0\n$head'
    '${[for (var i = 0; i < n; i++) '#EXTINF:$seconds.0,\nseg$i.ts\n'].join()}'
    '${ended ? '#EXT-X-ENDLIST\n' : ''}';

void main() {
  late Provider p;
  setUp(() => p = Provider());

  void segments(int n, {int seconds = 10}) {
    for (var i = 0; i < n; i++) {
      p.file('http://p/timeshift/u/p/60/2026-12-23:20-00/seg$i.ts',
          ts(i * seconds, (i + 1) * seconds));
    }
  }

  group('HLS', () {
    test('every segment from the first, in order, one request at a time',
        () async {
      p.links[hls] = (_, __) => list(media(12));
      segments(12);
      final r = await save(p, [hls, tsLink], span: 120);
      expect(r.file, ts(0, 120));
      expect(r.copy.missingSec, 0);
      expect(p.mostOpen, 1);
      expect(p.asked.length, 13);
    });

    test('a master list: the best picture', () async {
      p.links[hls] = (_, __) => list('#EXTM3U\n'
          '#EXT-X-STREAM-INF:BANDWIDTH=800000\nlow.m3u8\n'
          '#EXT-X-STREAM-INF:BANDWIDTH=5000000,CODECS="avc1,mp4a"\n'
          'sub/high.m3u8\n');
      p.links['http://p/timeshift/u/p/60/2026-12-23:20-00/sub/high.m3u8'] =
          (_, __) => list(media(2));
      p.file(
          'http://p/timeshift/u/p/60/2026-12-23:20-00/sub/seg0.ts', ts(0, 10));
      p.file(
          'http://p/timeshift/u/p/60/2026-12-23:20-00/sub/seg1.ts', ts(10, 20));
      expect((await save(p, [hls], span: 20)).file, ts(0, 20));
    });

    for (final fresh in [false, true]) {
      test(
          'cut in the middle of a segment: carries on where it was'
          '${fresh ? ', after the app was closed too' : ''}', () async {
        p.links[hls] = (_, __) => list(media(6));
        segments(6);
        final cut = <int>[5000, 30000];
        final whole =
            p.links['http://p/timeshift/u/p/60/2026-12-23:20-00/seg3.ts']!;
        p.links['http://p/timeshift/u/p/60/2026-12-23:20-00/seg3.ts'] = (f, t) {
          final r = whole(f, t);
          return cut.isEmpty ? r : reply(r.body, cutAt: cut.removeAt(0));
        };
        final r = await save(p, [hls], span: 60, fresh: fresh);
        expect(r.drops, 2);
        expect(r.file, ts(0, 60));
        expect(r.copy.missingSec, 0);
      });
    }

    test('a segment the server lost: the rest is saved, and it says so',
        () async {
      p.links[hls] = (_, __) => list(media(20));
      segments(20);
      for (var i = 4; i < 14; i++) {
        p.links.remove('http://p/timeshift/u/p/60/2026-12-23:20-00/seg$i.ts');
      }
      final r = await save(p, [hls], span: 200);
      expect(r.file, [...ts(0, 40), ...ts(140, 200)]);
      expect(r.copy.missingSec, 100);
      expect(r.state.gap, 100);
    });

    test('a list that goes on like the channel ends at the length asked for',
        () async {
      var n = 3;
      p.links[hls] = (_, __) => list(media(n++, ended: false));
      segments(30);
      final r = await save(p, [hls], span: 60);
      expect(r.file.length, greaterThanOrEqualTo(ts(0, 60).length));
      expect(r.file.length, lessThanOrEqualTo(ts(0, 90).length));
    });

    test('a list that stops growing ends too, and says what is missing',
        () async {
      p.links[hls] = (_, __) => list(media(6, ended: false));
      segments(6);
      final r = await save(p, [hls], span: 600);
      expect(r.file, ts(0, 60));
      expect(r.copy.missingSec, 540);
    });

    test('fragmented MP4: the header once, parts of one file', () async {
      const base = 'http://p/timeshift/u/p/60/2026-12-23:20-00';
      final all = Uint8List.fromList(List.generate(9000, (i) => i % 251));
      p.links[hls] = (_, __) => list('#EXTM3U\n#EXT-X-TARGETDURATION:10\n'
          '#EXT-X-MAP:URI="all.mp4",BYTERANGE="1000@0"\n'
          '#EXTINF:10,\n#EXT-X-BYTERANGE:3000@1000\nall.mp4\n'
          '#EXTINF:10,\n#EXT-X-BYTERANGE:5000\nall.mp4\n#EXT-X-ENDLIST\n');
      p.file('$base/all.mp4', all);
      expect((await save(p, [hls], span: 20)).file, all);
      // A server that sends the whole file each time.
      p.file('$base/all.mp4', all, ranges: false);
      expect((await save(p, [hls], span: 20)).file, all);
    });

    test('encrypted, or the sound apart: the other link, else a plain no',
        () async {
      p.links[hls] = (_, __) =>
          list(media(3, head: '#EXT-X-KEY:METHOD=AES-128,URI="k"\n'));
      p.file(tsLink, ts(0, 30));
      expect((await save(p, [hls, tsLink], span: 30)).file, ts(0, 30));
      await expectLater(
          save(p, [hls], span: 30),
          throwsA(isA<CopyRefused>()
              .having((e) => e.message, 'message', CopyRefused.cantSave)));

      p.links[hls] = (_, __) => list('#EXTM3U\n'
          '#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="a",NAME="en",URI="en.m3u8"\n'
          '#EXT-X-STREAM-INF:BANDWIDTH=5000000,AUDIO="a"\nv.m3u8\n');
      await expectLater(
          save(p, [hls], span: 30),
          throwsA(isA<CopyRefused>()
              .having((e) => e.message, 'message', CopyRefused.cantSave)));
    });
  });

  group('.ts', () {
    test('byte for byte, its size known from the start', () async {
      p.file(tsLink, ts(0, 90));
      final sizes = <int>[];
      final state = CatchupCopyState();
      final copy = CatchupCopy(
          links: [tsLink],
          spanSec: 90,
          state: state,
          get: p.get,
          tick: (_) async {},
          nap: (_) async {},
          room: sizes.add);
      final out = BytesBuilder();
      await copy.go(0, (d) async => out.add(d));
      expect(out.toBytes(), ts(0, 90));
      expect(sizes, [ts(0, 90).length]);
      expect(copy.total, ts(0, 90).length);
      expect(state.sec, closeTo(89.9, 0.2));
    });

    test('.m3u8 refused, an error page, no answer: the .ts link', () async {
      p.file(tsLink, ts(0, 90));
      expect((await save(p, [hls, tsLink], span: 90)).file, ts(0, 90));
      p.links[hls] =
          (_, __) => reply(utf8.encode('<html>no</html>'), type: 'text/html');
      expect((await save(p, [hls, tsLink], span: 90)).file, ts(0, 90));
      p.links[hls] = (_, __) => reply(const [], code: 502);
      final r = await save(p, [hls, tsLink], span: 90);
      expect(r.file, ts(0, 90));
      expect(r.drops, 3);
    });

    test('an HLS list behind the .ts link', () async {
      p.links[tsLink] = (_, __) => list(media(3));
      segments(3);
      expect((await save(p, [tsLink], span: 30)).file, ts(0, 30));
    });

    for (final fresh in [false, true]) {
      test(
          'a cut carries on with Range, mid-packet too'
          '${fresh ? ', after the app was closed too' : ''}', () async {
        p.file(tsLink, ts(0, 90), cuts: [100001, 7, 50000]);
        final r = await save(p, [tsLink], span: 90, fresh: fresh);
        expect(r.drops, 3);
        expect(r.file, ts(0, 90));
        expect(p.asked[1], '$tsLink @100001');
      });

      test(
          'no Range: asks from a later minute, nothing twice, nothing lost'
          '${fresh ? ', after the app was closed too' : ''}', () async {
        // Cut on a packet: a server without Range can only be joined there.
        p.file(tsLink, ts(0, 300), ranges: false, cuts: [188 * 3 * 1000]);
        p.file('$tsLink?60', ts(60, 300), ranges: false);
        p.file('$tsLink?120', ts(120, 300), ranges: false);
        final r = await save(p, [tsLink],
            span: 300,
            later: [(60, '$tsLink?60'), (120, '$tsLink?120')],
            fresh: fresh);
        expect(p.asked, [tsLink, '$tsLink @564000', '$tsLink?60']);
        expect(r.file, ts(0, 300));
        expect(r.copy.missingSec, 0);
      });
    }

    test('an answer without a length that stops early: from there', () async {
      p.file(tsLink, ts(0, 130), length: false);
      p.file('$tsLink?120', ts(120, 300), length: false);
      final r = await save(p, [tsLink],
          span: 300, later: [(60, '$tsLink?60'), (120, '$tsLink?120')]);
      expect(r.file, ts(0, 300));
    });

    test('the clock wraps round in the join', () async {
      // 2^33 / 90000 = 95443.7 s: 125 s into this recording.
      const at = 95443 - 125;
      p.file(tsLink, ts(0, 130, clockAt: at), length: false);
      p.file('$tsLink?120', ts(120, 300, clockAt: at), length: false);
      final r =
          await save(p, [tsLink], span: 300, later: [(120, '$tsLink?120')]);
      expect(r.file, ts(0, 300, clockAt: at));
      expect(r.state.sec, closeTo(299.9, 0.3));
    });

    test('another clock after the join: all of it stays', () async {
      p.file(tsLink, ts(0, 130), length: false);
      p.file('$tsLink?120', ts(120, 300, clockAt: 50000), length: false);
      final r =
          await save(p, [tsLink], span: 300, later: [(120, '$tsLink?120')]);
      expect(r.file, [...ts(0, 130), ...ts(120, 300, clockAt: 50000)]);
    });

    test('the archive ends early: what came stays, with what is missing',
        () async {
      p.file(tsLink, ts(0, 130));
      final r = await save(p, [tsLink],
          span: 300, later: [(60, '$tsLink?60'), (120, '$tsLink?120')]);
      expect(r.file, ts(0, 130));
      expect(r.copy.missingSec, closeTo(170, 1));

      // The later minute answers, with nothing new.
      p.file('$tsLink?120', ts(120, 130));
      final again =
          await save(p, [tsLink], span: 300, later: [(120, '$tsLink?120')]);
      expect(again.file, ts(0, 130));
    });

    test('a server that ignores the length is stopped there', () async {
      p.file(tsLink, ts(0, 900), length: false);
      final r = await save(p, [tsLink], span: 60);
      expect(r.file.length, lessThan(ts(0, 95).length));
      expect(r.file.length, greaterThan(ts(0, 88).length));
      expect(p.open, 0);
    });
  });

  test('refused everywhere: says so, nothing saved', () async {
    await expectLater(
        save(p, [hls, tsLink], span: 60),
        throwsA(isA<CopyRefused>()
            .having((e) => e.message, 'message', CopyRefused.gone)));
    expect(p.asked, [hls, tsLink]);
  });

  test('too many connections: asked again, not given up', () async {
    var n = 0;
    p.file(tsLink, ts(0, 60));
    final ok = p.links[tsLink]!;
    p.links[tsLink] = (f, t) => ++n < 3 ? reply(const [], code: 458) : ok(f, t);
    final r = await save(p, [tsLink], span: 60);
    expect(r.drops, 2);
    expect(r.file, ts(0, 60));
  });
}
