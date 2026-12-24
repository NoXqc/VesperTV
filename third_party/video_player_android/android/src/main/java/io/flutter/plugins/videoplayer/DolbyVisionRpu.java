// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only
// VesperTV's own file: GNU GPL v3 with the App Store exception, not BSD (see
// LICENSE-VESPERTV.md in the video_player_android folder).
//
// The RPU's layout and the values of the conversion come from libdovi (the dolby_vision crate of
// https://github.com/quietvoid/dovi_tool), rewritten here in Java. Its licence:
//
//   MIT License. Copyright (c) 2026 quietvoid
//
//   Permission is hereby granted, free of charge, to any person obtaining a copy of this software
//   and associated documentation files (the "Software"), to deal in the Software without
//   restriction, including without limitation the rights to use, copy, modify, merge, publish,
//   distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the
//   Software is furnished to do so, subject to the following conditions:
//
//   The above copyright notice and this permission notice shall be included in all copies or
//   substantial portions of the Software.
//
//   THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING
//   BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND
//   NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM,
//   DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
//   OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
package io.flutter.plugins.videoplayer;

import androidx.annotation.NonNull;

/**
 * VesperTV: one frame's Dolby Vision metadata (the RPU, HEVC NAL unit type 62) of a Blu-ray film
 * (profile 7) rewritten as profile 8.1, as libdovi's "mode 2" does it:
 *
 * <ul>
 *   <li>the header says there is no second layer;
 *   <li>the second layer's own numbers (NLQ) are left out;
 *   <li>a film whose second layer carries picture data (FEL) loses its reshaping curves too: they
 *       were made for both layers together. An empty second layer (MEL) keeps them;
 *   <li>the colour matrices become profile 8.1's (the HDR10 base layer's);
 *   <li>everything else, bit for bit: brightness per scene, trims, active area.
 * </ul>
 *
 * <p>No allocation after the constructor; one instance per track, one thread. Anything it can't
 * read (a wrong checksum, another profile, a value the format doesn't allow) is {@link
 * #UNREADABLE}, never a half-made RPU.
 */
final class DolbyVisionRpu {
  static final int UNREADABLE = -1;

  /** RPUs are 150-400 bytes, up to about 1 KB with every trim. */
  static final int MAX_BYTES = 8192;

  private static final int PREFIX = 0x19;
  private static final int FINAL_BYTE = 0x80;
  private static final int COMPONENTS = 3;

  /** ycc_to_rgb (9 x 16 bits), its offsets (3 x 32), rgb_to_lms (9 x 16): profile 8.1's. */
  private static final int[] YCC_TO_RGB = {
    9574, 0, 13802, 9574, -1540, -5348, 9574, 17610, 0
  };

  private static final int[] YCC_TO_RGB_OFFSET = {16777216, 134217728, 134217728};
  private static final int[] RGB_TO_LMS = {7222, 8771, 390, 2654, 12430, 1300, 0, 422, 15962};
  private static final int MATRIX_BITS = 9 * 16 + 3 * 32 + 9 * 16;

  private static final int[] CRC_TABLE = crcTable();

  /** The last {@link #convert}'s NAL unit, header (7C 01) included. */
  final byte[] out = new byte[2 + 2 * MAX_BYTES];

  /** The RPU without its emulation prevention bytes, and the new one before it gets them. */
  private final byte[] in = new byte[MAX_BYTES];

  private final byte[] made = new byte[MAX_BYTES + 64];

  /** Reading: the next bit, where the data ends, and whether something didn't fit the format. */
  private int pos;

  private int end;
  private boolean bad;

  /** Writing: the next bit in {@link #made}. */
  private int at;

  private boolean fullLayer;
  private boolean layerKnown;

  /** True when the last RPU read with its own curves had a second layer with picture data. */
  boolean isFullLayer() {
    return fullLayer;
  }

  /** False until an RPU said which kind its second layer is (one can refer to an earlier one). */
  boolean isLayerKnown() {
    return layerKnown;
  }

  /**
   * Converts the RPU NAL unit nal[offset, offset + length), its two header bytes included, into
   * {@link #out}. Returns the new length or {@link #UNREADABLE}.
   */
  int convert(@NonNull byte[] nal, int offset, int length) {
    return convert(nal, offset, length, /* keepCurves= */ false);
  }

