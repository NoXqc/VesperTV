import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:video_player_hdr/video_player_hdr.dart';

import '../models/channel.dart';
import 'recording_service.dart';
import 'subtitle_tracks.dart';

/// Watching a recording from its start while it still records (a user,
/// 2026-12-24: "the playback only proceeds to the point where the recording
/// was when you start watching").
///
/// The player reads the length of a file once, when it opens it. With
/// [header] the native side (GrowingRecording.java) reads what the recorder
/// adds, waits at the end for more, and ends when the recording has ended.
/// [GrowingRecordingController] gives the rest of the app the length so far.
///
/// Android only: the one platform where VesperTV records live TV itself.
class GrowingRecording {
  GrowingRecording._();

  /// The native player's reserved header, taken out there before anything is
  /// opened: the recording's own path, as the recorder writes it.
  static const header = 'X-VesperTV-Recording';

  /// [headers] plus [header] when [channel] is a recording that still
  /// records. A finished one, a download or a saved past programme plays as
  /// any file.
  static Map<String, String> withHint(
      Map<String, String> headers, Channel channel) {
    if (kIsWeb ||
        defaultTargetPlatform != TargetPlatform.android ||
        !Channel.isRecordingId(channel.rawId)) {
      return headers;
    }
    final id = channel.rawId.substring(Channel.recordingPrefix.length);
    for (final r in RecordingService.instance.items) {
      if (r.id != id) continue;
      // The recorder writes MPEG-TS; it may have moved to the device when
      // the network folder went away (the old file then just ends).
      return r.state == RecState.recording &&
              !r.isFetched &&
              r.path == channel.url &&
              r.path.toLowerCase().endsWith('.ts')
          ? {...headers, header: r.path}
          : headers;
    }
    return headers;
  }

  static bool isIn(Map<String, String> headers) => headers.containsKey(header);

  /// How far before the newest part a skip lands: closer, the picture would
  /// stop at once to wait for the recorder.
  static const edge = Duration(seconds: 8);

  /// Where a skip from [position] to [target] goes while [end] still moves;
  /// null = stay (a skip ahead with nothing newer to show).
  @visibleForTesting
  static Duration? landing(
      {required Duration position,
      required Duration target,
      required Duration end}) {
    final newest = end > edge ? end - edge : Duration.zero;
    if (target <= newest || target <= position) return target;
    return position >= newest ? null : newest;
  }
}

/// The player of a recording that still records: [value]'s duration follows
/// the recording, and playback only completes once the recording has ended.
class GrowingRecordingController extends VideoPlayerHdrController {
  GrowingRecordingController(super.url,
      {super.closedCaptionFile, super.videoPlayerOptions, super.httpHeaders})
      : super.networkUrl();

  static const _stats = MethodChannel('vespertv/stats');
  static const _every = Duration(seconds: 1);

  Timer? _poll;
  bool _gone = false;

  /// The native side says the recording still records.
  bool get growing => _growing;
  bool _growing = true;

  /// Its length was read (a slow network folder takes a moment).
  bool _known = false;

  @override
  Future<void> initialize(
      {VideoViewType viewType = VideoViewType.platformView}) async {
    await super.initialize(viewType: viewType);
    await _refresh();
    // Its length wasn't read yet (a slow network folder): a resume to the
    // saved place needs it.
    for (var i = 0; i < 20 && _growing && !_gone && !_known; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 150));
      await _refresh();
    }
    if (_gone || !_growing) return;
    _poll = Timer.periodic(_every, (_) => _refresh());
  }

  /// The length now. While it grows the end stays a little ahead of the
  /// picture: a position equal to the duration reads as "completed", and
  /// Play then starts over.
  Future<void> _refresh() async {
    Map<Object?, Object?>? r;
    try {
      r = await _stats.invokeMapMethod<Object?, Object?>(
          'recordingLength', {'playerId': SubtitleTracks.playerIdOf(this)});
    } on MissingPluginException {
      r = null;
    } on PlatformException {
      r = null;
    }
    if (_gone) return;
    // Not something the player follows: an ordinary file.
    final ms = (r?['ms'] as num?)?.toInt();
    _growing = r?['growing'] == true;
    if (!_growing) _poll?.cancel();
    if (ms == null || !value.isInitialized || value.hasError) return;
    if (ms > 0) _known = true;
    var end = Duration(milliseconds: ms);
    if (_growing) {
      final ahead = value.position +
          const Duration(milliseconds: 1500) * value.playbackSpeed;
      if (ahead > end) end = ahead;
    }
    if (end > Duration.zero && end != value.duration) {
      value = value.copyWith(duration: end);
    }
  }

  @override
  Future<void> seekTo(Duration position) async {
    if (value.isCompleted) {
      // The end just came (the base class goes to `duration`): its real one.
      if (_growing) {
        final toEnd = position >= value.duration;
        await _refresh();
        if (_gone) return;
        if (toEnd) position = value.duration;
      }
    } else if (_growing && value.isInitialized) {
      final to = GrowingRecording.landing(
          position: value.position, target: position, end: value.duration);
      if (to == null) return;
      position = to;
    }
    return super.seekTo(position);
  }

  @override
  Future<void> dispose() {
    _gone = true;
    _poll?.cancel();
    return super.dispose();
  }
}
