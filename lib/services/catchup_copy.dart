// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Saving a past programme from a channel's catch-up into one file, without
/// any player: the computer's side (`DesktopRecorder`). Android does the
/// same in Kotlin (`CatchupCopy.kt`, `HlsList.kt`, `TsReel.kt`): a rule
/// changed here is changed there, and both have the same tests.
///
/// The link is the replay's own (`CatchupSavePlan`). Two shapes of answer:
///
/// - a `.ts`: copied byte for byte. A cut is picked up where it was
///   (`Range`), or, from a server without `Range`, by asking for a later
///   minute and leaving out what the file already has ([TsReel]'s clock);
/// - an HLS list (also behind a `.ts` link): every segment from the first,
///   in order. A cut asks for the list again and carries on at the segment
///   it was in.
///
/// It ends by itself: the answer is complete, the list has ended, or the
/// length asked for is there. One request at a time, always.
class CatchupCopy {
  CatchupCopy({
    required this.links,
    this.later = const [],
    required this.spanSec,
    required this.state,
    required this.get,
    required this.tick,
    required this.nap,
    this.room,
    this.log,
  });

  /// The replay's link, then the one to ask when it is refused (Xtream:
  /// `.m3u8`, then `.ts`).
  final List<String> links;

  /// (seconds after the start, the link from there), in order.
  final List<(int, String)> later;

  /// The length asked for.
  final int spanSec;
  final CatchupCopyState state;

  /// One request, redirects followed; [from] / [to] = a `Range`.
  final Future<CopyAnswer> Function(Uri url, {int from, int? to}) get;

  /// After every piece received ([n] bytes): speed limit, status, room. It
  /// throws to stop.
  final Future<void> Function(int n) tick;
  final Future<void> Function(Duration) nap;

  /// The file's size, as soon as the server says it.
  final void Function(int total)? room;

  /// It went another way ([state] says which already): never a link in it.
  final void Function(String line)? log;

  /// The file's length.
  int bytes = 0;

  late final TsReel _reel = TsReel(lastPcr: state.pcr, seconds: state.sec);
  final Map<int, int> _misses = {};
  int _tries = 0;

  /// Past the length asked for by this much, it stops (a server that ignores
  /// the length, a list that goes on like the channel).
  static const over = 30;

  /// Shorter than asked by more than this, something is missing.
  static const shortBy = 60;

  /// The file's size at the end: the server's, else worked out from what
  /// came; 0 = not known yet.
  int get total {
    if (state.mode == 'ts' && state.len > 0 && state.later < 0) {
      return state.len;
    }
    if (state.sec < 20 || spanSec <= 0) return 0;
    if (state.sec >= spanSec) return bytes;
    return (bytes * (spanSec / state.sec)).round();
  }

  /// Seconds of what was asked for that aren't in the file (0 = it's all
  /// there, or nobody can tell).
  int get missingSec {
    if (state.sec <= 0) return 0;
    final missing = spanSec - state.sec;
    return missing > shortBy ? missing.round() : 0;
  }

  /// Saves what's left after the [length] bytes the file has. Returns when
  /// there is nothing more to get; throws [CopyRefused] when the provider
  /// has none of it, anything else = ask again later.
  Future<void> go(
      int length, Future<void> Function(List<int> data) write) async {
    bytes = length;
    while (true) {
      try {
        if (await _ask(write)) return;
      } on CopyRefused {
        // What came stays: the archive has moved past the rest.
        if (bytes > 0) return;
        if (!_nextLink('refused')) rethrow;
      } on IOException {
        _noteFailure();
        rethrow;
      } on TimeoutException {
        _noteFailure();
        rethrow;
      }
    }
  }

  /// Three failures in a row before the first byte: the other link.
  void _noteFailure() {
    if (bytes > 0) {
      _tries = 0;
    } else if (++_tries >= 3 && _nextLink('no answer')) {
      _tries = 0;
    }
  }

  bool _nextLink(String why) {
    if (state.link + 1 >= links.length) return false;
    state.restart(link: state.link + 1);
    log?.call('link ${state.link} $why, asking the other one');
    return true;
  }

