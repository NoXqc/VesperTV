// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../models/channel.dart';
import 'app_log.dart';
import 'playlist_wireguard.dart';

/// Settings > Help > Speed test (owner, 2026-11-30: "a speed test in the app
/// so a user can see how much internet the app is getting"). Two parts, the
/// owner's choice "Internet + your provider":
///
/// 1. **Internet**: Cloudflare's public speed test (speed.cloudflare.com, no
///    account or key): a few pings, then about 8 s of download over 4
///    connections (stops at 300 MB on a fast line: Cloudflare answers 429
///    after a few hundred MB in a row from one address). On Android the bytes
///    are read by native threads (SpeedTestDownload.kt, Android's own TLS):
///    Dart's HttpClient was the limit on a box's small cores. Homatics on the
///    owner's 1 Gbit line, wired (2026-12-10): 4 isolates 188 Mbit/s, the box's
///    curl 795 on ONE connection; the same 4-isolate test on the PC 596. On
///    the main isolate it had been 55 where curl got 112-138 (2026-11-30, Wi-Fi
///    6). Elsewhere (and on Android without the channel) each connection reads
///    on its own isolate. The Send-log line names the path (native / isolates).
/// 2. **Provider**: one live channel over a single connection for 10 s, like
///    the player opens it. The channel's own clock says how much picture came
///    in: MPEG-TS by its PCR ([TsClock]), HLS by its segments' lengths. More
///    seconds of picture than seconds of waiting = it keeps up; fewer = it
///    buffers whatever the internet test said.
///
/// Between them, when the channel's playlist has a WireGuard tunnel
/// (Android): **the tunnel** ([tunnel], owner, 2026-12-22), Cloudflare's
/// download again, through the tunnel's relay port. The internet part never
/// goes through it, and a live channel comes in at its own pace, so neither
/// says how fast the tunnel is.
///
/// Plain `dart:io` [HttpClient] for everything else (the pings, the
/// provider): the same code on Android, Apple TV, iPhone and computers. The
/// screen stops whatever plays first (one-connection accounts).
class SpeedTest {
  SpeedTest({
    this.internetBase = 'https://speed.cloudflare.com',
    this.downloadTime = const Duration(seconds: 8),
    this.providerTime = const Duration(seconds: 10),
    this.connections = 4,
    this.downloadCap = 300 * 1000 * 1000,
    this.tunnelTime = const Duration(seconds: 6),
  });

  final String internetBase;
  final Duration downloadTime;
  final Duration providerTime;

  /// Each of [tunnel]'s two downloads.
  final Duration tunnelTime;
  final int connections;
  final int downloadCap;

  static const _pings = 6;
  static const _warmUp = Duration(milliseconds: 1000);
  static const _chunkBytes = 25 * 1000 * 1000;

  bool _cancelled = false;
  final _clients = <HttpClient>[];
  final _isolates = <Isolate>[];
  _ByteSource? _source;

  bool get cancelled => _cancelled;

  /// Cloudflare said no (429 Too Many Requests after many tests from one
  /// connection, 2026-11-30: Retry-After ~56 min; or 403): its status and
  /// how long it asks to wait. The screen says so instead of "couldn't reach".
  ({int status, int? retryAfterSec})? get refused => _refused;
  ({int status, int? retryAfterSec})? _refused;

  void _noteRefused(int status, String? retryAfter) {
    _refused = (status: status, retryAfterSec: int.tryParse(retryAfter ?? ''));
  }

  /// Ends everything at once (Stop, the page closing).
  void cancel() {
    _cancelled = true;
    for (final c in [..._clients]) {
      c.close(force: true);
    }
    _clients.clear();
    for (final i in [..._isolates]) {
      i.kill(priority: Isolate.immediate);
    }
    _isolates.clear();
    _source?.stop();
  }

  HttpClient _client() {
    final c = HttpClient()
      ..autoUncompress = false
      ..connectionTimeout = const Duration(seconds: 10)
      ..idleTimeout = const Duration(seconds: 5);
    _clients.add(c);
    return c;
  }

  void _close(HttpClient c) {
    _clients.remove(c);
    c.close(force: true);
  }

  // ---------------------------------------------------------------- internet

  /// Null when Cloudflare couldn't be reached at all.
  Future<InternetResult?> internet(
      {void Function(SpeedProgress)? onProgress}) async {
    final ping = await _ping(onProgress);
    if (_cancelled) return null;
    // Refused already: the download would only ask again.
    final download =
        _refused?.status == 429 ? null : await _download(onProgress);
    if (_cancelled) return null;
    if (download == null) {
      final no = _refused;
      AppLog.add(no != null
          ? 'SpeedTest: Cloudflare refused the test (HTTP ${no.status}'
              '${no.retryAfterSec == null ? '' : ', retry after ${no.retryAfterSec} s'})'
          : 'SpeedTest: internet test failed '
              '(ping ${ping == null ? 'none' : '$ping ms'})');
      return null;
    }
    final result = InternetResult(
        mbps: download.mbps, pingMs: ping, bytes: download.bytes);
    AppLog.add('SpeedTest: internet ${result.mbps.toStringAsFixed(1)} Mbit/s '
        '(${(download.bytes / 1e6).toStringAsFixed(0)} MB in '
        '${download.seconds.toStringAsFixed(1)} s, $connections connections, '
        '$_path), '
        'ping ${ping == null ? '-' : '$ping ms'}');
    return result;
  }

