// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:typed_data';

/// A live MPEG-TS stream on its way through the app's relay to mpv
/// (`PlaylistDnsRelay`, only for the channels `LiveTsCare` names):
///
/// * **Dolby sound mpv doesn't see.** Stream type 0x87 is E-AC-3 (ATSC), and
///   ExoPlayer, VLC and Kodi take it from that alone. ffmpeg wants an 'EAC3'
///   registration descriptor beside it, else it looks at the sound itself,
///   and for that it needs its raw E-AC-3 reader, which media_kit's libmpv is
///   built without: "mpegts: probed stream 1 failed", no audio track
///   (GitHub #86, UHD channels on Windows). [relabel] adds the descriptor.
/// * **A connection the provider closes.** The relay opens the next one while
///   mpv still plays what it holds ([reopened]); the new connection starts
///   some seconds back, and each stream (PID) drops its packets until it
///   passes where the old one stopped, as Android's `TsResend.java`. Here the
///   picture's last, unfinished frame is held back too, so it comes whole
///   from the new connection.
///
/// Anything that isn't MPEG-TS passes through as it came.
class LiveTsFilter {
  LiveTsFilter({Duration Function()? elapsed})
      : _elapsed = elapsed ?? _running();

  /// Time running (tests: their own).
  final Duration Function() _elapsed;

  static Duration Function() _running() {
    final watch = Stopwatch()..start();
    return () => watch.elapsed;
  }

  static const _ts = 188;
  static const _wrap = 1 << 33;

  /// A step back up to this (90 kHz) after a reopen is the server resending.
  static const maxBack = 30 * 90000;

  /// A step ahead over this is a gap: the picture waits for a keyframe.
  static const _gap = 90000;

  /// None of the waiting streams in this many bytes: they are gone.
  static const _goneBytes = 4 << 20;

  /// What was already sent comes again in a burst. Still dropping after this
  /// long: the server starts every connection on its own clock, and these
  /// seconds are new ones.
  static const maxHold = Duration(seconds: 5);

  /// Never drop more than this after one reopen.
  static const _maxDrop = 256 << 20;

  /// An unfinished frame is never held past this.
  static const _maxPending = 4 << 20;

  /// How long the picture waits for a keyframe after a gap.
  static const _maxKeyWait = 12 << 20;

  bool? _isTs;
  Uint8List _carry = Uint8List(0);

  /// Whole packets since the picture's last frame start.
  final _pending = BytesBuilder(copy: false);
  final _pendingTimes = <({int pid, int pes, int pcr})>[];

  final _pmtPids = <int>{};

  /// The stream whose frames set the pace: the picture, else the first sound.
  int? _lead;

  /// The lead marks its keyframes (random_access_indicator).
  bool _leadMarksKeys = false;

  final _lastPes = <int, int>{};
  final _lastPcr = <int, int>{};
  final _gates = <int, ({int last, bool pes})>{};
  bool _waitKey = false;
  int _keyWaited = 0;
  int _sinceGated = 0;
  Duration _heldFrom = Duration.zero;

  /// Continuity counters: what went out last, and what to add since the
  /// reopen so that they carry on.
  final _lastCc = <int, int>{};
  final _sentCc = <int, int>{};
  final _ccAdd = <int, int>{};
  final _ccFresh = <int>{};

  /// A PMT was read, and whether one of its sounds got the missing label.
  bool pmtSeen = false;
  bool relabelled = false;

  /// What the last reopen dropped as already received.
  int droppedBytes = 0;
  int resent90k = 0;

  /// False once the bytes turned out to be something else, null = not
  /// enough of them yet.
  bool? get isTs => _isTs;

  /// Still dropping what the new connection sends again.
  bool get holding => _gates.isNotEmpty;