  /// One request; true = finished.
  Future<bool> _ask(Future<void> Function(List<int>) write) async {
    final ts = state.mode == 'ts';
    final onLater = state.later >= 0 && state.later < later.length;
    final url = onLater ? later[state.later].$2 : links[state.link];
    // Nothing of this answer in the file yet: from its first byte.
    if (ts && bytes == state.base) {
      state
        ..cut = 0
        ..len = -1;
    }
    final offset = ts ? bytes - state.base + state.cut : 0;
    if (ts && state.len > 0 && offset >= state.len) return _more();
    if (offset > 0 && state.noRange) return !_jump();
    final a = await get(Uri.parse(url), from: offset);
    try {
      final code = a.code;
      if (code == 416 && offset > 0) {
        state.len = offset;
        return await _more();
      }
      _check(code);
      if (offset > 0 && code == 200) {
        // The server sends the whole thing again.
        state.noRange = true;
        return !_jump();
      }
      if (offset == 0) {
        final head = await a.peek(376);
        if (_isList(head)) {
          state.mode = 'hls';
          return await _hls(a.url, await a.text(), write);
        }
        if (state.mode == 'hls') {
          throw const HttpException('no playlist in the answer');
        }
        if (_isPage(head, a.type)) throw CopyRefused();
        state.mode = 'ts';
      }
      if (state.len <= 0) {
        final range = a.header('content-range') ?? '';
        final length = int.tryParse(a.header('content-length') ?? '') ?? -1;
        state.len = int.tryParse(
                RegExp(r'/(\d+)$').firstMatch(range)?.group(1) ?? '') ??
            (length > 0 ? offset + length : -1);
        if (bytes == 0 && state.len > 0) room?.call(state.len);
      }
      if (onLater && bytes == state.base) _reel.join(later[state.later].$1);
      while (true) {
        final data = await a.read();
        final keep = data == null ? _reel.rest() : _reel.keep(data);
        state.cut += _reel.takeDropped();
        if (keep.isNotEmpty) {
          await write(keep);
          bytes += keep.length;
        }
        state
          ..sec = _reel.seconds
          ..pcr = _reel.lastPcr;
        if (data == null) break;
        await tick(data.length);
        if (state.sec >= spanSec + over) return true;
      }
      if (state.len > 0 && bytes - state.base + state.cut < state.len) {
        throw const HttpException('connection closed early');
      }
      return await _more();
    } finally {
      await a.close();
    }
  }

  static void _check(int code) {
    if (code == 200 || code == 206) return;
    if (const {400, 404, 410, 416}.contains(code)) throw CopyRefused();
    if (const {401, 403, 458, 509}.contains(code)) {
      // Often "too many connections": asked again, like a download.
      throw HttpException('The provider refused the download (HTTP $code)');
    }
    throw HttpException('HTTP $code');
  }

  /// The answer ended. Shorter than asked: the rest from where it stopped,
  /// until three requests in a row bring nothing new.
  Future<bool> _more() async {
    if (state.sec <= 0 || state.sec >= spanSec - shortBy) return true;
    if (state.later >= 0 && state.sec - state.jumpSec < 10) {
      if (++state.empty >= 3) return true;
      await nap(const Duration(seconds: 5));
    } else {
      state.empty = 0;
    }
    return !_jump();
  }

  /// The next request starts at a later minute; false = there is none (or
  /// nobody knows how far the file got).
  bool _jump() {
    var i = -1;
    for (var k = 0; k < later.length; k++) {
      if (later[k].$1 > 0 && later[k].$1 <= state.sec) i = k;
    }
    if (i < 0) return false;
    state
      ..later = i
      ..base = bytes
      ..cut = 0
      ..len = -1
      ..noRange = false
      ..jumpSec = state.sec;
    log?.call('carrying on from +${later[i].$1} s '
        '(${state.sec.round()} s saved)');
    return true;
  }

  static bool _isTs(List<int> head) =>
      head.isNotEmpty &&
      head[0] == 0x47 &&
      (head.length <= 188 || head[188] == 0x47);

  static bool _isList(List<int> head) =>
      utf8.decode(head, allowMalformed: true).trimLeft().startsWith('#EXTM3U');

  /// An error page or message where the video should be (or nothing at all).
  static bool _isPage(List<int> head, String type) {
    if (_isTs(head)) return false;
    if (head.isEmpty || type.startsWith('text/') || type.contains('json')) {
      return true;
    }
    final text = utf8.decode(head, allowMalformed: true).trimLeft();
    return text.startsWith('<') || text.startsWith('{');
  }

