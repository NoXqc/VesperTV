// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only
// VesperTV's own file: GNU GPL v3 with the App Store exception, not BSD (see
// LICENSE-VESPERTV.md in the video_player_android folder).
package io.flutter.plugins.videoplayer;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertTrue;

import android.graphics.SurfaceTexture;
import android.media.MediaCodec;
import android.media.MediaFormat;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.os.PersistableBundle;
import android.view.Surface;
import androidx.annotation.OptIn;
import androidx.media3.common.C;
import androidx.media3.common.DrmInitData;
import androidx.media3.common.Format;
import androidx.media3.common.MimeTypes;
import androidx.media3.common.Player;
import androidx.media3.common.util.UnstableApi;
import androidx.media3.decoder.CryptoInfo;
import androidx.media3.exoplayer.ExoPlayer;
import androidx.media3.exoplayer.RendererCapabilities;
import androidx.media3.exoplayer.analytics.PlayerId;
import androidx.media3.exoplayer.drm.DrmSession;
import androidx.media3.exoplayer.drm.DrmSessionEventListener;
import androidx.media3.exoplayer.drm.DrmSessionManager;
import androidx.media3.exoplayer.mediacodec.MediaCodecAdapter;
import androidx.media3.exoplayer.mediacodec.MediaCodecInfo;
import androidx.media3.exoplayer.mediacodec.MediaCodecSelector;
import androidx.media3.exoplayer.video.MediaCodecVideoRenderer;
import androidx.media3.test.utils.FakeClock;
import androidx.media3.test.utils.FakeMediaPeriod;
import androidx.media3.test.utils.FakeMediaSource;
import androidx.media3.test.utils.FakeRenderer;
import androidx.media3.test.utils.FakeTimeline;
import androidx.media3.test.utils.TestExoPlayerBuilder;
import androidx.test.core.app.ApplicationProvider;
import java.nio.ByteBuffer;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.CopyOnWriteArrayList;
import java.util.function.BooleanSupplier;
import org.junit.After;
import org.junit.Before;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.Shadows;

/** ExoPlayer itself with a made-up decoder: the rest and the way back. */
@OptIn(markerClass = UnstableApi.class)
@RunWith(RobolectricTestRunner.class)
public class RestingVideoRendererTest {
  private static final int FPS = 50;
  private static final int KEYFRAME_EVERY = 50; // one a second, as a live channel
  private static final long START_US = 123_000_000L; // FakeTimeline's window in its period
  private static final long RENDERER_US = 1_000_000_000_000L + START_US; // media3's own base

  /** Says which streams have DRM without opening a session (Robolectric has no MediaDrm). */
  private static final DrmSessionManager NO_SESSIONS =
      new DrmSessionManager() {
        @Override
        public void setPlayer(Looper playbackLooper, PlayerId playerId) {}

        @Override
        public DrmSession acquireSession(
            DrmSessionEventListener.EventDispatcher events, Format format) {
          return null;
        }

        @Override
        public int getCryptoType(Format format) {
          return format.drmInitData == null ? C.CRYPTO_TYPE_NONE : C.CRYPTO_TYPE_FRAMEWORK;
        }
      };

  private final PictureRest rest = new PictureRest();
  private final List<FakeDecoder> decoders = new CopyOnWriteArrayList<>();
  private final List<Integer> states = new ArrayList<>();
  private FakeClock clock;
  private ExoPlayer player;
  private FakeRenderer sound;
  private Surface surface;

  @Before
  public void setUp() {
    clock = new FakeClock(/* isAutoAdvancing= */ false);
    surface = new Surface(new SurfaceTexture(1));
  }

  @After
  public void tearDown() {
    if (player != null) player.release();
    surface.release();
  }

  @Test
  public void aRestLetsTheDecoderGo_andTheSoundPlaysOn() throws Exception {
    start(null);
    waitFor(() -> frames() > 20);
    assertEquals(1, decoders.size());
    int read = sound.sampleBufferReadCount;

    rest.setWanted(true);
    waitFor(rest::isResting);
    waitFor(() -> decoders.get(0).released);
    long from = player.getCurrentPosition();
    int still = frames();
    waitFor(() -> player.getCurrentPosition() > from + 5_000);

    assertEquals("no new decoder while it rests", 1, decoders.size());
    assertEquals("no new picture", still, frames());
    assertTrue("the sound is read on", sound.sampleBufferReadCount > read + 100);
    assertTrue("still playing", player.isPlaying());
    assertEquals("never waits for data", List.of(Player.STATE_BUFFERING, Player.STATE_READY), states);
    assertTrue(rest.releaseMs() >= 0);
  }

