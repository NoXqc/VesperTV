// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only
// VesperTV's own file: GNU GPL v3 with the App Store exception, not BSD (see
// LICENSE-VESPERTV.md in the video_player_android folder).
package io.flutter.plugins.videoplayer;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertNotNull;
import static org.junit.Assert.assertNull;
import static org.junit.Assert.assertTrue;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

import android.net.Uri;
import android.os.Looper;
import android.util.LongSparseArray;
import androidx.annotation.NonNull;
import androidx.annotation.OptIn;
import androidx.media3.common.C;
import androidx.media3.common.MediaItem;
import androidx.media3.common.Player;
import androidx.media3.common.util.UnstableApi;
import androidx.media3.common.util.Util;
import androidx.media3.datasource.DataSpec;
import androidx.media3.exoplayer.ExoPlayer;
import androidx.media3.exoplayer.source.ProgressiveMediaSource;
import androidx.media3.extractor.DefaultExtractorsFactory;
import androidx.media3.extractor.Extractor;
import androidx.media3.extractor.PositionHolder;
import androidx.media3.test.utils.FakeClock;
import androidx.media3.test.utils.FakeExtractorInput;
import androidx.media3.test.utils.FakeExtractorOutput;
import androidx.media3.test.utils.FakeRenderer;
import androidx.media3.test.utils.FakeTrackOutput;
import androidx.media3.test.utils.TestExoPlayerBuilder;
import androidx.test.core.app.ApplicationProvider;
import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InterruptedIOException;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.atomic.AtomicReference;
import java.util.function.BooleanSupplier;
import org.junit.After;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.mockito.ArgumentCaptor;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.Shadows;

/** A recording watched while it still records: its length, skips, the wait at its end, its end. */
@RunWith(RobolectricTestRunner.class)
@OptIn(markerClass = UnstableApi.class)
public class GrowingRecordingTest {
  private static final String PATH = "/recordings/game.ts";
  /** One AAC frame at 48 kHz in 90 kHz ticks. */
  private static final long FRAME_TICKS = 1920;
  private static final double FRAMES_PER_SECOND = 90_000.0 / FRAME_TICKS;

  private final Recorder recorder = new Recorder();
  private final List<GrowingRecording> made = new ArrayList<>();

  private GrowingRecording recording() {
    GrowingRecording r = new GrowingRecording(recorder, PATH);
    made.add(r);
    return r;
  }

  @After
  public void tearDown() {
    for (GrowingRecording r : made) r.release();
    GrowingRecording.setSource(null);
  }

  // ------------------------------------------------------------------ its length

  @Test
  public void theLengthFollowsTheFile() throws IOException {
    GrowingRecording r = recording();
    recorder.record(20);
    r.measure();
    assertEquals(20_000, r.availableMs(), 100);
    recorder.record(45);
    assertEquals("only when it is measured", 20_000, r.availableMs(), 100);
    r.measure();
    assertEquals(65_000, r.availableMs(), 100);
    assertTrue(r.isGrowing());
  }

  @Test
  public void aRecordingThatHasOnlyJustBegun_hasNoLengthYet() throws IOException {
    GrowingRecording r = recording();
    r.measure();
    assertEquals(0, r.availableMs());
    recorder.write(new byte[500]);
    r.measure();
    assertEquals(0, r.availableMs());
    assertEquals(0, r.byteAt(5_000_000));
  }

  @Test
  public void theClockThatStartsOverMidway_isFollowed() throws IOException {
    // 33 bits of a 90 kHz clock: it starts over every 26.5 hours.
    recorder.ticks = (1L << 33) - 10 * 90_000;
    GrowingRecording r = recording();
    recorder.record(30);
    r.measure();
    assertEquals(30_000, r.availableMs(), 100);
  }

