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

import androidx.annotation.OptIn;
import androidx.media3.common.C;
import androidx.media3.common.DataReader;
import androidx.media3.common.Format;
import androidx.media3.common.MimeTypes;
import androidx.media3.common.util.ParsableByteArray;
import androidx.media3.common.util.UnstableApi;
import androidx.media3.extractor.DefaultExtractorsFactory;
import androidx.media3.extractor.Extractor;
import androidx.media3.extractor.ExtractorOutput;
import androidx.media3.extractor.ExtractorsFactory;
import androidx.media3.extractor.PositionHolder;
import androidx.media3.extractor.SeekMap;
import androidx.media3.extractor.TrackOutput;
import androidx.media3.extractor.mkv.MatroskaExtractor;
import androidx.media3.extractor.mp4.FragmentedMp4Extractor;
import androidx.media3.extractor.mp4.Mp4Extractor;
import androidx.media3.extractor.text.SubtitleParser;
import androidx.media3.test.utils.FakeExtractorInput;
import java.io.EOFException;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.function.Supplier;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;

/** Films read by media3's own MKV and MP4 readers, with and without the conversion. */
@RunWith(RobolectricTestRunner.class)
@OptIn(markerClass = UnstableApi.class)
public class DolbyVisionProfile7Test {
  private static final Supplier<String> CAN_SHOW = () -> null;
  private static final String[] FULL_LAYER = {"fel_orig", "fel_rpu", "fix_se_write"};
  private static final String[] EMPTY_LAYER = {"mel_orig", "mel_rpu", "mel_variable_l8_length13"};
  private static final int MKV = 0;
  private static final int MP4 = 1;
  private static final int FRAGMENTED_MP4 = 2;

  private final DolbyVisionProfile7.Status status = new DolbyVisionProfile7.Status();

  // What a converted film is.

  @Test
  public void anMkvComesOutAsProfile8() throws IOException {
    DolbyVisionFilm film = DolbyVisionFilm.of(40, FULL_LAYER);
    assertConverted(film, film.mkv(), MKV);
    assertEquals("FEL", status.layer());
    assertEquals(40, status.frames());
    assertEquals(0, status.repeated());
    assertNull(status.why());
  }

  @Test
  public void anMkvWithBlockGroupsAndAnEmptyLayer() throws IOException {
    DolbyVisionFilm film = DolbyVisionFilm.of(30, EMPTY_LAYER);
    film.blockGroups = true;
    assertConverted(film, film.mkv(), MKV);
    assertEquals("MEL", status.layer());
  }

  /** Spider-Man: No Way Home on the owner's Homatics, 2026-12-24: it was left in HDR10. */
  @Test
  public void anMkvWithRoomForExtraDataComesOutAsProfile8() throws IOException {
    for (boolean groups : new boolean[] {false, true}) {
      for (String[] layer : new String[][] {FULL_LAYER, EMPTY_LAYER}) {
        DolbyVisionFilm film = DolbyVisionFilm.of(40, layer);
        film.extraData = true;
        film.blockGroups = groups;
        film.audio = true;
        assertConverted(film, film.mkv(), MKV);
        assertTrue(status.isConverting());
        assertNull(status.why());
      }
    }
  }

  @Test
  public void anMp4ComesOutAsProfile8() throws IOException {
    DolbyVisionFilm film = DolbyVisionFilm.of(30, FULL_LAYER);
    assertConverted(film, film.mp4(), MP4);
    assertTrue(status.isConverting());
  }

  @Test
  public void aFragmentedMp4ComesOutAsProfile8() throws IOException {
    DolbyVisionFilm film = DolbyVisionFilm.of(30, EMPTY_LAYER);
    assertConverted(film, film.fragmentedMp4(), FRAGMENTED_MP4);
    assertTrue(status.isConverting());
  }

