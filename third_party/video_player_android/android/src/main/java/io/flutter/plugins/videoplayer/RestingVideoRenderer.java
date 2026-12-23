// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only
// VesperTV's own file: GNU GPL v3 with the App Store exception, not BSD (see
// LICENSE-VESPERTV.md in the video_player_android folder).
// VesperTV patch: the main player's picture rests while a page covers it.
package io.flutter.plugins.videoplayer;

import android.content.Context;
import android.os.SystemClock;
import android.util.Log;
import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import androidx.annotation.OptIn;
import androidx.media3.common.util.UnstableApi;
import androidx.media3.exoplayer.DecoderReuseEvaluation;
import androidx.media3.exoplayer.ExoPlaybackException;
import androidx.media3.exoplayer.FormatHolder;
import androidx.media3.exoplayer.mediacodec.MediaCodecAdapter;
import androidx.media3.exoplayer.mediacodec.MediaCodecInfo;
import androidx.media3.exoplayer.video.MediaCodecVideoRenderer;

/**
 * The stock video renderer, except that it lets its decoder go while {@link PictureRest} asks for
 * it. On a Homatics Box R 4K Plus a 4K60 HDR channel playing hidden under Sports Trak left every
 * frame of the page 51-228 ms (20-26 ms without it): the decoder and the page share the memory
 * (2026-12-23; owner: "What if we stop video decoding and keep the audio while in sports trak").
 *
 * <p>Nothing else changes. Without a decoder media3 walks the picture's samples along with the
 * sound ({@code skipSource}, keyframe by keyframe) and calls the renderer ready, so the sound, the
 * buffer, the connection, Live pause and the recordings go on. The tracks and the surface are left
 * alone: changing the tracks would load a live stream again, and an empty surface would drop the
 * TV out of HDR. Off again, a decoder starts at the last keyframe before the sound and catches up.
 *
 * <p>Never for a stream with DRM: media3 would open its crypto session again at every turn.
 */
@OptIn(markerClass = UnstableApi.class)
public class RestingVideoRenderer extends MediaCodecVideoRenderer {
  private static final String TAG = "VesperPictureRest";

  private final PictureRest rest;
  private boolean drm;

  public RestingVideoRenderer(@NonNull Builder builder, @NonNull PictureRest rest) {
    super(builder);
    this.rest = rest;
  }

  private boolean wanted() {
    return rest.isWanted() && !drm;
  }

  @Nullable
  @Override
  protected DecoderReuseEvaluation onInputFormatChanged(@NonNull FormatHolder holder)
      throws ExoPlaybackException {
    drm = holder.format != null && holder.format.drmInitData != null;
    return super.onInputFormatChanged(holder);
  }

  @Override
  public void render(long positionUs, long elapsedRealtimeUs) throws ExoPlaybackException {
    boolean resting = wanted();
    if (resting && getCodec() != null) {
      long at = SystemClock.elapsedRealtime();
      try {
        releaseCodec();
      } catch (RuntimeException e) {
        // Gone either way (media3 forgets it in its finally): never a stopped channel.
        Log.w(TAG, "letting the decoder go", e);
      }
      long ms = SystemClock.elapsedRealtime() - at;
      rest.noteReleased(ms);
      Log.i(TAG, "decoder let go (" + ms + " ms)");
    }
    rest.noteResting(resting);
    super.render(positionUs, elapsedRealtimeUs);
  }

  @Override
  protected boolean shouldInitCodec(@NonNull MediaCodecInfo codecInfo) {
    return !wanted() && super.shouldInitCodec(codecInfo);
  }

  @Override
  protected void onCodecInitialized(
      @NonNull String name,
      @NonNull MediaCodecAdapter.Configuration configuration,
      long initializedTimestampMs,
      long initializationDurationMs) {
    rest.noteStarted(initializationDurationMs);
    super.onCodecInitialized(name, configuration, initializedTimestampMs, initializationDurationMs);
  }

  @Override
  protected void onDisabled() {
    // Stopped, or another channel: nothing rests until the next turn says so.
    rest.noteResting(false);
    super.onDisabled();
  }

  /** Set up as media3's DefaultRenderersFactory sets up the stock one. */
  public static RestingVideoRenderer create(
      Context context,
      MediaCodecAdapter.Factory adapterFactory,
      androidx.media3.exoplayer.mediacodec.MediaCodecSelector selector,
      boolean fallback,
      @Nullable android.os.Handler handler,
      @Nullable androidx.media3.exoplayer.video.VideoRendererEventListener listener,
      long joiningMs,
      PictureRest rest) {
    return new RestingVideoRenderer(
        new Builder(context)
            .setCodecAdapterFactory(adapterFactory)
            .setMediaCodecSelector(selector)
            .setEnableDecoderFallback(fallback)
            .setAllowedJoiningTimeMs(joiningMs)
            .setEventHandler(handler)
            .setEventListener(listener)
            .setMaxDroppedFramesToNotify(50),
        rest);
  }
}