  Future<(Uri, String)> _text(Uri url) async {
    final a = await get(url, from: 0);
    try {
      _check(a.code);
      return (a.url, await a.text());
    } finally {
      await a.close();
    }
  }

  Future<bool> _hls(
      Uri at, String text, Future<void> Function(List<int>) write) async {
    var list = HlsList.parse(text);
    var link = at;
    if (list.variants.isNotEmpty) {
      final best = list.best;
      if (best == null) throw CopyRefused(CopyRefused.cantSave);
      link = at.resolve(best);
      (at, text) = await _text(link);
      list = HlsList.parse(text);
    }
    var waited = Duration.zero;
    while (true) {
      if (list.locked) throw CopyRefused(CopyRefused.cantSave);
      var fresh = false;
      for (final s in list.segments) {
        if (s.seq <= state.seq) continue;
        if (state.sec >= spanSec + over) return true;
        await _segment(at, s, write);
        fresh = true;
      }
      if (list.ended || state.sec >= spanSec) return true;
      // A list that grows as it goes.
      waited = fresh ? Duration.zero : waited;
      final patience = list.target * 4 > 60 ? list.target * 4 : 60;
      if (waited.inSeconds >= patience) return true;
      final wait = Duration(milliseconds: list.target * 500);
      await nap(wait);
      waited += wait;
      (at, text) = await _text(link);
      list = HlsList.parse(text);
    }
  }

  Future<void> _segment(
      Uri list, HlsPart s, Future<void> Function(List<int>) write) async {
    // In the file already, from before a cut in this segment.
    var have = bytes - state.at;
    if (have < 0) have = 0;
    var size = 0;
    final map = s.map;
    for (final p in [
      if (map != null && (state.at == 0 || s.newMap)) map,
      s.file,
    ]) {
      final a = await get(list.resolve(p.uri),
          from: p.from, to: p.length < 0 ? null : p.from + p.length - 1);
      try {
        if (a.code == 404 || a.code == 410) {
          final n = _misses.update(s.seq, (v) => v + 1, ifAbsent: () => 1);
          if (n < 3) throw HttpException('segment HTTP ${a.code}');
          // The first ones aren't there: neither is the programme.
          if (bytes == 0 && _misses.length >= 3) throw CopyRefused();
          state
            ..seq = s.seq
            ..gap += s.seconds
            ..at = bytes;
          log?.call('a segment is missing (${s.seconds.round()} s)');
          return;
        }
        if (a.code != 200 && a.code != 206) {
          throw HttpException(const {401, 403, 458, 509}.contains(a.code)
              ? 'The provider refused the download (HTTP ${a.code})'
              : 'segment HTTP ${a.code}');
        }
        // The whole file where a part of it was asked for.
        var ahead = p.from > 0 && a.code == 200 ? p.from : 0;
        var left = p.length < 0 ? -1 : p.length;
        final length = int.tryParse(a.header('content-length') ?? '') ?? -1;
        var got = 0;
        while (left != 0) {
          var data = await a.read();
          if (data == null) break;
          got += data.length;
          final n = data.length;
          if (ahead > 0) {
            final k = ahead < data.length ? ahead : data.length;
            ahead -= k;
            data = Uint8List.sublistView(data, k);
          }
          if (left >= 0 && data.length > left) {
            data = Uint8List.sublistView(data, 0, left);
          }
          if (left >= 0) left -= data.length;
          size += data.length;
          if (have > 0) {
            final k = have < data.length ? have : data.length;
            have -= k;
            data = Uint8List.sublistView(data, k);
          }
          if (data.isNotEmpty) {
            await write(data);
            bytes += data.length;
          }
          await tick(n);
        }
        if (left > 0 || (left < 0 && length > 0 && got < length)) {
          throw const HttpException('connection closed early');
        }
      } finally {
        await a.close();
      }
    }
    state
      ..seq = s.seq
      ..at += size
      ..sec += s.seconds;
  }
}

/// How far a save got, kept in its `.status` file so a cut, a pause or a
/// restart carries on.
class CatchupCopyState {
  /// Which of the links answers.
  int link = 0;

  /// '' (nothing answered yet), 'ts' or 'hls'.
  String mode = '';

  /// Seconds of the programme in the file.
  double sec = 0;

  /// HLS: the last segment written whole, the file's length after it, and
  /// the seconds of segments the server doesn't have.
  int seq = -1;
  int at = 0;
  double gap = 0;

