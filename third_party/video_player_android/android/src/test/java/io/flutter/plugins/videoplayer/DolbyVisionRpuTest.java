// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only
// VesperTV's own file: GNU GPL v3 with the App Store exception, not BSD (see
// LICENSE-VESPERTV.md in the video_player_android folder).
package io.flutter.plugins.videoplayer;

import static org.junit.Assert.assertArrayEquals;
import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertNotEquals;
import static org.junit.Assert.assertTrue;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.Random;
import org.junit.Test;

/** The RPUs are libdovi's own test files (src/test/resources/dovi). */
public class DolbyVisionRpuTest {
  static byte[] file(String name) throws IOException {
    try (InputStream in = DolbyVisionRpuTest.class.getResourceAsStream("/dovi/" + name + ".bin")) {
      ByteArrayOutputStream out = new ByteArrayOutputStream();
      byte[] buffer = new byte[4096];
      for (int n; (n = in.read(buffer)) > 0; ) out.write(buffer, 0, n);
      return out.toByteArray();
    }
  }

  /** The file as the NAL unit a film carries: 7C 01 in place of its start code. */
  static byte[] nal(String name) throws IOException {
    byte[] file = file(name);
    byte[] nal = new byte[file.length - 2];
    nal[0] = 0x7C;
    nal[1] = 0x01;
    System.arraycopy(file, 4, nal, 2, file.length - 4);
    return nal;
  }

  static byte[] converted(byte[] nal, boolean keepCurves) {
    DolbyVisionRpu rpu = new DolbyVisionRpu();
    int n = rpu.convert(nal, 0, nal.length, keepCurves);
    return n == DolbyVisionRpu.UNREADABLE ? null : Arrays.copyOf(rpu.out, n);
  }

  // Against libdovi's own results.

  @Test
  public void anEmptySecondLayerComesOutAsLibdoviMakesIt() throws IOException {
    DolbyVisionRpu rpu = new DolbyVisionRpu();
    byte[] nal = nal("mel_orig");
    int n = rpu.convert(nal, 0, nal.length);
    assertArrayEquals(nal("mel_to_81"), Arrays.copyOf(rpu.out, n));
    assertTrue(rpu.isLayerKnown());
    assertFalse(rpu.isFullLayer());
  }

  @Test
  public void aFullSecondLayerWithItsCurvesKeptComesOutAsLibdoviMakesIt() throws IOException {
    // libdovi's file went through "to MEL" first, which is why its curves are still there.
    assertArrayEquals(nal("fel_to_81"), converted(nal("fel_orig"), true));
  }

  /**
   * libdovi's mode 2 on the film itself also empties the curves. The parts of that result are in
   * its files: mel_to_81's header and curves (they are the empty ones), fel_to_81's display data.
   */
  @Test
  public void aFullSecondLayerLosesItsCurves() throws IOException {
    String empty = bitsOf(nal("mel_to_81"));
    String full = bitsOf(nal("fel_to_81"));
    StringBuilder expected = new StringBuilder(empty.substring(0, 295));
    expected.append(full, 1744, 2261); // display data up to the number of blocks
    zeroesToByte(expected);
    expected.append(full, 2264, 2607); // the blocks, from their byte
    zeroesToByte(expected);
    byte[] body = new byte[expected.length() / 8];
    for (int i = 0; i < expected.length(); i++) {
      if (expected.charAt(i) == '1') body[i / 8] |= (byte) (0x80 >> (i % 8));
    }
    DolbyVisionRpu rpu = new DolbyVisionRpu();
    byte[] nal = nal("fel_orig");
    int n = rpu.convert(nal, 0, nal.length);
    assertTrue(rpu.isFullLayer());
    assertArrayEquals(withChecksum(body), Arrays.copyOf(rpu.out, n));
  }

  /** A film whose full layer has straight curves: emptying them must change nothing. */
  @Test
  public void straightCurvesAreAlreadyTheEmptyOnes() throws IOException {
    byte[] nal = nal("trailing_bytes_rpu");
    assertArrayEquals(converted(nal, true), converted(nal, false));
  }

  // Everything else stays, read back by a reader of its own.

