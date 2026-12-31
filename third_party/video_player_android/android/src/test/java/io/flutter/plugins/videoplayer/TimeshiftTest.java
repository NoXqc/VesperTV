// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only
// VesperTV's own file: GNU GPL v3 with the App Store exception, not BSD (see
// LICENSE-VESPERTV.md in the video_player_android folder).
package io.flutter.plugins.videoplayer;

import static org.junit.Assert.assertArrayEquals;
import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertNotNull;
import static org.junit.Assert.assertTrue;

import android.net.Uri;
import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import androidx.annotation.OptIn;
import androidx.media3.common.C;
import androidx.media3.common.util.UnstableApi;
import androidx.media3.datasource.DataSource;
import androidx.media3.datasource.DataSpec;
import androidx.media3.datasource.TransferListener;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.IOException;
import java.nio.file.Files;
import java.util.Collections;
import java.util.List;
import java.util.Map;
import java.util.concurrent.CopyOnWriteArrayList;
import java.util.concurrent.atomic.AtomicInteger;
import org.junit.After;
import org.junit.Before;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;

/**
 * Timeshift: live pause and rewind on the player's one connection (owner + cillfog, Discord,
 * 2026-11-25). The player's connection becomes the writer of a rolling copy; jumps start at a
 * keyframe found through the PCR / random-access index; a dropped connection reopens under it.
 */
@RunWith(RobolectricTestRunner.class)
@OptIn(markerClass = UnstableApi.class)
public class TimeshiftTest {
  private static final Uri LIVE = Uri.parse("http://example.com/live/u/p/1.ts");
  private static final int TS = 188;
  /** Packets per 40 ms: one video (PCR, keyframe every second), one audio (always "random
   * access", never a keyframe for the index), padding to make the stream bigger. */
  private static final int PER_GROUP = 4;
  private static final long GROUP_US = 40_000;

  private File cache;
  private final List<LiveTs> made = new CopyOnWriteArrayList<>();
  private final AtomicInteger opens = new AtomicInteger();
  /** Per source made by the factory: packets before the server closes (-1 = never). */
  private volatile int endAfter = -1;
  /** Packets each source may deliver before it waits (the live edge). */
  private volatile int limit = Integer.MAX_VALUE;
  /**
   * A read after close() throws a NullPointerException, as media3's DefaultHttpDataSource does
   * (close() nulls its input stream) when another thread closes it between two reads.
   */
  private volatile boolean npeWhenClosed;
  private Timeshift timeshift;

  @Before
  public void setUp() throws IOException {
    cache = Files.createTempDirectory("timeshift-test").toFile();
  }

  @After
  public void tearDown() {
    if (timeshift != null) timeshift.release();
    for (LiveTs s : made) s.closed = true;
  }

  // ------------------------------------------------------------------ a live MPEG-TS stream

  /** Packet [k] of a stream whose packet counter starts at [first] and time at [baseUs]. */
  static byte[] packet(int k, int first, long baseUs) {
    byte[] p = new byte[TS];
    java.util.Arrays.fill(p, (byte) 0xFF);
    int group = k / PER_GROUP;
    int kind = k % PER_GROUP;
    int counter = first + k;
    p[0] = 0x47;
    if (kind == 0) {
      boolean key = group % 25 == 0;
      int pid = 0x100;
      p[1] = (byte) ((key ? 0x40 : 0) | (pid >> 8));
      p[2] = (byte) pid;
      p[3] = 0x30;
      p[4] = 7;
      p[5] = (byte) (0x10 | (key ? 0x40 : 0));
      long base = (baseUs + group * GROUP_US) * 9 / 100;
      p[6] = (byte) (base >> 25);
      p[7] = (byte) (base >> 17);
      p[8] = (byte) (base >> 9);
      p[9] = (byte) (base >> 1);
      p[10] = (byte) (((base & 1) << 7) | 0x7E);
      p[11] = 0;
      putInt(p, 12, counter);
    } else if (kind == 1) {
      int pid = 0x101;
      p[1] = (byte) (0x40 | (pid >> 8));
      p[2] = (byte) pid;
      p[3] = 0x30;
      p[4] = 1;
      p[5] = 0x40;
      putInt(p, 6, counter);
    } else {
      p[1] = 0x1F;
      p[2] = (byte) 0xFF;
      p[3] = 0x10;
      putInt(p, 4, counter);
    }
    return p;
  }

  private static void putInt(byte[] p, int at, int v) {
    p[at] = (byte) (v >> 24);
    p[at + 1] = (byte) (v >> 16);
    p[at + 2] = (byte) (v >> 8);
    p[at + 3] = (byte) v;
  }

  static byte[] stream(int packets, int first, long baseUs) {
    ByteArrayOutputStream out = new ByteArrayOutputStream();
    for (int k = 0; k < packets; k++) out.write(packet(k, first, baseUs), 0, TS);
    return out.toByteArray();
  }

  /** The provider's live stream: packets as fast as asked, up to [limit], then waits. */
  class LiveTs implements DataSource {
    final int first;
    final long baseUs;
    final int end;
    long produced;
    volatile boolean closed;
    private byte[] current;
    private int currentOff = TS;

    LiveTs(int first, long baseUs, int end) {
      this.first = first;
      this.baseUs = baseUs;
      this.end = end;
    }

    @Override
    public void addTransferListener(@NonNull TransferListener transferListener) {}