  /// How fast [t] carries a download: Cloudflare's over one connection (as a
  /// movie comes in), then over [connections] (all it can do). Plain HTTP,
  /// as most providers' streams are, so the TLS isn't what is measured. The
  /// server refuses the tunnel's address on its own (a VPN server's is
  /// shared): never the internet part's [refused].
  Future<TunnelResult> tunnel(WireGuardTunnel t,
      {void Function(SpeedProgress)? onProgress}) async {
    final wg = PlaylistWireGuard.instance;
    onProgress?.call(const SpeedProgress(SpeedStage.tunnel));
    final health = await wg.health(t);
    if (!health.up) {
      AppLog.add('SpeedTest: tunnel down');
      return TunnelResult.failed(health.reason ?? '');
    }
    if (_cancelled) return const TunnelResult.failed('');
    final target = Uri.parse(internetBase);
    int? refusedWith;
    Future<double?> run(int flows, double from) async {
      final port = await wg.relayPort(
          t, target.host, target.isScheme('https') ? 80 : target.port);
      final got = await _download(
        (p) => onProgress?.call(SpeedProgress(SpeedStage.tunnel,
            mbps: p.mbps, fraction: from + p.fraction / 2)),
        base: 'http://127.0.0.1:$port',
        host: target.host,
        flows: flows,
        time: tunnelTime,
        onRefused: (status, _) => refusedWith = status,
      );
      return got?.mbps;
    }

    double? one, all;
    try {
      one = await run(1, 0);
      if (!_cancelled && refusedWith == null) all = await run(connections, 0.5);
    } catch (e) {
      AppLog.add('SpeedTest: tunnel failed (${e.runtimeType})');
    }
    final best = math.max(one ?? 0.0, all ?? 0.0);
    AppLog.add('SpeedTest: tunnel ${best.toStringAsFixed(1)} Mbit/s '
        '(1 connection ${one?.toStringAsFixed(1) ?? '-'}, '
        '$connections connections ${all?.toStringAsFixed(1) ?? '-'}, $_path'
        '${refusedWith == null ? '' : ', HTTP $refusedWith'})');
    if (best <= 0) {
      return TunnelResult.failed(refusedWith != null
          ? TunnelResult.refusedReason
          : TunnelResult.unreachedReason);
    }
    return TunnelResult(mbps: best, oneMbps: one);
  }

  Future<int?> _ping(void Function(SpeedProgress)? onProgress) async {
    final client = _client();
    final times = <double>[];
    double? measured;
    try {
      for (var k = 0; k < _pings && !_cancelled; k++) {
        onProgress?.call(SpeedProgress(SpeedStage.ping, fraction: k / _pings));
        final sw = Stopwatch()..start();
        final req = await client
            .getUrl(Uri.parse('$internetBase/__down?bytes=0'))
            .timeout(const Duration(seconds: 10));
        final res = await req.close().timeout(const Duration(seconds: 10));
        final ms = sw.elapsedMicroseconds / 1000;
        await res.drain<void>();
        if (res.statusCode == 429 || res.statusCode == 403) {
          _noteRefused(
              res.statusCode, res.headers[HttpHeaders.retryAfterHeader]?.first);
          break;
        }
        // Cloudflare sends Server-Timing twice (its timings + `cfL4` with the
        // connection's round trip): `headers.value` throws on two, which
        // left the ping out on the Homatics (owner's screenshot, 1104).
        final timing = res.headers['server-timing'] ?? const <String>[];
        measured = minRttMs(timing) ?? measured;
        // The first one also opened the connection (TCP + TLS).
        if (k == 0) continue;
        times.add(math.max(0, ms - serverMs(timing)));
      }
    } catch (_) {
      // No ping: the download still says something.
    } finally {
      _close(client);
    }
    if (measured != null) return math.max(1, measured.round());
    if (times.isEmpty) return null;
    times.sort();
    return times[times.length ~/ 2].round();
  }

  /// Milliseconds the server says it spent: the longest `dur=` of its
  /// Server-Timing entries (`cfSpeedEdge;dur=4, cfSpeedWorker;dur=41`).
  static double serverMs(Iterable<String> headers) {
    var most = 0.0;
    for (final h in headers) {
      for (final m in RegExp(r'dur=([0-9.]+)').allMatches(h)) {
        most = math.max(most, double.tryParse(m.group(1)!) ?? 0);
      }
    }
    return most;
  }

  /// The connection's shortest round trip as Cloudflare's own TCP measured it
  /// (`cfL4;desc="?proto=TCP&rtt=14875&min_rtt=14634..."`, microseconds).
  static double? minRttMs(Iterable<String> headers) {
    for (final h in headers) {
      final m = RegExp(r'min_rtt=(\d+)').firstMatch(h);
      final us = int.tryParse(m?.group(1) ?? '');
      if (us != null && us > 0) return us / 1000;
    }
    return null;
  }

  /// The Android channel to [SpeedTestDownload.kt]; tests set a mock handler.
  static const nativeChannel = MethodChannel('vespertv/speedtest');

  /// Tests: pretend to be (or not be) Android. Null = the real platform.
  @visibleForTesting
  static bool? debugAndroid;