  @Test
  public void onlyTheSecondLayerAndTheMatricesChange() throws IOException {
    for (String name :
        new String[] {
          "fel_orig", "fel_rpu", "mel_orig", "mel_rpu", "eof_rpu", "trailing_bytes_rpu",
          "fix_se_write", "poly_coef_int_logic", "mel_variable_l8_length13", "data_before_crc32"
        }) {
      Rpu before = new Rpu(nal(name));
      Rpu after = new Rpu(converted(nal(name), false));
      assertTrue(name, before.checksumRight && after.checksumRight);
      assertEquals(name, "el=1 noResidual=0", before.flags);
      assertEquals(name, "el=0 noResidual=1", after.flags);
      assertEquals(name, before.header, after.header);
      assertEquals(name, before.mel ? before.curves : EMPTY_CURVES, after.curves);
      assertEquals(name, before.ids, after.ids);
      assertEquals(name, MATRICES_81, after.matrices);
      assertEquals(name, before.signal, after.signal);
      assertEquals(name, before.blocks, after.blocks);
      assertEquals(name, before.trailingZeroes, after.trailingZeroes);
    }
    // The two with version 4 trims have both lists.
    assertEquals(2, new Rpu(converted(nal("data_before_crc32"), false)).lists);
    assertEquals(2, new Rpu(converted(nal("mel_variable_l8_length13"), false)).lists);
  }

  @Test
  public void anRpuThatRepeatsEarlierCurvesHasNone() throws IOException {
    // mel_orig's header with use_prev_vdr_rpu_flag and an id, then its display data.
    String bits = bitsOf(nal("mel_orig"));
    StringBuilder b = new StringBuilder(bits.substring(0, 67));
    b.append('1').append("00101"); // the flag, ue(4)
    int display = new Rpu(nal("mel_orig")).displayAt;
    int count = new Rpu(nal("mel_orig")).blocksCountEnd;
    b.append(bits, display, count);
    zeroesToByte(b);
    b.append(bits, (count + 7) / 8 * 8, new Rpu(nal("mel_orig")).end);
    zeroesToByte(b);
    byte[] body = new byte[b.length() / 8];
    for (int i = 0; i < b.length(); i++) {
      if (b.charAt(i) == '1') body[i / 8] |= (byte) (0x80 >> (i % 8));
    }
    DolbyVisionRpu rpu = new DolbyVisionRpu();
    byte[] nal = withChecksum(body);
    int n = rpu.convert(nal, 0, nal.length);
    assertNotEquals(DolbyVisionRpu.UNREADABLE, n);
    assertFalse(rpu.isLayerKnown());
    Rpu after = new Rpu(Arrays.copyOf(rpu.out, n));
    assertEquals("el=0 noResidual=1", after.flags);
    assertEquals("4", after.previous);
    assertEquals(MATRICES_81, after.matrices);
    assertEquals(new Rpu(nal("mel_orig")).blocks, after.blocks);
  }

  // What it won't touch.

  @Test
  public void otherProfilesAreNotRead() throws IOException {
    for (String name : new String[] {"profile4", "profile5", "profile8", "profile84", "fel_to_81"}) {
      assertEquals(name, null, converted(nal(name), false));
    }
  }

  @Test
  public void aDamagedOneIsNotRead() throws IOException {
    for (String name : new String[] {"fel_orig", "mel_orig", "mel_variable_l8_length13"}) {
      byte[] nal = nal(name);
      DolbyVisionRpu rpu = new DolbyVisionRpu();
      for (int i = 0; i < nal.length; i++) {
        for (int bit = 0; bit < 8; bit++) {
          byte[] bad = nal.clone();
          bad[i] ^= (byte) (1 << bit);
          assertEquals(name + " " + i, DolbyVisionRpu.UNREADABLE, rpu.convert(bad, 0, bad.length));
        }
      }
      for (int n = 0; n < nal.length; n++) {
        assertEquals(name + " cut at " + n, DolbyVisionRpu.UNREADABLE, rpu.convert(nal, 0, n));
      }
    }
    DolbyVisionRpu rpu = new DolbyVisionRpu();
    assertEquals(DolbyVisionRpu.UNREADABLE, rpu.convert(new byte[20000], 0, 20000));
    byte[] ones = new byte[2 + DolbyVisionRpu.MAX_BYTES];
    Arrays.fill(ones, (byte) 0xFF);
    assertEquals(DolbyVisionRpu.UNREADABLE, rpu.convert(ones, 0, ones.length));
  }

  /** Wrong values under a right checksum: refused or converted, never an exception or a hang. */
  @Test
  public void nonsenseWithARightChecksumNeverThrows() throws IOException {
    Random random = new Random(7);
    DolbyVisionRpu rpu = new DolbyVisionRpu();
    int read = 0;
    for (String name : new String[] {"fel_orig", "mel_orig", "mel_variable_l8_length13"}) {
      byte[] raw = unescaped(nal(name));
      for (int round = 0; round < 40000; round++) {
        byte[] body = Arrays.copyOf(raw, raw.length - 5);
        int changes = 1 + random.nextInt(4);
        for (int i = 0; i < changes; i++) {
          int at = 1 + random.nextInt(body.length - 1);
          body[at] = random.nextBoolean() ? (byte) random.nextInt(256) : 0;
        }
        if (random.nextInt(10) == 0) body = Arrays.copyOf(body, 2 + random.nextInt(body.length));
        byte[] nal = withChecksum(body);
        int n = rpu.convert(nal, 0, nal.length);
        if (n != DolbyVisionRpu.UNREADABLE) {
          read++;
          assertTrue(n > 7 && n <= rpu.out.length);
          assertNoStartCode(rpu.out, n);
        }
      }
    }
    assertTrue("the changes reached the reader: " + read, read > 1000);
  }