    @Override
    public long open(@NonNull DataSpec spec) {
      closed = false;
      return C.LENGTH_UNSET;
    }

    @Override
    public int read(@NonNull byte[] buffer, int offset, int length) throws IOException {
      int done = 0;
      while (done < length) {
        if (currentOff == TS) {
          int k = (int) produced;
          if (end >= 0 && k >= end) return done > 0 ? done : C.RESULT_END_OF_INPUT;
          while (k >= limit) {
            if (done > 0) return done;
            if (closed) throw closedError();
            try {
              Thread.sleep(5);
            } catch (InterruptedException e) {
              throw new java.io.InterruptedIOException();
            }
          }
          if (closed) throw closedError();
          current = packet(k, first, baseUs);
          currentOff = 0;
          produced++;
        }
        int n = Math.min(length - done, TS - currentOff);
        System.arraycopy(current, currentOff, buffer, offset + done, n);
        currentOff += n;
        done += n;
      }
      return done;
    }

    private IOException closedError() {
      if (npeWhenClosed) throw new NullPointerException("input stream gone (closed elsewhere)");
      return new IOException("closed");
    }

    @Nullable
    @Override
    public Uri getUri() {
      return LIVE;
    }

    @NonNull
    @Override
    public Map<String, List<String>> getResponseHeaders() {
      return Collections.emptyMap();
    }

    @Override
    public void close() {
      closed = true;
    }
  }

  /** Each open = a new connection; the n-th one counts from n * 1,000,000. */
  private DataSource.Factory network() {
    return () -> {
      int n = opens.getAndIncrement();
      LiveTs s = new LiveTs(n * 1_000_000, n * 600_000_000L, endAfter);
      made.add(s);
      return s;
    };
  }

  private Timeshift newTimeshift(long usable) {
    Timeshift t = new Timeshift(cache, network(), null);
    t.usableOverride = usable;
    t.worker = Runnable::run; // on when arm() returns
    timeshift = t;
    return t;
  }

  private static DataSpec spec(long position) {
    return new DataSpec.Builder().setUri(LIVE).setPosition(position).build();
  }

  private static byte[] readFully(DataSource s, int bytes) throws IOException {
    byte[] out = new byte[bytes];
    int done = 0;
    while (done < bytes) {
      int n = s.read(out, done, bytes - done);
      if (n == C.RESULT_END_OF_INPUT) throw new IOException("ended after " + done);
      done += n;
    }
    return out;
  }

  private void waitForHead(Timeshift t, long bytes) throws InterruptedException {
    long until = System.currentTimeMillis() + 10_000;
    while (t.head() < bytes && System.currentTimeMillis() < until) Thread.sleep(5);
    assertTrue("head " + t.head() + " < " + bytes, t.head() >= bytes);
  }

  private static int counterAt(byte[] buf, int at) {
    return ((buf[at] & 0xFF) << 24) | ((buf[at + 1] & 0xFF) << 16) | ((buf[at + 2] & 0xFF) << 8)
        | (buf[at + 3] & 0xFF);
  }

  // ------------------------------------------------------------------ tests

  @Test
  public void index_timesFromPcr_keyframesOnlyOnThePcrPid() {
    Timeshift.TsIndex index = new Timeshift.TsIndex();
    byte[] s = stream(PER_GROUP * 25 * 60, 0, 0); // 60 s
    // Fed in odd pieces, like a socket.
    int at = 0;
    while (at < s.length) {
      int n = Math.min(1000 + at % 777, s.length - at);
      index.feed(s, at, n, at, 0);
      at += n;
    }
    assertEquals(59_960_000, index.newestUs());
    // Group g starts at byte g * PER_GROUP * TS; keyframes every 25 groups (1 s).
    assertEquals(10_000_000, index.timeAt(250L * PER_GROUP * TS));
    long start = index.startFor(30_500_000, 0);
    assertEquals(750L * PER_GROUP * TS, start); // the 30 s keyframe, not an audio packet
    assertEquals(60, index.keyframes());
    // From a middle byte: the next keyframe.
    assertEquals(275L * PER_GROUP * TS, index.startAtOrAfter(260L * PER_GROUP * TS + 5));
  }

  @Test
  public void index_sameWhateverThePieces_junkInFrontIncluded() {
    byte[] ts = stream(PER_GROUP * 25 * 4, 0, 0); // 4 s
    byte[] s = new byte[ts.length + 77];
    java.util.Arrays.fill(s, 0, 77, (byte) 0x11);
    System.arraycopy(ts, 0, s, 77, ts.length);
    Timeshift.TsIndex whole = new Timeshift.TsIndex();
    whole.feed(s, 0, s.length, 0, 0);
    assertEquals(4, whole.keyframes());
    for (int most : new int[] {1, 5, 187, 188, 189, 400, 8192}) {
      java.util.Random random = new java.util.Random(most);
      Timeshift.TsIndex cut = new Timeshift.TsIndex();
      int at = 0;
      while (at < s.length) {
        int n = Math.min(1 + random.nextInt(most), s.length - at);
        cut.feed(s, at, n, at, 0);
        at += n;
      }
      assertEquals("pieces up to " + most, whole.newestUs(), cut.newestUs());
      assertEquals("pieces up to " + most, whole.keyframes(), cut.keyframes());
      assertEquals("pieces up to " + most, whole.startFor(2_500_000, 0), cut.startFor(2_500_000, 0));
      assertEquals("pieces up to " + most, whole.timeAt(s.length / 2), cut.timeAt(s.length / 2));
    }
  }