  static bool get _android => debugAndroid ?? Platform.isAndroid;

  /// Which path read the last download: `native` or `isolates`.
  String? get downloadPath => _path;
  String? _path;

  Future<({double mbps, int bytes, double seconds})?> _download(
      void Function(SpeedProgress)? onProgress,
      {String? base,
      String? host,
      int? flows,
      Duration? time,
      void Function(int status, String? retryAfter)? onRefused}) async {
    final downloadTime = time ?? this.downloadTime;
    final connections = flows ?? this.connections;
    final noteRefused = onRefused ?? _noteRefused;
    final url = '${base ?? internetBase}/__down?bytes=$_chunkBytes';
    final sw = Stopwatch()..start();
    _ByteSource? source;
    if (_android) source = await _NativeBytes.start(url, connections, host);
    source ??= await _IsolateBytes.start(url, connections, this, host);
    if (source == null) return null;
    _source = source;
    _path = source.name;
    source.clock = sw;
    if (_cancelled) source.stop();

    final allDone = Completer<void>();
    source.onFinished = () {
      if (!allDone.isCompleted) allDone.complete();
    };
    final meter = RateMeter();
    var warmBytes = -1;
    var warmMs = 0;

    final ticker = Timer.periodic(const Duration(milliseconds: 250), (_) {
      source!.tick(noteRefused);
      final ms = sw.elapsedMilliseconds;
      final total = source.total;
      // When that count was read (the native one comes a poll late).
      final at = source.countedAt ?? ms;
      meter.add(at, total);
      if (warmBytes < 0 && at >= _warmUp.inMilliseconds) {
        warmBytes = total;
        warmMs = at;
      }
      onProgress?.call(SpeedProgress(SpeedStage.download,
          mbps: meter.mbps,
          fraction: math.min(1, ms / downloadTime.inMilliseconds)));
      if (_cancelled ||
          ms >= downloadTime.inMilliseconds ||
          total >= downloadCap) {
        source.stop();
        if (!allDone.isCompleted) allDone.complete();
      }
    });
    await allDone.future;
    ticker.cancel();
    var ms = sw.elapsedMilliseconds;
    final got = await source.finish(noteRefused);
    ms = source.countedAt ?? ms;
    _source = null;
    if (got <= 0 || _cancelled) return null;
    // After the first second (connections opening, TCP speeding up); a fast
    // line that hit the cap early counts it all.
    final window = ms - warmMs;
    final mbps = warmBytes >= 0 && window >= 500
        ? (got - warmBytes) * 8 / (window / 1000) / 1e6
        : got * 8 / (math.max(ms, 1) / 1000) / 1e6;
    return (mbps: mbps, bytes: got, seconds: ms / 1000);
  }