  @Test
  public void aClockThatJumped_countsByTheFilesSize() throws IOException {
    GrowingRecording r = recording();
    recorder.record(60);
    r.measure();
    // The provider's encoder started again on another clock.
    recorder.ticks += 36_000L * 90_000;
    recorder.record(60);
    r.measure();
    assertEquals(120_000, r.availableMs(), 3_000);
    long at = r.byteAt(90_000_000);
    assertEquals(recorder.size() * 0.75, at, recorder.size() * 0.03);
  }

  @Test
  public void aReconnectThatRepeatsSeconds_isAsLongAsThePlayerSeesIt() throws IOException {
    GrowingRecording r = recording();
    recorder.record(60);
    r.measure();
    recorder.ticks -= 14 * 90_000;
    recorder.record(4);
    r.measure();
    assertEquals("never shorter than it was", 60_000, r.availableMs(), 100);
    recorder.record(56);
    r.measure();
    assertEquals(106_000, r.availableMs(), 100);
  }

  @Test
  public void aCutPacketInTheMiddle_changesNothing() throws IOException {
    GrowingRecording r = recording();
    recorder.record(20);
    recorder.write(new byte[77]);
    recorder.record(20);
    r.measure();
    assertEquals(40_000, r.availableMs(), 100);
    assertEquals(30_000, secondsAt(r.byteAt(30_000_000)) * 1000, 2_100);
  }

  // ------------------------------------------------------------------ skips

  @Test
  public void aSkipLandsOnTheKeyframeBefore() throws IOException {
    GrowingRecording r = recording();
    recorder.record(120);
    for (int to = 1; to < 120; to += 7) {
      long at = r.byteAt(to * 1_000_000L);
      double lands = secondsAt(at);
      assertTrue(to + " s lands at " + lands, lands <= to + 0.05 && lands > to - 2.2);
      assertTrue(to + " s: a keyframe", recorder.keyframes.contains(at));
    }
    assertEquals(0, r.byteAt(0));
  }

  @Test
  public void aSkipToWhatWasRecordedSince_findsItToo() throws IOException {
    GrowingRecording r = recording();
    recorder.record(10);
    r.measure();
    recorder.record(110);
    assertEquals(100, secondsAt(r.byteAt(100_000_000)), 2.2);
  }

  @Test
  public void whereAMomentIs_isGuessedWithoutReading() throws IOException {
    GrowingRecording r = recording();
    recorder.record(60);
    r.measure();
    int reads = recorder.reads;
    assertEquals(recorder.size() / 2.0, r.estimate(30_000_000), recorder.size() * 0.02);
    assertEquals(0, r.estimate(0));
    assertTrue(r.estimate(500_000_000) <= recorder.size());
    assertEquals(reads, recorder.reads);
  }

  private double secondsAt(long position) {
    return recorder.secondsAt(position);
  }

  // ------------------------------------------------------------------ reading

  @Test
  public void theReaderWaitsAtTheEnd_andEndsWithTheRecording() throws Exception {
    GrowingRecording r = recording();
    recorder.record(1);
    GrowingRecording.Reader reader = new GrowingRecording.Reader(r);
    assertEquals(C.LENGTH_UNSET, reader.open(new DataSpec(Uri.parse("file://" + PATH))));
    ByteArrayOutputStream got = new ByteArrayOutputStream();
    AtomicReference<Exception> failed = new AtomicReference<>();
    Thread player =
        new Thread(
            () -> {
              byte[] b = new byte[10_000];
              try {
                int n;
                while ((n = reader.read(b, 0, b.length)) != C.RESULT_END_OF_INPUT) {
                  synchronized (got) {
                    got.write(b, 0, n);
                  }
                }
              } catch (IOException e) {
                failed.set(e);
              }
            });
    player.start();
    waitUntil(() -> count(got) == recorder.size());
    Thread.sleep(500);
    assertTrue("it waits", player.isAlive());
    recorder.record(3);
    waitUntil(() -> count(got) == recorder.size());
    assertTrue(player.isAlive());
    // What it still writes as it ends is read too.
    recorder.recordAndEnd(1);
    player.join(5_000);
    assertFalse(player.isAlive());
    assertNull(failed.get());
    assertTrue(Arrays.equals(recorder.bytes(), got.toByteArray()));
    reader.close();
  }

