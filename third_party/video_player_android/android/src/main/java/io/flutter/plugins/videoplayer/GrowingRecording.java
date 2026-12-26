// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only
// VesperTV's own file: GNU GPL v3 with the App Store exception, not BSD (see
// LICENSE-VESPERTV.md in the video_player_android folder).
package io.flutter.plugins.videoplayer;

import android.net.Uri;
import android.util.Log;
import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import androidx.annotation.OptIn;
import androidx.annotation.VisibleForTesting;
import androidx.media3.common.C;
import androidx.media3.common.util.UnstableApi;
import androidx.media3.datasource.BaseDataSource;
import androidx.media3.datasource.DataSpec;
import java.io.Closeable;
import java.io.IOException;
import java.io.InterruptedIOException;
import java.util.Locale;
import java.util.Map;

/**
 * VesperTV: a recording watched from its start while it still records. media3 asks a file for its
 * length once, when it opens it, so playback stopped where the recording was at that moment (a
 * user, 2026-12-24).
 *
 * <p>The app says which file it is with the reserved header {@value #HEADER} and hands in how to
 * read it ({@link Source}: a file on the device or in the network folder). Then:
 *
 * <ul>
 *   <li>{@link Reader} waits at the end for what the recorder writes next; the file only ends once
 *       the recording has.
 *   <li>{@link GrowingTsExtractor} gives the player an end far away, so nothing is prepared again
 *       while the file grows, and finds the place of a skip in the file as it is now.
 *   <li>{@link #availableMs()} is the real length so far (the stream's own clock at the end of the
 *       file, read once a second), which Dart shows.
 * </ul>
 *
 * <p>Recordings are always MPEG-TS (RecorderService). A finished one never comes here.
 */
@OptIn(markerClass = UnstableApi.class)
public final class GrowingRecording {
  static final String TAG = "VesperGrowing";

  /** The file's path as the recorder knows it. Never sent anywhere. */
  static final String HEADER = "X-VesperTV-Recording";

  /** One open file; read at any place, by more than one thread at a time. */
  public interface OpenFile extends Closeable {
    long length() throws IOException;

    /** Bytes read, 0 or less when there is nothing at [position]. */
    int read(long position, @NonNull byte[] buffer, int offset, int length) throws IOException;
  }

  /** The app's side: how to open a recording and whether it still records. */
  public interface Source {
    @NonNull
    OpenFile open(@NonNull String path) throws IOException;

    boolean isRecording(@NonNull String path);
  }

  @Nullable private static volatile Source source;

  public static void setSource(@Nullable Source s) {
    source = s;
  }

  /** The recording [headers] name (taken out of them), or null: any other video. */
  @Nullable
  static GrowingRecording take(@NonNull Map<String, String> headers) {
    String path = headers.remove(HEADER);
    Source s = source;
    return path == null || path.isEmpty() || s == null ? null : new GrowingRecording(s, path);
  }

  private static final int TS_PACKET = 188;
  private static final byte SYNC = 0x47;
  private static final long PCR_MASK = (1L << 33) - 1;
  private static final long NONE = -1;

  /** How often the length is read again. */
  private static final long MEASURE_EVERY_MS = 1_000;
  /** How often a reader at the end looks for more. */
  private static final long WAIT_MS = 200;
  private static final int CHUNK = TS_PACKET * 700;
  /** How far a clock time is looked for (one every 0.1 s at most: 0.6 MB at 50 Mbit/s). */
  private static final long CLOCK_SEARCH_BYTES = 4L * 1024 * 1024;
  /** The file's own rate is taken from this much of its start. */
  private static final long HEAD_BYTES = 4L * 1024 * 1024;
  /** A length that makes the file this much thinner than its start is a clock that jumped. */
  private static final double THINNEST = 20;
  /** A skip lands on the keyframe before it when that is this close, else on the next one. */
  private static final long KEYFRAME_BACK_US = 2_000_000L;
  /** Near the end there may be no next one yet. */
  private static final long NEAR_END_US = 15_000_000L;
  private static final long KEYFRAME_BACK_NEAR_END_US = 10_000_000L;
  private static final long KEYFRAME_SEARCH_BYTES = 24L * 1024 * 1024;

