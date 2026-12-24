import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:video_player_hdr/video_player_hdr.dart';

import '../models/channel.dart';
import 'subtitle_tracks.dart';

/// Explicit content type for the shared Android movie/episode player.
/// Never infer VOD from the container, URL, track format or reported duration.
class VodBuffering {
  static const _stats = MethodChannel('vespertv/stats');

  static bool appliesTo(Channel channel) =>
      !channel.isLive && !channel.transientPlayback;

  /// The native player's reserved header (HttpVideoAsset takes it out before
  /// any request): a movie / episode from the player's very first start.
  /// [configure] only runs once the player is ready, so a film started on the
  /// live reserve and then stopped 7.5 s at 0:00 for the rebuffer reserve
  /// (owner's Homatics, 2026-12-13).
  static const onDemandHeader = 'X-VesperTV-OnDemand';

  /// Another reserved header: this movie / episode may be converted from Dolby
  /// Vision profile 7 (a Blu-ray copy) to 8.1, when the box and the TV can
  /// show that (DolbyVisionProfile7). Only with [dolbyVision7] on.
  static const dolbyVision7Header = 'X-VesperTV-Dolby7';

  /// Settings > Playback > Movies & TV Shows > Blu-ray films in Dolby Vision
  /// (off by default). Set from [StorageService.getDolbyVision7] at startup
  /// and on change.
  static bool dolbyVision7 = false;

  /// [headers] plus [onDemandHeader] for a movie / episode on Android; its
  /// value is where the player starts ([startMs], a resume), so it loads
  /// once there instead of 5 s at 0:00 first. Null = no hint: a resume point
  /// saved as a fraction (Trakt / Simkl) is only known once the length is.
  /// Plus [dolbyVision7Header] when its switch is on.
  static Map<String, String> withOnDemandHint(
      Map<String, String> headers, Channel channel,
      {int? startMs = 0}) {
    if (kIsWeb ||
        defaultTargetPlatform != TargetPlatform.android ||
        (startMs == null && !dolbyVision7) ||
        !appliesTo(channel)) {
      return headers;
    }
    return {
      ...headers,
      if (startMs != null) onDemandHeader: '${startMs < 0 ? 0 : startMs}',
      if (dolbyVision7) dolbyVision7Header: '1',
    };
  }

  /// Settings > Playback > Live buffer, in ms (0 = off). Set from
  /// [StorageService.getLiveBufferMs] at startup and on change.
  static int liveBufferMs = 0;

  /// Settings > Playback > Faster downloads: Media Hub (on by default): its
  /// movie files may use several connections ([VodStallLog] arms it).
  /// Set from [StorageService.getReadAhead] at startup and on change.
  static bool readAhead = true;

  /// Faster downloads: IPTV (off by default), for a playlist's files. Set
  /// from [StorageService.getReadAheadIptv] at startup and on change.
  static bool readAheadIptv = false;

  /// Sends [ms] to the native player as the live buffer every new player
  /// starts with (startup and on change).
  static Future<void> setLiveBufferDefault(int ms) async {
    liveBufferMs = ms;
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await _stats.invokeMethod<void>('setLiveBufferDefault', {'ms': ms});
    } on MissingPluginException {
      // Older platform implementations keep the 500 ms start.
    } on PlatformException catch (e) {
      debugPrint('LiveBuffer: configuration failed (${e.code})');
    }
  }

  static Future<void> configure(
      VideoPlayerHdrController controller, Channel channel) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      final playerId = SubtitleTracks.playerIdOf(controller);
      await _stats.invokeMethod<void>('setOnDemandBuffering', {
        'playerId': playerId,
        'on': appliesTo(channel),
      });
      // Live only: catch-up and other finite streams keep the normal start.
      final live = channel.isLive && !channel.transientPlayback;
      if (live) {
        debugPrint('LiveBuffer: mode ${switch (liveBufferMs) {
          < 0 => 'gradual',
          0 => 'off',
          _ => '$liveBufferMs ms',
        }}');
      }
      await _stats.invokeMethod<void>('setLiveBuffer', {
        'playerId': playerId,
        'ms': live ? liveBufferMs : 0,
      });
    } on MissingPluginException {
      // Older platform implementations retain their existing buffering policy.
    } on PlatformException catch (e) {
      debugPrint('VodBuffer: configuration failed (${e.code})');
    }
  }

  /// A Multiview screen: it starts after 1 s of video (it held 4 s, AMD
  /// 2026-11-17: "clunky"), so a live one always grows its cushion while
  /// playing (Gradual), whatever the main player's Live buffer setting.
  static Future<void> configureTile(
      VideoPlayerHdrController controller, Channel channel) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    if (!channel.isLive || channel.transientPlayback) return;
    try {
      await _stats.invokeMethod<void>('setLiveBuffer', {
        'playerId': SubtitleTracks.playerIdOf(controller),
        'ms': -1,
      });
    } on MissingPluginException {
      // Older platform implementations keep their start threshold only.
    } on PlatformException catch (e) {
      debugPrint('LiveBuffer: tile configuration failed (${e.code})');
    }
  }
}