  @Test
  public void otherTracksPassUnchanged() throws IOException {
    DolbyVisionFilm film = DolbyVisionFilm.of(30, FULL_LAYER);
    film.audio = true;
    byte[] file = film.mkv();
    Output stock = extract(reader(MKV), file, false);
    Output ours = extract(wrapped(MKV, CAN_SHOW), file, false);
    assertSameTrack(stock.tracks.get(1), ours.tracks.get(1));
    assertConvertedTrack(film, stock.tracks.get(0), ours.tracks.get(0));
  }

  @Test
  public void theFormatIsProfile7sWithAnotherNumber() throws IOException {
    byte[] file = DolbyVisionFilm.of(12, FULL_LAYER).mkv();
    Format before = video(extract(reader(MKV), file, false)).lastFormat;
    Format after = video(extract(wrapped(MKV, CAN_SHOW), file, false)).lastFormat;
    assertEquals(MimeTypes.VIDEO_DOLBY_VISION, before.sampleMimeType);
    assertEquals("dvhe.07.06", before.codecs);
    assertEquals(before.buildUpon().setCodecs("dvhe.08.06").build(), after);
    // What a profile 8 file of the same film says, to the last field.
    DolbyVisionFilm eight = DolbyVisionFilm.of(12, FULL_LAYER);
    eight.profile = 8;
    eight.compatibility = 1;
    Format native8 = video(extract(reader(MKV), eight.mkv(), false)).lastFormat;
    assertEquals(native8, after);
  }

  // Damage on the way.

  @Test
  public void aFrameWithoutReadableDataGetsTheFrameBefores() throws IOException {
    DolbyVisionFilm film = DolbyVisionFilm.of(20, FULL_LAYER);
    replaceRpu(film, 5, damaged());
    replaceRpu(film, 6, null);
    replaceRpu(film, 9, new byte[] {0x7C, 1});
    replaceRpu(film, 13, film.nal(DolbyVisionFilm.RPU, 60_000));
    Track track = video(extract(wrapped(MKV, CAN_SHOW), film.mkv(), false));
    byte[] last = null;
    for (int i = 0; i < 20; i++) {
      List<byte[]> expected = new ArrayList<>();
      byte[] rpu = null;
      for (byte[] nal : film.pictures.get(i)) {
        int type = DolbyVisionFilm.type(nal);
        if (type == DolbyVisionFilm.RPU) rpu = nal;
        if (type != DolbyVisionFilm.RPU && type != DolbyVisionFilm.SECOND_LAYER) expected.add(nal);
      }
      if (i != 5 && i != 6 && i != 9 && i != 13) last = DolbyVisionRpuTest.converted(rpu, false);
      expected.add(last);
      assertArrayEquals("picture " + i, DolbyVisionFilm.sample(expected), track.samples.get(i).data);
      assertEquals("dvhe.08.06", track.samples.get(i).format.codecs);
    }
    assertEquals(16, status.frames());
    assertEquals(4, status.repeated());
    assertTrue(status.isConverting());
  }

  @Test
  public void twoSecondsOfThemAndTheFilmGoesOnAsItWas() throws IOException {
    twoSecondsOfThem(false);
  }

  @Test
  public void theSameWithRoomForExtraData() throws IOException {
    twoSecondsOfThem(true);
  }