  @Test
  public void release_whileTheWriterReads_neverEndsTheApp() throws Exception {
    // cillfog (Discord, OnePlus CPH2449, LOG-PESV4J, 2026-11-26): a channel change with the copy
    // on = "crash (java)". release() closes the writer's connection from another thread; media3's
    // DefaultHttpDataSource then throws a NullPointerException on the next read, and the writer
    // only caught IOException: uncaught on its thread, which ends the app.
    npeWhenClosed = true;
    limit = 6_000; // the writer waits at the live edge, inside read()
    List<Throwable> uncaught = new CopyOnWriteArrayList<>();
    Thread.UncaughtExceptionHandler previous = Thread.getDefaultUncaughtExceptionHandler();
    Thread.setDefaultUncaughtExceptionHandler((thread, e) -> uncaught.add(e));
    try {
      Timeshift t = newTimeshift(10L << 30);
      TimeshiftDataSource ds = new TimeshiftDataSource(network(), t);
      ds.open(spec(0));
      readFully(ds, 10_000);
      assertEquals(null, t.arm(30));
      readFully(ds, 50_000); // takes over: the writer thread reads the connection now
      // At the live edge (bytes before the takeover aren't in the copy): the writer now waits
      // inside read() for more.
      waitForHead(t, 6_000L * TS - 20_000);
      Thread.sleep(100);
      t.release();
      Thread.sleep(500);
      assertTrue("uncaught on a Timeshift thread: " + uncaught, uncaught.isEmpty());
      assertTrue(t.isReleased());
    } finally {
      Thread.setDefaultUncaughtExceptionHandler(previous);
    }
  }

  /** A load reading at the head on its own thread (ExoPlayer's loader); [ended] = how it ended. */
  private Thread readOnItsOwn(TimeshiftDataSource ds,
      java.util.concurrent.atomic.AtomicReference<Throwable> ended) {
    Thread loader = new Thread(() -> {
      byte[] b = new byte[64 * 1024];
      try {
        while (ds.read(b, 0, b.length) != C.RESULT_END_OF_INPUT) {
          // Keeps reading, then waits at the head.
        }
      } catch (Throwable e) {
        ended.set(e);
      }
    });
    loader.start();
    return loader;
  }

  @Test
  public void channelChange_theOldLoadWaitsForItsCancel_noSecondConnection() throws Exception {
    // cillfog (Dispatcharr in Redirect mode: straight to the provider): after a zap the old load
    // woke up with STOPPED and reopened the OLD channel while the new one opened.
    limit = 3_000;
    Timeshift t = newTimeshift(10L << 30);
    TimeshiftDataSource ds = new TimeshiftDataSource(network(), t);
    ds.open(spec(0));
    readFully(ds, 1000);
    t.arm(30);
    readFully(ds, 10_000);
    java.util.concurrent.atomic.AtomicReference<Throwable> ended =
        new java.util.concurrent.atomic.AtomicReference<>();
    Thread loader = readOnItsOwn(ds, ended);
    Thread.sleep(300); // at the head now
    t.release();
    Thread.sleep(600);
    assertEquals("no reconnect while the load is being cancelled", 1, opens.get());
    loader.interrupt(); // ExoPlayer cancels the replaced source's load
    loader.join(2_000);
    assertTrue(String.valueOf(ended.get()), ended.get() instanceof java.io.InterruptedIOException);
    assertEquals(1, opens.get());
  }

  @Test
  public void channelChange_noCancelAfterTheWait_theNetworkAsBefore() throws Exception {
    limit = 3_000;
    Timeshift t = newTimeshift(10L << 30);
    t.leaveWaitMs = 300;
    TimeshiftDataSource ds = new TimeshiftDataSource(network(), t);
    ds.open(spec(0));
    readFully(ds, 1000);
    t.arm(30);
    readFully(ds, 10_000);
    java.util.concurrent.atomic.AtomicReference<Throwable> ended =
        new java.util.concurrent.atomic.AtomicReference<>();
    Thread loader = readOnItsOwn(ds, ended);
    Thread.sleep(300);
    t.release();
    long until = System.currentTimeMillis() + 3_000;
    while (opens.get() < 2 && System.currentTimeMillis() < until) Thread.sleep(10);
    assertEquals("reconnects once the wait is over", 2, opens.get());
    loader.interrupt();
    loader.join(2_000);
  }

  /**
   * A reopen the provider keeps refusing, tried again and again as LiveReconnectDataSource does
   * (a wait, then a request). [asked] counts the requests.
   */
  static final class RefusedReopen implements DataSource {
    private final AtomicInteger asked;

    RefusedReopen(AtomicInteger asked) {
      this.asked = asked;
    }

    @Override
    public void addTransferListener(@NonNull TransferListener transferListener) {}

    @Override
    public long open(@NonNull DataSpec spec) throws IOException {
      for (int i = 0; i < 40; i++) {
        try {
          Thread.sleep(100);
        } catch (InterruptedException e) {
          Thread.currentThread().interrupt();
          throw new java.io.InterruptedIOException();
        }
        asked.incrementAndGet();
      }
      throw new IOException("refused");
    }

    @Override
    public int read(@NonNull byte[] buffer, int offset, int length) throws IOException {
      throw new IOException("not open");
    }

    @Nullable
    @Override
    public Uri getUri() {
      return LIVE;
    }