  private static int count(ByteArrayOutputStream out) {
    synchronized (out) {
      return out.size();
    }
  }

  @Test
  public void aPlayerThatLeaves_isNotKeptWaiting() throws Exception {
    GrowingRecording r = recording();
    recorder.record(1);
    GrowingRecording.Reader reader = new GrowingRecording.Reader(r);
    reader.open(new DataSpec.Builder().setUri(PATH).setPosition(recorder.size()).build());
    AtomicReference<Exception> failed = new AtomicReference<>();
    Thread player =
        new Thread(
            () -> {
              try {
                reader.read(new byte[100], 0, 100);
              } catch (IOException e) {
                failed.set(e);
              }
            });
    player.start();
    Thread.sleep(300);
    player.interrupt();
    player.join(3_000);
    assertFalse(player.isAlive());
    assertTrue(String.valueOf(failed.get()), failed.get() instanceof InterruptedIOException);
    assertEquals("the file stays open for the next place", 0, recorder.closed);
  }

  @Test
  public void aFailedRead_opensTheFileAgain() throws Exception {
    GrowingRecording r = recording();
    recorder.record(1);
    GrowingRecording.Reader reader = new GrowingRecording.Reader(r);
    reader.open(new DataSpec(Uri.parse(PATH)));
    recorder.failNext = new IllegalStateException("the share went away");
    byte[] b = new byte[188];
    try {
      // The length reader may be the one that meets it.
      for (int i = 0; i < 5; i++) reader.read(b, 0, b.length);
    } catch (IOException e) {
      assertFalse(e instanceof InterruptedIOException);
    }
    waitUntil(() -> recorder.closed == 1);
    assertTrue(reader.read(b, 0, b.length) > 0);
    assertEquals(2, recorder.opened);
  }

  @Test
  public void released_theFileIsClosed_andStaysClosed() throws Exception {
    GrowingRecording r = recording();
    recorder.record(1);
    GrowingRecording.Reader reader = new GrowingRecording.Reader(r);
    reader.open(new DataSpec(Uri.parse(PATH)));
    r.release();
    waitUntil(() -> recorder.closed == recorder.opened);
    try {
      reader.read(new byte[10], 0, 10);
      throw new AssertionError("read after release");
    } catch (IOException expected) {
      // As it should be.
    }
    assertEquals(recorder.closed, recorder.opened);
  }

  // ------------------------------------------------------------------ media3's reader on it

  private static Extractor extractor(GrowingRecording r) {
    return GrowingTsExtractor.only(new DefaultExtractorsFactory(), r).createExtractors()[0];
  }

  private static FakeExtractorInput input(byte[] data) {
    return new FakeExtractorInput.Builder()
        .setData(data)
        .setSimulateUnknownLength(true)
        .setSimulatePartialReads(true)
        .build();
  }

  private static void readAll(Extractor extractor, FakeExtractorInput input) throws IOException {
    PositionHolder position = new PositionHolder();
    int result = Extractor.RESULT_CONTINUE;
    while (result != Extractor.RESULT_END_OF_INPUT) {
      result = extractor.read(input, position);
      if (result == Extractor.RESULT_SEEK) input.setPosition((int) position.position);
    }
  }

  @Test
  public void thePlayerGetsAFarOffEnd_thenTheRealOne() throws IOException {
    recorder.record(20);
    GrowingRecording r = recording();
    Extractor ts = extractor(r);
    FakeExtractorOutput output = new FakeExtractorOutput();
    ts.init(output);
    FakeExtractorInput input = input(recorder.bytes());
    PositionHolder position = new PositionHolder();
    while (output.seekMap == null) ts.read(input, position);
    assertTrue(output.seekMap.isSeekable());
    assertEquals(GrowingTsExtractor.OPEN_END_US, output.seekMap.getDurationUs());
    assertEquals(20_000, r.availableMs(), 100);
    readAll(ts, input);
    FakeTrackOutput sound = output.trackOutputs.valueAt(0);
    assertEquals(recorder.frames, sound.getSampleCount());
    long last = sound.getSampleTimeUs(sound.getSampleCount() - 1);
    assertEquals(last + 40_000, output.seekMap.getDurationUs());
    assertEquals((last + 40_000) / 1000, r.availableMs());
    assertFalse(r.isGrowing());
  }

