// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only
// VesperTV's own file: GNU GPL v3 with the App Store exception, not BSD (see
// LICENSE-VESPERTV.md in the video_player_android folder).
package io.flutter.plugins.videoplayer;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.Random;

/**
 * A small film for the tests: an HEVC Main 10 track whose configuration comes from x265, pictures
 * of made-up slice bytes, and Dolby Vision data from libdovi's files; written as MKV or MP4 with
 * the Dolby Vision record a Blu-ray copy has.
 */
final class DolbyVisionFilm {
  static final int AUD = 35;
  static final int KEYFRAME = 20;
  static final int PICTURE = 1;
  static final int RPU = 62;
  static final int SECOND_LAYER = 63;

  /** A keyframe every this many pictures; one MKV cluster each. */
  static final int GROUP = 12;

  static final int FRAME_MS = 40;

  /** hvcC of a 640x360 Main 10 PQ stream (libx265). */
  private static final byte[] HVCC =
      hex(
          "0102200000009000000000003ff000fcfdfafa00000f03200001001840010c01ffff022000000300900000"
              + "03000003003f959409210001002f42010102200000030090000003000003003fa005020171f2b6595952"
              + "930bc05a84880482000003000200000300301022000100064401c073c109");

  private final Random random = new Random(11);

  /** Each picture's NAL units, without start codes. */
  final List<List<byte[]>> pictures = new ArrayList<>();

  /** The Dolby Vision record: profile and compatibility; -1 = none. */
  int profile = 7;

  int compatibility = 6;
  boolean blockGroups;
  boolean audio;

  /**
   * The MKV's header says a picture may come with extra data (MaxBlockAdditionID), as real Blu-ray
   * copies do: media3 then writes the picture's size in front of each one. Block groups have some.
   */
  boolean extraData;

  /** The video track is announced, its pictures never come. */
  boolean withoutPictures;

  /** Bytes per slice, about. */
  int sliceBytes = 700;

  int layerBytes = 400;

  /** [count] pictures, [rpus] in turn (libdovi's files), as on a disc. */
  static DolbyVisionFilm of(int count, String... rpus) throws IOException {
    return of(count, 700, 400, rpus);
  }

  static DolbyVisionFilm of(int count, int sliceBytes, int layerBytes, String... rpus)
      throws IOException {
    DolbyVisionFilm film = new DolbyVisionFilm();
    film.sliceBytes = sliceBytes;
    film.layerBytes = layerBytes;
    for (int i = 0; i < count; i++) film.picture(i % GROUP == 0, rpu(rpus[i % rpus.length]));
    return film;
  }

  static byte[] rpu(String name) throws IOException {
    byte[] nal = DolbyVisionRpuTest.nal(name);
    int n = nal.length;
    while (nal[n - 1] == 0) n--;
    return Arrays.copyOf(nal, n);
  }

  /** A disc's picture: delimiter, slices, second layer, data. */
  private void picture(boolean keyframe, byte[] rpu) {
    List<byte[]> nals = new ArrayList<>();
    nals.add(new byte[] {AUD << 1, 1, 0x50});
    int slices = 1 + random.nextInt(3);
    for (int i = 0; i < slices; i++) nals.add(nal(keyframe ? KEYFRAME : PICTURE, sliceBytes));
    for (int i = 0; i < 2; i++) nals.add(nal(SECOND_LAYER, layerBytes));
    nals.add(rpu);
    pictures.add(nals);
  }

  byte[] nal(int type, int about) {
    byte[] nal = new byte[about / 2 + random.nextInt(about)];
    random.nextBytes(nal);
    for (int i = 3; i < nal.length; i += 1 + random.nextInt(9)) nal[i] = 0;
    nal[0] = (byte) (type << 1);
    nal[1] = 1;
    return nal;
  }

  /** A picture as the player's sample. */
  static byte[] sample(List<byte[]> nals) {
    ByteArrayOutputStream out = new ByteArrayOutputStream();
    for (byte[] nal : nals) {
      write(out, new byte[] {0, 0, 0, 1});
      write(out, nal);
    }
    return out.toByteArray();
  }

  static int type(byte[] nal) {
    return nal[0] >> 1 & 0x3F;
  }

  // MKV.