    @NonNull
    @Override
    public Map<String, List<String>> getResponseHeaders() {
      return Collections.emptyMap();
    }

    @Override
    public void close() {}
  }

  @Test
  public void channelChange_whileTheWriterReopens_theOldChannelIsNoLongerAsked() throws Exception {
    // GitHub #68 (Preview on highlight + Live pause): the provider cut the copy's connection, the
    // writer reopened it with LiveReconnectDataSource's tries (~10 s of waits and requests), and
    // a channel change didn't stop it: it kept asking for the channel the viewer had left, which
    // on a one-connection account cut the new one. The streams froze while flicking.
    AtomicInteger asked = new AtomicInteger();
    Timeshift t = new Timeshift(cache, () -> new RefusedReopen(asked), null);
    t.usableOverride = 10L << 30;
    t.worker = Runnable::run;
    timeshift = t;
    endAfter = 3_000; // the provider closes the first connection after ~560 KB
    TimeshiftDataSource ds = new TimeshiftDataSource(network(), t);
    ds.open(spec(0));
    readFully(ds, 1000);
    assertEquals(null, t.arm(30));
    readFully(ds, 10_000); // takes over; the writer reads to the server's close, then reopens
    long until = System.currentTimeMillis() + 5_000;
    while (asked.get() < 2 && System.currentTimeMillis() < until) Thread.sleep(10);
    assertTrue("the writer reopens: " + asked.get(), asked.get() >= 2);
    t.release(); // the viewer moved on to another channel
    Thread.sleep(150);
    int after = asked.get();
    Thread.sleep(800);
    assertEquals("no more requests for the channel left", after, asked.get());
  }

  @Test
  public void takesOverTheOpenConnection_bytesCarryOnWithoutAGap() throws Exception {
    Timeshift t = newTimeshift(10L << 30);
    TimeshiftDataSource ds = new TimeshiftDataSource(network(), t);
    ds.open(spec(0));
    byte[] a = readFully(ds, 100_000);
    assertFalse(t.isActive());
    assertEquals(null, t.arm(30));
    byte[] b = readFully(ds, 400_000);
    assertTrue(t.isActive());
    assertEquals("one connection only", 1, opens.get());
    byte[] all = new byte[500_000];
    System.arraycopy(a, 0, all, 0, a.length);
    System.arraycopy(b, 0, all, a.length, b.length);
    byte[] expected = java.util.Arrays.copyOf(stream(500_000 / TS + 1, 0, 0), 500_000);
    assertArrayEquals(expected, all);
    assertFalse(t.memoryOnly());
  }

  @Test
  public void pause_theWriterKeepsReading_playResumesAtTheSameByte() throws Exception {
    Timeshift t = newTimeshift(10L << 30);
    TimeshiftDataSource ds = new TimeshiftDataSource(network(), t);
    ds.open(spec(0));
    readFully(ds, 10_000);
    t.arm(30);
    byte[] before = readFully(ds, 50_000);
    // "Paused": the player stops reading; the connection doesn't.
    waitForHead(t, 2_000_000);
    byte[] after = readFully(ds, 50_000);
    byte[] expected = stream(110_000 / TS + 1, 0, 0);
    assertArrayEquals(java.util.Arrays.copyOfRange(expected, 10_000, 60_000), before);
    assertArrayEquals(java.util.Arrays.copyOfRange(expected, 60_000, 110_000), after);
    Map<String, Object> state = t.state(0);
    assertTrue((Boolean) state.get("on"));
    assertTrue(((Long) state.get("behindMs")) > 1000);
  }

  @Test
  public void jumpBack_nextLoadStartsAtTheKeyframe_andBackToLive() throws Exception {
    limit = PER_GROUP * 25 * 90; // 90 s arrived
    Timeshift t = newTimeshift(10L << 30);
    TimeshiftDataSource ds = new TimeshiftDataSource(network(), t);
    ds.open(spec(0));
    readFully(ds, 1000);
    t.arm(30);
    readFully(ds, 1000); // the next read hands the connection over
    // The copy starts where the player was (1000 bytes in).
    waitForHead(t, (long) limit * TS - 1000);
    // The player read up to 80 s and holds 2 s ahead of the picture: 78 s on screen.
    readFully(ds, (int) (80L * 25 * PER_GROUP * TS) - 2000);
    long behind = t.jump(-30_000, 2_000);
    assertTrue("behind " + behind, behind >= 41_000 && behind <= 43_000);
    ds.close();
    ds.open(spec(0));
    byte[] first = readFully(ds, TS);
    // The next byte starts the 80 s group: 80 - 2 s held = 78 s on screen; - 30 s = 48 s: the
    // keyframe there (group 1200), not one of the audio packets flagged random access.
    assertEquals(0x47, first[0]);
    assertEquals(0x40, first[1] & 0x40);
    assertEquals(1200 * PER_GROUP, counterAt(first, 12));
    // Far ahead = live: a keyframe ~1 s before the newest byte.
    long live = t.jump(3_600_000, 0);
    assertTrue("live " + live, live <= 2_000);
    ds.close();
    ds.open(spec(0));
    byte[] edge = readFully(ds, TS);
    int group = counterAt(edge, 12) / PER_GROUP;
    assertEquals(0, group % 25);
    assertTrue("group " + group, group >= 25 * 88);
  }

