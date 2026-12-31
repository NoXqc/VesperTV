import 'stream_headers.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' show log;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import 'archive_playback_preferences.dart';
import 'archive_playback_sources.dart';
import 'archive_service.dart';
import 'archive_stream_session.dart';
import 'archive_stream_size.dart';
import 'storage_service.dart';
import 'stream_languages.dart';
import 'silo_api.dart';
import '../utils/app_store.dart';

enum ArchiveResumeReason {
  notResuming,
  noChoice,
  invalidChoice,
  missingSource,
  unmatched,
  unavailable,
  exactUrl,
  fileIdentity,
  description,
  size,
}

class ArchiveResumeChoice {
  const ArchiveResumeChoice(this.options,
      {this.picked,
      this.url,
      this.reason = ArchiveResumeReason.noChoice,
      this.detail = ''});
  final List<ArchiveStreamOption> options;
  final ArchiveStreamOption? picked;
  final String? url;
  final ArchiveResumeReason reason;

  /// How many options each fingerprint matched (Send log, no URLs/names).
  final String detail;
}

/// A movie's selected stream, scoped like its progress to the active viewer.
/// Store only fingerprints, not provider credentials or signed playback URLs.
class ArchiveResumeSource {
  ArchiveResumeSource(this.storage, this.channelId,
      {Future<String?> Function(String)? probe})
      : viewerId = storage.getActiveViewerId(),
        _viewerGeneration = storage.viewerGeneration,
        _probe = probe;

  final StorageService storage;
  final String channelId;
  final String viewerId;
  final int _viewerGeneration;
  final Future<String?> Function(String)? _probe;
  bool get isCurrent =>
      storage.getActiveViewerId() == viewerId &&
      storage.viewerGeneration == _viewerGeneration;
  static String _hash(String value) =>
      sha256.convert(utf8.encode(value)).toString();
  static String _description(ArchiveStreamOption option) =>
      jsonEncode([option.stream.name, option.stream.title]);
  static String? _fileIdentity(ArchiveStreamOption option) {
    final videoHash = option.stream.videoHash?.trim().toLowerCase();
    if (videoHash != null && videoHash.isNotEmpty) {
      return _hash('video:$videoHash');
    }
    final filename = option.stream.fileName?.trim();
    return filename == null || filename.isEmpty
        ? null
        : _hash('file:$filename');
  }

  static String _fileKind(ArchiveStreamOption option) =>
      (option.stream.videoHash ?? '').trim().isNotEmpty ? 'hash' : 'filename';

  Future<void> remember(ArchiveStreamOption option) async {
    if (!isCurrent || option.stream.ytId != null) return;
    await storage.setArchiveResumeSource(
        channelId,
        jsonEncode({
          'url': _hash(option.stream.linkKey),
          if (_fileIdentity(option) case final file?) 'file': file,
          if (_fileIdentity(option) != null) 'fileKind': _fileKind(option),
          if ((option.stream.sizeBytes ?? 0) > 0) 'bytesExact': true,
          if ((option.stream.name ?? '').isNotEmpty ||
              (option.stream.title ?? '').isNotEmpty)
            'description': _hash(_description(option)),
          ...releaseOf(option),
        }),
        viewerId: viewerId);
  }

  /// What the episode after [option] goes by ([sameRelease],
  /// [closestRelease]): its source, release group and name as fingerprints,
  /// and what its label says about quality, languages and size.
  static Map<String, Object> releaseOf(ArchiveStreamOption option) {
    final languages = _languages(option);
    return {
      'source': _hash(option.source.manifestUrl),
      if ((option.stream.bingeGroup ?? '').isNotEmpty)
        'group': _hash(option.stream.bingeGroup!),
      if ((option.stream.name ?? '').isNotEmpty)
        'name': _hash(option.stream.name!),
      if (archiveStreamBytes(option) > 0) 'bytes': archiveStreamBytes(option),
      'formats': archiveStreamFormats(option),
      'languages': languages.codes.toList(),
      if (languages.multi) 'multi': true,
      if (_notReady(option)) 'notReady': true,
    };
  }

  static String _label(ArchiveStreamOption option) => archiveStreamLabel(
      '${option.stream.name ?? ''} ${option.stream.title ?? ''}');

  /// A release that names no language is English ([streamLanguageFit]).
  static StreamLanguages _languages(ArchiveStreamOption option) {
    final found = streamLanguagesOf(_label(option));
    return found.codes.isEmpty
        ? StreamLanguages(const {'en'}, multi: found.multi)
        : found;
  }

  /// The debrid service still has to download it: it would play a "being
  /// downloaded" clip.
  static bool _notReady(ArchiveStreamOption option) {
    final label = _label(option);
    return label.contains('⏳') || label.toLowerCase().contains('download');
  }