  /// `.ts`: the later link in use (-1 = the first one), where its answer
  /// starts in the file, how much of the answer was left out, its length,
  /// no `Range` from this server, the seconds saved when it was asked and
  /// how many requests in a row brought nothing.
  int later = -1;
  int base = 0;
  int cut = 0;
  int len = -1;
  bool noRange = false;
  double jumpSec = 0;
  int empty = 0;

  /// `.ts`: the stream's clock at the end of the file.
  int pcr = -1;

  void restart({required int link}) => read({'link': link});

  Map<String, dynamic> toJson() => {
        'link': link,
        'mode': mode,
        'sec': sec,
        'seq': seq,
        'at': at,
        'gap': gap,
        'later': later,
        'base': base,
        'cut': cut,
        'len': len,
        'noRange': noRange,
        'jumpSec': jumpSec,
        'empty': empty,
        'pcr': pcr,
      };

  void read(Map m) {
    int i(String k, int or) => (m[k] as num?)?.toInt() ?? or;
    double d(String k) => (m[k] as num?)?.toDouble() ?? 0;
    link = i('link', 0);
    mode = m['mode'] as String? ?? '';
    sec = d('sec');
    seq = i('seq', -1);
    at = i('at', 0);
    gap = d('gap');
    later = i('later', -1);
    base = i('base', 0);
    cut = i('cut', 0);
    len = i('len', -1);
    noRange = m['noRange'] == true;
    jumpSec = d('jumpSec');
    empty = i('empty', 0);
    pcr = i('pcr', -1);
  }
}

/// The provider has no such replay (asking again won't help).
class CopyRefused implements Exception {
  CopyRefused([this.message = gone]);
  final String message;

  static const gone = 'This programme is not available in catch-up.';

  /// Encrypted, or the sound in a stream of its own.
  static const cantSave = "This channel's catch-up can't be saved.";

  @override
  String toString() => message;
}

/// One answer: its code, headers and body, read piece by piece.
class CopyAnswer {
  CopyAnswer(
      {required this.code,
      required this.url,
      required this.header,
      required Stream<List<int>> body})
      : _body = StreamIterator(body);

  final int code;

  /// Where it came from, after redirects.
  final Uri url;
  final String? Function(String name) header;
  final StreamIterator<List<int>> _body;
  Uint8List _ahead = Uint8List(0);
  bool _ended = false;

  String get type => (header('content-type') ?? '').toLowerCase();

  /// The next piece; null = the end.
  Future<Uint8List?> read() async {
    if (_ahead.isNotEmpty) {
      final data = _ahead;
      _ahead = Uint8List(0);
      return data;
    }
    while (!_ended && await _body.moveNext()) {
      final data = _body.current;
      if (data.isEmpty) continue;
      return data is Uint8List ? data : Uint8List.fromList(data);
    }
    _ended = true;
    return null;
  }

  /// The first [n] bytes (fewer when there aren't), still to be read.
  Future<Uint8List> peek(int n) async {
    final out = BytesBuilder(copy: false);
    while (out.length < n) {
      final data = await read();
      if (data == null) break;
      out.add(data);
    }
    return _ahead = out.takeBytes();
  }

  /// The whole body as text (a playlist: at most 16 MB).
  Future<String> text() async {
    final out = BytesBuilder(copy: false);
    while (true) {
      final data = await read();
      if (data == null) break;
      out.add(data);
      if (out.length > 16 << 20) {
        throw const HttpException('playlist too long');
      }
    }
    return utf8.decode(out.takeBytes(), allowMalformed: true);
  }

  Future<void> close() async {
    if (_ended) return;
    _ended = true;
    try {
      await _body.cancel();
    } catch (_) {}
  }
}

/// A piece of a segment list: a file, or [length] bytes [from] in one.
class HlsFile {
  const HlsFile(this.uri, {this.from = 0, this.length = -1});
  final String uri;
  final int from;
  final int length;

  @override
  bool operator ==(Object other) =>
      other is HlsFile &&
      other.uri == uri &&
      other.from == from &&
      other.length == length;

  @override
  int get hashCode => Object.hash(uri, from, length);
}

class HlsPart {
  const HlsPart(this.seq, this.file, this.seconds, this.map, this.newMap);
  final int seq;
  final HlsFile file;
  final double seconds;