  private void twoSecondsOfThem(boolean extraData) throws IOException {
    DolbyVisionFilm film = DolbyVisionFilm.of(100, FULL_LAYER);
    film.extraData = extraData;
    for (int i = 20; i < 100; i++) replaceRpu(film, i, damaged());
    byte[] file = film.mkv();
    Track stock = video(extract(reader(MKV), file, false));
    Track ours = video(extract(wrapped(MKV, CAN_SHOW), file, false));
    assertEquals(100, ours.samples.size());
    // 48 frames from picture 20 on, then the next keyframe: 72.
    for (int i = 0; i < 100; i++) {
      boolean converted = i < 72;
      assertEquals("" + i, converted ? "dvhe.08.06" : "dvhe.07.06", ours.samples.get(i).format.codecs);
      assertEquals(stock.samples.get(i).timeUs, ours.samples.get(i).timeUs);
      // The picture it gives up at has let go of its size already: the same picture, plain.
      boolean plain = extraData && i == 72;
      assertEquals(extraData && !converted && !plain, hasExtraData(ours.samples.get(i).flags));
      if (!converted) {
        byte[] asItWas = stock.samples.get(i).data;
        assertArrayEquals(
            "picture " + i,
            plain ? Arrays.copyOfRange(asItWas, 4, asItWas.length) : asItWas,
            ours.samples.get(i).data);
        assertEquals(stock.samples.get(i).format, ours.samples.get(i).format);
      }
    }
    assertFalse(status.isConverting());
    assertTrue(status.isProfile7());
    assertEquals("52 frames in a row without readable Dolby Vision data", status.why());
  }

  @Test
  public void aSeekInTheMiddleOfAPictureStartsClean() throws IOException {
    seekInTheMiddleOfAPicture(false);
  }

  @Test
  public void aSeekStartsCleanWithRoomForExtraData() throws IOException {
    seekInTheMiddleOfAPicture(true);
  }

  private void seekInTheMiddleOfAPicture(boolean extraData) throws IOException {
    DolbyVisionFilm film = DolbyVisionFilm.of(48, FULL_LAYER);
    film.extraData = extraData;
    byte[] file = film.mkv();
    int to = 2 * DolbyVisionFilm.GROUP;
    long toUs = to * DolbyVisionFilm.FRAME_MS * 1000L;
    // A seek cancels the load: the reader is thrown out of a read, in the middle of a picture.
    // Every place in the first pictures where that can happen.
    int halfWritten = 0;
    for (int stop = 1; stop < 400; stop++) {
      Extractor extractor = wrapped(MKV, CAN_SHOW);
      Output output = new Output();
      extractor.init(output);
      FakeExtractorInput input =
          new FakeExtractorInput.Builder()
              .setData(file)
              .setSimulatePartialReads(true)
              .setSimulateIOErrors(true)
              .build();
      PositionHolder position = new PositionHolder();
      int errors = 0;
      while (errors < stop || output.seekMap == null || !output.tracksEnded) {
        try {
          extractor.read(input, position);
        } catch (FakeExtractorInput.SimulatedIOException e) {
          if (output.tracksEnded) errors++;
        }
      }
      SeekMap.SeekPoints points = output.seekMap.getSeekPoints(toUs);
      assertEquals(toUs, points.first.timeUs);
      extractor.seek(points.first.position, points.first.timeUs);
      input.setPosition((int) points.first.position);
      Track track = video(output);
      if (track.written > track.sampleEnd) halfWritten++;
      track.seek();
      int result = Extractor.RESULT_CONTINUE;
      while (result != Extractor.RESULT_END_OF_INPUT) {
        try {
          result = extractor.read(input, position);
        } catch (FakeExtractorInput.SimulatedIOException e) {
          result = Extractor.RESULT_CONTINUE;
        }
      }
      assertEquals("after " + stop, 48 - to, track.samples.size());
      for (int i = 0; i < 48 - to; i++) {
        assertArrayEquals("picture " + i, expected(film, to + i), track.samples.get(i).data);
        assertEquals(
            (to + i) * DolbyVisionFilm.FRAME_MS * 1000L, track.samples.get(i).timeUs);
      }
    }
    assertTrue("in the middle of a picture: " + halfWritten, halfWritten > 20);
  }

  // What stays exactly as media3 makes it.