  @Test
  public void aSkip_keepsTheTimesOfTheWholeRecording() throws IOException {
    recorder.record(60);
    GrowingRecording r = recording();
    Extractor ts = extractor(r);
    FakeExtractorOutput output = new FakeExtractorOutput();
    ts.init(output);
    FakeExtractorInput input = input(recorder.bytes());
    PositionHolder position = new PositionHolder();
    // The player asks for a skip once it knows the streams: a sample was read by then.
    while (output.seekMap == null || output.trackOutputs.valueAt(0).getSampleCount() == 0) {
      ts.read(input, position);
    }
    long guess = output.seekMap.getSeekPoints(40_000_000).first.position;
    output.clearTrackOutputs();
    input.setPosition((int) guess);
    ts.seek(guess, 40_000_000);
    readAll(ts, input);
    FakeTrackOutput sound = output.trackOutputs.valueAt(0);
    long first = sound.getSampleTimeUs(0);
    assertTrue("starts at " + first, first <= 40_000_000 && first > 37_500_000);
    long last = sound.getSampleTimeUs(sound.getSampleCount() - 1);
    assertEquals(60_000_000, last, 100_000);
  }

  // ------------------------------------------------------------------ a real player

  private final List<Long> played = new ArrayList<>();
  private ExoPlayer player;
  private FakeClock clock;

  private void play(GrowingRecording r) throws Exception {
    FakeRenderer renderer =
        new FakeRenderer(C.TRACK_TYPE_AUDIO) {
          @Override
          protected boolean shouldProcessBuffer(long bufferTimeUs, long playbackPositionUs) {
            // As a sound decoder: a few frames ahead, never the whole buffer.
            if (bufferTimeUs > playbackPositionUs + 200_000) return false;
            played.add(bufferTimeUs - 1_000_000_000_000L);
            return true;
          }
        };
    clock = new FakeClock(/* isAutoAdvancing= */ false);
    player =
        new TestExoPlayerBuilder(ApplicationProvider.getApplicationContext())
            .setClock(clock)
            .setRenderers(renderer)
            .build();
    player.setMediaSource(
        new ProgressiveMediaSource.Factory(
                () -> new GrowingRecording.Reader(r),
                GrowingTsExtractor.only(new DefaultExtractorsFactory(), r))
            .createMediaSource(MediaItem.fromUri("file://" + PATH)));
    player.prepare();
    runUntil(() -> player.getPlaybackState() == Player.STATE_READY);
    player.play();
  }

  private void runUntil(BooleanSupplier done) throws Exception {
    long until = System.currentTimeMillis() + 30_000;
    while (System.currentTimeMillis() < until
        && !done.getAsBoolean()
        && player.getPlayerError() == null) {
      Shadows.shadowOf(Looper.getMainLooper()).idle();
      Thread.sleep(2);
      clock.advanceTime(20);
    }
    if (player.getPlayerError() != null) throw player.getPlayerError();
    assertTrue(
        "state " + player.getPlaybackState() + " at " + player.getCurrentPosition()
            + " buffered " + player.getBufferedPosition() + " of " + player.getDuration(),
        done.getAsBoolean());
  }

  /** Every frame from the first played to the last, once each. */
  private void assertNothingTwiceOrMissing() {
    for (int i = 1; i < played.size(); i++) {
      long step = played.get(i) - played.get(i - 1);
      assertTrue("at " + played.get(i) + " a step of " + step, step > 20_000 && step < 23_000);
    }
  }