  private final Source app;
  private final String path;

  private final Object fileLock = new Object();
  @Nullable private OpenFile file;
  private volatile boolean opened;
  private volatile boolean released;
  private boolean started;
  private volatile boolean growing = true;
  @Nullable private volatile Thread measuring;

  private volatile long length;
  private volatile long availableUs;
  /** The player read the finished file to its last sample: no more measuring. */
  private volatile boolean readToEnd;

  // Written under measureLock; read by the skip search on the loader thread.
  private final Object measureLock = new Object();
  private volatile long firstPcr = NONE;
  private volatile long firstAt;
  private volatile int clockPid = -1;
  /** Bytes per second at the start of the file; 0 = not known. */
  private volatile double headRate;
  private boolean headRead;
  /** The clock jumped: length and skips go by the file's size. */
  private volatile boolean bySize;
  private long measuredLength = NONE;

  @VisibleForTesting
  GrowingRecording(@NonNull Source app, @NonNull String path) {
    this.app = app;
    this.path = path;
  }

  // ------------------------------------------------------------------ what the player asks

  /** How much of it can be watched now. */
  long availableMs() {
    return availableUs / 1000;
  }

  long availableUs() {
    return availableUs;
  }

  /** False once the recording has ended and {@link #availableMs()} is its whole length. */
  boolean isGrowing() {
    return growing;
  }

  /** Where the last sample ends, once the player has read the finished file to it. */
  void endsAt(long us) {
    synchronized (measureLock) {
      readToEnd = true;
      availableUs = us;
      growing = false;
    }
  }

  /** Any thread; the file is closed on its own thread (a network folder says goodbye). */
  void release() {
    released = true;
    Thread t = measuring;
    if (t != null) t.interrupt();
    if (!opened) return;
    Thread closer = new Thread(this::closeFile, "vesper-recording-close");
    closer.setDaemon(true);
    closer.start();
  }

  // ------------------------------------------------------------------ the file

  private OpenFile file() throws IOException {
    synchronized (fileLock) {
      if (file != null) return file;
      // In this order: [release] then either sees it opened or keeps it shut.
      opened = true;
      if (released) throw new IOException("The recording was closed");
      try {
        file = app.open(path);
      } catch (IOException | RuntimeException e) {
        if (wasInterrupted(e)) throw new InterruptedIOException();
        throw e instanceof IOException ? (IOException) e : new IOException(e);
      }
      return file;
    }
  }

  private void closeFile() {
    synchronized (fileLock) {
      OpenFile f = file;
      file = null;
      if (f == null) return;
      try {
        f.close();
      } catch (IOException | RuntimeException e) {
        Log.w(TAG, "close: " + e.getClass().getSimpleName());
      }
    }
  }

  /** A failed read: the next one opens the file again (a network folder that went away). */
  private IOException failed(@NonNull OpenFile f, @NonNull Exception e) {
    // The player left this place (a skip, the way out): the file is fine.
    if (wasInterrupted(e)) return new InterruptedIOException();
    synchronized (fileLock) {
      if (file == f) closeFile();
    }
    return e instanceof IOException ? (IOException) e : new IOException(e);
  }

  private static boolean wasInterrupted(@NonNull Throwable e) {
    if (Thread.currentThread().isInterrupted()) return true;
    int depth = 0;
    for (Throwable t = e; t != null && depth < 8; t = t.getCause(), depth++) {
      if (t instanceof InterruptedException || t instanceof InterruptedIOException) return true;
    }
    return false;
  }

  private int read(long position, byte[] buffer, int offset, int count) throws IOException {
    OpenFile f = file();
    try {
      return f.read(position, buffer, offset, count);
    } catch (IOException | RuntimeException e) {
      throw failed(f, e);
    }
  }