  @Test
  public void theNalUnitMayLieAnywhereInItsBuffer() throws IOException {
    byte[] nal = nal("fel_orig");
    byte[] buffer = new byte[nal.length + 100];
    Arrays.fill(buffer, (byte) 0x55);
    System.arraycopy(nal, 0, buffer, 37, nal.length);
    DolbyVisionRpu rpu = new DolbyVisionRpu();
    int n = rpu.convert(buffer, 37, nal.length);
    assertArrayEquals(converted(nal, false), Arrays.copyOf(rpu.out, n));
    // And one after the other through the same converter: nothing of the first stays.
    byte[] mel = nal("mel_orig");
    n = rpu.convert(mel, 0, mel.length);
    assertArrayEquals(nal("mel_to_81"), Arrays.copyOf(rpu.out, n));
  }

  // Helpers.

  private static void assertNoStartCode(byte[] nal, int length) {
    for (int i = 2; i + 2 < length; i++) {
      assertFalse(nal[i] == 0 && nal[i + 1] == 0 && nal[i + 2] >= 0 && nal[i + 2] < 3
          && i + 3 < length);
    }
  }

  static byte[] unescaped(byte[] nal) {
    ByteArrayOutputStream out = new ByteArrayOutputStream();
    int zeroes = 0;
    for (int i = 2; i < nal.length; i++) {
      if (zeroes >= 2 && nal[i] == 3) {
        zeroes = 0;
        continue;
      }
      out.write(nal[i]);
      zeroes = nal[i] == 0 ? zeroes + 1 : 0;
    }
    return out.toByteArray();
  }

  private static String bitsOf(byte[] nal) {
    StringBuilder b = new StringBuilder();
    for (byte v : unescaped(nal)) {
      for (int i = 7; i >= 0; i--) b.append((v >> i & 1) == 1 ? '1' : '0');
    }
    return b.toString();
  }

  private static void zeroesToByte(StringBuilder b) {
    while (b.length() % 8 != 0) b.append('0');
  }

  /** An RPU's bytes as a NAL unit: checksum (bit by bit here), final byte, emulation bytes. */
  static byte[] withChecksum(byte[] body) {
    byte[] raw = Arrays.copyOf(body, body.length + 5);
    int crc = checksum(body);
    for (int i = 0; i < 4; i++) raw[body.length + i] = (byte) (crc >>> (24 - 8 * i));
    raw[body.length + 4] = (byte) 0x80;
    ByteArrayOutputStream out = new ByteArrayOutputStream();
    out.write(0x7C);
    out.write(0x01);
    int zeroes = 0;
    for (byte b : raw) {
      if (zeroes >= 2 && b >= 0 && b <= 3) {
        out.write(3);
        zeroes = 0;
      }
      out.write(b);
      zeroes = b == 0 ? zeroes + 1 : 0;
    }
    return out.toByteArray();
  }

  private static int checksum(byte[] body) {
    int crc = -1;
    for (int i = 1; i < body.length; i++) {
      for (int bit = 7; bit >= 0; bit--) {
        boolean one = (crc < 0) != ((body[i] >> bit & 1) == 1);
        crc = crc << 1 ^ (one ? 0x04C11DB7 : 0);
      }
    }
    return crc;
  }

  private static final String EMPTY_CURVES =
      "[0, 1023][0, 1023][0, 1023] poly1 0+0 1+0 poly1 0+0 1+0 poly1 0+0 1+0";
  private static final String MATRICES_81 =
      "[9574, 0, 13802, 9574, -1540, -5348, 9574, 17610, 0][16777216, 134217728, 134217728]"
          + "[7222, 8771, 390, 2654, 12430, 1300, 0, 422, 15962] colour 0";

  /** A plain reader of an RPU, written apart from the converter, for what the tests compare. */
  static final class Rpu {
    private final String bits;
    private int p = 8;
    final boolean checksumRight;
    final int trailingZeroes;
    int end;
    String header;
    String flags;
    String previous = "";
    String ids = "";
    String curves = "";
    boolean mel;
    int displayAt;
    int blocksCountEnd = -1;
    String matrices = "";
    String signal = "";
    String blocks = "";
    int lists;