  /// One download connection on its own isolate: sends the bytes it read
  /// every 100 ms, -1 when it ends; any message on its port stops it.
  static Future<void> _downloadWorker(
      ({String url, SendPort port, String? host}) job) async {
    final control = ReceivePort();
    job.port.send(control.sendPort);
    final client = HttpClient()
      ..autoUncompress = false
      ..connectionTimeout = const Duration(seconds: 10);
    var stop = false;
    control.listen((_) {
      stop = true;
      client.close(force: true);
    });
    var pending = 0;
    final ticker = Timer.periodic(const Duration(milliseconds: 100), (_) {
      if (pending > 0) {
        job.port.send(pending);
        pending = 0;
      }
    });
    final uri = Uri.parse(job.url);
    var failures = 0;
    while (!stop) {
      try {
        final req = await client.getUrl(uri);
        if (job.host case final host?) {
          req.headers.set(HttpHeaders.hostHeader, host);
        }
        final res = await req.close();
        if (res.statusCode != 200) {
          await res.drain<void>();
          if (res.statusCode == 429 || res.statusCode == 403) {
            job.port.send([
              res.statusCode,
              res.headers[HttpHeaders.retryAfterHeader]?.first,
            ]);
            break;
          }
          throw HttpException('HTTP ${res.statusCode}');
        }
        await for (final chunk in res) {
          pending += chunk.length;
          if (stop) break;
        }
      } catch (_) {
        if (stop || ++failures > 2) break;
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
    }
    ticker.cancel();
    if (pending > 0) job.port.send(pending);
    job.port.send(-1);
    control.close();
    client.close(force: true);
  }

  // ---------------------------------------------------------------- provider

  /// [headers]: the player's User-Agent + the channel's own headers.
  Future<ProviderResult> provider(Channel channel,
      {required Map<String, String> headers,
      void Function(SpeedProgress)? onProgress}) async {
    final result = await _provider(channel.url, headers, onProgress);
    AppLog.add('SpeedTest: provider "${channel.name}" ${result.describe()}');
    return result;
  }

  Future<ProviderResult> _provider(String url, Map<String, String> headers,
      void Function(SpeedProgress)? onProgress) async {
    final Uri uri;
    try {
      uri = Uri.parse(url);
    } catch (_) {
      return const ProviderResult.failed(ProviderFailure.noAnswer);
    }
    final client = _client();
    try {
      final sw = Stopwatch()..start();
      onProgress?.call(const SpeedProgress(SpeedStage.provider));
      final HttpClientResponse res;
      try {
        res = await _get(client, uri, headers);
      } on TimeoutException {
        return const ProviderResult.failed(ProviderFailure.noAnswer);
      }
      if (res.statusCode >= 400) {
        unawaited(res.drain<void>().catchError((_) {}));
        return ProviderResult.failed(ProviderFailure.refused,
            status: res.statusCode);
      }
      final finalUri = _finalUri(uri, res);
      final it = StreamIterator<List<int>>(res);
      if (!await _next(it, const Duration(seconds: 10))) {
        return const ProviderResult.failed(ProviderFailure.noData);
      }
      final firstByteMs = sw.elapsedMilliseconds;
      final first = it.current;
      final mime = res.headers.contentType?.mimeType.toLowerCase() ?? '';
      if (mime.contains('mpegurl') || _startsWithM3u(first)) {
        final text = await _readText(it, first);
        await it.cancel();
        return await _hls(
            client, finalUri, text, headers, firstByteMs, onProgress);
      }
      return await _stream(it, first, firstByteMs, onProgress);
    } catch (_) {
      return ProviderResult.failed(
          _cancelled ? ProviderFailure.stopped : ProviderFailure.noAnswer);
    } finally {
      _close(client);
    }
  }

  Future<HttpClientResponse> _get(
      HttpClient client, Uri uri, Map<String, String> headers) async {
    final req = await client.getUrl(uri).timeout(const Duration(seconds: 12));
    headers.forEach(req.headers.set);
    // Dart asks for gzip by itself, and this client doesn't unpack: a server
    // that gzips its HLS playlist then "sent no picture" (GitHub #90).
    req.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
    return req.close().timeout(const Duration(seconds: 15));
  }

  static Uri _finalUri(Uri uri, HttpClientResponse res) {
    var at = uri;
    for (final r in res.redirects) {
      at = at.resolveUri(r.location);
    }
    return at;
  }

  static bool _startsWithM3u(List<int> bytes) {
    var i = 0;
    // A UTF-8 byte order mark first.
    if (bytes.length >= 3 &&
        bytes[0] == 0xEF &&
        bytes[1] == 0xBB &&
        bytes[2] == 0xBF) {
      i = 3;
    }
    const tag = '#EXTM3U';
    if (bytes.length < i + tag.length) return false;
    for (var k = 0; k < tag.length; k++) {
      if (bytes[i + k] != tag.codeUnitAt(k)) return false;
    }
    return true;
  }

  Future<bool> _next(StreamIterator<List<int>> it, Duration wait) async {
    try {
      return await it.moveNext().timeout(wait);
    } catch (_) {
      // Waited too long, or the connection ended (Stop closes it).
      return false;
    }
  }

  Future<String> _readText(StreamIterator<List<int>> it, List<int> first,
      {int limit = 2 * 1024 * 1024}) async {
    final bytes = BytesBuilder(copy: false)..add(first);
    while (
        bytes.length < limit && await _next(it, const Duration(seconds: 10))) {
      bytes.add(it.current);
    }
    return utf8.decode(bytes.takeBytes(), allowMalformed: true);
  }

  /// A continuous stream (MPEG-TS, or anything else) read for [providerTime].
  Future<ProviderResult> _stream(StreamIterator<List<int>> it, List<int> first,
      int firstByteMs, void Function(SpeedProgress)? onProgress) async {
    final sw = Stopwatch()..start();
    final ts = TsClock.looksLike(first) ? TsClock() : null;
    final pace = PaceLog();
    final meter = RateMeter();
    var bytes = 0;
    void take(List<int> chunk) {
      bytes += chunk.length;
      ts?.add(chunk);
      final ms = sw.elapsedMilliseconds;
      meter.add(ms, bytes);
      if (ts != null) pace.add(ms, ts.seconds);
    }

    take(first);
    final total = providerTime.inMilliseconds;
    var lastTick = 0;
    while (!_cancelled) {
      final left = total - sw.elapsedMilliseconds;
      if (left <= 0) break;
      if (!await _next(it, Duration(milliseconds: left))) break;
      take(it.current);
      final ms = sw.elapsedMilliseconds;
      if (ms - lastTick >= 250) {
        lastTick = ms;
        onProgress?.call(SpeedProgress(SpeedStage.provider,
            mbps: meter.mbps, fraction: math.min(1, ms / total)));
      }
    }
    unawaited(it.cancel().catchError((_) {}));
    if (_cancelled) return const ProviderResult.failed(ProviderFailure.stopped);
    final ms = math.max(sw.elapsedMilliseconds, 1);
    final hasClock = ts != null && ts.seconds > 0.5;
    return ProviderResult(
      format: ts != null ? StreamFormat.ts : StreamFormat.other,
      firstByteMs: firstByteMs,
      receivedMbps: bytes * 8 / (ms / 1000) / 1e6,
      needMbps: hasClock ? ts.mbps : null,
      pace: hasClock ? pace.overall(total) : null,
      steadyPace: hasClock ? pace.steady(total) : null,
      seconds: ms / 1000,
    );
  }

  /// HLS: the segments a player would start with (the last three), then the
  /// new ones as the playlist grows, until [providerTime].
  Future<ProviderResult> _hls(
      HttpClient client,
      Uri playlistUri,
      String text,
      Map<String, String> headers,
      int firstByteMs,
      void Function(SpeedProgress)? onProgress) async {
    var at = playlistUri;
    var list = HlsPlaylist.parse(text, at);
    if (list.variants.isNotEmpty) {
      // The best picture: the one that needs the most.
      final best =
          list.variants.reduce((a, b) => b.bandwidth > a.bandwidth ? b : a);
      at = best.uri;
      final fetched = await _fetchText(client, at, headers);
      if (fetched == null) {
        return const ProviderResult.failed(ProviderFailure.noData,
            format: StreamFormat.hls);
      }
      at = fetched.uri;
      list = HlsPlaylist.parse(fetched.text, at);
    }
    if (list.segments.isEmpty) {
      return const ProviderResult.failed(ProviderFailure.noData,
          format: StreamFormat.hls);
    }
    final sw = Stopwatch()..start();
    final total = providerTime.inMilliseconds;
    final fetches = <({int start, int end, double media})>[];
    final meter = RateMeter();
    var bytes = 0;
    var media = 0.0;
    var next =
        list.mediaSequence + math.max(0, list.segments.length - 3).toInt();
    var lastTick = 0;
    var waits = 0;
    while (!_cancelled && sw.elapsedMilliseconds < total) {
      final segment = list.segmentAt(next);
      if (segment == null) {
        if (list.ended || ++waits > 8) break;
        // Caught up with live: the playlist grows every segment or so.
        final pause = (list.targetDuration * 500).clamp(500, 3000).round();
        await Future<void>.delayed(Duration(milliseconds: pause));
        final fetched = await _fetchText(client, at, headers);
        if (fetched == null) break;
        list = HlsPlaylist.parse(fetched.text, fetched.uri);
        if (next < list.mediaSequence) next = list.mediaSequence;
        continue;
      }
      // A segment started before the end is read to its end (a few seconds
      // at most): its length only counts whole.
      final started = sw.elapsedMilliseconds;
      final HttpClientResponse res;
      try {
        res = await _get(client, segment.uri, headers);
      } on TimeoutException {
        break;
      }
      if (res.statusCode >= 400) {
        unawaited(res.drain<void>().catchError((_) {}));
        if (bytes == 0) {
          return ProviderResult.failed(ProviderFailure.refused,
              status: res.statusCode, format: StreamFormat.hls);
        }
        break;
      }
      var ok = true;
      try {
        await for (final chunk in res.timeout(const Duration(seconds: 10))) {
          bytes += chunk.length;
          final ms = sw.elapsedMilliseconds;
          meter.add(ms, bytes);
          if (ms - lastTick >= 250) {
            lastTick = ms;
            onProgress?.call(SpeedProgress(SpeedStage.provider,
                mbps: meter.mbps, fraction: math.min(1, ms / total)));
          }
          if (_cancelled) break;
        }
      } catch (_) {
        ok = false;
      }
      if (_cancelled || !ok) break;
      media += segment.duration;
      fetches.add((
        start: started,
        end: sw.elapsedMilliseconds,
        media: segment.duration
      ));
      next++;
    }
    if (_cancelled) return const ProviderResult.failed(ProviderFailure.stopped);
    final ms = math.max(sw.elapsedMilliseconds, 1);
    if (bytes == 0 || media <= 0) {
      return ProviderResult.failed(ProviderFailure.noData,
          format: StreamFormat.hls, firstByteMs: firstByteMs);
    }
    // A player keeps up while each segment downloads faster than it plays;
    // waiting at the live edge for the next one isn't slowness.
    double? paceOf(Iterable<({int start, int end, double media})> list) {
      if (list.isEmpty) return null;
      final took = list.fold<int>(0, (t, f) => t + (f.end - f.start));
      final got = list.fold<double>(0, (t, f) => t + f.media);
      return got / (math.max(took, 1) / 1000);
    }

    return ProviderResult(
      format: StreamFormat.hls,
      firstByteMs: firstByteMs,
      receivedMbps: bytes * 8 / (ms / 1000) / 1e6,
      needMbps: bytes * 8 / media / 1e6,
      pace: paceOf(fetches),
      steadyPace: paceOf(fetches.where((f) => f.start >= total ~/ 2)),
      seconds: ms / 1000,
    );
  }

  Future<({Uri uri, String text})?> _fetchText(
      HttpClient client, Uri uri, Map<String, String> headers) async {
    try {
      final res = await _get(client, uri, headers);
      if (res.statusCode >= 400) {
        unawaited(res.drain<void>().catchError((_) {}));
        return null;
      }
      final finalUri = _finalUri(uri, res);
      final it = StreamIterator<List<int>>(res);
      if (!await _next(it, const Duration(seconds: 10))) return null;
      final text = await _readText(it, it.current);
      await it.cancel();
      return (uri: finalUri, text: text);
    } catch (_) {
      return null;
    }
  }
}

enum SpeedStage { ping, download, tunnel, provider }

/// What a running test says while it runs.
class SpeedProgress {
  const SpeedProgress(this.stage, {this.mbps, this.fraction = 0});
  final SpeedStage stage;