  @Test
  public void otherVideoIsLeftAlone() throws IOException {
    int[][] kinds = {{8, 1}, {8, 4}, {5, 0}, {4, 2}, {-1, 0}};
    for (int[] kind : kinds) {
      DolbyVisionFilm film = DolbyVisionFilm.of(24, FULL_LAYER);
      film.profile = kind[0];
      film.compatibility = kind[1];
      film.audio = true;
      Supplier<String> notAsked =
          () -> {
            throw new AssertionError("asked about the box for profile " + kind[0]);
          };
      assertUntouched(film.mkv(), MKV, notAsked, false);
      assertUntouched(film.mp4(), MP4, notAsked, false);
      assertUntouched(film.fragmentedMp4(), FRAGMENTED_MP4, notAsked, false);
      assertFalse(status.isProfile7());
    }
  }

  @Test
  public void aBoxThatCantShowItGetsTheFilmAsItWas() throws IOException {
    assertUntouched(DolbyVisionFilm.of(24, FULL_LAYER).mkv(), MKV, () -> "no decoder", false);
    assertEquals("no decoder", status.why());
    assertTrue(status.isProfile7());
    assertFalse(status.isConverting());
  }

  @Test
  public void aStreamWithoutALengthIsLeftAlone() throws IOException {
    assertUntouched(DolbyVisionFilm.of(24, FULL_LAYER).mkv(), MKV, CAN_SHOW, true);
    assertEquals("not a file with a known length", status.why());
  }

  @Test
  public void aFirstPictureItCantReadLeavesTheFilmAsItWas() throws IOException {
    for (byte[] first : new byte[][] {damaged(), null, new byte[] {0x7C, 1}, {0x7C}, {}}) {
      DolbyVisionFilm film = DolbyVisionFilm.of(24, FULL_LAYER);
      film.audio = true;
      replaceRpu(film, 0, first);
      assertUntouched(film.mkv(), MKV, CAN_SHOW, false);
      film.extraData = true;
      assertUntouched(film.mkv(), MKV, CAN_SHOW, false);
      assertUntouched(film.mp4(), MP4, CAN_SHOW, false);
      assertNotNull(status.why());
    }
    // A track that only says profile 7: data of profile 8 in it.
    assertUntouched(DolbyVisionFilm.of(24, "profile8").mkv(), MKV, CAN_SHOW, false);
  }

  @Test
  public void aRefusedFilmIsReadAsItWas() throws IOException {
    byte[] file = DolbyVisionFilm.of(24, FULL_LAYER).mkv();
    assertFalse("nothing to refuse yet", status.refuse("early"));
    extract(wrapped(MKV, CAN_SHOW), file, false);
    assertTrue(status.isConverting());
    assertTrue(status.refuse("the decoder refused it"));
    assertFalse("only once", status.refuse("again"));
    assertFalse(status.isConverting());
    assertUntouched(file, MKV, CAN_SHOW, false);
    assertEquals("the decoder refused it", status.why());
  }

  @Test
  public void aVideoTrackWithoutPicturesDoesntHoldTheFilmUp() throws IOException {
    DolbyVisionFilm film = DolbyVisionFilm.of(600, FULL_LAYER);
    film.audio = true;
    film.withoutPictures = true;
    Output output = extract(wrapped(MKV, CAN_SHOW), film.mkv(), false);
    assertEquals("dvhe.07.06", output.tracks.get(0).lastFormat.codecs);
    assertEquals(600, output.tracks.get(1).samples.size());
    assertEquals("its first picture didn't come", status.why());
  }

  @Test
  public void onlyFileReadersAreWrapped() {
    ExtractorsFactory factory =
        DolbyVisionProfile7.wrap(new DefaultExtractorsFactory(), status, CAN_SHOW);
    Extractor[] stock = new DefaultExtractorsFactory().createExtractors();
    Extractor[] ours = factory.createExtractors();
    assertEquals(stock.length, ours.length);
    int wrapped = 0;
    for (int i = 0; i < stock.length; i++) {
      assertEquals(stock[i].getClass(), ours[i].getUnderlyingImplementation().getClass());
      if (ours[i].getClass() != stock[i].getClass()) wrapped++;
    }
    assertEquals("MKV, MP4 and fragmented MP4", 3, wrapped);
  }

  // Helpers.

