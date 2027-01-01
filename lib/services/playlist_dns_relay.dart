// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import '../models/channel.dart';
import '../utils/hls_playlist.dart';
import 'live_ts_care.dart';
import 'live_ts_filter.dart';
import 'mpv_tls_fallback.dart';
import 'playlist_dns.dart';
import 'playlist_user_agent.dart';

/// A playlist's DNS for the players that look names up themselves: mpv and
/// AetherEngine on Apple TV / iPhone (owner, 2026-12-05: "Do one and two
/// completely", two = the DNS choice on Apple). A stream of a playlist with
/// its own DNS ([PlaylistDns.streamChoiceFor]) opens on a loopback address
/// the app serves, and the app fetches it from the provider with that DNS
/// ([PlaylistDns.connectAs]), as Android's StreamDns.java does inside
/// ExoPlayer: the provider's server, a redirect's host and every segment's.
///
/// HLS playlists (an answer starting with `#EXTM3U`) are rewritten so their
/// variants, segments, keys and init sections come back here too; anything
/// else streams through as it came (status, headers, ranges). The player's
/// own request headers go to the provider (User-Agent, Referer, Range...),
/// the channel's headers filling in any it didn't send. Nothing is kept:
/// bytes pass straight through.
///
/// mpv's live MPEG-TS channels that need it ([LiveTsCare]: a Dolby track mpv
/// can't see, a provider that closes the connection every minute) go through
/// [LiveTsFilter] on the way, and a closed connection is opened again here,
/// while the player still has seconds to play ([_liveBody]).
class PlaylistDnsRelay {
  PlaylistDnsRelay._();
  static final instance = PlaylistDnsRelay._();

  /// Tests: the relay on this platform (null = only where the players look
  /// names up themselves: not Android, whose player has StreamDns.java).
  @visibleForTesting
  bool? debugUsed;

  bool get used =>
      debugUsed ??
      (PlaylistDns.instance.installed && !kIsWeb && !Platform.isAndroid);

  /// Bigger than any HLS playlist: an answer past it wasn't one.
  static const _maxPlaylistBytes = 16 << 20;

  /// Sessions kept (Multiview's screens, catch-up, a few zaps back).
  static const _maxSessions = 64;

  /// In every address: another app on the device can't use the relay.
  final String _token = _randomId(16);
  HttpServer? _server;
  Future<HttpServer>? _starting;

  /// Session id -> its playlist and the channel's headers, most recently
  /// used last.
  final _sessions = <String, _RelaySession>{};
  final Map<String, String> _sessionIds = {};

  /// One client per playlist: its connections stay open between segments.
  final Map<String, HttpClient> _clients = {};