  /// Continue Watching has a stream to go back to: it was picked here and the
  /// title isn't finished (left in its first seconds counts too, where
  /// [restore] alone wants a saved position).
  bool get canCarryOn =>
      isCurrent &&
      !storage.isFullyWatched(channelId) &&
      _savedPick(channelId) != null;

  Map? _savedPick(String id) {
    try {
      final raw = jsonDecode(
          storage.getArchiveResumeSource(id, viewerId: viewerId) ?? 'null');
      return raw is Map ? raw : null;
    } catch (_) {
      return null;
    }
  }

  /// The source of the saved pick has answered with streams: [restore] finds
  /// the same one now as once every other source has.
  bool pickedSourceAnswered(ArchiveStreamSession session) {
    final saved = _savedPick(channelId)?['source'];
    final sources = {
      for (final o in session.options) o.source.key: o.source.manifestUrl
    };
    return saved != null && sources.values.any((url) => _hash(url) == saved);
  }

  /// The release of the nearest of [episodes] (nearest first) played here:
  /// an episode Continue Watching hasn't started yet goes on with it. Null
  /// when that pick has nothing to follow. One made before releases were
  /// saved has its size.
  Map? lastRelease(Iterable<String> episodes) {
    for (final id in episodes) {
      final saved = _savedPick(id);
      if (saved == null) continue;
      return saved['group'] == null &&
              saved['name'] == null &&
              saved['bytes'] is! num
          ? null
          : saved;
    }
    return null;
  }

  /// The first of [options] of [release], as the player's Next episode picks
  /// it: same source and release group; only a source that names no groups
  /// goes by the stream's name ([byName]). [anySource]: else the same group
  /// from another source (AIOStreams as a server lists 25 versions of a
  /// title, the same AIOStreams as an add-on all of them).
  static ArchiveStreamOption? sameRelease(
      Map release, List<ArchiveStreamOption> options,
      {bool byName = true, bool anySource = false}) {
    final group = release['group'];
    if (group == null && !byName) return null;
    final own = _fromSource(release, options).where((o) {
      final own = group == null ? o.stream.name : o.stream.bingeGroup;
      return own != null && _hash(own) == (group ?? release['name']);
    }).firstOrNull;
    if (own != null || group == null || !anySource) return own;
    return options.where((o) {
      final other = o.stream.bingeGroup;
      return other != null && _hash(other) == group;
    }).firstOrNull;
  }

  static Iterable<ArchiveStreamOption> _fromSource(
      Map release, List<ArchiveStreamOption> options) {
    final sources = <String, bool>{};
    return options.where((o) => sources[o.source.key] ??=
        _hash(o.source.manifestUrl) == release['source']);
  }

  /// The next episode can start from what [session] has: [release] (the
  /// episode before's) is there, or every source answered but the IPTV
  /// copies and something fits [prefs]. A playlist that didn't answer held
  /// each Next episode for 15 s (owner, 2026-12-29); its copies have no
  /// release and no size, so they were never the ones picked.
  static bool canGoOn(Map release, ArchiveStreamSession session,
      ArchivePlaybackPreferences prefs,
      {required bool largest}) {
    final fits = prefs
        .ranked(session.options)
        .where((o) => o.stream.ytId == null)
        .toList();
    if (fits.isEmpty) return false;
    if (sameRelease(release, fits, byName: !largest) != null) return true;
    // Watching an IPTV copy: that source is the one to wait for.
    const copies = ArchiveService.iptvSource;
    final needed = release['source'] == _hash(copies.manifestUrl);
    return session.statuses.entries.every((e) =>
        e.value != ArchiveSourceStatus.loading ||
        (!needed && e.key == copies.key));
  }

  /// This title was left in the middle: [restore] looks for its own stream.
  bool get hasPlace => canCarryOn && storage.getLastPosition(channelId) > 0;