  private void assertConverted(DolbyVisionFilm film, byte[] file, int kind) throws IOException {
    Track before = video(extract(reader(kind), file, false));
    Track after = video(extract(wrapped(kind, CAN_SHOW), file, false));
    assertConvertedTrack(film, before, after);
  }

  private static void assertConvertedTrack(
      DolbyVisionFilm film, Track before, Track after) {
    int count = film.pictures.size();
    // The player never hears of profile 7: it would choose its decoder by that.
    assertFalse("" + after.announced, after.announced.contains("dvhe.07.06"));
    assertEquals(count, before.samples.size());
    assertEquals(count, after.samples.size());
    for (int i = 0; i < count; i++) {
      // The film is what the test thinks it is.
      byte[] picture = DolbyVisionFilm.sample(film.pictures.get(i));
      assertEquals(film.extraData, hasExtraData(before.samples.get(i).flags));
      if (film.extraData) {
        picture =
            ByteBuffer.allocate(4 + picture.length).putInt(picture.length).put(picture).array();
      }
      assertArrayEquals(picture, before.samples.get(i).data);
      assertEquals("dvhe.07.06", before.samples.get(i).format.codecs);
      assertArrayEquals("picture " + i, expected(film, i), after.samples.get(i).data);
      assertEquals("dvhe.08.06", after.samples.get(i).format.codecs);
      assertEquals(before.samples.get(i).timeUs, after.samples.get(i).timeUs);
      assertEquals(
          before.samples.get(i).flags & ~C.BUFFER_FLAG_HAS_SUPPLEMENTAL_DATA,
          after.samples.get(i).flags);
    }
  }

  private static boolean hasExtraData(int flags) {
    return (flags & C.BUFFER_FLAG_HAS_SUPPLEMENTAL_DATA) != 0;
  }

  /** The picture without its second layer, its data converted; everything else byte for byte. */
  private static byte[] expected(DolbyVisionFilm film, int picture) {
    List<byte[]> nals = new ArrayList<>();
    for (byte[] nal : film.pictures.get(picture)) {
      int type = DolbyVisionFilm.type(nal);
      if (type == DolbyVisionFilm.SECOND_LAYER) continue;
      nals.add(type == DolbyVisionFilm.RPU ? DolbyVisionRpuTest.converted(nal, false) : nal);
    }
    return DolbyVisionFilm.sample(nals);
  }

  private static byte[] damaged() throws IOException {
    byte[] rpu = DolbyVisionFilm.rpu("fel_orig");
    rpu[60] ^= 1;
    return rpu;
  }

  private static void replaceRpu(DolbyVisionFilm film, int picture, byte[] rpu) {
    List<byte[]> nals = film.pictures.get(picture);
    nals.remove(nals.size() - 1);
    if (rpu != null) nals.add(rpu);
  }

  private void assertUntouched(byte[] file, int kind, Supplier<String> cannotShow, boolean live)
      throws IOException {
    Output before = extract(reader(kind), file, live);
    Output after = extract(wrapped(kind, cannotShow), file, live);
    assertEquals(before.tracks.size(), after.tracks.size());
    for (int i = 0; i < before.tracks.size(); i++) {
      assertSameTrack(before.tracks.get(i), after.tracks.get(i));
    }
  }

  private static void assertSameTrack(Track before, Track after) {
    assertEquals(before.lastFormat, after.lastFormat);
    assertTrue(before.samples.size() > 0);
    assertEquals(before.samples.size(), after.samples.size());
    for (int i = 0; i < before.samples.size(); i++) {
      assertArrayEquals(before.samples.get(i).data, after.samples.get(i).data);
      assertEquals(before.samples.get(i).timeUs, after.samples.get(i).timeUs);
      assertEquals(before.samples.get(i).flags, after.samples.get(i).flags);
      assertEquals(before.samples.get(i).format, after.samples.get(i).format);
    }
  }