  /** [keepCurves]: a full second layer's curves stay (libdovi's older mode 2; tests). */
  int convert(@NonNull byte[] nal, int offset, int length, boolean keepCurves) {
    if (length < 2 + 7 || length - 2 > MAX_BYTES) return UNREADABLE;
    if (nal[offset] != 0x7C || nal[offset + 1] != 0x01) return UNREADABLE;
    int size = unescape(nal, offset + 2, length - 2);
    int last = size;
    while (last > 0 && in[last - 1] == 0) last--;
    int zeroes = size - last;
    // Prefix, at least a byte of data, checksum (4), final byte.
    if (last < 7 || in[0] != PREFIX || (in[last - 1] & 0xFF) != FINAL_BYTE) return UNREADABLE;
    int crcAt = last - 5;
    int crc =
        (in[crcAt] & 0xFF) << 24
            | (in[crcAt + 1] & 0xFF) << 16
            | (in[crcAt + 2] & 0xFF) << 8
            | (in[crcAt + 3] & 0xFF);
    if (crc != crc32(in, 1, crcAt)) return UNREADABLE;

    pos = 8;
    end = crcAt * 8;
    bad = false;
    java.util.Arrays.fill(made, (byte) 0);
    at = 0;
    put(PREFIX, 8);
    if (!rewrite(keepCurves) || bad) return UNREADABLE;

    at = (at + 7) & ~7;
    int bytes = at / 8;
    put(crc32(made, 1, bytes), 32);
    put(FINAL_BYTE, 8);
    return escape(bytes + 5, zeroes);
  }

  /** The header, the curves and the display data. False = not a profile 7 RPU we know. */
  private boolean rewrite(boolean keepCurves) {
    int from = pos;
    if (bits(6) != 2) return false; // rpu_type
    int format = bits(11);
    int profile = bits(4);
    int level = bits(4);
    // Without the sequence info nothing says the bit depths: libdovi refuses it too.
    if (profile != 1 || level != 0 || bits(1) == 0) return false;
    bits(1); // chroma_resampling_explicit_filter_flag
    int coefficientType = bits(2);
    if (coefficientType > 1) return false;
    int denominator = 32;
    if (coefficientType == 0) {
      long d = ue();
      if (d > 23) return false;
      denominator = (int) d;
    }
    bits(2); // vdr_rpu_normalized_idc
    bits(1); // bl_video_full_range_flag
    if ((format & 0x700) != 0) return false;
    if (ue() != 2) return false; // bl_bit_depth_minus8: always 10 bits
    if ((ue() & 0xFF) != 2) return false; // el_bit_depth_minus8, its next bits: ext_mapping_idc
    if (ue() != 4) return false; // vdr_bit_depth_minus8: 12 bits (profile 4 has 14)
    bits(1); // spatial_resampling_filter_flag
    int compression = bits(3);
    int flagsAt = pos;
    boolean secondLayer = bits(1) == 1; // el_spatial_resampling_filter_flag
    boolean noResidual = bits(1) == 1; // disable_residual_flag
    if (!secondLayer || noResidual) return false; // that is what makes it profile 7
    boolean displayData = bits(1) == 1;
    boolean previous = bits(1) == 1;
    if (previous) ue(); // prev_vdr_rpu_id
    if (bad) return false;
    copy(from, flagsAt);
    put(0b01, 2);
    copy(flagsAt + 2, pos);

    // An RPU that repeats an earlier one's curves has none of its own: that one lost them.
    if (!previous && !curves(coefficientType, denominator, keepCurves)) return false;
    if (displayData && !displayData(compression == 1)) return false;

    if (!alignedWithZeroes()) return false;
    if (pos < end) {
      at = (at + 7) & ~7;
      copy(pos, end);
    }
    return !bad;
  }