  /// The speed over the last second.
  final double? mbps;

  /// How far this stage is, 0..1.
  final double fraction;
}

class InternetResult {
  const InternetResult({required this.mbps, this.pingMs, this.bytes = 0});
  final double mbps;
  final int? pingMs;
  final int bytes;

  InternetTier get tier => InternetTier.of(mbps);
}

/// [SpeedTest.tunnel]'s answer.
class TunnelResult {
  const TunnelResult({required this.mbps, this.oneMbps}) : reason = null;
  const TunnelResult.failed(String this.reason)
      : mbps = 0,
        oneMbps = null;

  /// The most it carried.
  final double mbps;

  /// Over one connection, as a movie comes in.
  final double? oneMbps;

  /// Why there is no speed (English, shown through `wireGuardReason`).
  final String? reason;

  static const refusedReason =
      "The speed test turned the tunnel's address away: many people share it. Try again later.";
  static const unreachedReason =
      "The tunnel is up, but the speed test didn't answer through it.";
}

/// What a download speed is enough for (one stream at a time).
enum InternetTier {
  uhd,
  hd,
  sd,
  slow;

  static InternetTier of(double mbps) => mbps >= 25
      ? uhd
      : mbps >= 8
          ? hd
          : mbps >= 3
              ? sd
              : slow;
}

enum StreamFormat { ts, hls, other }

enum ProviderFailure { noAnswer, refused, noData, stopped }

enum ProviderVerdict { keepsUp, barely, tooSlow, unknown, failed }

class ProviderResult {
  const ProviderResult({
    required this.format,
    this.firstByteMs,
    required this.receivedMbps,
    this.needMbps,
    this.pace,
    this.steadyPace,
    this.seconds = 0,
  })  : failure = null,
        status = null;