  private static Extractor reader(int kind) {
    switch (kind) {
      case MP4:
        return new Mp4Extractor(SubtitleParser.Factory.UNSUPPORTED);
      case FRAGMENTED_MP4:
        return new FragmentedMp4Extractor(SubtitleParser.Factory.UNSUPPORTED);
      default:
        return new MatroskaExtractor(SubtitleParser.Factory.UNSUPPORTED);
    }
  }

  private Extractor wrapped(int kind, Supplier<String> cannotShow) {
    return DolbyVisionProfile7.wrap(() -> new Extractor[] {reader(kind)}, status, cannotShow)
        .createExtractors()[0];
  }

  private static Track video(Output output) {
    return output.tracks.get(0);
  }

  /** Reads in small pieces, with a read error at every place once, as a poor connection would. */
  private static Output extract(Extractor extractor, byte[] file, boolean live)
      throws IOException {
    Output output = new Output();
    extractor.init(output);
    FakeExtractorInput input =
        new FakeExtractorInput.Builder()
            .setData(file)
            .setSimulateUnknownLength(live)
            .setSimulatePartialReads(true)
            .setSimulateIOErrors(true)
            .build();
    PositionHolder position = new PositionHolder();
    int result = Extractor.RESULT_CONTINUE;
    while (result != Extractor.RESULT_END_OF_INPUT) {
      try {
        result = extractor.read(input, position);
        if (result == Extractor.RESULT_SEEK) input.setPosition((int) position.position);
      } catch (FakeExtractorInput.SimulatedIOException e) {
        result = Extractor.RESULT_CONTINUE;
      }
    }
    return output;
  }

  /** What the player's sample queues get, by their rules. */
  private static final class Output implements ExtractorOutput {
    final List<Track> tracks = new ArrayList<>();
    boolean tracksEnded;
    SeekMap seekMap;

    @Override
    public TrackOutput track(int id, int type) {
      Track track = new Track();
      tracks.add(track);
      return track;
    }

    @Override
    public void endTracks() {
      tracksEnded = true;
    }

    @Override
    public void seekMap(SeekMap seekMap) {
      this.seekMap = seekMap;
    }
  }

  private static final class Sample {
    Format format;
    long timeUs;
    int flags;
    byte[] data;
  }

  private static final class Track implements TrackOutput {
    final List<Sample> samples = new ArrayList<>();
    final List<String> announced = new ArrayList<>();
    Format lastFormat;
    private byte[] bytes = new byte[1 << 16];
    private int written;
    private int sampleEnd;

    void seek() {
      samples.clear();
      written = 0;
      sampleEnd = 0;
    }

    @Override
    public void format(Format format) {
      lastFormat = format;
      announced.add(format.codecs);
    }

    @Override
    public int sampleData(DataReader input, int length, boolean allowEndOfInput, int part)
        throws IOException {
      room(length);
      int n = input.read(bytes, written, length);
      if (n == C.RESULT_END_OF_INPUT) {
        if (allowEndOfInput) return n;
        throw new EOFException();
      }
      written += n;
      return n;
    }

    @Override
    public void sampleData(ParsableByteArray data, int length, int part) {
      room(length);
      data.readBytes(bytes, written, length);
      written += length;
    }

    @Override
    public void sampleMetadata(
        long timeUs, int flags, int size, int offset, CryptoData cryptoData) {
      assertNotNull("a sample before its format", lastFormat);
      assertNull(cryptoData);
      Sample sample = new Sample();
      sample.format = lastFormat;
      sample.timeUs = timeUs;
      sample.flags = flags;
      int end = written - offset;
      assertEquals("no bytes between samples", sampleEnd, end - size);
      sampleEnd = end;
      sample.data = Arrays.copyOfRange(bytes, end - size, end);
      samples.add(sample);
    }

    private void room(int length) {
      if (bytes.length < written + length) {
        bytes = Arrays.copyOf(bytes, 2 * (written + length));
      }
    }
  }
}