  @Test
  public void itPlaysOnPastWhereTheRecordingWas_andEndsWithIt() throws Exception {
    recorder.record(8);
    GrowingRecording r = recording();
    play(r);
    runUntil(() -> player.getCurrentPosition() > 5_000);
    recorder.record(8);
    runUntil(() -> player.getCurrentPosition() > 12_000);
    // It catches the recorder up: it waits, it doesn't end.
    runUntil(() -> player.getPlaybackState() == Player.STATE_BUFFERING);
    assertTrue(player.getCurrentPosition() <= 16_100);
    recorder.record(8);
    runUntil(() -> player.getCurrentPosition() > 18_000);
    recorder.recordAndEnd(4);
    runUntil(() -> player.getPlaybackState() == Player.STATE_ENDED);
    assertEquals(28_000, player.getCurrentPosition(), 200);
    assertEquals(28_000, player.getDuration(), 200);
    assertEquals(player.getDuration(), r.availableMs());
    assertFalse(r.isGrowing());
    assertEquals(recorder.frames, played.size());
    assertNothingTwiceOrMissing();
    player.release();
  }

  @Test
  public void itSkipsAhead_toWhatWasRecordedSinceItOpened() throws Exception {
    recorder.record(8);
    GrowingRecording r = recording();
    play(r);
    runUntil(() -> player.getCurrentPosition() > 1_000);
    recorder.record(192);
    waitUntil(() -> r.availableMs() > 199_000);
    played.clear();
    player.seekTo(150_000);
    runUntil(() -> player.getCurrentPosition() > 152_000);
    assertEquals(150_000_000, played.get(0), 2_500_000);
    assertNothingTwiceOrMissing();
    // And back again.
    player.seekTo(30_000);
    played.clear();
    runUntil(() -> player.getCurrentPosition() > 31_000 && player.getCurrentPosition() < 40_000);
    // The recording ends while it plays: its end is the end.
    recorder.end();
    player.seekTo(197_000);
    runUntil(() -> player.getPlaybackState() == Player.STATE_ENDED);
    assertEquals(200_000, player.getDuration(), 200);
    player.release();
  }

  // ------------------------------------------------------------------ the plumbing

  @Test
  public void theHeaderIsTaken_neverSent() {
    Map<String, String> headers = new HashMap<>();
    headers.put(GrowingRecording.HEADER, PATH);
    headers.put("X-Other", "1");
    assertNull("no reader for it: plays as before", GrowingRecording.take(headers));
    assertFalse(headers.containsKey(GrowingRecording.HEADER));
    GrowingRecording.setSource(recorder);
    assertNull(GrowingRecording.take(headers));
    headers.put(GrowingRecording.HEADER, PATH);
    HttpVideoAsset asset =
        new HttpVideoAsset(
            "file://" + PATH, VideoAsset.StreamingFormat.UNKNOWN, headers, "agent");
    assertEquals(1, headers.size());
    assertNotNull(asset.streamStats().growing);
    HttpVideoAsset other =
        new HttpVideoAsset(
            "file://" + PATH, VideoAsset.StreamingFormat.UNKNOWN, new HashMap<>(), "agent");
    assertNull(other.streamStats().growing);
  }

  @Test
  public void dartIsToldHowMuchThereIs() throws IOException {
    recorder.record(20);
    GrowingRecording r = recording();
    r.measure();
    VideoPlayer playing = mock(VideoPlayer.class);
    when(playing.growing()).thenReturn(r, r, null);
    LongSparseArray<VideoPlayer> players = new LongSparseArray<>();
    players.put(7, playing);
    StatsBridge bridge = new StatsBridge(mock(BinaryMessenger.class), players);
    Map<String, Object> args = new HashMap<>();
    args.put("playerId", 7);
    MethodCall call = new MethodCall("recordingLength", args);

    Map<?, ?> answer = (Map<?, ?>) ask(bridge, call);
    assertEquals(true, answer.get("growing"));
    assertEquals(20_000, ((Number) answer.get("ms")).longValue(), 100);
    r.endsAt(20_500_000);
    answer = (Map<?, ?>) ask(bridge, call);
    assertEquals(false, answer.get("growing"));
    assertEquals(20_500L, answer.get("ms"));
    assertNull("any other video", ask(bridge, call));
  }