  @Test
  public void thePictureComesBack_fromTheLastKeyframe_withoutAWaitInTheSound() throws Exception {
    start(null);
    waitFor(() -> frames() > 20);
    rest.setWanted(true);
    waitFor(() -> decoders.get(0).released);
    long from = player.getCurrentPosition();
    waitFor(() -> player.getCurrentPosition() > from + 4_600);

    int still = frames();
    long back = player.getCurrentPosition();
    rest.setWanted(false);
    waitFor(() -> frames() > still);
    assertEquals(2, decoders.size());
    FakeDecoder second = decoders.get(1);
    long firstMs = (second.firstTimeUs - RENDERER_US) / 1000;
    assertEquals("starts on a keyframe: " + firstMs, 0, firstMs % 1_000);
    assertTrue("the last keyframe before the sound: " + firstMs + " at " + back,
        firstMs <= back + 100 && firstMs >= back - 1_100);
    assertTrue("back within a second: " + (player.getCurrentPosition() - back),
        player.getCurrentPosition() - back < 1_000);
    assertFalse(rest.isResting());

    int again = frames();
    waitFor(() -> frames() > again + 100);
    assertEquals("the same surface", surface, second.surface);
    assertEquals("never waits for data", List.of(Player.STATE_BUFFERING, Player.STATE_READY), states);
  }

  @Test
  public void aSecondRestWorksLikeTheFirst() throws Exception {
    start(null);
    waitFor(() -> frames() > 20);
    for (int round = 1; round <= 3; round++) {
      FakeDecoder now = decoders.get(decoders.size() - 1);
      rest.setWanted(true);
      waitFor(() -> now.released);
      long from = player.getCurrentPosition();
      waitFor(() -> player.getCurrentPosition() > from + 1_500);
      int still = frames();
      rest.setWanted(false);
      waitFor(() -> frames() > still + 10);
      assertEquals(round + 1, decoders.size());
    }
    assertEquals(List.of(Player.STATE_BUFFERING, Player.STATE_READY), states);
  }

  @Test
  public void aSeekWhileItRests_startsNoDecoder_andTheWayBackShowsThatPlace() throws Exception {
    start(null);
    waitFor(() -> frames() > 20);
    rest.setWanted(true);
    waitFor(() -> decoders.get(0).released);
    player.seekTo(20_000);
    waitFor(() -> player.getCurrentPosition() > 21_000);
    assertEquals(1, decoders.size());
    int still = frames();
    rest.setWanted(false);
    waitFor(() -> frames() > still + 10);
    assertTrue(decoders.get(1).firstTimeUs >= RENDERER_US + 20_000_000L);
  }

  @Test
  public void neverAskedToRest_itIsTheStockRenderer() throws Exception {
    start(null);
    waitFor(() -> player.getCurrentPosition() > 5_000);
    assertEquals(1, decoders.size());
    assertFalse(decoders.get(0).released);
    assertTrue("frames " + frames(), frames() > 200);
    assertFalse(rest.isResting());
    assertEquals(-1, rest.releaseMs());
  }

  @Test
  public void aStreamWithDrmKeepsItsDecoder() throws Exception {
    start(new DrmInitData(new DrmInitData.SchemeData(C.WIDEVINE_UUID, MimeTypes.VIDEO_H265, new byte[] {1})));
    waitFor(() -> frames() > 20);
    rest.setWanted(true);
    int still = frames();
    waitFor(() -> frames() > still + 100);
    assertEquals(1, decoders.size());
    assertFalse(decoders.get(0).released);
    assertFalse("the freeze guard keeps watching", rest.isResting());
  }

  private void start(DrmInitData drm) throws Exception {
    Format video =
        new Format.Builder()
            .setSampleMimeType(MimeTypes.VIDEO_H265)
            .setWidth(3840)
            .setHeight(2160)
            .setFrameRate(FPS)
            .setDrmInitData(drm)
            .build();
    Format audio =
        new Format.Builder()
            .setSampleMimeType(MimeTypes.AUDIO_AAC)
            .setChannelCount(2)
            .setSampleRate(48_000)
            .build();
    MediaCodecInfo decoder =
        MediaCodecInfo.newInstance(
            "test.hevc", MimeTypes.VIDEO_H265, MimeTypes.VIDEO_H265, null, true, false, true, false, false);
    MediaCodecVideoRenderer.Builder builder =
        new MediaCodecVideoRenderer.Builder(ApplicationProvider.getApplicationContext())
            .setMediaCodecSelector((mime, secure, tunneling) -> List.of(decoder))
            .setCodecAdapterFactory(
                configuration -> {
                  FakeDecoder made = new FakeDecoder(configuration.surface);
                  decoders.add(made);
                  return made;
                })
            .setAllowedJoiningTimeMs(5_000)
            .setEventHandler(new Handler(Looper.getMainLooper()))
            .setMaxDroppedFramesToNotify(50);
    RestingVideoRenderer picture =
        new RestingVideoRenderer(builder, rest) {
          @Override
          protected int supportsFormat(MediaCodecSelector selector, Format format) {
            return RendererCapabilities.create(
                MimeTypes.isVideo(format.sampleMimeType) ? C.FORMAT_HANDLED : C.FORMAT_UNSUPPORTED_TYPE);
          }
        };
    sound = new FakeRenderer(C.TRACK_TYPE_AUDIO);
    player =
        new TestExoPlayerBuilder(ApplicationProvider.getApplicationContext())
            .setClock(clock)
            .setRenderers(picture, sound)
            .build();
    player.addListener(
        new Player.Listener() {
          @Override
          public void onPlaybackStateChanged(int state) {
            states.add(state);
          }
        });
    player.setVideoSurface(surface);
    player.setMediaSource(
        new FakeMediaSource(
            new FakeTimeline(),
            NO_SESSIONS,
            FakeMediaPeriod.TrackDataFactory.samplesWithRateDurationAndKeyframeInterval(
                START_US, FPS, 60_000_000L, KEYFRAME_EVERY),
            video,
            audio));
    player.prepare();
    player.play();
  }