  private long refreshLength() throws IOException {
    OpenFile f = file();
    try {
      long now = f.length();
      if (now > length) length = now;
    } catch (IOException | RuntimeException e) {
      throw failed(f, e);
    }
    return length;
  }

  /** Fills [buffer] from [position] with up to [count] bytes; what there is. */
  private int readUpTo(long position, byte[] buffer, int count) throws IOException {
    int have = 0;
    while (have < count) {
      int n = read(position + have, buffer, have, count - have);
      if (n <= 0) break;
      have += n;
    }
    return have;
  }

  // ------------------------------------------------------------------ its length

  /** Starts reading the length once a second, until the recording has ended. */
  void start() {
    synchronized (measureLock) {
      if (started || released) return;
      started = true;
      Thread t = new Thread(this::measureLoop, "vesper-recording-length");
      t.setDaemon(true);
      measuring = t;
      t.start();
    }
  }

  private void measureLoop() {
    try {
      while (!released) {
        // Asked first: what it wrote before it ended is then in the length read after.
        boolean on = app.isRecording(path);
        try {
          measure();
          if (!on) {
            growing = false;
            Log.i(TAG, "the recording ended: " + availableMs() / 1000 + " s");
            return;
          }
        } catch (IOException | RuntimeException e) {
          if (released) return;
          Log.w(TAG, "length not read: " + e.getClass().getSimpleName());
          // Gone for good (a network folder switched off): the reader says so to the player.
          if (!on) {
            growing = false;
            return;
          }
        }
        Thread.sleep(MEASURE_EVERY_MS);
      }
    } catch (InterruptedException e) {
      // Released.
    }
  }

  /** Reads the length now: the clock at the end of the file minus the one at its start. */
  void measure() throws IOException {
    synchronized (measureLock) {
      if (readToEnd) return;
      long size = refreshLength();
      if (size == measuredLength) return;
      if (!headRead && !readHead(size)) return;
      long[] last = lastClock(size);
      if (last == null) return;
      measuredLength = size;
      long us = clockUs(last[1]);
      double rate = headRate;
      if (!bySize && rate > 0 && us > 0 && size / (us / 1e6) * THINNEST < rate) {
        bySize = true;
        Log.w(TAG, String.format(Locale.US,
            "the stream's clock jumped (%.0f s for %d MB): going by the file's size",
            us / 1e6, size >> 20));
      }
      if (bySize) us = (long) (size / rate * 1e6);
      // Never shorter than it was: the picture may already be there.
      if (us > availableUs) availableUs = us;
    }
  }

  private long clockUs(long pcr) {
    return ((pcr - firstPcr) & PCR_MASK) * 100 / 9;
  }

  /** The first clock time of the file, whose packets carry it, and the file's rate. */
  private boolean readHead(long size) throws IOException {
    if (firstPcr == NONE) {
      long[] first = nextClock(0, Math.min(size, 2 * HEAD_BYTES), -1);
      if (first == null) return false;
      clockPid = (int) first[2];
      firstAt = first[0];
      firstPcr = first[1];
    }
    // A recording that has just begun: the rate gets better as more of the start is there.
    long to = Math.min(size, firstAt + HEAD_BYTES);
    headRead = size >= to && to == firstAt + HEAD_BYTES;
    long[] last = lastClockBefore(to, firstAt);
    if (last != null) {
      double seconds = clockUs(last[1]) / 1e6;
      if (seconds >= 0.5 && seconds < 600) headRate = (last[0] - firstAt) / seconds;
    }
    return true;
  }

  @Nullable
  private long[] lastClock(long size) throws IOException {
    return lastClockBefore(size, Math.max(firstAt, size - CLOCK_SEARCH_BYTES));
  }