  private static Object ask(StatsBridge bridge, MethodCall call) {
    MethodChannel.Result result = mock(MethodChannel.Result.class);
    ArgumentCaptor<Object> value = ArgumentCaptor.forClass(Object.class);
    bridge.onMethodCall(call, result);
    verify(result).success(value.capture());
    return value.getValue();
  }

  // ------------------------------------------------------------------ the recorder

  private static void waitUntil(BooleanSupplier done) throws InterruptedException {
    long until = System.currentTimeMillis() + 10_000;
    while (!done.getAsBoolean() && System.currentTimeMillis() < until) Thread.sleep(10);
    assertTrue(done.getAsBoolean());
  }

  /**
   * A recorder writing a channel: PAT / PMT every second, AAC sound that carries the clock,
   * keyframe marks of a picture every 2 s (its PID isn't in the PMT), and filling: ~90 KB/s.
   */
  private static final class Recorder implements GrowingRecording.Source {
    private final ByteArrayOutputStream file = new ByteArrayOutputStream();
    private final Map<Integer, Integer> cc = new HashMap<>();
    /** Where each frame starts. */
    private final List<Long> places = new ArrayList<>();
    final List<Long> keyframes = new ArrayList<>();
    long ticks = 900_000;
    int frames;
    private volatile boolean recording = true;
    volatile RuntimeException failNext;
    volatile int opened;
    volatile int closed;
    volatile int reads;

    @NonNull
    @Override
    public GrowingRecording.OpenFile open(@NonNull String path) {
      assertEquals(PATH, path);
      opened++;
      return new GrowingRecording.OpenFile() {
        @Override
        public long length() {
          return size();
        }

        @Override
        public int read(long position, @NonNull byte[] buffer, int offset, int length) {
          reads++;
          RuntimeException e = failNext;
          if (e != null) {
            failNext = null;
            throw e;
          }
          byte[] all = bytes();
          if (position >= all.length) return -1;
          // Short reads, as a network folder gives.
          int n = Math.min(Math.min(length, 60_000), all.length - (int) position);
          System.arraycopy(all, (int) position, buffer, offset, n);
          return n;
        }

        @Override
        public void close() {
          closed++;
        }
      };
    }

    @Override
    public boolean isRecording(@NonNull String path) {
      return recording && PATH.equals(path);
    }

    int size() {
      synchronized (file) {
        return file.size();
      }
    }

    private byte[] copy = new byte[0];

    byte[] bytes() {
      synchronized (file) {
        if (copy.length != file.size()) copy = file.toByteArray();
        return copy;
      }
    }

    void end() {
      recording = false;
    }

    /** The last seconds are in the file before it says it ended (RecorderService). */
    void recordAndEnd(double seconds) {
      record(seconds);
      end();
    }

    void write(byte[] b) {
      synchronized (file) {
        file.write(b, 0, b.length);
      }
    }

    double secondsAt(long position) {
      int i = 0;
      while (i + 1 < places.size() && places.get(i + 1) <= position) i++;
      return i / FRAMES_PER_SECOND;
    }

    /** [seconds] more of the channel, all at once. */
    void record(double seconds) {
      ByteArrayOutputStream out = new ByteArrayOutputStream();
      long start = size();
      int n = (int) Math.round(seconds * FRAMES_PER_SECOND);
      for (int i = 0; i < n; i++) {
        places.add(start + out.size());
        if (frames % 47 == 0) {
          pat(out);
          pmt(out);
        }
        if (frames % 94 == 0) {
          keyframes.add(start + out.size());
          packet(out, 0x100, true, true, -1, new byte[] {0, 0, 1, (byte) 0xE0, 0, 0});
        }
        packet(out, 0x101, true, false, ticks & ((1L << 33) - 1), adts(ticks + 9_000));
        for (int f = 0; f < 8; f++) packet(out, 0x1FFF, false, false, -1, new byte[184]);
        ticks += FRAME_TICKS;
        frames++;
      }
      write(out.toByteArray());
    }

