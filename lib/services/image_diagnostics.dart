import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';

/// Bounded, rate-limited diagnostics. Never log a URL, path, title or error text.
class ImageDiagnostics {
  static final _seen = <int, DateTime>{};
  static final _counts = <String, int>{};

  static void failure(String url, Object error, {int? status}) {
    final host = Uri.tryParse(url)?.host ?? '';
    final code =
        status ?? (error is HttpExceptionWithStatus ? error.statusCode : null);
    final kind = error.runtimeType.toString();
    final now = DateTime.now();
    _seen.removeWhere(
        (_, at) => now.difference(at) > const Duration(minutes: 1));
    final signature = Object.hash(url, kind, code);
    if (_seen.containsKey(signature)) return;
    if (_seen.length >= 256) _seen.remove(_seen.keys.first);
    _seen[signature] = now;
    final key =
        '${host.isEmpty ? 'cache/local' : host} status=${code ?? '-'} type=$kind';
    if (_counts.length >= 128 && !_counts.containsKey(key)) {
      _counts.remove(_counts.keys.first);
    }
    final count = (_counts[key] ?? 0) + 1;
    _counts[key] = count;
    if (count == 1 || count % 16 == 0) {
      debugPrint('ImageLoad: $key failures=$count');
    }
  }
}

class DiagnosticImageFileService extends HttpFileService {
  DiagnosticImageFileService(
      {@visibleForTesting this.refusalLimit = const Duration(seconds: 10)});

  /// How long a refusal's page may take to come in ([_drop]).
  final Duration refusalLimit;
  static const _refusalBytes = 64 * 1024;

  @override
  Future<FileServiceResponse> get(String url,
      {Map<String, String>? headers}) async {
    try {
      final response = await super.get(url, headers: headers);
      if (response.statusCode >= 400) {
        ImageDiagnostics.failure(url, const ImageHttpFailure(),
            status: response.statusCode);
        _drop(response);
      }
      return response;
    } catch (error) {
      ImageDiagnostics.failure(url, error);
      rethrow;
    }
  }

  /// Reads a refused picture's answer away. The cache throws on the status
  /// alone and never reads the page behind it, and an answer nobody reads
  /// keeps its connection open: each missing logo left one behind, and the
  /// next one opened another. Never waited for; a long or slow page is cut,
  /// which closes its connection.
  void _drop(FileServiceResponse response) {
    var bytes = 0;
    Timer? limit;
    late final StreamSubscription<List<int>> body;
    void cut() {
      limit?.cancel();
      body.cancel().ignore();
    }

    body = response.content.listen(
      (chunk) {
        bytes += chunk.length;
        if (bytes > _refusalBytes) cut();
      },
      onError: (_) => limit?.cancel(),
      onDone: () => limit?.cancel(),
      cancelOnError: true,
    );
    if ((response.contentLength ?? 0) > _refusalBytes) {
      cut();
    } else {
      limit = Timer(refusalLimit, cut);
    }
  }
}

class ImageHttpFailure {
  const ImageHttpFailure();
}