  /** The last clock time in [from, to): {place, clock, PID}. */
  @Nullable
  private long[] lastClockBefore(long to, long from) throws IOException {
    byte[] b = new byte[CHUNK + 2 * TS_PACKET];
    long end = to;
    while (end > from) {
      long start = Math.max(from, end - CHUNK);
      // Two packets more, so one cut by this piece's end is seen whole.
      int n = readUpTo(start, b, (int) Math.min(b.length, to - start));
      long[] found = clockIn(b, n, clockPid, true);
      if (found != null) {
        found[0] += start;
        return found;
      }
      end = start;
    }
    return null;
  }

  /** The first clock time in [from, to) of [pid] (-1 = any): {place, clock, PID}. */
  @Nullable
  private long[] nextClock(long from, long to, int pid) throws IOException {
    byte[] b = new byte[CHUNK + 2 * TS_PACKET];
    for (long start = from; start < to; start += CHUNK) {
      int n = readUpTo(start, b, (int) Math.min(b.length, to - start));
      long[] found = clockIn(b, n, pid, false);
      if (found != null) {
        found[0] += start;
        return found;
      }
      if (n < CHUNK) break;
    }
    return null;
  }

  @Nullable
  private static long[] clockIn(byte[] b, int limit, int pid, boolean last) {
    long[] found = null;
    int i = 0;
    while (i + TS_PACKET <= limit) {
      if (!packetAt(b, i, limit)) {
        i++;
        continue;
      }
      long pcr = pcrOf(b, i);
      int of = pidOf(b, i);
      if (pcr != NONE && (pid < 0 || pid == of)) {
        found = new long[] {i, pcr, of};
        if (!last) return found;
      }
      i += TS_PACKET;
    }
    return found;
  }

  /** A packet starts here: its sync byte, and the next one's when it is there to see. */
  private static boolean packetAt(byte[] b, int at, int limit) {
    if (b[at] != SYNC) return false;
    int next = at + TS_PACKET;
    return next >= limit || b[next] == SYNC;
  }

  private static int pidOf(byte[] b, int at) {
    return ((b[at + 1] & 0x1F) << 8) | (b[at + 2] & 0xFF);
  }

  private static boolean hasAdaptation(byte[] b, int at) {
    return (b[at + 3] & 0x20) != 0 && (b[at + 4] & 0xFF) > 0;
  }

  /** The packet's clock (90 kHz), or NONE. */
  private static long pcrOf(byte[] b, int at) {
    if (!hasAdaptation(b, at) || (b[at + 4] & 0xFF) < 7 || (b[at + 5] & 0x10) == 0) return NONE;
    return (b[at + 6] & 0xFFL) << 25
        | (b[at + 7] & 0xFFL) << 17
        | (b[at + 8] & 0xFFL) << 9
        | (b[at + 9] & 0xFFL) << 1
        | (b[at + 10] & 0xFFL) >> 7;
  }

  /** The first packet of a picture the decoder can start at (marked by most encoders). */
  private static boolean isKeyframe(byte[] b, int at) {
    if ((b[at + 1] & 0x40) == 0 || (b[at + 3] & 0x10) == 0) return false;
    if (!hasAdaptation(b, at) || (b[at + 5] & 0x40) == 0) return false;
    int p = at + 5 + (b[at + 4] & 0xFF);
    return p + 4 <= at + TS_PACKET
        && b[p] == 0
        && b[p + 1] == 0
        && b[p + 2] == 1
        && (b[p + 3] & 0xF0) == 0xE0;
  }

  // ------------------------------------------------------------------ skips

  /** About where [us] is, without reading anything (the player asks on its own thread). */
  long estimate(long us) {
    long all = availableUs;
    long size = length;
    if (us <= 0 || all <= 0 || size <= 0) return 0;
    long at = (long) (size * Math.min(1.0, (double) us / all));
    return Math.max(0, at - at % TS_PACKET);
  }