  /// The next bytes from the provider: what goes to the player now.
  Uint8List add(List<int> chunk) {
    if (_isTs == false) return _bytes(chunk);
    Uint8List buf;
    if (_carry.isEmpty) {
      buf = _bytes(chunk);
    } else {
      buf = Uint8List(_carry.length + chunk.length)
        ..setAll(0, _carry)
        ..setAll(_carry.length, chunk);
      _carry = Uint8List(0);
    }
    if (_isTs == null) {
      if (_syncAt(buf) case final at?) {
        _isTs = true;
        if (at > 0) buf = Uint8List.sublistView(buf, at);
      } else if (buf.length >= 8 * _ts) {
        _isTs = false;
        return buf;
      } else {
        _carry = Uint8List.fromList(buf);
        return Uint8List(0);
      }
    }
    if (_gates.isNotEmpty && _elapsed() - _heldFrom > maxHold) {
      if (_gates.containsKey(_lead) && _leadMarksKeys) _waitKey = true;
      _gates.clear();
    }
    final out = BytesBuilder(copy: false);
    var i = 0;
    while (i + _ts <= buf.length) {
      if (buf[i] != 0x47) {
        // Lost sync: on to the next packet start.
        i++;
        while (i < buf.length &&
            !(buf[i] == 0x47 &&
                (i + _ts >= buf.length || buf[i + _ts] == 0x47))) {
          i++;
        }
        continue;
      }
      _packet(Uint8List.sublistView(buf, i, i + _ts), out);
      i += _ts;
    }
    if (i < buf.length) {
      _carry = Uint8List.fromList(Uint8List.sublistView(buf, i));
    }
    // Before the PMT named the picture nothing is held back.
    if (_lead == null) _flush(out);
    return out.takeBytes();
  }

  /// What is still held back, when no connection follows.
  Uint8List finish() {
    final out = BytesBuilder(copy: false);
    _flush(out);
    if (_isTs != true && _carry.isNotEmpty) out.add(_carry);
    _carry = Uint8List(0);
    return out.takeBytes();
  }

  /// The provider closed the connection and the next one is about to come.
  void reopened() {
    _carry = Uint8List(0);
    // The unfinished frame: the new connection brings it whole.
    _pending.clear();
    _pendingTimes.clear();
    _gates
      ..clear()
      ..addAll({
        for (final e in _lastPcr.entries) e.key: (last: e.value, pes: false),
        for (final e in _lastPes.entries) e.key: (last: e.value, pes: true),
      });
    _waitKey = false;
    _keyWaited = 0;
    _sinceGated = 0;
    _heldFrom = _elapsed();
    droppedBytes = 0;
    resent90k = 0;
    _ccAdd.clear();
    // The counters of what really went out, not of the dropped frame.
    _lastCc
      ..clear()
      ..addAll(_sentCc);
    _ccFresh
      ..clear()
      ..addAll(_lastCc.keys);
  }

  void _packet(Uint8List p, BytesBuilder out) {
    final pid = ((p[1] & 0x1F) << 8) | p[2];
    final start = p[1] & 0x40 != 0;
    if (pid == 0 && start) {
      _readPat(p);
    } else if (_pmtPids.contains(pid) && start) {
      _readPmt(p);
      if (relabel(p) case final fixed?) {
        relabelled = true;
        p = fixed;
      }
    }
    final times = _times(p);
    if (_gates.isNotEmpty && !_passes(pid, times)) return;
    if (_waitKey && pid == _lead) {
      _keyWaited += _ts;
      if (!_isKey(p) && _keyWaited < _maxKeyWait) return;
      _waitKey = false;
    }
    if (pid == _lead) {
      if (_isKey(p)) _leadMarksKeys = true;
      if (times.pes >= 0) _flush(out);
    }
    _pending.add(_counted(p, pid));
    if (times.pes >= 0 || times.pcr >= 0) {
      _pendingTimes.add((pid: pid, pes: times.pes, pcr: times.pcr));
    }
    if (_pending.length > _maxPending) _flush(out);
  }

  void _flush(BytesBuilder out) {
    if (_pending.isEmpty) return;
    out.add(_pending.takeBytes());
    _sentCc.addAll(_lastCc);
    for (final t in _pendingTimes) {
      if (t.pes >= 0) _lastPes[t.pid] = t.pes;
      if (t.pcr >= 0) _lastPcr[t.pid] = t.pcr;
    }
    _pendingTimes.clear();
  }

  /// After a reopen: whether this packet is new.
  bool _passes(int pid, ({int pes, int pcr}) times) {
    final gate = _gates[pid];
    if (gate == null) {
      // A stream the old connection didn't have. The waiting ones may be
      // gone with an old programme.
      if ((_sinceGated += _ts) > _goneBytes) _gates.clear();
      return true;
    }
    _sinceGated = 0;
    final t = gate.pes ? times.pes : times.pcr;
    if (t >= 0) {
      final d = diff(t, gate.last);
      if (d > 0 || d < -maxBack) {
        _gates.remove(pid);
        if (pid == _lead && _leadMarksKeys && (d > _gap || d < 0)) {
          _waitKey = true;
        }
        return true;
      }
      if (-d > resent90k) resent90k = -d;
    }
    droppedBytes += _ts;
    if (droppedBytes > _maxDrop) _gates.clear();
    return false;
  }