  // Fire TV Cube, LOG-HJ9DVR, 2026-12-29: the picture froze at a spot, a jump of 0 went back to
  // the keyframe before it, and the same 7 s played 259 times.
  @Test
  public void frozenAgain_onToTheKeyframeAfterThePicture() throws Exception {
    limit = PER_GROUP * 25 * 90; // 90 s arrived, a keyframe every second
    Timeshift t = newTimeshift(10L << 30);
    TimeshiftDataSource ds = new TimeshiftDataSource(network(), t);
    ds.open(spec(0));
    readFully(ds, 1000);
    t.arm(30);
    readFully(ds, 1000);
    waitForHead(t, (long) limit * TS - 1000);
    // 78.4 s on screen: read up to 80 s, 1.6 s held ahead of the picture.
    readFully(ds, (int) (80L * 25 * PER_GROUP * TS) - 2000);
    t.jump(0, 1_600);
    ds.close();
    ds.open(spec(0));
    assertEquals(78 * 25 * PER_GROUP, counterAt(readFully(ds, TS), 12));
    // The same picture again, now past it.
    readFully(ds, 80 * 25 * PER_GROUP * TS - 78 * 25 * PER_GROUP * TS - TS);
    long behind = t.jumpPast(1_600);
    assertTrue("behind " + behind, behind >= 10_000 && behind <= 12_000);
    ds.close();
    ds.open(spec(0));
    assertEquals(79 * 25 * PER_GROUP, counterAt(readFully(ds, TS), 12));
    // At the newest keyframe: none after it yet, the copy stays where it is.
    t.jump(3_600_000, 0);
    ds.close();
    ds.open(spec(0));
    readFully(ds, 40 * PER_GROUP * TS);
    assertEquals(-1, t.jumpPast(0));
  }

  @Test
  public void aDroppedConnectionReopensUnderThePlayer() throws Exception {
    endAfter = 2000;
    Timeshift t = newTimeshift(10L << 30);
    TimeshiftDataSource ds = new TimeshiftDataSource(network(), t);
    ds.open(spec(0));
    readFully(ds, TS);
    t.arm(30);
    byte[] rest = readFully(ds, 2500 * TS);
    // The first connection's packets (1..1999), then the second's (counted from 1,000,000).
    assertEquals(1999, counterAt(rest, 1998 * TS + 4)); // packet 1999 = padding
    assertEquals(1_000_000, counterAt(rest, 1999 * TS + 12)); // its packet 0 = video
    assertTrue(opens.get() >= 2);
  }

  @Test
  public void aReopenTheProviderResendsTwelveSecondsOf_isNotCopiedTwice() throws Exception {
    // LOG-7BAVZ6 (phone, Live pause on): our connection dropped, the writer reopened it and the
    // provider's server started 12 s back on the same clock. The copy goes on where it stopped.
    endAfter = 2000; // 500 groups: the first connection's last PCR is at 19.96 s
    DataSource.Factory resending =
        () -> {
          int n = opens.getAndIncrement();
          LiveTs s = new LiveTs(n * 1_000_000, n == 0 ? 0 : 8_000_000L, n == 0 ? endAfter : -1);
          made.add(s);
          return s;
        };
    Timeshift t = new Timeshift(cache, resending, null);
    t.usableOverride = 10L << 30;
    t.worker = Runnable::run;
    timeshift = t;
    TimeshiftDataSource ds = new TimeshiftDataSource(resending, t);
    ds.open(spec(0));
    readFully(ds, TS);
    t.arm(30);
    byte[] rest = readFully(ds, 3000 * TS);
    // The old connection's packets 1..1999, then the new one's: its video (PID 0x100, PCR) only
    // from 20.00 s, its group 300; the resent 8.00..19.96 s never reaches the copy.
    assertEquals(1999, counterAt(rest, 1998 * TS + 4));
    int firstVideo = -1;
    for (int k = 1999; k < 3000; k++) {
      int at = k * TS;
      if (((rest[at + 1] & 0x1F) << 8 | (rest[at + 2] & 0xFF)) == 0x100) {
        firstVideo = k;
        break;
      }
    }
    assertTrue("a video packet after the reopen", firstVideo > 0);
    assertEquals(1_000_000 + 300 * PER_GROUP, counterAt(rest, firstVideo * TS + 12));
    assertTrue(opens.get() >= 2);
  }

  @Test
  public void memoryOnlyWhenStorageIsShort_andTheCapHolds() {
    Timeshift t = newTimeshift(100L * 1024 * 1024); // under the reserve
    assertEquals(null, t.arm(30));
    assertTrue(t.memoryOnly());
    byte[] s = stream(PER_GROUP * 25 * 400, 0, 0); // 400 s, ~7.5 MB
    for (int r = 0; r < 6; r++) {
      for (int at = 0; at < s.length; at += 65536) {
        t.appendForTest(java.util.Arrays.copyOfRange(s, at, Math.min(s.length, at + 65536)),
            Math.min(65536, s.length - at));
      }
    }
    long cap = Math.min(Timeshift.MEMORY_CAP, Runtime.getRuntime().maxMemory() / 8);
    assertTrue("stored " + (t.head() - t.tail()), t.head() - t.tail() <= cap);
    assertTrue(t.tail() > 0);
  }