  private boolean curves(int coefficientType, int denominator, boolean keepCurves) {
    int from = pos;
    ue(); // vdr_rpu_id
    if (ue() != 0 || ue() != 0) return false; // mapping_color_space, mapping_chroma_format_idc
    int idsEnd = pos;
    int pieces0 = pivots();
    int pieces1 = pivots();
    int pieces2 = pivots();
    if (bad || pieces0 == 0 || pieces1 == 0 || pieces2 == 0) return false;
    int pivotsEnd = pos;
    // The second layer's method and range: 0 .. 1023.
    if (bits(3) != 0 || bits(10) + bits(10) != 1023) return false;
    ue(); // num_x_partitions_minus1
    ue(); // num_y_partitions_minus1
    int curvesFrom = pos;
    if (!curve(pieces0, coefficientType, denominator)
        || !curve(pieces1, coefficientType, denominator)
        || !curve(pieces2, coefficientType, denominator)) {
      return false;
    }
    int curvesEnd = pos;
    boolean full = secondLayerHasPicture(coefficientType, denominator);
    if (bad) return false;
    fullLayer = full;
    layerKnown = true;

    copy(from, idsEnd);
    if (!full || keepCurves) {
      copy(idsEnd, pivotsEnd);
      put(0b11, 2); // no partitions: twice ue(0)
      copy(curvesFrom, curvesEnd);
      return true;
    }
    // Coefficients as floating point numbers: never seen, and "1" is written differently.
    if (coefficientType != 0) return false;
    for (int c = 0; c < COMPONENTS; c++) {
      put(1, 1); // num_pivots_minus2: ue(0)
      put(0, 10);
      put(1023, 10);
    }
    put(0b11, 2);
    for (int c = 0; c < COMPONENTS; c++) {
      put(0b110, 3); // polynomial, first order (ue(0) twice), linear_interp_flag 0
      put(1, 1); // the constant: se(0)
      put(0, denominator);
      put(0b010, 3); // the slope: se(1)
      put(0, denominator);
    }
    return true;
  }

  /** One component's pivots; returns its number of pieces, 0 when it can't be right. */
  private int pivots() {
    long count = ue();
    if (bad || count >= 8) return 0;
    skip((int) (count + 2) * 10);
    return (int) count + 1;
  }

  private boolean curve(int pieces, int coefficientType, int denominator) {
    for (int i = 0; i < pieces; i++) {
      long method = ue();
      int numbers;
      if (method == 0) { // a polynomial
        long order = ue(); // minus 1
        if (order > 1) return false;
        // linear_interp_flag: never seen set (libdovi asks for a report).
        if (order == 0 && bits(1) == 1) return false;
        numbers = (int) order + 2;
      } else if (method == 1) { // MMR
        int order = bits(2); // minus 1
        if (order > 2) return false;
        numbers = 1 + (order + 1) * 7;
      } else {
        return false;
      }
      for (int j = 0; j < numbers; j++) {
        if (coefficientType == 0) ue(); // se(): the same bits
        skip(denominator);
      }
      if (bad) return false;
    }
    return true;
  }

  /** Reads the second layer's numbers (NLQ). All at "nothing" = an empty layer (MEL). */
  private boolean secondLayerHasPicture(int coefficientType, int denominator) {
    boolean nothing = true;
    for (int c = 0; c < COMPONENTS; c++) {
      nothing &= bits(10) == 0; // nlq_offset
      // vdr_in_max is 1.0, the slope and the threshold are 0.0.
      for (int n = 0; n < 3; n++) {
        long whole = coefficientType == 0 ? ue() : n == 0 ? 1 : 0;
        int fraction = bits(denominator);
        nothing &= whole == (n == 0 ? 1 : 0) && fraction == 0;
      }
    }
    return !nothing;
  }

  private boolean displayData(boolean compressed) {
    int from = pos;
    if (ue() > 15) return false; // affected_dm_metadata_id
    ue(); // current_dm_metadata_id
    ue(); // scene_refresh_flag
    copy(from, pos);
    if (!compressed) {
      skip(MATRIX_BITS);
      for (int v : YCC_TO_RGB) put(v, 16);
      for (int v : YCC_TO_RGB_OFFSET) put(v, 32);
      for (int v : RGB_TO_LMS) put(v, 16);
      int signal = pos;
      int eotf = bits(16);
      boolean parameters = (bits(16) | bits(16) | bits(32)) != 0;
      if (!parameters && eotf != 0xFFFF) return false;
      int depth = bits(5);
      if (depth < 8 || depth > 16) return false;
      copy(signal, pos);
      skip(2);
      put(0, 2); // signal_color_space: YCbCr
      int rest = pos;
      skip(2 + 2 + 12 + 12 + 10); // chroma format, full range, source min / max PQ, diagonal
      copy(rest, pos);
    }
    if (!blocks()) return false; // CM v2.9
    // CM v4.0, when at least its smallest block fits before the checksum.
    return end - pos < 16 || blocks();
  }