  private int frames() {
    int shown = 0;
    for (FakeDecoder decoder : decoders) shown += decoder.shown;
    return shown;
  }

  private void waitFor(BooleanSupplier done) throws Exception {
    long until = System.currentTimeMillis() + 30_000;
    while (System.currentTimeMillis() < until && !done.getAsBoolean() && player.getPlayerError() == null) {
      Shadows.shadowOf(Looper.getMainLooper()).idle();
      Thread.sleep(1);
      clock.advanceTime(10);
    }
    if (player.getPlayerError() != null) throw player.getPlayerError();
    assertTrue(
        "state " + player.getPlaybackState() + " pos " + player.getCurrentPosition() + " frames "
            + frames() + " decoders " + decoders.size(),
        done.getAsBoolean());
  }

  /** Hands back each sample as a picture at once. */
  private static final class FakeDecoder implements MediaCodecAdapter {
    private static final int SLOTS = 8;
    final Surface surface;
    volatile boolean released;
    volatile int shown;
    volatile long firstTimeUs = C.TIME_UNSET;
    private boolean formatTold;
    private final ByteBuffer[] input = new ByteBuffer[SLOTS];
    private final ArrayDeque<Integer> free = new ArrayDeque<>();
    private final ArrayDeque<long[]> ready = new ArrayDeque<>();

    FakeDecoder(Surface surface) {
      this.surface = surface;
      for (int i = 0; i < SLOTS; i++) {
        input[i] = ByteBuffer.allocateDirect(1024);
        free.add(i);
      }
    }

    private void check() {
      if (released) throw new IllegalStateException("used after its release");
    }

    @Override
    public int dequeueInputBufferIndex() {
      check();
      return free.isEmpty() ? MediaCodec.INFO_TRY_AGAIN_LATER : free.poll();
    }

    @Override
    public int dequeueOutputBufferIndex(MediaCodec.BufferInfo info) {
      check();
      if (ready.isEmpty()) return MediaCodec.INFO_TRY_AGAIN_LATER;
      if (!formatTold) {
        formatTold = true;
        return MediaCodec.INFO_OUTPUT_FORMAT_CHANGED;
      }
      long[] next = ready.poll();
      info.set(0, (int) next[2], next[1], (int) next[3]);
      return (int) next[0];
    }

    @Override
    public MediaFormat getOutputFormat() {
      return MediaFormat.createVideoFormat(MimeTypes.VIDEO_H265, 3840, 2160);
    }

    @Override
    public ByteBuffer getInputBuffer(int index) {
      input[index].clear();
      return input[index];
    }

    @Override
    public ByteBuffer getOutputBuffer(int index) {
      return input[index];
    }

    @Override
    public void queueInputBuffer(int index, int offset, int size, long timeUs, int flags) {
      check();
      if (firstTimeUs == C.TIME_UNSET) firstTimeUs = timeUs;
      ready.add(new long[] {index, timeUs, size, flags & MediaCodec.BUFFER_FLAG_END_OF_STREAM});
    }

    @Override
    public void queueSecureInputBuffer(int index, int offset, CryptoInfo info, long timeUs, int flags) {
      queueInputBuffer(index, offset, 1, timeUs, flags);
    }

    @Override
    public void releaseOutputBuffer(int index, boolean render) {
      check();
      if (render) shown++;
      free.add(index);
    }

    @Override
    public void releaseOutputBuffer(int index, long renderTimeStampNs) {
      check();
      shown++;
      free.add(index);
    }

    @Override
    public void flush() {
      free.clear();
      ready.clear();
      for (int i = 0; i < SLOTS; i++) free.add(i);
    }

    @Override
    public void release() {
      released = true;
    }

    @Override
    public void setOnFrameRenderedListener(OnFrameRenderedListener listener, Handler handler) {}

    @Override
    public void setOutputSurface(Surface surface) {}

    @Override
    public void detachOutputSurface() {}

    @Override
    public void setParameters(Bundle params) {}

    @Override
    public void setVideoScalingMode(int scalingMode) {}

    @Override
    public boolean needsReconfiguration() {
      return false;
    }

    @Override
    public PersistableBundle getMetrics() {
      return new PersistableBundle();
    }

    @Override
    public void subscribeToVendorParameters(List<String> names) {}

    @Override
    public void unsubscribeFromVendorParameters(List<String> names) {}
  }
}