  @Test
  public void theWindowDropsOldFiles() throws Exception {
    Timeshift t = newTimeshift(10L << 30);
    assertEquals(null, t.arm(1));
    // 100 s of a ~1.6 MB/s stream (~10 files of 16 MB): the first 40 s go.
    byte[] pad = new byte[64 * 1024];
    int groups = 25 * 100;
    for (int g = 0; g < groups; g++) {
      byte[] video = packet(g * PER_GROUP, 0, 0);
      t.appendForTest(video, TS);
      // ~120 KB per 40 ms of padding packets.
      for (int i = 0; i < 1; i++) {
        for (int p = 0; p + TS <= pad.length; p += TS) {
          pad[p] = 0x47;
          pad[p + 1] = 0x1F;
          pad[p + 2] = (byte) 0xFF;
          pad[p + 3] = 0x10;
        }
        t.appendForTest(pad, pad.length - pad.length % TS);
      }
    }
    Map<String, Object> state = t.state(0);
    long available = (Long) state.get("availableMs");
    assertTrue("available " + available, available <= 72_000 && available >= 59_000);
    File ring = new File(cache, "timeshift");
    File[] dirs = ring.listFiles();
    assertNotNull(dirs);
    int files = 0;
    for (File d : dirs) {
      File[] f = d.listFiles();
      if (f != null) files += f.length;
    }
    // 60 s of 1.6 MB/s = 98 MB: 7 files (+ the one being written).
    assertTrue("files " + files, files >= 6 && files <= 8);
  }

  @Test
  public void notMpegTs_staysOnTheNetwork() throws Exception {
    Timeshift t = newTimeshift(10L << 30);
    DataSource.Factory notTs = () -> new LiveTs(0, 0, -1) {
      @Override
      public int read(@NonNull byte[] buffer, int offset, int length) throws IOException {
        int n = super.read(buffer, offset, length);
        if (n > 0) buffer[offset] = 0x1A; // an MKV stream
        return n;
      }
    };
    TimeshiftDataSource ds = new TimeshiftDataSource(notTs, t);
    ds.open(spec(0));
    readFully(ds, 1000);
    t.arm(30);
    readFully(ds, 10_000);
    assertFalse(t.isActive());
  }

  @Test
  public void switchedOff_theReaderGoesBackToTheNetwork() throws Exception {
    Timeshift t = newTimeshift(10L << 30);
    TimeshiftDataSource ds = new TimeshiftDataSource(network(), t);
    ds.open(spec(0));
    readFully(ds, 1000);
    t.arm(30);
    readFully(ds, 10_000);
    t.switchOff();
    byte[] after = readFully(ds, 2 * TS);
    assertEquals(2, opens.get());
    // A new connection from "now": its own first packet somewhere in the next two.
    boolean fromSecond = false;
    for (int i = 0; i + 16 <= after.length; i++) {
      if (after[i] == 0x47 && counterAt(after, i + 12) == 1_000_000) fromSecond = true;
    }
    assertTrue(fromSecond);
  }

  // ------------------------------------------------------------------ storage that crawls

  /** What one call from the main thread took. */
  private static long ms(Runnable r) {
    long from = System.nanoTime();
    r.run();
    return (System.nanoTime() - from) / 1_000_000;
  }

  /** The next storage access takes [ms]; the latch opens when it starts. */
  private static java.util.concurrent.CountDownLatch slowOnce(Timeshift t, long ms) {
    java.util.concurrent.CountDownLatch inside = new java.util.concurrent.CountDownLatch(1);
    AtomicInteger left = new AtomicInteger(1);
    t.beforeDisk = () -> {
      if (left.getAndDecrement() != 1) return;
      inside.countDown();
      try {
        Thread.sleep(ms);
      } catch (InterruptedException e) {
        // A real write doesn't end early for an interrupt either.
        long until = System.currentTimeMillis() + ms;
        while (System.currentTimeMillis() < until) Thread.yield();
        Thread.currentThread().interrupt();
      }
    };
    return inside;
  }

  /** Armed, taken over, [limit] packets arrived. */
  private TimeshiftDataSource playing(Timeshift t) throws Exception {
    TimeshiftDataSource ds = new TimeshiftDataSource(network(), t);
    ds.open(spec(0));
    readFully(ds, TS);
    assertEquals(null, t.arm(30));
    readFully(ds, TS);
    waitForHead(t, (long) (limit - 1) * TS);
    return ds;
  }

  private int ringFiles() {
    File[] dirs = new File(cache, "timeshift").listFiles();
    int n = 0;
    if (dirs != null) {
      for (File d : dirs) {
        File[] f = d.listFiles();
        n += 1 + (f == null ? 0 : f.length);
      }
    }
    return n;
  }

  @Test
  public void aWriteThatTakesSeconds_theMainThreadNeverWaits() throws Exception {
    // Kal-el23 (SHIELD 2017, test build 1437, LOG-8KSTZK, 2026-12-25): "not responding". One
    // write of the copy took 10 s just after the box started; the writer held the lock and the
    // question asked every second waited 6.6 s on the main thread. A jump and Back wait too.
    limit = PER_GROUP * 25 * 30;
    Timeshift t = newTimeshift(10L << 30);
    TimeshiftDataSource ds = playing(t);
    byte[] before = readFully(ds, 100 * TS);
    java.util.concurrent.CountDownLatch inside = slowOnce(t, 2_000);
    limit += 4_000;
    assertTrue(inside.await(5, java.util.concurrent.TimeUnit.SECONDS));
    long asked = ms(() -> t.state(0));
    long jumped = ms(() -> t.jump(-5_000, 0));
    long active = ms(t::isActive);
    assertTrue("state " + asked + " ms, jump " + jumped + " ms, isActive " + active + " ms",
        asked < 300 && jumped < 300 && active < 300);
    // The copy lost nothing: from here on every packet follows the one before.
    waitForHead(t, (long) (limit - 1) * TS);
    t.jump(3_600_000, 0);
    ds.close();
    ds.open(spec(0));
    byte[] edge = readFully(ds, 40 * TS);
    for (int k = 0; k < 40; k += PER_GROUP) {
      assertEquals(counterAt(edge, 12) + k, counterAt(edge, k * TS + 12));
    }
    assertEquals(1, opens.get());
    assertEquals(0x47, before[0]);
  }