  /// The one of [options] most like [release], for an episode that wasn't
  /// put out by the same group: the next episode plays instead of asking
  /// (owner, 2026-12-29: the source list on every Next episode). Its source
  /// first, then in this order: ready to play, the same language, quality,
  /// HDR, name, and the nearest size. Null when there is nothing to play.
  static ArchiveStreamOption? closestRelease(
      Map release, List<ArchiveStreamOption> options) {
    final playable = options.where((o) => o.stream.ytId == null).toList();
    final own = _fromSource(release, playable).toList();
    final from = own.isEmpty ? playable : own;
    if (from.isEmpty) return null;

    const heights = ['720p', '1080p', '4K'];
    int height(Iterable<String> f) => 1 + heights.indexWhere(f.contains);
    Set<String> hdr(Iterable<String> f) => f
        .where((v) => v.startsWith('HDR') || v == 'HLG' || v == 'Dolby Vision')
        .toSet();
    Set<String>? texts(String key) => release[key] is List
        ? (release[key] as List).whereType<String>().toSet()
        : null;
    final formats = texts('formats'), languages = texts('languages');
    final bytes = release['bytes'] is num ? (release['bytes'] as num) : 0;

    // How far [o] is from the release, what matters most first.
    List<num> distance(ArchiveStreamOption o) {
      final f = archiveStreamFormats(o);
      final l = _languages(o);
      final size = archiveStreamBytes(o);
      return [
        archiveStreamIsSeasonPack(o) ? 1 : 0,
        release['notReady'] != true && _notReady(o) ? 1 : 0,
        if (languages != null) ...[
          l.multi || l.codes.containsAll(languages)
              ? 0
              : l.codes.any(languages.contains)
                  ? 1
                  : 2,
        ],
        if (formats != null) ...[
          height(formats) == 0 ? 0 : (height(formats) - height(f)).abs(),
          setEquals(hdr(formats), hdr(f))
              ? 0
              : hdr(formats).isEmpty == hdr(f).isEmpty
                  ? 1
                  : 2,
        ],
        if (languages != null)
          setEquals(l.codes, languages) && l.multi == (release['multi'] == true)
              ? 0
              : 1,
        _hash(o.stream.name ?? '') == release['name'] ? 0 : 1,
        bytes <= 0
            ? 0
            : size <= 0
                ? double.maxFinite
                : log(size / bytes).abs(),
      ];
    }

    ArchiveStreamOption? best;
    var least = const <num>[];
    for (final o in from) {
      final d = distance(o);
      if (best != null) {
        final i = [for (var i = 0; i < d.length; i++) i]
            .where((i) => d[i] != least[i])
            .firstOrNull;
        if (i == null || d[i] > least[i]) continue;
      }
      best = o;
      least = d;
    }
    return best;
  }

  /// [fromStart]: also for a title without a saved position yet
  /// ([canCarryOn]).
  Future<ArchiveResumeChoice> restore(List<ArchiveStreamOption> options,
      {bool fromStart = false}) async {
    ArchiveResumeChoice fallback(ArchiveResumeReason reason) =>
        ArchiveResumeChoice(options, reason: reason);
    if (!isCurrent ||
        (!fromStart && storage.getLastPosition(channelId) <= 0) ||
        storage.isFullyWatched(channelId)) {
      return fallback(ArchiveResumeReason.notResuming);
    }
    Map saved;
    try {
      final raw = jsonDecode(
          storage.getArchiveResumeSource(channelId, viewerId: viewerId) ??
              'null');
      if (raw == null) return fallback(ArchiveResumeReason.noChoice);
      if (raw is! Map) return fallback(ArchiveResumeReason.invalidChoice);
      saved = raw;
    } catch (_) {
      return fallback(ArchiveResumeReason.invalidChoice);
    }
    final sameSource = options
        .where((o) =>
            o.stream.ytId == null &&
            _hash(o.source.manifestUrl) == saved['source'])
        .toList();
    if (sameSource.isEmpty) return fallback(ArchiveResumeReason.missingSource);
    // Filenames/hashes survive rotating signed links and changing seed counts.
    // A known size conflict must never turn a selected 47 GB file into a 7 GB
    // file simply because a provider reused its URL or generic description.
    bool compatible(ArchiveStreamOption option) {
      final file = _fileIdentity(option);
      if (saved['file'] != null &&
          file != null &&
          saved['fileKind'] == _fileKind(option) &&
          saved['file'] != file) {
        return false;
      }
      // Labelled sizes can be rounded. Reject an otherwise exact URL on size
      // only when both sides supply structured byte counts.
      final bytes = option.stream.sizeBytes ?? 0;
      return saved['bytesExact'] != true ||
          saved['bytes'] is! num ||
          saved['bytes'] <= 0 ||
          bytes <= 0 ||
          saved['bytes'] == bytes;
    }

    final candidates = sameSource.where(compatible).toList();
    final exact = candidates
        .where((o) => _hash(o.stream.linkKey) == saved['url'])
        .toList();
    final files = candidates.where((o) {
      if (saved['file'] == null || _fileIdentity(o) != saved['file']) {
        return false;
      }
      final bytes = archiveStreamBytes(o);
      return _fileKind(o) == 'hash' ||
          saved['bytes'] is! num ||
          bytes <= 0 ||
          saved['bytes'] == bytes;
    }).toList();
    final described = candidates
        .where((o) =>
            saved['description'] != null &&
            _hash(_description(o)) == saved['description'])
        .toList();
    // Last: the same byte count. A file keeps its size when an add-on
    // rotates its links and rewrites its description (LOG-3NEYPN: a smaller
    // pick came back as "unmatched" and the largest file played).
    final savedBytes =
        saved['bytes'] is num ? (saved['bytes'] as num).toInt() : 0;
    int bytesOf(ArchiveStreamOption o) => saved['bytesExact'] == true
        ? (o.stream.sizeBytes ?? 0)
        : archiveStreamBytes(o);
    final sized = savedBytes <= 0
        ? const <ArchiveStreamOption>[]
        : candidates.where((o) => bytesOf(o) == savedBytes).toList();
    // A quality/name shared by several files is not an exact selection.
    final picked = exact.length == 1
        ? exact.single
        : files.length == 1
            ? files.single
            : described.length == 1
                ? described.single
                : sized.length == 1
                    ? sized.single
                    : null;
    final detail = 'same=${sameSource.length} ok=${candidates.length} '
        'url=${exact.length} file=${files.length}'
        '${saved['file'] == null ? '(none)' : '(${saved['fileKind']})'} '
        'desc=${described.length}${saved['description'] == null ? '(none)' : ''} '
        'size=${sized.length}${savedBytes <= 0 ? '(none)' : saved['bytesExact'] == true ? '(exact)' : '(label)'}';
    if (picked == null) {
      return ArchiveResumeChoice(options,
          reason: ArchiveResumeReason.unmatched, detail: detail);
    }
    // A Silo file is found again by its id; its link only exists once Play
    // starts a session on the server, so there is nothing to probe. Same for
    // a usenet stream: the engine opens it at Play (`UsenetStreams`).
    final url = SiloApi.isPlayLink(picked.stream.url) ||
            (!kAppStoreBinary && picked.stream.isUsenet)
        ? picked.stream.url
        : await (_probe?.call(picked.stream.url) ??
            probeArchiveResumeUrl(picked.stream.url,
                headers: picked.stream.requestHeaders));
    if (!isCurrent) return fallback(ArchiveResumeReason.notResuming);
    if (url == null) {
      return ArchiveResumeChoice(
          options.where((o) => !identical(o, picked)).toList(),
          reason: ArchiveResumeReason.unavailable,
          detail: detail);
    }
    return ArchiveResumeChoice(options,
        picked: picked,
        url: url,
        detail: detail,
        reason: exact.length == 1
            ? ArchiveResumeReason.exactUrl
            : files.length == 1
                ? ArchiveResumeReason.fileIdentity
                : described.length == 1
                    ? ArchiveResumeReason.description
                    : ArchiveResumeReason.size);
  }