  /// The header the segments need in front of them (fragmented MP4);
  /// [newMap] = not the segment before's.
  final HlsFile? map;
  final bool newMap;
}

/// What a save needs from an HLS playlist: the best variant of a master
/// list, or a media list's segments.
class HlsList {
  HlsList._(this.variants, this.segments, this.ended, this.locked, this.target);

  /// (link, bandwidth, its sound comes in another stream).
  final List<({String uri, int bandwidth, bool soundApart})> variants;
  final List<HlsPart> segments;
  final bool ended;

  /// Encrypted.
  final bool locked;

  /// The longest segment, seconds.
  final int target;

  /// The highest bandwidth with its sound in the same stream.
  String? get best {
    ({String uri, int bandwidth, bool soundApart})? top;
    for (final v in variants) {
      if (v.soundApart) continue;
      if (top == null || v.bandwidth > top.bandwidth) top = v;
    }
    return top?.uri;
  }

  static String? _attr(String line, String name) {
    final m = RegExp('(?:^|[,:])$name=("[^"]*"|[^,]*)').firstMatch(line);
    return m?.group(1)?.replaceAll('"', '');
  }

  static HlsList parse(String text) {
    final apart = <String>{};
    final variants = <({String uri, int bandwidth, bool soundApart})>[];
    final segments = <HlsPart>[];
    var seq = 0;
    var target = 6;
    var ended = false, locked = false;
    double? seconds;
    String? stream;
    HlsFile? map, lastMap;
    int? partLength, partFrom;
    var partEnd = 0;
    final lines = const LineSplitter().convert(text);
    for (final raw in lines) {
      final line = raw.trim();
      if (line.startsWith('#EXT-X-MEDIA:') &&
          _attr(line, 'TYPE') == 'AUDIO' &&
          (_attr(line, 'URI') ?? '').isNotEmpty) {
        apart.add(_attr(line, 'GROUP-ID') ?? '');
      }
    }
    for (final raw in lines) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      if (!line.startsWith('#')) {
        if (stream != null) {
          variants.add((
            uri: line,
            bandwidth: int.tryParse(_attr(stream, 'BANDWIDTH') ?? '') ?? 0,
            soundApart: apart.contains(_attr(stream, 'AUDIO') ?? '\u0000'),
          ));
          stream = null;
          continue;
        }
        final file = partLength == null
            ? HlsFile(line)
            : HlsFile(line, from: partFrom ?? partEnd, length: partLength);
        partEnd = partLength == null ? 0 : file.from + file.length;
        segments.add(HlsPart(
            seq + segments.length, file, seconds ?? 0, map, map != lastMap));
        lastMap = map;
        seconds = null;
        partLength = partFrom = null;
      } else if (line.startsWith('#EXTINF:')) {
        seconds = double.tryParse(line.substring(8).split(',').first.trim());
      } else if (line.startsWith('#EXT-X-STREAM-INF:')) {
        stream = line.substring(18);
      } else if (line.startsWith('#EXT-X-MEDIA-SEQUENCE:')) {
        seq = int.tryParse(line.substring(22).trim()) ?? 0;
      } else if (line.startsWith('#EXT-X-TARGETDURATION:')) {
        final t = double.tryParse(line.substring(22).trim())?.round() ?? 0;
        if (t > 0) target = t;
      } else if (line.startsWith('#EXT-X-ENDLIST')) {
        ended = true;
      } else if (line.startsWith('#EXT-X-KEY:')) {
        if ((_attr(line, 'METHOD') ?? 'NONE') != 'NONE') locked = true;
      } else if (line.startsWith('#EXT-X-BYTERANGE:')) {
        final p = line.substring(17).split('@');
        partLength = int.tryParse(p.first.trim());
        partFrom = p.length > 1 ? int.tryParse(p[1].trim()) : null;
      } else if (line.startsWith('#EXT-X-MAP:')) {
        final uri = _attr(line, 'URI');
        final range = _attr(line, 'BYTERANGE')?.split('@');
        map = uri == null
            ? null
            : HlsFile(uri,
                from: range == null || range.length < 2
                    ? 0
                    : int.tryParse(range[1]) ?? 0,
                length: range == null ? -1 : int.tryParse(range.first) ?? -1);
      }
    }
    return HlsList._(variants, segments, ended, locked, target);
  }
}