  @Test
  public void aWriteThatTakesSeconds_leavingTheChannelDoesNotWait_andTheFilesGo()
      throws Exception {
    limit = 4_000;
    List<Throwable> uncaught = new CopyOnWriteArrayList<>();
    Thread.UncaughtExceptionHandler previous = Thread.getDefaultUncaughtExceptionHandler();
    Thread.setDefaultUncaughtExceptionHandler((thread, e) -> uncaught.add(e));
    try {
      Timeshift t = newTimeshift(10L << 30);
      TimeshiftDataSource ds = playing(t);
      assertTrue("files " + ringFiles(), ringFiles() >= 2);
      java.util.concurrent.CountDownLatch inside = slowOnce(t, 1_500);
      limit += 4_000;
      assertTrue(inside.await(5, java.util.concurrent.TimeUnit.SECONDS));
      long left = ms(t::release);
      assertTrue("release " + left + " ms", left < 300);
      // The player closes its load (Windows doesn't delete a file someone still reads).
      ds.close();
      long until = System.currentTimeMillis() + 5_000;
      while (ringFiles() > 0 && System.currentTimeMillis() < until) Thread.sleep(20);
      assertEquals("the copy's files are gone", 0, ringFiles());
      assertTrue(String.valueOf(uncaught), uncaught.isEmpty());
    } finally {
      Thread.setDefaultUncaughtExceptionHandler(previous);
    }
  }

  @Test
  public void deletingOldBlocksThatTakesSeconds_theMainThreadNeverWaits() throws Exception {
    Timeshift t = newTimeshift(10L << 30);
    assertEquals(null, t.arm(1));
    byte[] pad = new byte[64 * 1024 / TS * TS];
    for (int p = 0; p < pad.length; p += TS) {
      pad[p] = 0x47;
      pad[p + 1] = 0x1F;
      pad[p + 2] = (byte) 0xFF;
      pad[p + 3] = 0x10;
    }
    AtomicInteger deletes = new AtomicInteger();
    java.util.concurrent.atomic.AtomicBoolean done =
        new java.util.concurrent.atomic.AtomicBoolean();
    // 75 s of ~1.6 MB/s: one block of 16 MB is deleted when the window (1 min) is full.
    Thread writer = new Thread(() -> {
      for (int g = 0; g < 25 * 75; g++) {
        long tail = t.tail();
        t.appendForTest(packet(g * PER_GROUP, 0, 0), TS);
        t.appendForTest(pad, pad.length);
        if (t.tail() > tail) deletes.incrementAndGet();
      }
      done.set(true);
    });
    t.beforeDisk = () -> {
      // Only the delete is slow: the writes come from [store], the delete from the trim.
      for (StackTraceElement e : Thread.currentThread().getStackTrace()) {
        if (e.getMethodName().startsWith("trim") || e.getMethodName().startsWith("drop")) {
          try {
            Thread.sleep(1_000);
          } catch (InterruptedException x) {
            Thread.currentThread().interrupt();
          }
          return;
        }
      }
    };
    writer.start();
    long worst = 0;
    while (!done.get()) {
      worst = Math.max(worst, ms(() -> t.state(0)));
      Thread.sleep(5);
    }
    writer.join();
    assertTrue("blocks deleted " + deletes.get(), deletes.get() > 0);
    assertTrue("state waited " + worst + " ms", worst < 300);
  }

  @Test
  public void anOldCopyToDelete_theMainThreadNeverWaits() throws Exception {
    // The same log: 79 files of a copy cut off before the box restarted, deleted on the main
    // thread the moment the first channel played: 6.9 s.
    java.lang.reflect.Field once = Timeshift.class.getDeclaredField("oldRingsCleaned");
    once.setAccessible(true);
    once.setBoolean(null, false);
    File old = new File(new File(cache, "timeshift"), "ring-1-1");
    assertTrue(old.mkdirs());
    for (int i = 0; i < 5; i++) Files.write(new File(old, i + ".ts").toPath(), new byte[10]);
    Timeshift t = new Timeshift(cache, network(), null); // its own thread, as in the app
    t.usableOverride = 10L << 30;
    timeshift = t;
    t.beforeDisk = () -> {
      try {
        Thread.sleep(300);
      } catch (InterruptedException e) {
        Thread.currentThread().interrupt();
      }
    };
    TimeshiftDataSource ds = new TimeshiftDataSource(network(), t);
    ds.open(spec(0));
    readFully(ds, TS);
    long armed = ms(() -> assertEquals(null, t.arm(30)));
    long asked = ms(() -> t.state(0));
    assertTrue("arm " + armed + " ms, state " + asked + " ms", armed < 300 && asked < 300);
    // The channel plays on meanwhile; the copy takes over once the old one is gone.
    long until = System.currentTimeMillis() + 10_000;
    while (!t.isActive() && System.currentTimeMillis() < until) readFully(ds, TS);
    assertTrue("the copy starts by itself", t.isActive());
    assertFalse(old.exists());
    assertEquals(1, opens.get());
  }