    Rpu(byte[] nal) {
      bits = bitsOf(nal);
      byte[] raw = unescaped(nal);
      int last = raw.length;
      while (raw[last - 1] == 0) last--;
      trailingZeroes = raw.length - last;
      byte[] body = Arrays.copyOf(raw, last - 5);
      int crc = 0;
      for (int i = 0; i < 4; i++) crc = crc << 8 | raw[last - 5 + i] & 0xFF;
      checksumRight = crc == checksum(body) && (raw[last - 1] & 0xFF) == 0x80;
      end = body.length * 8;
      read();
    }

    private void read() {
      header = "type " + u(6) + " format " + u(11) + " profile " + u(4) + "." + u(4) + " info " + u(1)
          + " filter " + u(1) + " coefficients " + u(2) + "/" + ue() + " normalized " + u(2)
          + " range " + u(1) + " depths " + ue() + " " + ue() + " " + ue() + " resampling " + u(1)
          + " reserved " + u(3);
      flags = "el=" + u(1) + " noResidual=" + u(1);
      boolean seven = flags.endsWith("0");
      boolean display = u(1) == 1;
      if (u(1) == 1) previous = "" + ue();
      if (previous.isEmpty()) {
        ids = ue() + " " + ue() + " " + ue();
        int[] pieces = new int[3];
        StringBuilder c = new StringBuilder();
        for (int i = 0; i < 3; i++) {
          long[] pivots = new long[(int) ue() + 2];
          for (int k = 0; k < pivots.length; k++) pivots[k] = u(10);
          pieces[i] = pivots.length - 1;
          c.append(Arrays.toString(pivots));
        }
        if (seven) assertEquals("0 0 1023", u(3) + " " + u(10) + " " + u(10));
        assertEquals("0 0", ue() + " " + ue());
        for (int i = 0; i < 3; i++) {
          for (int k = 0; k < pieces[i]; k++) {
            boolean mmr = ue() == 1;
            long order = (mmr ? u(2) : ue()) + 1;
            c.append(mmr ? " mmr" : " poly").append(order);
            if (!mmr && order == 1) assertEquals(0, u(1));
            for (int j = 0; j < (mmr ? 1 + 7 * order : 1 + order); j++) {
              c.append(' ').append(se()).append('+').append(u(23));
            }
          }
        }
        curves = c.toString();
        if (seven) {
          StringBuilder layer = new StringBuilder();
          for (int i = 0; i < 3; i++) {
            layer.append(u(10));
            for (int k = 0; k < 3; k++) layer.append(' ').append(ue()).append(' ').append(u(23));
            layer.append(';');
          }
          mel = layer.toString().equals("0 1 0 0 0 0 0;0 1 0 0 0 0 0;0 1 0 0 0 0 0;");
        }
      }
      displayAt = p;
      if (!display) return;
      signal = ue() + " " + ue() + " " + ue();
      matrices = shorts(9) + "[" + u(32) + ", " + u(32) + ", " + u(32) + "]" + shorts(9);
      signal += " eotf " + u(16) + " " + u(16) + " " + u(16) + " " + u(32) + " depth " + u(5);
      matrices += " colour " + u(2);
      signal += " " + u(2) + " " + u(2) + " pq " + u(12) + " " + u(12) + " diagonal " + u(10);
      list();
      if (end - p >= 16) list();
      while (p % 8 != 0) assertEquals(0, u(1));
      assertEquals(end, p);
    }

    private void list() {
      lists++;
      long count = ue();
      if (blocksCountEnd < 0) blocksCountEnd = p;
      while (p % 8 != 0) assertEquals(0, u(1));
      List<String> all = new ArrayList<>();
      for (int i = 0; i < count; i++) {
        int bytes = (int) ue();
        all.add("L" + u(8) + ":" + bits.substring(p, p + bytes * 8));
        p += bytes * 8;
      }
      blocks += all;
    }

    private String shorts(int n) {
      short[] v = new short[n];
      for (int i = 0; i < n; i++) v[i] = (short) u(16);
      return Arrays.toString(v);
    }

    private long u(int n) {
      long v = Long.parseLong(bits.substring(p, p + n), 2);
      p += n;
      return v;
    }

    private long ue() {
      int zeroes = 0;
      while (u(1) == 0) zeroes++;
      return (1L << zeroes) - 1 + (zeroes == 0 ? 0 : u(zeroes));
    }

    private long se() {
      long k = ue();
      return k % 2 == 1 ? (k + 1) / 2 : -(k / 2);
    }
  }
}