  /** Where to read from to show [us]. Reads the file: the loader thread. */
  long byteAt(long us) throws IOException {
    measure();
    if (us <= 0 || firstPcr == NONE) return 0;
    if (bySize) return estimate(us);
    long size = length;
    long all = availableUs;
    long low = firstAt;
    long high = size;
    long lowUs = 0;
    long highUs = all;
    for (int step = 0; step < 32 && high - low > CHUNK; step++) {
      long guess = low + (high - low) / 2;
      // Even steps go where a steady bitrate would have it; odd ones halve what is left.
      if ((step & 1) == 0 && highUs > lowUs) {
        double part = (double) (us - lowUs) / (highUs - lowUs);
        guess = low + (long) ((high - low) * Math.max(0.01, Math.min(0.99, part)));
      }
      long[] clock = nextClock(guess, high, clockPid);
      long atUs = clock == null ? 0 : clockUs(clock[1]);
      if (clock == null || atUs > us) {
        high = guess;
        if (clock != null && atUs < highUs) highUs = atUs;
      } else {
        low = clock[0];
        lowUs = atUs;
        if (us - atUs < 250_000) break;
      }
    }
    boolean nearEnd = all - us < NEAR_END_US;
    double rate = size / (all / 1e6);
    return keyframeBefore(low, nearEnd ? KEYFRAME_BACK_NEAR_END_US : KEYFRAME_BACK_US, rate);
  }

  /** The last keyframe up to [backUs] before [at] (included), else [at]. */
  private long keyframeBefore(long at, long backUs, double rate) throws IOException {
    long most = Math.min(KEYFRAME_SEARCH_BYTES, (long) (rate * backUs / 1e6));
    long from = Math.max(0, at - most);
    byte[] b = new byte[CHUNK + 2 * TS_PACKET];
    long to = at + TS_PACKET;
    long end = to;
    while (end > from) {
      long start = Math.max(from, end - CHUNK);
      int n = readUpTo(start, b, (int) Math.min(b.length, to - start));
      long found = NONE;
      int i = 0;
      while (i + TS_PACKET <= n) {
        if (!packetAt(b, i, n)) {
          i++;
          continue;
        }
        if (isKeyframe(b, i)) found = start + i;
        i += TS_PACKET;
      }
      if (found != NONE) return found;
      end = start;
    }
    return at;
  }

  // ------------------------------------------------------------------ reading

  /** The player's data: at the end of a file still being written it waits for more. */
  static final class Reader extends BaseDataSource {
    private final GrowingRecording recording;
    @Nullable private Uri uri;
    private long position;
    private boolean opened;

    Reader(@NonNull GrowingRecording recording) {
      super(/* isNetwork= */ true);
      this.recording = recording;
    }

    @Override
    public long open(@NonNull DataSpec spec) throws IOException {
      uri = spec.uri;
      position = spec.position;
      transferInitializing(spec);
      recording.start();
      recording.refreshLength();
      opened = true;
      transferStarted(spec);
      return C.LENGTH_UNSET;
    }

    @Override
    public int read(@NonNull byte[] buffer, int offset, int count) throws IOException {
      if (count == 0) return 0;
      while (true) {
        long there = recording.length;
        if (position < there) {
          int n = recording.read(position, buffer, offset, (int) Math.min(count, there - position));
          if (n > 0) {
            position += n;
            bytesTransferred(n);
            return n;
          }
        }
        // Asked before the length: what was written until it ended is then in it.
        boolean on = recording.app.isRecording(recording.path);
        if (recording.refreshLength() > position && recording.length > there) continue;
        if (!on) return C.RESULT_END_OF_INPUT;
        try {
          Thread.sleep(WAIT_MS);
        } catch (InterruptedException e) {
          Thread.currentThread().interrupt();
          throw new InterruptedIOException();
        }
      }
    }

    @Nullable
    @Override
    public Uri getUri() {
      return uri;
    }

    @Override
    public void close() {
      uri = null;
      if (opened) {
        opened = false;
        transferEnded();
      }
    }
  }
}