  @Test
  public void leftWhileTheOldCopyIsDeleted_nothingStarts() throws Exception {
    java.util.concurrent.atomic.AtomicReference<Runnable> later =
        new java.util.concurrent.atomic.AtomicReference<>();
    Timeshift t = newTimeshift(10L << 30);
    t.worker = later::set;
    assertEquals(null, t.arm(30));
    assertEquals("asked twice, prepared once", null, t.arm(30));
    assertFalse(t.isArmed());
    t.release();
    later.get().run();
    assertFalse(t.isArmed());
    assertEquals(0, ringFiles());
  }

  @Test
  public void aWriteThatTakesSeconds_isNotADeadConnection() throws Exception {
    // Nothing new in the copy for more than 5 s because storage is busy: the connection is fine,
    // a load that starts meanwhile must not ask the provider again.
    limit = 4_000;
    Timeshift t = newTimeshift(10L << 30);
    TimeshiftDataSource ds = playing(t);
    readFully(ds, (limit - 2) * TS); // at the head
    java.util.concurrent.CountDownLatch inside = slowOnce(t, 1_000);
    limit += 400;
    assertTrue(inside.await(5, java.util.concurrent.TimeUnit.SECONDS));
    t.clock = () -> System.currentTimeMillis() + 10_000;
    ds.close();
    ds.open(spec(0));
    readFully(ds, 100 * TS);
    assertEquals("one connection", 1, opens.get());
  }

  @Test
  public void storageRefusesAWrite_theRestStaysInMemory_nothingMissing() throws Exception {
    limit = 8_000;
    Timeshift t = newTimeshift(10L << 30);
    AtomicInteger writes = new AtomicInteger();
    t.beforeDisk = () -> {
      if (writes.incrementAndGet() == 5) throw new IOException("No space left on device");
    };
    TimeshiftDataSource ds = new TimeshiftDataSource(network(), t);
    ds.open(spec(0));
    readFully(ds, TS);
    t.arm(30);
    byte[] rest = readFully(ds, 7_000 * TS);
    assertArrayEquals(
        java.util.Arrays.copyOfRange(stream(7_001, 0, 0), TS, 7_001 * TS), rest);
    assertTrue(t.memoryOnly());
  }

  @Test
  public void theCacheIsClearedDuringAWrite_theBytesBeingWrittenStay() throws Exception {
    limit = 4_000;
    Timeshift t = newTimeshift(10L << 30);
    TimeshiftDataSource ds = playing(t);
    readFully(ds, (limit - 2) * TS); // at the head
    java.util.concurrent.CountDownLatch inside = slowOnce(t, 500);
    limit += 2_000;
    assertTrue(inside.await(5, java.util.concurrent.TimeUnit.SECONDS));
    t.loseNewestForTest();
    byte[] rest = readFully(ds, 1_900 * TS);
    assertArrayEquals(
        java.util.Arrays.copyOfRange(stream(5_900, 0, 0), 4_000 * TS, 5_900 * TS), rest);
    assertTrue(t.memoryOnly());
  }

  // ------------------------------------------------------------------ Send log: who waited for what

  @Test
  public void state_saysHowLongItWaitedForTheWriter() throws Exception {
    Timeshift t = newTimeshift(10L << 30);
    assertEquals(null, t.arm(30));
    java.util.concurrent.CountDownLatch writing = slowOnce(t, 200);
    Thread writer = new Thread(() -> t.appendForTest(packet(0, 0, 0), TS));
    writer.start();
    writing.await();
    assertTrue("not in the way", (long) t.state(0).get("waitedMs") < 100);
    writer.join();
    Map<String, Object> m = t.state(0);
    assertTrue("the write " + m, (long) m.get("heldMs") >= 150);

    Map<String, Object> next = timeshift.state(0);
    assertTrue("nobody in the way " + next, (long) next.get("waitedMs") < 50);
    assertEquals("only since the last question", 0L, next.get("heldMs"));
  }

  @Test
  public void arm_saysWhatItDeletedOfAnEarlierRun() throws Exception {
    java.lang.reflect.Field once = Timeshift.class.getDeclaredField("oldRingsCleaned");
    once.setAccessible(true);
    once.setBoolean(null, false);
    File old = new File(new File(cache, "timeshift"), "ring-1-1");
    assertTrue(old.mkdirs());
    for (int i = 0; i < 3; i++) Files.write(new File(old, i + ".ts").toPath(), new byte[10]);
    timeshift = new Timeshift(cache, () -> null, null);
    timeshift.usableOverride = 4L * 1024 * 1024 * 1024;
    timeshift.worker = Runnable::run;
    assertEquals(null, timeshift.arm(30));
    assertFalse("deleted before the room is measured, as before", old.exists());
    String cleaned = (String) timeshift.state(0).get("cleaned");
    assertTrue(cleaned, cleaned.matches("3 files in \\d+ ms"));
    assertFalse("said once", timeshift.state(0).containsKey("cleaned"));

    Timeshift next = new Timeshift(cache, () -> null, null);
    next.usableOverride = timeshift.usableOverride;
    next.worker = Runnable::run;
    assertEquals(null, next.arm(30));
    assertFalse("once per run", next.state(0).containsKey("cleaned"));
    next.release();
  }
}