  const ProviderResult.failed(ProviderFailure this.failure,
      {this.status, this.format = StreamFormat.other, this.firstByteMs})
      : receivedMbps = 0,
        needMbps = null,
        pace = null,
        steadyPace = null,
        seconds = 0;

  final StreamFormat format;
  final int? firstByteMs;
  final double receivedMbps;

  /// What the channel needs, from its own clock.
  final double? needMbps;

  /// Seconds of picture per second of waiting, the whole test.
  final double? pace;

  /// The same over the test's second half: a server's opening burst (Tuliprox
  /// sends several seconds at once) is left out.
  final double? steadyPace;
  final double seconds;
  final ProviderFailure? failure;
  final int? status;

  ProviderVerdict get verdict {
    if (failure != null) return ProviderVerdict.failed;
    final p = _worstPace;
    if (p == null) return ProviderVerdict.unknown;
    if (p >= 0.95) return ProviderVerdict.keepsUp;
    if (p >= 0.85) return ProviderVerdict.barely;
    return ProviderVerdict.tooSlow;
  }

  double? get _worstPace {
    final a = pace, b = steadyPace;
    if (a == null) return b;
    if (b == null) return a;
    return math.min(a, b);
  }

  String describe() {
    if (failure != null) {
      return 'failed: ${failure!.name}${status == null ? '' : ' HTTP $status'}'
          ' (${format.name})';
    }
    String f(double? v) => v == null ? '-' : v.toStringAsFixed(2);
    return '${format.name} firstByte=${firstByteMs}ms '
        'received=${receivedMbps.toStringAsFixed(1)} Mbit/s '
        'need=${needMbps?.toStringAsFixed(1) ?? '-'} Mbit/s '
        'pace=${f(pace)} steady=${f(steadyPace)} '
        'in ${seconds.toStringAsFixed(1)} s -> ${verdict.name}';
  }
}

/// The speed over the last second, from (time, total bytes) readings.
class RateMeter {
  final _points = <(int, int)>[];

  void add(int ms, int bytes) {
    _points.add((ms, bytes));
    while (_points.length > 2 && ms - _points[1].$1 >= 1000) {
      _points.removeAt(0);
    }
  }

  double? get mbps {
    if (_points.length < 2) return null;
    final (t0, b0) = _points.first;
    final (t1, b1) = _points.last;
    if (t1 - t0 < 200) return null;
    return (b1 - b0) * 8 / ((t1 - t0) / 1000) / 1e6;
  }
}

/// Media seconds received over time (a continuous stream).
///
/// The end of a test of [endMs] is the last arrival, or 1 s before the end
/// when nothing came later: a server sending a second of picture at a time
/// isn't slow, and one that went quiet is.
class PaceLog {
  final _points = <(int, double)>[];

  void add(int ms, double media) => _points.add((ms, media));

  int _endOf(int endMs) => math.max(_points.last.$1, endMs - 1000);

  /// Seconds of picture per second, the whole test.
  double? overall(int endMs) {
    if (_points.isEmpty) return null;
    return _points.last.$2 / (math.max(_endOf(endMs), 1) / 1000);
  }

  /// The same over the second half of [endMs].
  double? steady(int endMs) {
    if (_points.isEmpty) return null;
    final half = endMs ~/ 2;
    (int, double)? start;
    for (final p in _points) {
      if (p.$1 <= half) start = p;
    }
    start ??= _points.first;
    final span = _endOf(endMs) - start.$1;
    if (span < 1000) return null;
    return (_points.last.$2 - start.$2) / (span / 1000);
  }
}

/// The stream's own clock in MPEG-TS packets (the PCR, 27 MHz): how many
/// seconds of picture came in, and how many bytes they took. A jump (a
/// server splicing another source in) adds no time.
class TsClock {
  static const _packet = 188;
  static const _wrap = (1 << 33) * 300;

