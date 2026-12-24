// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only
// VesperTV's own file: GNU GPL v3 with the App Store exception, not BSD (see
// LICENSE-VESPERTV.md in the video_player_android folder).
package io.flutter.plugins.videoplayer;

import static org.junit.Assert.assertArrayEquals;
import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertNotNull;
import static org.junit.Assert.assertNull;
import static org.junit.Assert.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.lenient;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

import android.content.Context;
import android.os.Looper;
import androidx.annotation.OptIn;
import androidx.media3.common.C;
import androidx.media3.common.Format;
import androidx.media3.common.MediaItem;
import androidx.media3.common.MimeTypes;
import androidx.media3.common.PlaybackException;
import androidx.media3.common.Player;
import androidx.media3.common.Tracks;
import androidx.media3.common.util.UnstableApi;
import androidx.media3.datasource.ByteArrayDataSource;
import androidx.media3.decoder.DecoderInputBuffer;
import androidx.media3.exoplayer.BaseRenderer;
import androidx.media3.exoplayer.DecoderCounters;
import androidx.media3.exoplayer.ExoPlaybackException;
import androidx.media3.exoplayer.ExoPlayer;
import androidx.media3.exoplayer.FormatHolder;
import androidx.media3.exoplayer.RendererCapabilities;
import androidx.media3.exoplayer.source.ProgressiveMediaSource;
import androidx.media3.extractor.DefaultExtractorsFactory;
import androidx.media3.extractor.Extractor;
import androidx.media3.test.utils.FakeClock;
import androidx.media3.test.utils.TestExoPlayerBuilder;
import androidx.test.core.app.ApplicationProvider;
import java.io.IOException;
import java.time.Duration;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.function.BooleanSupplier;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.Shadows;

/** Profile 7 films from the header Dart sends to the player and back to HDR10. */
@RunWith(RobolectricTestRunner.class)
@OptIn(markerClass = UnstableApi.class)
public class DolbyVisionPlaybackTest {
  private static final String FILE = "https://example.com/film.mkv";
  private static final String[] FULL_LAYER = {"fel_orig", "fel_rpu", "fix_se_write"};

  private final Context context = ApplicationProvider.getApplicationContext();

  // The switch: a header, or nothing at all.

  private static HttpVideoAsset asset(
      String url, VideoAsset.StreamingFormat format, String... headers) {
    Map<String, String> map = new HashMap<>();
    for (int i = 0; i < headers.length; i += 2) map.put(headers[i], headers[i + 1]);
    return new HttpVideoAsset(url, format, map, null);
  }

  private boolean wraps(HttpVideoAsset asset) {
    Extractor[] with = asset.fileExtractors(context).createExtractors();
    Extractor[] without =
        asset(FILE, VideoAsset.StreamingFormat.UNKNOWN).fileExtractors(context).createExtractors();
    assertEquals(without.length, with.length);
    boolean wraps = false;
    for (int i = 0; i < with.length; i++) wraps |= with[i].getClass() != without[i].getClass();
    assertEquals(wraps, asset.streamStats().dolby != null);
    return wraps;
  }

  @Test
  public void switchedOff_nothingIsInTheWay() {
    HttpVideoAsset asset = asset(FILE, VideoAsset.StreamingFormat.UNKNOWN);
    asset.convertDolbyVision();
    assertFalse(wraps(asset));
  }

  @Test
  public void switchedOn_onlyForTheMainPlayersFiles() {
    String on = DolbyVisionProfile7.HEADER;
    HttpVideoAsset main = asset(FILE, VideoAsset.StreamingFormat.UNKNOWN, on, "1");
    main.convertDolbyVision();
    assertTrue(wraps(main));
    // A texture player (Multiview, Compatibility video) never says it can show it.
    assertFalse(wraps(asset(FILE, VideoAsset.StreamingFormat.UNKNOWN, on, "1")));
    HttpVideoAsset hls = asset(FILE, VideoAsset.StreamingFormat.HTTP_LIVE, on, "1");
    hls.convertDolbyVision();
    assertFalse(wraps(hls));
    HttpVideoAsset drm =
        asset(
            FILE,
            VideoAsset.StreamingFormat.UNKNOWN,
            on,
            "1",
            StreamDrm.HEADER,
            "{\"system\":\"widevine\",\"url\":\"https://example.com/license\"}");
    drm.convertDolbyVision();
    assertFalse(wraps(drm));
  }