  /// The address [url] (one of [channel]'s streams) opens on: the relay's
  /// when [channel]'s playlist has its own DNS here, or for [mpv] when its
  /// server is one mpv's own TLS can't reach ([MpvTlsFallback]: Dart does
  /// the TLS, with the playlist's DNS or the system's), or a live channel
  /// [LiveTsCare] names; else [url]. [live]: mpv opens it as live TV; told
  /// when its player moves on ([LiveTsOpen.left]).
  Future<String> urlFor(Channel channel, String url,
      {bool mpv = false, void Function(LiveTsOpen open)? live}) async {
    if (channel.playlistId.isEmpty) return url;
    if (Channel.isArchiveId(channel.rawId) ||
        Channel.isHubLiveId(channel.rawId) ||
        Channel.isRecordingId(channel.rawId)) {
      return url;
    }
    final uri = Uri.tryParse(url);
    if (uri == null ||
        !(uri.isScheme('http') || uri.isScheme('https')) ||
        uri.host.isEmpty) {
      return url;
    }
    final choice = used ? PlaylistDns.instance.streamChoiceFor(channel) : null;
    final tls = mpv && MpvTlsFallback.covers(uri);
    final care =
        mpv && live != null && LiveTsCare.wants(uri) ? LiveTsOpen(channel.name) : null;
    if (choice == null && !tls && care == null) return url;
    try {
      final server = await _ensureServer();
      // The channel's headers + its playlist's User-Agent
      // (PlaylistUserAgent): mpv sends the same ones, these fill any gap.
      final sid = _sessionFor(channel.streamPlaylistId,
          PlaylistUserAgent.instance.channelHeaders(channel),
          care: care);
      if (care != null) live!(care);
      debugPrint('PlaylistDnsRelay: a stream opens through the relay '
          '(${choice ?? 'system DNS'}${tls ? ", TLS by the app: mpv's "
              'failed on its server' : ''}'
          '${care != null ? ', live care' : ''})');
      return _wrap(server.port, sid, uri);
    } catch (e) {
      debugPrint('PlaylistDnsRelay: relay not started (${e.runtimeType}): '
          'the stream opens directly');
      return url;
    }
  }

  String _sessionFor(String playlistId, Map<String, String> headers,
      {LiveTsOpen? care}) {
    // The app's reserved headers (DRM, DNS, tunnel) never go to a provider.
    final kept = <String, String>{
      for (final e in headers.entries)
        if (!e.key.toLowerCase().startsWith('x-vespertv-')) e.key: e.value,
    };
    if (care != null) {
      // One open, one session: it ends with the player's stay on it.
      final sid = _randomId(6);
      _sessions[sid] = _RelaySession(playlistId, kept, care);
      _trimSessions();
      return sid;
    }
    final key = [
      playlistId,
      ...[for (final e in kept.entries) '${e.key.toLowerCase()}: ${e.value}']
        ..sort(),
    ].join('\n');
    final known = _sessionIds[key];
    if (known != null && _session(known) != null) return known;
    final sid = _randomId(6);
    _sessionIds[key] = sid;
    _sessions[sid] = _RelaySession(playlistId, kept);
    _trimSessions();
    return sid;
  }

  void _trimSessions() {
    while (_sessions.length > _maxSessions) {
      final oldest = _sessions.keys.first;
      _sessions.remove(oldest);
      _sessionIds.removeWhere((_, id) => id == oldest);
    }
  }

  _RelaySession? _session(String sid) {
    final s = _sessions.remove(sid);
    if (s != null) _sessions[sid] = s;
    return s;
  }

  /// `http://127.0.0.1:<port>/dns/<token>/<session>/<link>/<file name>`:
  /// the link base64url, its file name last so a player guessing the format
  /// from the address (`.m3u8`, `.ts`, `.mkv`) still can.
  String _wrap(int port, String sid, Uri target) {
    final code =
        base64Url.encode(utf8.encode(target.toString())).replaceAll('=', '');
    final names = target.pathSegments.where((s) => s.isNotEmpty);
    final name = names.isEmpty ? 'stream' : names.last;
    return 'http://127.0.0.1:$port/dns/$_token/$sid/$code/'
        '${Uri.encodeComponent(name)}';
  }

  static Uri? _unwrap(String code) {
    try {
      final padded = code.padRight((code.length + 3) ~/ 4 * 4, '=');
      final uri = Uri.parse(utf8.decode(base64Url.decode(padded)));
      if (!(uri.isScheme('http') || uri.isScheme('https'))) return null;
      return uri.host.isEmpty ? null : uri;
    } catch (_) {
      return null;
    }
  }

  Future<HttpServer> _ensureServer() =>
      _starting ??= _serverThatAnswers().whenComplete(() => _starting = null);

  Future<HttpServer> _serverThatAnswers() async {
    final s = _server;
    if (s != null) {
      // tvOS / iOS can take a listening socket back while the app is in the
      // background without the server's stream ending (NetworkShare's
      // player server, LOG-44HN2X): a relay that doesn't answer is replaced.
      int? port;
      try {
        port = s.port;
      } catch (_) {}
      if (port != null && await _answers(port)) return s;
      debugPrint('PlaylistDnsRelay: relay on 127.0.0.1:${port ?? '?'} '
          'stopped answering (the app was in the background), new one');
      if (identical(_server, s)) _server = null;
      try {
        unawaited(s.close(force: true).catchError((Object _) {}));
      } catch (_) {}
    }
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.defaultResponseHeaders.clear();
    final port = server.port;
    void gone() {
      if (identical(_server, server)) _server = null;
    }

    server.listen((req) => unawaited(_serve(req, port)),
        onError: (Object _) => gone(), onDone: gone);
    _server = server;
    debugPrint('PlaylistDnsRelay: relay on 127.0.0.1:$port');
    return server;
  }

  static Future<bool> _answers(int port) async {
    try {
      final socket = await Socket.connect(InternetAddress.loopbackIPv4, port,
          timeout: const Duration(milliseconds: 400));
      socket.destroy();
      return true;
    } catch (_) {
      return false;
    }
  }

  HttpClient _client(String playlistId) => _clients[playlistId] ??= HttpClient()
    ..connectionTimeout = const Duration(seconds: 10)
    ..idleTimeout = const Duration(seconds: 15)
    ..autoUncompress = false
    ..userAgent = null
    ..connectionFactory = (uri, proxyHost, proxyPort) =>
        PlaylistDns.instance.connectAs(playlistId, uri, null);

  /// Request headers the relay doesn't pass on (its own connection's).
  static const _notForwarded = {
    'host',
    'connection',
    'keep-alive',
    'proxy-connection',
    'proxy-authorization',
    'te',
    'trailer',
    'transfer-encoding',
    'upgrade',
    'accept-encoding',
    'content-length',
  };

  /// Answer headers the relay doesn't pass back.
  static const _notReturned = {
    'connection',
    'keep-alive',
    'proxy-connection',
    'te',
    'trailer',
    'transfer-encoding',
    'upgrade',
    'content-length',
  };

  Future<void> _serve(HttpRequest req, int port) async {
    final res = req.response;
    unawaited(res.done.then((_) {}, onError: (Object _) {}));
    final parts = req.uri.pathSegments;
    final ours = parts.length >= 2 && parts[0] == 'dns' && parts[1] == _token;
    final sid = ours && parts.length >= 4 ? parts[2] : null;
    final session = sid == null ? null : _session(sid);
    final target = session == null ? null : _unwrap(parts[3]);
    if (sid == null || session == null || target == null) {
      await _fail(res, ours ? HttpStatus.notFound : HttpStatus.forbidden);
      return;
    }
    if (req.method != 'GET' && req.method != 'HEAD') {
      await _fail(res, HttpStatus.methodNotAllowed);
      return;
    }
    final care = req.method == 'GET' ? session.care : null;
    Future<HttpClientResponse> open() async {
      final out = await _client(session.playlistId).openUrl(req.method, target);
      out.followRedirects = true;
      out.maxRedirects = 8;
      req.headers.forEach((name, values) {
        if (_notForwarded.contains(name)) return;
        // A live channel plays from where the provider starts it.
        if (care != null && name == HttpHeaders.rangeHeader) return;
        for (final v in values) {
          out.headers.add(name, v);
        }
      });
      session.headers.forEach((name, value) {
        if (out.headers[name] == null) out.headers.set(name, value);
      });
      // The bytes go to the player as they came: no compression asked.
      out.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
      return out.close();
    }

    final HttpClientResponse up;
    try {
      up = await open();
    } catch (e) {
      debugPrint('PlaylistDnsRelay: the provider was not reached '
          '(${e.runtimeType})');
      await _fail(res, HttpStatus.badGateway);
      return;
    }
    final finalUri = up.redirects.isEmpty
        ? target
        : target.resolveUri(up.redirects.last.location);
    final it = StreamIterator<List<int>>(up);
    try {
      final head = BytesBuilder(copy: false);
      var ended = req.method == 'HEAD';
      while (!ended && head.length < 32) {
        if (await it.moveNext()) {
          head.add(it.current);
        } else {
          ended = true;
        }
      }
      final first = head.takeBytes();
      final encoding =
          (up.headers.value(HttpHeaders.contentEncodingHeader) ?? '')
              .toLowerCase();
      final playlist = req.method == 'GET' &&
          up.statusCode == HttpStatus.ok &&
          (startsLikeHls(first) ||
              (encoding.contains('gzip') &&
                  (_hlsType(up.headers.contentType) ||
                      finalUri.path.toLowerCase().endsWith('.m3u8'))));
      if (playlist) {
        final body = BytesBuilder(copy: false)..add(first);
        while (!ended && await it.moveNext()) {
          body.add(it.current);
          if (body.length > _maxPlaylistBytes) {
            throw const HttpException('not a playlist: too big');
          }
        }
        List<int> bytes = body.takeBytes();
        if (encoding.contains('gzip')) bytes = gzip.decode(bytes);
        final text = rewriteHlsPlaylist(
            utf8.decode(bytes, allowMalformed: true),
            finalUri,
            (link) => _wrap(port, sid, link));
        final out = utf8.encode(text);
        res.statusCode = HttpStatus.ok;
        res.headers.contentType =
            ContentType('application', 'vnd.apple.mpegurl', charset: 'utf-8');
        res.headers.set(HttpHeaders.cacheControlHeader, 'no-cache');
        res.contentLength = out.length;
        res.add(out);
        await res.close();
        return;
      }
      res.statusCode = up.statusCode;
      res.reasonPhrase = up.reasonPhrase;
      final live = care != null && up.statusCode == HttpStatus.ok;
      up.headers.forEach((name, values) {
        if (_notReturned.contains(name)) return;
        if (live && name == HttpHeaders.acceptRangesHeader) return;
        for (final v in values) {
          res.headers.add(name, v);
        }
      });
      if (live) {
        res.contentLength = -1;
        res.bufferOutput = false;
        await res.addStream(_liveBody(care, target, first, it, open));
        await res.close();
        return;
      }
      res.contentLength = up.contentLength;
      if (req.method == 'HEAD') {
        await res.close();
        return;
      }
      if (first.isNotEmpty) res.add(first);
      if (!ended) await res.addStream(_rest(it));
      await res.close();
    } catch (e) {
      // The player left (zap, Back) or the provider stopped sending: the
      // upstream connection closes with it (`it.cancel` below), so a
      // one-connection account is free for the next stream at once.
      try {
        await res.close();
      } catch (_) {}
    } finally {
      await it.cancel();
    }
  }

  static Stream<List<int>> _rest(StreamIterator<List<int>> it) async* {
    while (await it.moveNext()) {
      yield it.current;
    }
  }

  /// A connection that lasted less, or brought less, isn't a live channel
  /// being cut: a "not available" clip would play in a loop.
  @visibleForTesting
  static Duration minLiveConnection = const Duration(seconds: 10);
  static const _minLiveBytes = 512 << 10;

  /// The waits before each try to open a closed live channel again. All of
  /// them fail = the stream ends, and the player's own reconnect takes over
  /// (`DesktopLiveRecovery`).
  @visibleForTesting
  static List<Duration> liveReopenWaits = const [
    Duration.zero,
    Duration(seconds: 1),
    Duration(seconds: 2),
    Duration(seconds: 4),
  ];

  /// A live channel through [LiveTsFilter]: [first] + the rest of [it], then
  /// each connection that follows one the provider closed.
  static Stream<List<int>> _liveBody(
      LiveTsOpen care,
      Uri target,
      List<int> first,
      StreamIterator<List<int>> it,
      Future<HttpClientResponse> Function() open) async* {
    final filter = LiveTsFilter();
    var checked = false;
    void check() {
      if (checked || !filter.pmtSeen) return;
      checked = true;
      LiveTsCare.soundChecked(target, labelled: filter.relabelled);
      if (filter.relabelled) {
        debugPrint('LiveTsCare: "${care.name}" has Dolby sound without the '
            'label mpv needs: added');
      }
    }

    var current = it;
    try {
      var out = filter.add(first);
      check();
      while (true) {
        if (out.isNotEmpty) yield out;
        final since = Stopwatch()..start();
        var bytes = 0;
        try {
          while (await current.moveNext()) {
            bytes += current.current.length;
            out = filter.add(current.current);
            check();
            if (out.isNotEmpty) yield out;
          }
        } on Exception {
          // Cut off: the same as closed.
        }
        await current.cancel();
        if (care.left ||
            filter.isTs != true ||
            since.elapsed < minLiveConnection ||
            bytes < _minLiveBytes) {
          break;
        }
        final again = await _reopenLive(care, since.elapsed, open);
        if (again == null) break;
        current = again;
        filter.reopened();
        out = Uint8List(0);
      }
      out = filter.finish();
      if (out.isNotEmpty) yield out;
    } finally {
      await current.cancel();
    }
  }

  static Future<StreamIterator<List<int>>?> _reopenLive(LiveTsOpen care,
      Duration lasted, Future<HttpClientResponse> Function() open) async {
    final took = Stopwatch()..start();
    for (final wait in liveReopenWaits) {
      if (wait > Duration.zero) await Future<void>.delayed(wait);
      if (care.left) return null;
      try {
        final up = await open();
        if (care.left || up.statusCode != HttpStatus.ok) {
          // Cancelled, not read to its end: it could be a live stream.
          await up.listen(null).cancel();
          if (care.left) return null;
          debugPrint('LiveTsCare: "${care.name}" again: HTTP ${up.statusCode}');
          continue;
        }
        debugPrint('LiveTsCare: "${care.name}" closed by the provider after '
            '${lasted.inSeconds} s, open again in ${took.elapsedMilliseconds} ms');
        return StreamIterator<List<int>>(up);
      } catch (e) {
        debugPrint('LiveTsCare: "${care.name}" again: ${e.runtimeType}');
      }
    }
    return null;
  }

  static bool _hlsType(ContentType? type) {
    final t = '${type?.primaryType}/${type?.subType}'.toLowerCase();
    return t.contains('mpegurl');
  }

  static Future<void> _fail(HttpResponse res, int status) async {
    try {
      res.statusCode = status;
      res.contentLength = 0;
      await res.close();
    } catch (_) {}
  }

  /// An answer that starts with `#EXTM3U` (after a BOM / blank lines).
  @visibleForTesting
  static bool startsLikeHls(List<int> bytes) {
    var i = 0;
    if (bytes.length >= 3 &&
        bytes[0] == 0xEF &&
        bytes[1] == 0xBB &&
        bytes[2] == 0xBF) {
      i = 3;
    }
    while (i < bytes.length &&
        (bytes[i] == 0x20 ||
            bytes[i] == 0x09 ||
            bytes[i] == 0x0D ||
            bytes[i] == 0x0A)) {
      i++;
    }
    const tag = '#EXTM3U';
    if (bytes.length - i < tag.length) return false;
    for (var k = 0; k < tag.length; k++) {
      if (bytes[i + k] != tag.codeUnitAt(k)) return false;
    }
    return true;
  }

  /// [text] (an HLS playlist fetched from [base]) with every link handed
  /// to [wrap] ([rewriteHlsPlaylist]).
  @visibleForTesting
  static String rewritePlaylist(
          String text, Uri base, String Function(Uri link) wrap) =>
      rewriteHlsPlaylist(text, base, wrap);

  static String _randomId(int bytes) {
    final r = Random.secure();
    return [
      for (var i = 0; i < bytes; i++)
        r.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ].join();
  }

  /// Tests: the relay's port (starting it).
  @visibleForTesting
  Future<int> debugPort() async => (await _ensureServer()).port;

  @visibleForTesting
  Future<void> debugReset() async {
    debugUsed = null;
    final s = _server;
    _server = null;
    _starting = null;
    _sessions.clear();
    _sessionIds.clear();
    for (final c in _clients.values) {
      c.close(force: true);
    }
    _clients.clear();
    if (s != null) await s.close(force: true);
  }
}

class _RelaySession {
  const _RelaySession(this.playlistId, this.headers, [this.care]);
  final String playlistId;
  final Map<String, String> headers;

  /// mpv's live channel that needs [LiveTsCare], null = bytes as they came.
  final LiveTsOpen? care;
}