  byte[] mkv() {
    byte[] video =
        join(
            el(0xD7, 1),
            el(0x73C5, 1),
            el(0x83, 1),
            el(0x86, ascii("V_MPEGH/ISO/HEVC")),
            extraData ? el(0x55EE, 4) : new byte[0],
            el(0x63A2, HVCC),
            el(
                0xE0,
                join(
                    el(0xB0, 640),
                    el(0xBA, 360),
                    el(
                        0x55B0,
                        join(el(0x55BA, 16), el(0x55BB, 9), el(0x55B1, 9), el(0x55B9, 1))))),
            profile < 0
                ? new byte[0]
                : el(
                    0x41E4,
                    join(
                        el(0x41E7, ByteBuffer.wrap(ascii(profile > 7 ? "dvvC" : "dvcC")).getInt()),
                        el(0x41ED, record()))));
    byte[] sound =
        join(
            el(0xD7, 2),
            el(0x73C5, 2),
            el(0x83, 2),
            el(0x86, ascii("A_AC3")),
            el(0xE1, join(el(0xB5, floats(48000)), el(0x9F, 6))));
    byte[] tracks = el(0x1654AE6B, audio ? join(el(0xAE, video), el(0xAE, sound)) : el(0xAE, video));
    byte[] info =
        el(
            0x1549A966,
            join(el(0x2AD7B1, 1_000_000), el(0x4489, floats(pictures.size() * FRAME_MS))));
    List<byte[]> clusters = new ArrayList<>();
    for (int i = 0; i < pictures.size(); i += GROUP) {
      ByteArrayOutputStream cluster = new ByteArrayOutputStream();
      write(cluster, el(0xE7, i * FRAME_MS));
      for (int k = i; k < Math.min(i + GROUP, pictures.size()); k++) {
        int time = (k - i) * FRAME_MS;
        if (audio) write(cluster, block(2, time, true, new byte[] {0x0B, 0x77, 1, 2, 3, 4}));
        if (!withoutPictures) {
          write(cluster, block(1, time, k == i, withLengths(pictures.get(k))));
        }
      }
      clusters.add(el(0x1F43B675, cluster.toByteArray()));
    }
    // Every value is 4 bytes, so the index is as long with the right places as without.
    int before = info.length + tracks.length + cues(clusters, 0).length;
    ByteArrayOutputStream segment = new ByteArrayOutputStream();
    write(segment, info);
    write(segment, tracks);
    write(segment, cues(clusters, before));
    for (byte[] cluster : clusters) write(segment, cluster);
    return join(
        el(0x1A45DFA3, el(0x4282, ascii("matroska"))), el(0x18538067, segment.toByteArray()));
  }

  private static byte[] cues(List<byte[]> clusters, int first) {
    ByteArrayOutputStream cues = new ByteArrayOutputStream();
    int at = first;
    for (int i = 0; i < clusters.size(); i++) {
      byte[] place = el(0xB7, join(el(0xF7, 1), el(0xF1, at)));
      write(cues, el(0xBB, join(el(0xB3, i * GROUP * FRAME_MS), place)));
      at += clusters.get(i).length;
    }
    return el(0x1C53BB6B, cues.toByteArray());
  }

  private byte[] block(int track, int time, boolean key, byte[] data) {
    boolean group = blockGroups && track == 1;
    byte[] head = {
      (byte) (0x80 | track), (byte) (time >> 8), (byte) time, (byte) (key && !group ? 0x80 : 0)
    };
    if (!group) return el(0xA3, join(head, data));
    byte[] block = el(0xA1, join(head, data));
    if (extraData) {
      block = join(block, el(0x75A1, el(0xA6, join(el(0xEE, 4), el(0xA5, new byte[] {1, 2, 3})))));
    }
    return el(0xA0, key ? block : join(block, el(0xFB, new byte[] {-FRAME_MS})));
  }

  private static byte[] el(int id, int value) {
    return el(id, ByteBuffer.allocate(4).putInt(value).array());
  }

  /** An element whose size takes 4 bytes. */
  private static byte[] el(int id, byte[] payload) {
    int idBytes = id >>> 24 != 0 ? 4 : id >>> 16 != 0 ? 3 : id >>> 8 != 0 ? 2 : 1;
    ByteBuffer out = ByteBuffer.allocate(idBytes + 4 + payload.length);
    for (int i = idBytes - 1; i >= 0; i--) out.put((byte) (id >>> (8 * i)));
    out.putInt(0x10000000 | payload.length).put(payload);
    return out.array();
  }

  private static byte[] floats(int value) {
    return ByteBuffer.allocate(4).putFloat(value).array();
  }

  // MP4.

  byte[] mp4() {
    int count = pictures.size();
    int groups = (count + GROUP - 1) / GROUP;
    ByteArrayOutputStream data = new ByteArrayOutputStream();
    ByteBuffer sizes = ByteBuffer.allocate(12 + 4 * count).putInt(0).putInt(0).putInt(count);
    ByteBuffer keys = ByteBuffer.allocate(8 + 4 * groups).putInt(0).putInt(groups);
    for (int i = 0; i < count; i++) {
      byte[] sample = withLengths(pictures.get(i));
      sizes.putInt(sample.length);
      if (i % GROUP == 0) keys.putInt(i + 1);
      write(data, sample);
    }
    byte[] type = box("ftyp", ascii("isom"), ints(0x200));
    byte[] samples =
        join(
            box("stts", ints(0, 1, count, FRAME_MS)),
            box("stss", keys.array()),
            box("stsc", ints(0, 1, 1, count, 1)),
            box("stsz", sizes.array()));
    int dataAt = type.length + moov(samples, 0, false).length + 8;
    return join(type, moov(samples, dataAt, false), box("mdat", data.toByteArray()));
  }