  @Test
  public void aBoxWithoutTheDecoderIsAskedOnce() {
    // Robolectric's box lists no Dolby Vision decoder at all.
    assertEquals("this device has no profile 8 decoder", DolbyVisionProfile7.cannotShow(context));
  }

  // In a real player.

  /** Takes what a video decoder would; refuses profile 8 when told to. */
  private static final class FilmRenderer extends BaseRenderer {
    final List<String> codecs = new ArrayList<>();
    final List<Long> timesUs = new ArrayList<>();
    final List<byte[]> pictures = new ArrayList<>();
    boolean refusesProfile8;
    private final DecoderInputBuffer buffer =
        new DecoderInputBuffer(DecoderInputBuffer.BUFFER_REPLACEMENT_MODE_NORMAL);
    private Format format;
    private boolean ended;

    FilmRenderer() {
      super(C.TRACK_TYPE_VIDEO);
    }

    @Override
    public String getName() {
      return "FilmRenderer";
    }

    @Override
    protected void onPositionReset(long positionUs, boolean joining, boolean fromEnd) {
      ended = false;
    }

    @Override
    public void render(long positionUs, long elapsedRealtimeUs) throws ExoPlaybackException {
      while (!ended) {
        buffer.clear();
        FormatHolder holder = getFormatHolder();
        int result = readSource(holder, buffer, 0);
        if (result == C.RESULT_NOTHING_READ) return;
        if (result == C.RESULT_FORMAT_READ) {
          format = holder.format;
          if (refusesProfile8 && format.codecs.startsWith("dvhe.08")) {
            throw createRendererException(
                new IOException("refused"),
                format,
                PlaybackException.ERROR_CODE_DECODER_INIT_FAILED);
          }
          continue;
        }
        if (buffer.isEndOfStream()) {
          ended = true;
          return;
        }
        codecs.add(format.codecs);
        timesUs.add(buffer.timeUs - getStreamOffsetUs());
        byte[] data = new byte[buffer.data.position()];
        buffer.data.flip();
        buffer.data.get(data);
        pictures.add(data);
      }
    }

    @Override
    public boolean isReady() {
      return !pictures.isEmpty();
    }

    @Override
    public boolean isEnded() {
      return ended;
    }

    @Override
    public int supportsFormat(Format format) {
      return RendererCapabilities.create(
          MimeTypes.isVideo(format.sampleMimeType)
              ? C.FORMAT_HANDLED
              : C.FORMAT_UNSUPPORTED_TYPE);
    }
  }

  private static final class Listener extends ExoPlayerEventListener {
    Listener(ExoPlayer player, VideoPlayerCallbacks events) {
      super(player, events);
    }

    @Override
    protected void sendInitialized() {}
  }

  private final DolbyVisionProfile7.Status status = new DolbyVisionProfile7.Status();
  private final FakeClock clock = new FakeClock(/* isAutoAdvancing= */ false);

  private ExoPlayer player(byte[] file, FilmRenderer renderer) {
    ExoPlayer player =
        new TestExoPlayerBuilder(context).setClock(clock).setRenderers(renderer).build();
    player.setMediaSource(
        new ProgressiveMediaSource.Factory(
                () -> new ByteArrayDataSource(file),
                DolbyVisionProfile7.wrap(new DefaultExtractorsFactory(), status, () -> null))
            .createMediaSource(MediaItem.fromUri(FILE)));
    return player;
  }

  private void waitFor(ExoPlayer player, BooleanSupplier done) throws Exception {
    long until = System.currentTimeMillis() + 20_000;
    while (System.currentTimeMillis() < until && !done.getAsBoolean()) {
      Shadows.shadowOf(Looper.getMainLooper()).idle();
      Thread.sleep(2);
      clock.advanceTime(20);
    }
    assertTrue("state " + player.getPlaybackState(), done.getAsBoolean());
  }