  static bool looksLike(List<int> bytes) {
    if (bytes.isEmpty || bytes[0] != 0x47) return false;
    return bytes.length <= _packet || bytes[_packet] == 0x47;
  }

  Uint8List _rest = Uint8List(0);
  int _offset = 0;
  int _pcrPid = -1;
  int? _lastPcr;
  int _lastPcrAt = 0;
  int _spanBytes = 0;

  /// Seconds of the stream's clock received.
  double seconds = 0;

  /// What the stream needs, from the bytes between clock readings.
  double? get mbps => seconds <= 0 ? null : _spanBytes * 8 / seconds / 1e6;

  void add(List<int> chunk) {
    final Uint8List data;
    if (_rest.isEmpty) {
      data = chunk is Uint8List ? chunk : Uint8List.fromList(chunk);
    } else {
      data = Uint8List(_rest.length + chunk.length)
        ..setAll(0, _rest)
        ..setAll(_rest.length, chunk);
    }
    var i = 0;
    while (i + _packet <= data.length) {
      if (data[i] != 0x47) {
        i++;
        continue;
      }
      _read(data, i, _offset + i);
      i += _packet;
    }
    _rest = data.sublist(i);
    _offset += i;
  }

  void _read(Uint8List b, int i, int at) {
    final control = (b[i + 3] >> 4) & 0x3;
    if (control != 2 && control != 3) return;
    final length = b[i + 4];
    if (length < 7) return;
    final flags = b[i + 5];
    if (flags & 0x10 == 0) return;
    final pid = ((b[i + 1] & 0x1F) << 8) | b[i + 2];
    if (_pcrPid < 0) _pcrPid = pid;
    if (pid != _pcrPid) return;
    final base = (b[i + 6] << 25) |
        (b[i + 7] << 17) |
        (b[i + 8] << 9) |
        (b[i + 9] << 1) |
        (b[i + 10] >> 7);
    final ext = ((b[i + 10] & 0x1) << 8) | b[i + 11];
    final pcr = base * 300 + ext;
    final last = _lastPcr;
    final discontinuity = flags & 0x80 != 0;
    if (last != null && !discontinuity) {
      var d = pcr - last;
      if (d < 0) d += _wrap;
      final s = d / 27e6;
      if (s > 0 && s < 2) {
        seconds += s;
        _spanBytes += at - _lastPcrAt;
      }
    }
    _lastPcr = pcr;
    _lastPcrAt = at;
  }
}

class HlsVariant {
  const HlsVariant(this.uri, this.bandwidth);
  final Uri uri;
  final int bandwidth;
}

class HlsSegment {
  const HlsSegment(this.uri, this.duration);
  final Uri uri;
  final double duration;
}

/// Just what the speed test needs from an HLS playlist.
class HlsPlaylist {
  HlsPlaylist._(this.variants, this.segments, this.mediaSequence, this.ended,
      this.targetDuration);

  final List<HlsVariant> variants;
  final List<HlsSegment> segments;
  final int mediaSequence;
  final bool ended;
  final double targetDuration;

  HlsSegment? segmentAt(int sequence) {
    final i = sequence - mediaSequence;
    return i >= 0 && i < segments.length ? segments[i] : null;
  }

  static HlsPlaylist parse(String text, Uri base) {
    final variants = <HlsVariant>[];
    final segments = <HlsSegment>[];
    var sequence = 0;
    var ended = false;
    var target = 6.0;
    int? bandwidth;
    double? duration;
    for (final raw in const LineSplitter().convert(text)) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      if (line.startsWith('#')) {
        if (line.startsWith('#EXT-X-STREAM-INF:')) {
          final m = RegExp(r'(?:^|[:,])BANDWIDTH=(\d+)').firstMatch(line);
          bandwidth = int.tryParse(m?.group(1) ?? '') ?? 0;
        } else if (line.startsWith('#EXTINF:')) {
          final value = line.substring(8).split(',').first.trim();
          duration = double.tryParse(value);
        } else if (line.startsWith('#EXT-X-MEDIA-SEQUENCE:')) {
          sequence = int.tryParse(line.substring(22).trim()) ?? 0;
        } else if (line.startsWith('#EXT-X-TARGETDURATION:')) {
          target = double.tryParse(line.substring(22).trim()) ?? target;
        } else if (line.startsWith('#EXT-X-ENDLIST')) {
          ended = true;
        }
        continue;
      }
      final Uri uri;
      try {
        uri = base.resolve(line);
      } catch (_) {
        bandwidth = null;
        duration = null;
        continue;
      }
      if (bandwidth != null) {
        variants.add(HlsVariant(uri, bandwidth));
        bandwidth = null;
      } else if (duration != null) {
        segments.add(HlsSegment(uri, duration));
        duration = null;
      }
    }
    return HlsPlaylist._(variants, segments, sequence, ended, target);
  }
}

/// Where the internet download's bytes come from: native threads on Android
/// ([_NativeBytes]), isolates everywhere else and as Android's fallback
/// ([_IsolateBytes]).
abstract class _ByteSource {
  String get name;

  /// Bytes read so far, all connections together.
  int get total;

  /// The test's clock (set by `_download`).
  Stopwatch? clock;