/// A TS stream's own clock (PCR): how many seconds went by, and the join
/// between what the file has and a new request from an earlier minute, which
/// starts with seconds the file already holds.
class TsReel {
  TsReel({this.lastPcr = -1, this.seconds = 0});

  static const _packet = 188;
  static const _wrap = (1 << 33) * 300;

  /// 27 MHz; -1 = none yet.
  int lastPcr;
  double seconds;

  int _pid = -1;
  Uint8List _rest = Uint8List(0);
  int _dropped = 0;

  /// 0 = copying, 1 = a new answer, its clock not seen yet, 2 = leaving out
  /// what the file has.
  int _joining = 0;

  /// The new answer starts within this many seconds before the file's end.
  double _back = 0;

  /// How much of a new answer is held at most while its clock is looked for.
  static const _hold = 4 << 20;

  /// The next bytes are a new answer that starts [from] seconds into the
  /// programme.
  void join(int from) {
    _pid = -1;
    _rest = Uint8List(0);
    if (lastPcr < 0) return;
    _joining = 1;
    _back = seconds - from + 120;
  }

  int takeDropped() {
    final n = _dropped;
    _dropped = 0;
    return n;
  }

  /// What's held when the answer ends.
  Uint8List rest() {
    if (_joining == 2) {
      _dropped += _rest.length;
      _rest = Uint8List(0);
    }
    if (_joining != 1) return Uint8List(0);
    _joining = 0;
    final out = _rest;
    _rest = Uint8List(0);
    return out;
  }

  /// The part of [chunk] that belongs in the file.
  Uint8List keep(Uint8List chunk) {
    final Uint8List data;
    if (_rest.isEmpty) {
      data = chunk;
    } else {
      data = Uint8List(_rest.length + chunk.length)
        ..setAll(0, _rest)
        ..setAll(_rest.length, chunk);
    }
    if (_joining == 0) {
      _scan(data, 0);
      return chunk;
    }
    var i = 0;
    while (i + _packet <= data.length) {
      if (data[i] != 0x47) {
        i++;
        continue;
      }
      final pcr = _pcrAt(data, i);
      if (pcr != null) {
        final d = _seconds(lastPcr, pcr);
        // Another clock (or a gap): nothing to compare, all of it stays.
        final same = d > -_back && d < 60;
        if (_joining == 1 && (!same || d > 0)) {
          _joining = 0;
          if (!same) lastPcr = -1;
          _scan(data, 0);
          return data;
        }
        if (d > 0) {
          _joining = 0;
          _dropped += i;
          final out = Uint8List.sublistView(data, i);
          _scan(out, 0);
          return out;
        }
        _joining = 2;
      }
      i += _packet;
    }
    if (_joining == 2) {
      _dropped += i;
      _rest = Uint8List.fromList(Uint8List.sublistView(data, i));
      return Uint8List(0);
    }
    if (data.length > _hold) {
      _joining = 0;
      _scan(data, 0);
      return data;
    }
    _rest = data;
    return Uint8List(0);
  }

  void _scan(Uint8List data, int from) {
    var i = from;
    while (i + _packet <= data.length) {
      if (data[i] != 0x47) {
        i++;
        continue;
      }
      final pcr = _pcrAt(data, i);
      if (pcr != null) {
        if (lastPcr >= 0) {
          final d = _seconds(lastPcr, pcr);
          if (d > 0 && d < 2) seconds += d;
        }
        lastPcr = pcr;
      }
      i += _packet;
    }
    _rest = Uint8List.fromList(Uint8List.sublistView(data, i));
  }

  static double _seconds(int from, int to) {
    var d = (to - from) % _wrap;
    if (d > _wrap ~/ 2) d -= _wrap;
    return d / 27e6;
  }

  int? _pcrAt(Uint8List b, int i) {
    final control = (b[i + 3] >> 4) & 0x3;
    if (control != 2 && control != 3) return null;
    if (b[i + 4] < 7 || b[i + 5] & 0x10 == 0) return null;
    final pid = ((b[i + 1] & 0x1F) << 8) | b[i + 2];
    if (_pid < 0) _pid = pid;
    if (pid != _pid) return null;
    final base = (b[i + 6] << 25) |
        (b[i + 7] << 17) |
        (b[i + 8] << 9) |
        (b[i + 9] << 1) |
        (b[i + 10] >> 7);
    return base * 300 + (((b[i + 10] & 0x1) << 8) | b[i + 11]);
  }
}