  /** From [from] on: every picture once, in order, as [profile]'s. */
  private static void assertPictures(
      DolbyVisionFilm film, FilmRenderer renderer, int from, boolean converted) {
    int count = film.pictures.size() - from;
    assertEquals(count, renderer.pictures.size());
    for (int i = 0; i < count; i++) {
      assertEquals((from + i) * 40_000L, (long) renderer.timesUs.get(i));
      assertEquals(converted ? "dvhe.08.06" : "dvhe.07.06", renderer.codecs.get(i));
      List<byte[]> nals = new ArrayList<>();
      for (byte[] nal : film.pictures.get(from + i)) {
        int type = DolbyVisionFilm.type(nal);
        if (converted && type == DolbyVisionFilm.SECOND_LAYER) continue;
        nals.add(
            converted && type == DolbyVisionFilm.RPU
                ? DolbyVisionRpuTest.converted(nal, false)
                : nal);
      }
      assertArrayEquals("" + (from + i), DolbyVisionFilm.sample(nals), renderer.pictures.get(i));
    }
  }

  @Test
  public void aRealPlayerPlaysResumesAndSeeksInAConvertedFilm() throws Exception {
    playsResumesAndSeeks(false);
  }

  @Test
  public void theSameInAnMkvWithRoomForExtraData() throws Exception {
    playsResumesAndSeeks(true);
  }

  private void playsResumesAndSeeks(boolean extraData) throws Exception {
    DolbyVisionFilm film = DolbyVisionFilm.of(120, FULL_LAYER);
    film.extraData = extraData;
    FilmRenderer renderer = new FilmRenderer();
    ExoPlayer player = player(film.mkv(), renderer);
    // A resume in the fourth group: the keyframe before it, then on to the end.
    player.seekTo(3 * 480 + 200);
    player.prepare();
    player.play();
    waitFor(player, () -> renderer.ended);
    assertPictures(film, renderer, 36, true);
    assertNull(player.getPlayerError());
    // Back, then on again.
    renderer.pictures.clear();
    renderer.codecs.clear();
    renderer.timesUs.clear();
    player.seekTo(500);
    waitFor(player, () -> renderer.ended && renderer.pictures.size() >= 108);
    assertPictures(film, renderer, 12, true);
    assertTrue(status.isConverting());
    assertEquals(0, status.repeated());
    player.release();
  }

  @Test
  public void aDecoderThatRefusesItGetsTheFilmAsItWas_withoutAnError() throws Exception {
    refused(false);
  }

  @Test
  public void refused_theSameInAnMkvWithRoomForExtraData() throws Exception {
    refused(true);
  }

  private void refused(boolean extraData) throws Exception {
    DolbyVisionFilm film = DolbyVisionFilm.of(120, FULL_LAYER);
    film.extraData = extraData;
    FilmRenderer renderer = new FilmRenderer();
    renderer.refusesProfile8 = true;
    ExoPlayer player = player(film.mkv(), renderer);
    VideoPlayerCallbacks events = mock(VideoPlayerCallbacks.class);
    Listener listener = new Listener(player, events);
    listener.setOnDemand(true);
    listener.watchDolbyVision(status);
    player.addListener(listener);
    player.seekTo(3 * 480 + 200);
    player.prepare();
    player.play();
    waitFor(player, () -> renderer.ended);
    assertPictures(film, renderer, 36, false);
    verify(events, never()).onError(any(), any(), any());
    assertFalse(status.isConverting());
    assertEquals("the decoder refused it: ERROR_CODE_DECODER_INIT_FAILED", status.why());
    player.release();
  }

  // Refused or not.

  private void converting() throws IOException {
    Extractor[] reader =
        DolbyVisionProfile7.wrap(
                () -> new Extractor[] {new androidx.media3.extractor.mkv.MatroskaExtractor()},
                status,
                () -> null)
            .createExtractors();
    androidx.media3.test.utils.FakeExtractorOutput output =
        new androidx.media3.test.utils.FakeExtractorOutput();
    reader[0].init(output);
    androidx.media3.test.utils.FakeExtractorInput input =
        new androidx.media3.test.utils.FakeExtractorInput.Builder()
            .setData(DolbyVisionFilm.of(3, FULL_LAYER).mkv())
            .build();
    androidx.media3.extractor.PositionHolder at = new androidx.media3.extractor.PositionHolder();
    while (!status.isConverting()) reader[0].read(input, at);
  }

