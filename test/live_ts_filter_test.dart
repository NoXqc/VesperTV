import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/live_ts_filter.dart';

import 'live_ts_maker.dart';

/// What the relay does to a live MPEG-TS channel on its way to mpv
/// (GitHub #86: a Dolby track without its label; GitHub #78: a provider that
/// closes the connection every minute).
void main() {
  group('the Dolby label', () {
    test('0x87 without a registration gets it, with a right checksum', () {
      final p = pmt(sounds: [(type: 0x87, pid: 0x101, info: const [])]);
      final fixed = LiveTsFilter.relabel(p)!;
      expect(fixed.length, 188);
      final s = entriesOf(fixed);
      expect(s.map((e) => e.type), [0x24, 0x87]);
      expect(s.last.info, [0x05, 4, ...'EAC3'.codeUnits]);
      expect(sectionChecksum(fixed), 0, reason: 'the CRC over all of it');
      // Again: nothing left to do.
      expect(LiveTsFilter.relabel(fixed), isNull);
    });

    test('its language stays', () {
      const language = [0x0A, 4, 0x65, 0x6E, 0x67, 0];
      final fixed = LiveTsFilter.relabel(
          pmt(sounds: [(type: 0x87, pid: 0x101, info: language)]))!;
      expect(entriesOf(fixed).last.info,
          [0x05, 4, ...'EAC3'.codeUnits, ...language]);
    });

    test('a full table drops the rest of that entry, never another one', () {
      const language = [0x0A, 4, 0x65, 0x6E, 0x67, 0];
      final other = [0xC0, 136, ...List.filled(136, 7)];
      final fixed = LiveTsFilter.relabel(pmt(sounds: [
        (type: 0x0F, pid: 0x102, info: const [0x0A, 4, 0x66, 0x72, 0x61, 0]),
        (type: 0x87, pid: 0x101, info: [...other, ...language]),
      ]))!;
      final s = entriesOf(fixed);
      expect(s[1].info, [0x0A, 4, 0x66, 0x72, 0x61, 0]);
      expect(s[2].info, [0x05, 4, ...'EAC3'.codeUnits, ...language]);
      expect(sectionChecksum(fixed), 0);
    });

    test('everything else is left as it is', () {
      for (final sound in <Sound>[
        (type: 0x87, pid: 0x101, info: [0x05, 4, ...'EAC3'.codeUnits]),
        (type: 0x81, pid: 0x101, info: const []),
        (type: 0x0F, pid: 0x101, info: const []),
        (type: 0x06, pid: 0x101, info: const [0x7A, 1, 0]),
      ]) {
        expect(LiveTsFilter.relabel(pmt(sounds: [sound])), isNull);
      }
    });
  });

  test('a stream that needs nothing comes out byte for byte', () {
    final maker = TsMaker();
    final bytes = maker.seconds(0, 4);
    final filter = LiveTsFilter();
    final out = BytesBuilder();
    for (var i = 0; i < bytes.length; i += 1000) {
      out.add(filter.add(bytes.sublist(i, (i + 1000).clamp(0, bytes.length))));
    }
    out.add(filter.finish());
    expect(filter.isTs, isTrue);
    expect(filter.pmtSeen, isTrue);
    expect(filter.relabelled, isFalse);
    expect(out.takeBytes(), bytes);
  });

  test("bytes that aren't MPEG-TS pass through", () {
    final mp3 = Uint8List.fromList(List.generate(5000, (i) => i * 7 % 251));
    final filter = LiveTsFilter();
    final out = BytesBuilder();
    for (var i = 0; i < mp3.length; i += 700) {
      out.add(filter.add(mp3.sublist(i, (i + 700).clamp(0, mp3.length))));
    }
    out.add(filter.finish());
    expect(filter.isTs, isFalse);
    expect(out.takeBytes(), mp3);
  });

  group('after the provider closed it', () {
    /// The stream cut at [cut] s and opened again at [from] s.
    List<Uint8List> play(double cut, double from,
        {int clock = 0, LiveTsFilter? with_}) {
      final filter = with_ ?? LiveTsFilter();
      final out = BytesBuilder();
      final first = TsMaker().seconds(0, cut);
      // In the middle of a frame (and of a packet).
      out.add(filter.add(first.sublist(0, first.length - 188 * 2 - 60)));
      filter.reopened();
      out.add(filter.add(TsMaker(clock: clock).seconds(from, 12)));
      out.add(filter.finish());
      return packets(out.takeBytes());
    }

    test('the seconds sent again are dropped: each frame once, in order', () {
      final filter = LiveTsFilter();
      final all = play(8, 3, with_: filter);
      for (final pid in [0x100, 0x101]) {
        final times = framesOf(all, pid);
        expect(times, [...times]..sort());
        expect(times.toSet().length, times.length, reason: 'none twice');
        for (var i = 1; i < times.length; i++) {
          expect(times[i] - times[i - 1], lessThanOrEqualTo(3600),
              reason: 'none missing on $pid after ${times[i - 1]}');
        }
      }
      expect(filter.holding, isFalse);
      expect(filter.droppedBytes, greaterThan(0));
      expect(filter.resent90k / 90000, closeTo(5, 0.2));
      // The picture's frames are whole, the one that was cut included.
      expect(frameSizes(all, 0x100), everyElement(TsMaker.framePackets));
    });

    test('the packet counters carry on', () {
      final last = <int, int>{};
      for (final p in play(8, 3)) {
        final pid = ((p[1] & 0x1F) << 8) | p[2];
        final cc = p[3] & 0x0F;
        final before = last[pid];
        if (before != null) expect(cc, (before + 1) & 0x0F, reason: '$pid');
        last[pid] = cc;
      }
    });

    test('a gap: the picture starts again on a keyframe', () {
      final times = framesOf(play(4, 8.3), 0x100);
      final after = times.firstWhere((t) => t > 5 * 90000);
      expect(after / 90000, closeTo(9, 0.01),
          reason: 'keyframes are on whole seconds');
    });

    test('a server whose every connection starts at 0: 5 s, then it plays', () {
      var now = Duration.zero;
      final filter = LiveTsFilter(elapsed: () => now);
      filter.add(TsMaker().seconds(0, 20));
      filter.reopened();
      // In real time, not in a burst.
      final maker = TsMaker();
      final out = BytesBuilder();
      for (var s = 0; s < 10; s++) {
        out.add(filter.add(maker.seconds(s + 0.0, s + 1.0)));
        now += const Duration(seconds: 1);
      }
      final times = framesOf(packets(out.takeBytes()), 0x100);
      expect(times.first, 6 * 90000, reason: 'on a keyframe');
      expect(times.length, greaterThan(90));
    });

    test('another clock (an encoder restart) plays at once', () {
      const clock = 500 * 90000;
      final times = framesOf(play(8, 3, clock: clock), 0x100);
      expect(times.where((t) => t >= clock).length, greaterThan(200));
    });
  });
}