  byte[] fragmentedMp4() {
    byte[] none =
        join(box("stts", ints(0, 0)), box("stsc", ints(0, 0)), box("stsz", ints(0, 0, 0)));
    ByteArrayOutputStream out = new ByteArrayOutputStream();
    write(out, box("ftyp", ascii("iso5"), ints(0x200)));
    write(out, moov(none, 0, true));
    for (int i = 0; i < pictures.size(); i += GROUP) {
      ByteArrayOutputStream data = new ByteArrayOutputStream();
      int count = Math.min(GROUP, pictures.size() - i);
      // Data offset; size and flags of each sample.
      ByteBuffer run = ByteBuffer.allocate(12 + 8 * count).putInt(0x000601).putInt(count).putInt(0);
      for (int k = 0; k < count; k++) {
        byte[] sample = withLengths(pictures.get(i + k));
        run.putInt(sample.length).putInt(k == 0 ? 0x02000000 : 0x01010000);
        write(data, sample);
      }
      run.putInt(8, moof(i, run.array()).length + 8);
      write(out, moof(i, run.array()));
      write(out, box("mdat", data.toByteArray()));
    }
    return out.toByteArray();
  }

  private static byte[] moof(int first, byte[] run) {
    return box(
        "moof",
        box("mfhd", ints(0, first / GROUP + 1)),
        box(
            "traf",
            box("tfhd", ints(0x020008, 1, FRAME_MS)),
            box("tfdt", ints(0, first * FRAME_MS)),
            box("trun", run)));
  }

  private byte[] moov(byte[] samples, int dataAt, boolean fragmented) {
    byte[] entry =
        box(
            "hvc1",
            new byte[6],
            shorts(1, 0, 0, 0, 0, 0, 0, 0, 0, 640, 360, 0x48, 0, 0x48, 0, 0, 0, 1),
            new byte[32],
            shorts(24, 0xFFFF),
            box("hvcC", HVCC),
            profile < 0 ? new byte[0] : box(profile > 7 ? "dvvC" : "dvcC", record()));
    byte[] table =
        join(
            box("stsd", ints(0, 1), entry),
            samples,
            fragmented ? box("stco", ints(0, 0)) : box("stco", ints(0, 1, dataAt)));
    int duration = pictures.size() * FRAME_MS;
    return box(
        "moov",
        box("mvhd", ints(0, 0, 0, 1000, duration), new byte[80]),
        fragmented ? box("mvex", box("trex", ints(0, 1, 1, 0, 0, 0))) : new byte[0],
        box(
            "trak",
            box(
                "tkhd",
                ints(3, 0, 0, 1, 0, duration, 0, 0, 0, 0),
                ints(0x10000, 0, 0, 0, 0x10000, 0, 0, 0, 0x40000000, 640 << 16, 360 << 16)),
            box(
                "mdia",
                box("mdhd", ints(0, 0, 0, 1000, duration, 0x55C40000)),
                box("hdlr", ints(0, 0), ascii("vide"), new byte[13]),
                box(
                    "minf",
                    box("vmhd", ints(1, 0, 0)),
                    box("dinf", box("dref", ints(0, 1), box("url ", ints(1)))),
                    box("stbl", table)))));
  }

  private static byte[] box(String type, byte[]... parts) {
    byte[] payload = join(parts);
    return join(ints(8 + payload.length), ascii(type), payload);
  }

  private static byte[] ints(int... values) {
    ByteBuffer out = ByteBuffer.allocate(4 * values.length);
    for (int v : values) out.putInt(v);
    return out.array();
  }

  private static byte[] shorts(int... values) {
    ByteBuffer out = ByteBuffer.allocate(2 * values.length);
    for (int v : values) out.putShort((short) v);
    return out.array();
  }

  // Both.

  /** Version 1.0, the profile at level 6, its layers, 24 bytes. */
  private byte[] record() {
    byte[] record = new byte[24];
    record[0] = 1;
    record[2] = (byte) (profile << 1);
    record[3] = (byte) (6 << 3 | (profile == 7 ? 7 : 5));
    record[4] = (byte) (compatibility << 4);
    return record;
  }

  private static byte[] withLengths(List<byte[]> nals) {
    ByteArrayOutputStream out = new ByteArrayOutputStream();
    for (byte[] nal : nals) {
      write(out, ints(nal.length));
      write(out, nal);
    }
    return out.toByteArray();
  }

  private static byte[] join(byte[]... parts) {
    ByteArrayOutputStream out = new ByteArrayOutputStream();
    for (byte[] part : parts) write(out, part);
    return out.toByteArray();
  }

  private static void write(ByteArrayOutputStream out, byte[] bytes) {
    out.write(bytes, 0, bytes.length);
  }

  private static byte[] ascii(String s) {
    return s.getBytes(StandardCharsets.US_ASCII);
  }

  private static byte[] hex(String s) {
    byte[] out = new byte[s.length() / 2];
    for (int i = 0; i < out.length; i++) {
      out[i] = (byte) Integer.parseInt(s.substring(2 * i, 2 * i + 2), 16);
    }
    return out;
  }
}