  private static ExoPlaybackException rendererError(String mime, int code) {
    return ExoPlaybackException.createForRenderer(
        new IOException("x"),
        "renderer",
        0,
        new Format.Builder().setSampleMimeType(mime).build(),
        C.FORMAT_HANDLED,
        false,
        code);
  }

  @Test
  public void onlyTheVideoDecodersErrorsRefuseIt() throws IOException {
    int failed = PlaybackException.ERROR_CODE_DECODING_FAILED;
    ExoPlaybackException video = rendererError(MimeTypes.VIDEO_DOLBY_VISION, failed);
    assertFalse("not converting yet", status.refuseAfter(video));
    converting();
    assertFalse(status.refuseAfter(rendererError(MimeTypes.AUDIO_TRUEHD, failed)));
    assertFalse(
        status.refuseAfter(
            ExoPlaybackException.createForSource(
                new IOException("404"), PlaybackException.ERROR_CODE_IO_BAD_HTTP_STATUS)));
    // Another app took the decoder: not this film's fault.
    assertFalse(
        status.refuseAfter(
            rendererError(
                MimeTypes.VIDEO_DOLBY_VISION,
                PlaybackException.ERROR_CODE_DECODING_RESOURCES_RECLAIMED)));
    assertTrue(status.isConverting());
    assertTrue(status.refuseAfter(video));
    assertFalse("once", status.refuseAfter(video));
  }

  private ExoPlayer stuck(int queued, int rendered, long bufferedMs) {
    ExoPlayer player = mock(ExoPlayer.class);
    lenient().when(player.getCurrentTracks()).thenReturn(Tracks.EMPTY);
    DecoderCounters counters = new DecoderCounters();
    counters.queuedInputBufferCount = queued;
    counters.renderedOutputBufferCount = rendered;
    when(player.getVideoDecoderCounters()).thenReturn(counters);
    when(player.getTotalBufferedDuration()).thenReturn(bufferedMs);
    when(player.getPlaybackState()).thenReturn(Player.STATE_BUFFERING);
    lenient().when(player.getDuration()).thenReturn(5_400_000L);
    lenient().when(player.getCurrentPosition()).thenReturn(61_000L);
    lenient().when(player.isCurrentMediaItemSeekable()).thenReturn(true);
    return player;
  }

  private void watch(ExoPlayer player, int seconds) {
    Listener listener = new Listener(player, mock(VideoPlayerCallbacks.class));
    listener.setOnDemand(true);
    listener.watchDolbyVision(status);
    Shadows.shadowOf(Looper.getMainLooper()).idleFor(Duration.ofSeconds(seconds));
    listener.dispose();
  }

  @Test
  public void aDecoderThatShowsNothingGetsTheFilmAsItWas_whereItStood() throws IOException {
    converting();
    ExoPlayer player = stuck(40, 0, 12_000);
    watch(player, 20);
    verify(player).stop();
    verify(player).seekTo(61_000L);
    verify(player).prepare();
    assertFalse(status.isConverting());
    assertEquals("the decoder showed no picture", status.why());
  }

  @Test
  public void aPictureOrASlowSourceIsNoReason() throws IOException {
    converting();
    for (ExoPlayer player :
        new ExoPlayer[] {stuck(40, 1, 12_000), stuck(40, 0, 1_000), stuck(0, 0, 12_000)}) {
      watch(player, 60);
      verify(player, never()).stop();
      verify(player, never()).prepare();
    }
    assertTrue(status.isConverting());
  }

  // What Dart is told.

  @Test
  public void theStatsSayWhatWasDone() throws IOException {
    Map<String, Object> stats = new HashMap<>();
    StatsBridge.addDolby7(stats, null);
    StatsBridge.addDolby7(stats, status);
    assertTrue("nothing for other video: " + stats, stats.isEmpty());
    converting();
    StatsBridge.addDolby7(stats, status);
    assertEquals("converted", stats.get("dolby7"));
    assertEquals("FEL", stats.get("dolby7Layer"));
    assertNotNull(stats.get("dolby7Frames"));
    assertNull(stats.get("dolby7Why"));
    status.refuse("why");
    stats.clear();
    StatsBridge.addDolby7(stats, status);
    assertEquals("left", stats.get("dolby7"));
    assertEquals("why", stats.get("dolby7Why"));
  }
}