  /// [p] with its continuity counter carried on across a reopen.
  Uint8List _counted(Uint8List p, int pid) {
    final payload = p[3] & 0x10 != 0;
    if (_ccFresh.remove(pid) && payload) {
      _ccAdd[pid] = ((_lastCc[pid]! + 1) - (p[3] & 0x0F)) & 0x0F;
    }
    final add = _ccAdd[pid] ?? 0;
    final cc = (p[3] + add) & 0x0F;
    if (payload) _lastCc[pid] = cc;
    if (add == 0) return p;
    return Uint8List.fromList(p)..[3] = (p[3] & 0xF0) | cc;
  }

  void _readPat(Uint8List p) {
    final s = _section(p);
    if (s == null || p[s.at] != 0x00) return;
    _pmtPids.clear();
    for (var i = s.at + 8; i + 4 <= s.end; i += 4) {
      final program = (p[i] << 8) | p[i + 1];
      if (program != 0) _pmtPids.add(((p[i + 2] & 0x1F) << 8) | p[i + 3]);
    }
  }

  static const _pictureTypes = {
    0x01, 0x02, 0x10, 0x1B, 0x20, 0x21, 0x24, 0x25, 0x33, 0x42, 0xD1, //
  };
  static const _soundTypes = {0x03, 0x04, 0x0F, 0x11, 0x81, 0x87};

  void _readPmt(Uint8List p) {
    final s = _section(p);
    if (s == null || p[s.at] != 0x02) return;
    pmtSeen = true;
    int? picture, sound;
    for (final e in _entries(p, s)) {
      if (_pictureTypes.contains(e.type)) picture ??= e.pid;
      if (_soundTypes.contains(e.type)) sound ??= e.pid;
    }
    final lead = picture ?? sound;
    if (lead != _lead) _leadMarksKeys = false;
    _lead = lead;
  }

  /// A PMT packet ([p], the section's start) whose E-AC-3 entries (0x87)
  /// without the 'EAC3' registration got it; null = nothing to change (or a
  /// table that runs over several packets).
  static Uint8List? relabel(Uint8List p) {
    final s = _section(p);
    if (s == null || p[s.at] != 0x02) return null;
    final es = BytesBuilder();
    var changed = false;
    final entries = _entries(p, s).toList();
    var room = p.length - (s.end + 4);
    for (final e in entries) {
      final info = Uint8List.sublistView(p, e.at + 5, e.at + 5 + e.info);
      if (e.type != 0x87 || _registered(info)) {
        es.add(Uint8List.sublistView(p, e.at, e.at + 5 + e.info));
        continue;
      }
      List<int> kept = info;
      if (room < _eac3.length) {
        // No room beside the others: the language is the one worth keeping.
        kept = _descriptor(info, 0x0A);
        if (room + info.length - kept.length < _eac3.length) kept = const [];
        if (room + info.length - kept.length < _eac3.length) return null;
      }
      final length = _eac3.length + kept.length;
      room -= length - info.length;
      es
        ..add([p[e.at], p[e.at + 1], p[e.at + 2]])
        ..add([(p[e.at + 3] & 0xF0) | (length >> 8), length & 0xFF])
        ..add(_eac3)
        ..add(kept);
      changed = true;
    }
    if (!changed) return null;
    final body = es.takeBytes();
    final first = s.at + 12 + (((p[s.at + 10] & 0x0F) << 8) | p[s.at + 11]);
    final section = Uint8List(first - s.at + body.length + 4)
      ..setRange(0, first - s.at, p, s.at)
      ..setAll(first - s.at, body);
    final length = section.length - 3;
    section[1] = (section[1] & 0xF0) | (length >> 8);
    section[2] = length & 0xFF;
    final sum = crc32(section, section.length - 4);
    ByteData.sublistView(section).setUint32(section.length - 4, sum);
    return Uint8List(p.length)
      ..fillRange(0, p.length, 0xFF)
      ..setRange(0, s.at, p)
      ..setAll(s.at, section);
  }

  /// registration_descriptor 'EAC3'.
  static const _eac3 = [0x05, 0x04, 0x45, 0x41, 0x43, 0x33];

  static bool _registered(Uint8List info) {
    final d = _descriptor(info, 0x05);
    if (d.length < 6) return false;
    for (var i = 2; i < 6; i++) {
      if (d[i] != _eac3[i]) return false;
    }
    return true;
  }

