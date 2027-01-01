import 'dart:typed_data';

import 'package:nox_iptv/services/live_ts_filter.dart';

typedef Sound = ({int type, int pid, List<int> info});

Uint8List _section(int pid, List<int> body, {int cc = 0}) {
  final length = body.length - 3 + 4;
  final s = Uint8List.fromList([...body, 0, 0, 0, 0]);
  s[1] = 0xB0 | (length >> 8);
  s[2] = length & 0xFF;
  ByteData.sublistView(s)
      .setUint32(body.length, LiveTsFilter.crc32(s, body.length));
  return Uint8List(188)
    ..fillRange(0, 188, 0xFF)
    ..setAll(0, [0x47, 0x40 | (pid >> 8), pid & 0xFF, 0x10 | cc, 0])
    ..setAll(5, s);
}

Uint8List pat({int cc = 0}) =>
    _section(0, [0, 0, 0, 0, 1, 0xC1, 0, 0, 0, 1, 0xE0 | 0x10, 0x00], cc: cc);

/// A programme with an HEVC picture on 0x100 and [sounds].
Uint8List pmt(
        {List<Sound> sounds = const [(type: 0x0F, pid: 0x101, info: [])],
        int cc = 0}) =>
    _section(
        0x1000,
        [
          2, 0, 0, 0, 1, 0xC1, 0, 0, 0xE1, 0x00, 0xF0, 0, //
          0x24, 0xE1, 0x00, 0xF0, 0,
          for (final s in sounds) ...[
            s.type,
            0xE0 | (s.pid >> 8),
            s.pid & 0xFF,
            0xF0 | (s.info.length >> 8),
            s.info.length & 0xFF,
            ...s.info,
          ],
        ],
        cc: cc);

/// What a PMT packet lists.
List<({int type, int pid, List<int> info})> entriesOf(Uint8List p) {
  final end = 5 + 3 + (((p[6] & 0x0F) << 8) | p[7]) - 4;
  final out = <({int type, int pid, List<int> info})>[];
  var i = 5 + 12 + (((p[15] & 0x0F) << 8) | p[16]);
  while (i < end) {
    final n = ((p[i + 3] & 0x0F) << 8) | p[i + 4];
    out.add((
      type: p[i],
      pid: ((p[i + 1] & 0x1F) << 8) | p[i + 2],
      info: p.sublist(i + 5, i + 5 + n)
    ));
    i += 5 + n;
  }
  return out;
}

/// 0 = the section's CRC is right.
int sectionChecksum(Uint8List p) {
  final n = 3 + (((p[6] & 0x0F) << 8) | p[7]);
  return LiveTsFilter.crc32(p.sublist(5, 5 + n), n);
}

/// A live channel: 25 frames a second of [framePackets] packets, a keyframe
/// every second, a sound frame between two pictures, tables twice a second.
/// The same second always holds the same times, whichever connection.
class TsMaker {
  TsMaker({this.clock = 0, this.sounds});

  final int clock;
  final List<Sound>? sounds;
  static const framePackets = 5;
  final _cc = <int, int>{};

  int _next(int pid) => _cc[pid] = ((_cc[pid] ?? 6) + 1) & 0x0F;

  Uint8List seconds(double from, double to) {
    final out = BytesBuilder();
    for (var f = (from * 25).round(); f < (to * 25).round(); f++) {
      if (f % 12 == 0 || out.isEmpty) {
        out
          ..add(pat(cc: _next(0)))
          ..add(sounds == null
              ? pmt(cc: _next(0x1000))
              : pmt(sounds: sounds!, cc: _next(0x1000)));
      }
      final t = clock + f * 3600;
      for (var k = 0; k < framePackets; k++) {
        out.add(_media(0x100, t,
            start: k == 0, key: f % 25 == 0 && k == 0, id: 0xE0));
      }
      out.add(_media(0x101, t + 900, start: true, key: false, id: 0xC0));
    }
    return out.takeBytes();
  }

  Uint8List _media(int pid, int t,
      {required bool start, required bool key, required int id}) {
    final head = <int>[
      0x47,
      (start ? 0x40 : 0) | (pid >> 8),
      pid & 0xFF,
      (key ? 0x30 : 0x10) | _next(pid),
      if (key) ...[1, 0x40],
      if (start) ...[
        0, 0, 1, id, 0, 0, 0x80, 0x80, 5, //
        0x21 | ((t >> 29) & 0x0E),
        (t >> 22) & 0xFF,
        0x01 | ((t >> 14) & 0xFE),
        (t >> 7) & 0xFF,
        0x01 | ((t << 1) & 0xFE),
      ],
    ];
    return Uint8List(188)
      ..fillRange(0, 188, 0xAB)
      ..setAll(0, head);
  }
}

List<Uint8List> packets(Uint8List bytes) => [
      for (var i = 0; i + 188 <= bytes.length; i += 188)
        bytes.sublist(i, i + 188),
    ];

bool _starts(Uint8List p, int pid) =>
    (((p[1] & 0x1F) << 8) | p[2]) == pid && p[1] & 0x40 != 0;

/// The times of the frames starting on [pid], in the order they come.
List<int> framesOf(List<Uint8List> all, int pid) => [
      for (final p in all)
        if (_starts(p, pid))
          () {
            final i = (p[3] & 0x20 != 0 ? 5 + p[4] : 4) + 9;
            return (((p[i] >> 1) & 7) << 30) |
                (p[i + 1] << 22) |
                ((p[i + 2] >> 1) << 15) |
                (p[i + 3] << 7) |
                (p[i + 4] >> 1);
          }(),
    ];

/// Packets per frame on [pid].
List<int> frameSizes(List<Uint8List> all, int pid) {
  final out = <int>[];
  for (final p in all) {
    if ((((p[1] & 0x1F) << 8) | p[2]) != pid) continue;
    if (_starts(p, pid)) {
      out.add(1);
    } else if (out.isNotEmpty) {
      out.last++;
    }
  }
  return out;
}