    private int next(int pid) {
      int c = cc.containsKey(pid) ? cc.get(pid) : 0;
      cc.put(pid, (c + 1) & 0xF);
      return c;
    }

    private void packet(
        ByteArrayOutputStream out, int pid, boolean start, boolean key, long clock, byte[] body) {
      byte[] p = new byte[188];
      Arrays.fill(p, (byte) 0xFF);
      p[0] = 0x47;
      p[1] = (byte) ((start ? 0x40 : 0) | (pid >> 8));
      p[2] = (byte) pid;
      int room = 184 - body.length;
      p[3] = (byte) ((room > 0 ? 0x30 : 0x10) | next(pid));
      if (room > 0) {
        p[4] = (byte) (room - 1);
        p[5] = (byte) ((key ? 0x40 : 0) | (clock >= 0 ? 0x10 : 0));
        if (clock >= 0) {
          p[6] = (byte) (clock >> 25);
          p[7] = (byte) (clock >> 17);
          p[8] = (byte) (clock >> 9);
          p[9] = (byte) (clock >> 1);
          p[10] = (byte) (((clock & 1) << 7) | 0x7E);
          p[11] = 0;
        }
      }
      System.arraycopy(body, 0, p, 4 + room, body.length);
      out.write(p, 0, p.length);
    }

    private void section(ByteArrayOutputStream out, int pid, byte[] body) {
      int crc = Util.crc32(body, 0, body.length, 0xFFFFFFFF);
      byte[] all = new byte[184];
      Arrays.fill(all, (byte) 0xFF);
      all[0] = 0;
      System.arraycopy(body, 0, all, 1, body.length);
      for (int i = 0; i < 4; i++) all[1 + body.length + i] = (byte) (crc >> (24 - 8 * i));
      packet(out, pid, true, false, -1, all);
    }

    private void pat(ByteArrayOutputStream out) {
      section(out, 0, new byte[] {
        0x00, (byte) 0xB0, 13, 0x00, 0x01, (byte) 0xC1, 0x00, 0x00, 0x00, 0x01, (byte) 0xF0, 0x00
      });
    }

    private void pmt(ByteArrayOutputStream out) {
      section(out, 0x1000, new byte[] {
        0x02, (byte) 0xB0, 18, 0x00, 0x01, (byte) 0xC1, 0x00, 0x00, (byte) 0xE1, 0x01,
        (byte) 0xF0, 0x00, 0x0F, (byte) 0xE1, 0x01, (byte) 0xF0, 0x00
      });
    }

    /** One PES with one ADTS frame (AAC LC, 48 kHz, stereo) at [pts]. */
    private static byte[] adts(long time) {
      long pts = time & ((1L << 33) - 1);
      int frame = 7 + 16;
      byte[] b = new byte[14 + frame];
      b[2] = 0x01;
      b[3] = (byte) 0xC0;
      b[5] = (byte) (8 + frame);
      b[6] = (byte) 0x80;
      b[7] = (byte) 0x80;
      b[8] = 5;
      b[9] = (byte) (0x21 | ((pts >> 29) & 0x0E));
      b[10] = (byte) (pts >> 22);
      b[11] = (byte) (((pts >> 14) & 0xFE) | 1);
      b[12] = (byte) (pts >> 7);
      b[13] = (byte) (((pts << 1) & 0xFE) | 1);
      b[14] = (byte) 0xFF;
      b[15] = (byte) 0xF1;
      b[16] = (byte) 0x4C;
      b[17] = (byte) 0x80;
      b[18] = (byte) (frame >> 3);
      b[19] = (byte) (((frame & 0x7) << 5) | 0x1F);
      b[20] = (byte) 0xFC;
      return b;
    }
  }
}