  /** A list of metadata blocks (brightness, trims, active area...), each with its length. */
  private boolean blocks() {
    int from = pos;
    long count = ue();
    copy(from, pos);
    if (!alignedWithZeroes()) return false;
    at = (at + 7) & ~7;
    from = pos;
    for (long i = 0; i < count; i++) {
      long bytes = ue();
      if (bad || bytes > MAX_BYTES) return false;
      skip(8 + (int) bytes * 8);
      if (bad) return false;
    }
    copy(from, pos);
    return true;
  }

  private boolean alignedWithZeroes() {
    int n = (8 - (pos & 7)) & 7;
    return !bad && (n == 0 || bits(n) == 0) && !bad;
  }

  // Reading. Past the end: bad, and zeroes from there on (every loop above stops on it).

  private void skip(int count) {
    if (count > end - pos) {
      bad = true;
      pos = end;
      return;
    }
    pos += count;
  }

  /** The next [count] bits, 0 - 32. */
  private int bits(int count) {
    if (count > end - pos) {
      bad = true;
      pos = end;
      return 0;
    }
    int v = read(pos, count);
    pos += count;
    return v;
  }

  private int read(int from, int count) {
    int v = 0;
    int p = from;
    int left = count;
    while (left > 0) {
      int free = 8 - (p & 7);
      int n = Math.min(free, left);
      v = v << n | (in[p >> 3] & 0xFF) >> (free - n) & (1 << n) - 1;
      p += n;
      left -= n;
    }
    return v;
  }

  /** Exp-Golomb, up to 32 bits. */
  private long ue() {
    int zeroes = 0;
    while (!bad && bits(1) == 0) {
      if (bad || ++zeroes > 32) {
        bad = true;
        return 0;
      }
    }
    if (bad) return 0;
    return (1L << zeroes) - 1 + (bits(zeroes) & 0xFFFFFFFFL);
  }

  // Writing.

  private void put(int value, int count) {
    if (at + count > made.length * 8) {
      bad = true;
      return;
    }
    int left = count;
    while (left > 0) {
      int free = 8 - (at & 7);
      int n = Math.min(free, left);
      int piece = value >> (left - n) & (1 << n) - 1;
      made[at >> 3] |= (byte) (piece << (free - n));
      at += n;
      left -= n;
    }
  }

  private void copy(int from, int to) {
    int p = from;
    while (p < to) {
      int n = Math.min(32, to - p);
      put(read(p, n), n);
      p += n;
    }
  }

  /** nal's payload without its emulation prevention bytes (00 00 03 -> 00 00), into {@link #in}. */
  private int unescape(byte[] nal, int offset, int length) {
    int n = 0;
    int zeroes = 0;
    for (int i = offset; i < offset + length; i++) {
      byte b = nal[i];
      if (zeroes >= 2 && b == 3) {
        zeroes = 0;
        continue;
      }
      in[n++] = b;
      zeroes = b == 0 ? zeroes + 1 : 0;
    }
    return n;
  }

  /** {@link #made} as a NAL unit in {@link #out}: header, emulation prevention, trailing zeroes. */
  private int escape(int bytes, int trailingZeroes) {
    out[0] = 0x7C;
    out[1] = 0x01;
    int n = 2;
    int zeroes = 0;
    int total = bytes + trailingZeroes;
    if (total * 3 / 2 + 4 > out.length) return UNREADABLE;
    for (int i = 0; i < total; i++) {
      byte b = i < bytes ? made[i] : 0;
      if (zeroes >= 2 && b >= 0 && b <= 3) {
        out[n++] = 3;
        zeroes = 0;
      }
      out[n++] = b;
      zeroes = b == 0 ? zeroes + 1 : 0;
    }
    return n;
  }

  /** CRC-32/MPEG-2 of data[from, to). */
  static int crc32(byte[] data, int from, int to) {
    int crc = 0xFFFFFFFF;
    for (int i = from; i < to; i++) {
      crc = crc << 8 ^ CRC_TABLE[(crc >>> 24 ^ data[i]) & 0xFF];
    }
    return crc;
  }

  private static int[] crcTable() {
    int[] table = new int[256];
    for (int i = 0; i < 256; i++) {
      int c = i << 24;
      for (int k = 0; k < 8; k++) c = c < 0 ? c << 1 ^ 0x04C11DB7 : c << 1;
      table[i] = c;
    }
    return table;
  }
}