  /// Enough to distinguish resume/fallback from a display error in Send log;
  /// never log URLs, filenames, provider names, viewer IDs or access tokens.
  void traceChoice(ArchiveResumeChoice result, ArchiveStreamOption selected,
      {required String resolvedUrl, required String via}) {
    debugPrint('ArchiveResume: title=${_hash(channelId).substring(0, 12)} '
        'state=${result.reason.name} via=$via choices=${result.options.length} '
        'file=${(_fileIdentity(selected) ?? _hash(selected.stream.linkKey)).substring(0, 12)} '
        'play=${_hash(resolvedUrl).substring(0, 12)} '
        'sizeBytes=${archiveStreamBytes(selected)} '
        'hintBytes=${selected.stream.sizeBytes ?? 0} '
        'labelBytes=${archiveStreamLabelBytes(selected)}'
        '${result.detail.isEmpty ? '' : ' match=[${result.detail}]'}');
  }
}

/// Resolve fresh redirects and confirm the saved selection is reachable.
/// A range request avoids downloading the movie or buffering its body.
Future<String?> probeArchiveResumeUrl(String url,
    {Duration timeout = const Duration(seconds: 8),
    Map<String, String> headers = const {}}) async {
  var uri = Uri.tryParse(url);
  if (uri == null ||
      !['http', 'https'].contains(uri.scheme) ||
      uri.host.isEmpty) {
    return null;
  }
  var requestHeaders = streamRequestHeaders(headers);
  final client = HttpClient()..connectionTimeout = timeout;
  try {
    for (var hop = 0; hop < 8; hop++) {
      final request = await client.getUrl(uri!).timeout(timeout);
      request.followRedirects = false;
      requestHeaders.forEach((k, v) => request.headers.set(k, v));
      request.headers.set(HttpHeaders.rangeHeader, 'bytes=0-0');
      final response = await request.close().timeout(timeout);
      final location = response.headers.value(HttpHeaders.locationHeader);
      unawaited(response.listen(null).cancel());
      if (response.isRedirect && location != null) {
        final next = uri.resolve(location);
        if (!['http', 'https'].contains(next.scheme)) return null;
        requestHeaders = redirectedStreamHeaders(requestHeaders, uri, next);
        uri = next;
        continue;
      }
      return response.statusCode >= 200 && response.statusCode < 300
          ? uri.toString()
          : null;
    }
  } catch (_) {
    /* No URLs/errors logged: add-on links can contain credentials. */
  } finally {
    client.close(force: true);
  }
  return null;
}