  static List<int> _descriptor(Uint8List info, int tag) {
    for (var i = 0; i + 2 <= info.length; i += 2 + info[i + 1]) {
      final end = i + 2 + info[i + 1];
      if (end > info.length) break;
      if (info[i] == tag) return info.sublist(i, end);
    }
    return const [];
  }

  /// Where the section in [p] starts and where its checksum does; null = it
  /// isn't whole in this packet.
  static ({int at, int end})? _section(Uint8List p) {
    if (p[3] & 0x10 == 0) return null;
    var at = 4;
    if (p[3] & 0x20 != 0) at += 1 + p[4];
    if (at >= p.length) return null;
    at += 1 + p[at];
    if (at + 12 > p.length) return null;
    final length = ((p[at + 1] & 0x0F) << 8) | p[at + 2];
    final end = at + 3 + length - 4;
    if (length < 9 || end + 4 > p.length) return null;
    return (at: at, end: end);
  }

  static Iterable<({int type, int pid, int at, int info})> _entries(
      Uint8List p, ({int at, int end}) s) sync* {
    var i = s.at + 12 + (((p[s.at + 10] & 0x0F) << 8) | p[s.at + 11]);
    while (i + 5 <= s.end) {
      final info = ((p[i + 3] & 0x0F) << 8) | p[i + 4];
      if (i + 5 + info > s.end) return;
      yield (
        type: p[i],
        pid: ((p[i + 1] & 0x1F) << 8) | p[i + 2],
        at: i,
        info: info
      );
      i += 5 + info;
    }
  }

  static bool _isKey(Uint8List p) =>
      p[3] & 0x20 != 0 && p[4] > 0 && p[5] & 0x40 != 0;

  /// The decode time of a PES starting in [p] and its PCR (90 kHz), -1 =
  /// none.
  static ({int pes, int pcr}) _times(Uint8List p) {
    var pcr = -1;
    var at = 4;
    if (p[3] & 0x20 != 0) {
      final n = p[4];
      if (n >= 7 && n <= 183 && p[5] & 0x10 != 0) {
        pcr = (p[6] << 25) |
            (p[7] << 17) |
            (p[8] << 9) |
            (p[9] << 1) |
            (p[10] >> 7);
      }
      at += 1 + n;
    }
    if (p[1] & 0x40 == 0 || p[3] & 0x10 == 0 || at + 14 > p.length) {
      return (pes: -1, pcr: pcr);
    }
    if (p[at] != 0 || p[at + 1] != 0 || p[at + 2] != 1) {
      return (pes: -1, pcr: pcr);
    }
    const noHeader = {0xBC, 0xBE, 0xBF, 0xF0, 0xF1, 0xF2, 0xF8, 0xFF};
    if (noHeader.contains(p[at + 3]) || p[at + 6] & 0xC0 != 0x80) {
      return (pes: -1, pcr: pcr);
    }
    final flags = p[at + 7] >> 6;
    if (flags == 2) return (pes: _stamp(p, at + 9), pcr: pcr);
    if (flags == 3 && at + 19 <= p.length) {
      return (pes: _stamp(p, at + 14), pcr: pcr);
    }
    return (pes: -1, pcr: pcr);
  }

  static int _stamp(Uint8List p, int i) =>
      (((p[i] >> 1) & 7) << 30) |
      (p[i + 1] << 22) |
      ((p[i + 2] >> 1) << 15) |
      (p[i + 3] << 7) |
      (p[i + 4] >> 1);

  /// a - b on the 33-bit clock.
  static int diff(int a, int b) {
    final d = (a - b) & (_wrap - 1);
    return d >= _wrap ~/ 2 ? d - _wrap : d;
  }

  static int crc32(List<int> bytes, int length) {
    var c = 0xFFFFFFFF;
    for (var i = 0; i < length; i++) {
      c ^= bytes[i] << 24;
      for (var k = 0; k < 8; k++) {
        c = c & 0x80000000 != 0
            ? ((c << 1) ^ 0x04C11DB7) & 0xFFFFFFFF
            : (c << 1) & 0xFFFFFFFF;
      }
    }
    return c;
  }

  /// Where packets start in [buf] (three sync bytes in a row).
  static int? _syncAt(Uint8List buf) {
    for (var i = 0; i < _ts && i + 2 * _ts < buf.length; i++) {
      if (buf[i] == 0x47 && buf[i + _ts] == 0x47 && buf[i + 2 * _ts] == 0x47) {
        return i;
      }
    }
    return null;
  }

  static Uint8List _bytes(List<int> b) =>
      b is Uint8List ? b : Uint8List.fromList(b);
}
