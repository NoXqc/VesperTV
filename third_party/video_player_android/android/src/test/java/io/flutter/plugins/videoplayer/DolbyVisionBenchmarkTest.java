// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only
// VesperTV's own file: GNU GPL v3 with the App Store exception, not BSD (see
// LICENSE-VESPERTV.md in the video_player_android folder).
package io.flutter.plugins.videoplayer;

import static org.junit.Assert.assertTrue;
import static org.junit.Assume.assumeTrue;

import androidx.annotation.OptIn;
import androidx.media3.common.C;
import androidx.media3.common.util.UnstableApi;
import androidx.media3.datasource.ByteArrayDataSource;
import androidx.media3.datasource.DataSpec;
import androidx.media3.exoplayer.source.SampleQueue;
import androidx.media3.exoplayer.upstream.DefaultAllocator;
import androidx.media3.extractor.DefaultExtractorInput;
import androidx.media3.extractor.Extractor;
import androidx.media3.extractor.ExtractorInput;
import androidx.media3.extractor.ExtractorOutput;
import androidx.media3.extractor.PositionHolder;
import androidx.media3.extractor.SeekMap;
import androidx.media3.extractor.TrackOutput;
import androidx.media3.extractor.mkv.MatroskaExtractor;
import androidx.media3.extractor.text.SubtitleParser;
import java.io.IOException;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;

/**
 * What the conversion costs, into the player's own sample queue: only with {@code VESPER_BENCH} in
 * the environment ({@code BENCH} lines in the output).
 */
@RunWith(RobolectricTestRunner.class)
@OptIn(markerClass = UnstableApi.class)
public class DolbyVisionBenchmarkTest {
  private static final int PICTURES = 240;
  private static final int ROUNDS = 8;

  @Test
  public void timePerGigabyte() throws Exception {
    assumeTrue(System.getenv("VESPER_BENCH") != null);
    byte[] file = film(PICTURES);
    byte[] half = film(PICTURES / 2);
    for (int i = 0; i < 3; i++) {
      report("media3 alone", file, half, false, i);
      report("profile 7 converted", file, half, true, i);
    }
  }

  /** ~100 Mbit/s at 24 pictures a second, a second layer of a tenth of it. */
  private static byte[] film(int pictures) throws IOException {
    return DolbyVisionFilm.of(pictures, 230_000, 23_000, "fel_orig", "fel_rpu", "fix_se_write")
        .mkv();
  }

  private static void report(String what, byte[] file, byte[] half, boolean convert, int run)
      throws Exception {
    read(file, convert);
    long bytes = allocatedBytes();
    long time = System.nanoTime();
    for (int i = 0; i < ROUNDS; i++) read(file, convert);
    time = System.nanoTime() - time;
    bytes = allocatedBytes() - bytes;
    // What starting costs is the same for half the film: the rest is per picture.
    long shorter = allocatedBytes();
    for (int i = 0; i < ROUNDS; i++) read(half, convert);
    shorter = allocatedBytes() - shorter;
    double gigabytes = file.length * (double) ROUNDS / 1e9;
    System.out.printf(
        "BENCH run %d, %-20s %.0f ms per GB, %.2f GB read, %d bytes allocated per picture, %d to start%n",
        run, what, time / 1e6 / gigabytes, gigabytes,
        (bytes - shorter) / ROUNDS / (PICTURES - PICTURES / 2),
        (2 * shorter - bytes) / ROUNDS);
  }

  /** This thread's, from the JVM (tests compile against Android's classes, hence reflection). */
  private static long allocatedBytes() throws Exception {
    Object threads =
        Class.forName("java.lang.management.ManagementFactory")
            .getMethod("getThreadMXBean")
            .invoke(null);
    return (long)
        Class.forName("com.sun.management.ThreadMXBean")
            .getMethod("getThreadAllocatedBytes", long.class)
            .invoke(threads, Thread.currentThread().getId());
  }

  private static void read(byte[] file, boolean convert) throws IOException {
    DolbyVisionProfile7.Status status = new DolbyVisionProfile7.Status();
    Extractor extractor = new MatroskaExtractor(SubtitleParser.Factory.UNSUPPORTED);
    if (convert) {
      Extractor stock = extractor;
      extractor =
          DolbyVisionProfile7.wrap(() -> new Extractor[] {stock}, status, () -> null)
              .createExtractors()[0];
    }
    SampleQueue queue =
        SampleQueue.createWithoutDrm(new DefaultAllocator(true, C.DEFAULT_BUFFER_SEGMENT_SIZE));
    extractor.init(
        new ExtractorOutput() {
          @Override
          public TrackOutput track(int id, int type) {
            return queue;
          }

          @Override
          public void endTracks() {}

          @Override
          public void seekMap(SeekMap seekMap) {}
        });
    ByteArrayDataSource source = new ByteArrayDataSource(file);
    long length = source.open(new DataSpec(android.net.Uri.EMPTY));
    ExtractorInput input = new DefaultExtractorInput(source, 0, length);
    PositionHolder position = new PositionHolder();
    int samples = 0;
    while (extractor.read(input, position) != Extractor.RESULT_END_OF_INPUT) {
      samples = queue.getWriteIndex();
      queue.discardToEnd();
    }
    assertTrue(samples == PICTURES || samples == PICTURES / 2);
    if (convert) assertTrue(status.isConverting() && status.repeated() == 0);
  }
}