  /// When [total] was counted on [clock]; null = now.
  int? get countedAt => null;

  /// Every connection ended by itself (refused, failed, nothing to read).
  void Function()? onFinished;

  /// Every 250 ms: fresh counts, refusals handed to [refused].
  void tick(void Function(int status, String? retryAfter) refused);

  /// Ends every connection now.
  void stop();

  /// After the test: stops, and the final count (the result is taken now).
  Future<int> finish(void Function(int status, String? retryAfter) refused);
}

class _IsolateBytes extends _ByteSource {
  _IsolateBytes._(this._owner);

  final SpeedTest _owner;
  final _inbox = ReceivePort();
  final _stops = <SendPort>[];
  final _mine = <Isolate>[];
  final _refusals = <List<Object?>>[];
  var _total = 0;
  var _finished = 0;
  var _stopped = false;

  @override
  String get name => 'isolates';
  @override
  int get total => _total;

  static Future<_IsolateBytes?> start(
      String url, int connections, SpeedTest owner, String? host) async {
    final s = _IsolateBytes._(owner);
    s._inbox.listen((m) {
      if (m is SendPort) {
        s._stops.add(m);
        if (s._stopped) m.send(null);
      } else if (m is List && m.length == 2) {
        // A worker's refusal: [status, Retry-After].
        s._refusals.add(m);
      } else if (m is int) {
        if (m >= 0) {
          s._total += m;
        } else if (++s._finished >= connections) {
          s.onFinished?.call();
        }
      }
    });
    try {
      for (var i = 0; i < connections && !owner._cancelled; i++) {
        final isolate = await Isolate.spawn(SpeedTest._downloadWorker,
            (url: url, port: s._inbox.sendPort, host: host),
            debugName: 'speed-test-$i');
        s._mine.add(isolate);
        owner._isolates.add(isolate);
      }
    } catch (_) {
      // Isolates refused: whatever started still counts.
    }
    if (s._mine.isEmpty) {
      s._inbox.close();
      return null;
    }
    // Workers that never started never say "done".
    s._finished += connections - s._mine.length;
    return s;
  }

  void _hand(void Function(int, String?) refused) {
    for (final r in _refusals) {
      refused(r[0] as int, r[1] as String?);
    }
    _refusals.clear();
  }

  @override
  void tick(void Function(int, String?) refused) => _hand(refused);

  @override
  void stop() {
    if (_stopped) return;
    _stopped = true;
    for (final p in _stops) {
      p.send(null);
    }
  }

  @override
  Future<int> finish(void Function(int, String?) refused) async {
    stop();
    _hand(refused);
    final got = _total;
    // Their last counts are late by at most a tick: the result is taken now.
    Timer(const Duration(seconds: 2), () {
      for (final i in _mine) {
        i.kill(priority: Isolate.immediate);
        _owner._isolates.remove(i);
      }
      _inbox.close();
    });
    return got;
  }
}

class _NativeBytes extends _ByteSource {
  var _total = 0;
  int? _at;
  var _refusalsSeen = 0;
  var _polling = false;
  var _finished = false;
  Future<Object?>? _stopCall;

  @override
  String get name => 'native';
  @override
  int? get countedAt => _at;
  @override
  int get total => _total;

  static MethodChannel get _ch => SpeedTest.nativeChannel;

  /// Null when the channel isn't there (an older build, a platform without
  /// it) or refused: the isolates take over.
  static Future<_NativeBytes?> start(
      String url, int connections, String? host) async {
    try {
      await _ch.invokeMethod<Object?>('start', {
        'url': url,
        'connections': connections,
        if (host != null) 'host': host,
      });
      return _NativeBytes();
    } on MissingPluginException {
      return null;
    } on PlatformException catch (e) {
      AppLog.add('SpeedTest: native download refused (${e.code}), '
          'using isolates');
      return null;
    }
  }

  void _take(Object? m, void Function(int, String?) refused) {
    if (m is! Map) return;
    final bytes = m['bytes'];
    if (bytes is int && bytes >= _total) {
      _total = bytes;
      _at = clock?.elapsedMilliseconds;
    }
    final list = m['refusals'];
    if (list is List) {
      for (; _refusalsSeen < list.length; _refusalsSeen++) {
        final r = list[_refusalsSeen];
        if (r is List && r.isNotEmpty && r[0] is int) {
          refused(r[0] as int, r.length > 1 ? r[1] as String? : null);
        }
      }
    }
    if (m['finished'] == true && !_finished) {
      _finished = true;
      onFinished?.call();
    }
  }

  @override
  void tick(void Function(int, String?) refused) {
    if (_polling || _stopCall != null) return;
    _polling = true;
    _ch.invokeMethod<Object?>('poll').then((m) {
      if (_stopCall == null) _take(m, refused);
    }, onError: (_) {}).whenComplete(() => _polling = false);
  }

  @override
  void stop() {
    _stopCall ??= _ch.invokeMethod<Object?>('stop').catchError((_) => null);
  }

  @override
  Future<int> finish(void Function(int, String?) refused) async {
    stop();
    try {
      // The native side's last count, taken as it stopped.
      _take(await _stopCall!.timeout(const Duration(seconds: 2)), refused);
    } catch (_) {
      // The last poll's count stands.
    }
    return _total;
  }
}
