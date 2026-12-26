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
import androidx.media3.common.C;
import androidx.media3.common.DataReader;
import androidx.media3.common.Format;
import androidx.media3.common.util.ParsableByteArray;
import androidx.media3.common.util.UnstableApi;
import androidx.media3.extractor.Extractor;
import androidx.media3.extractor.ExtractorInput;
import androidx.media3.extractor.ExtractorOutput;
import androidx.media3.extractor.ExtractorsFactory;
import androidx.media3.extractor.PositionHolder;
import androidx.media3.extractor.SeekMap;
import androidx.media3.extractor.SeekPoint;
import androidx.media3.extractor.SniffFailure;
import androidx.media3.extractor.TrackOutput;
import androidx.media3.extractor.text.SubtitleParser;
import androidx.media3.extractor.ts.TsExtractor;
import java.io.IOException;
import java.util.List;
import java.util.Map;

/**
 * VesperTV: media3's TS reader on a {@link GrowingRecording}. Without a length media3 makes a
 * stream you can't skip in; with one it stops where the file was. So the length the player gets is
 * far away ({@link #OPEN_END_US}: a new one for every second recorded would have it look at its
 * whole buffer again each time), a skip is looked up in the file as it is at that moment, and the
 * real length comes once the recording has ended and was read to its last byte.
 */
@OptIn(markerClass = UnstableApi.class)
final class GrowingTsExtractor implements Extractor, ExtractorOutput {
  static final long OPEN_END_US = 48L * 3600 * 1_000_000;
  /** What the last sample lasts, about (one picture). */
  private static final long LAST_SAMPLE_US = 40_000;

  private final Extractor ts;
  private final GrowingRecording recording;
  private ExtractorOutput output;
  private boolean seekable;
  private long seekUs = C.TIME_UNSET;
  private long lastSampleUs;

  GrowingTsExtractor(@NonNull Extractor ts, @NonNull GrowingRecording recording) {
    this.ts = ts;
    this.recording = recording;
  }

  /** Only [factory]'s TS reader (its captions, its flags), on [recording]. */
  static ExtractorsFactory only(
      @NonNull ExtractorsFactory factory, @NonNull GrowingRecording recording) {
    return new Factory(factory, recording);
  }

  @Override
  public boolean sniff(@NonNull ExtractorInput input) throws IOException {
    return ts.sniff(input);
  }

  @NonNull
  @Override
  public List<SniffFailure> getSniffFailureDetails() {
    return ts.getSniffFailureDetails();
  }

  @NonNull
  @Override
  public Extractor getUnderlyingImplementation() {
    return ts.getUnderlyingImplementation();
  }

  @Override
  public void init(@NonNull ExtractorOutput output) {
    this.output = output;
    ts.init(this);
  }

  @Override
  public int read(@NonNull ExtractorInput input, @NonNull PositionHolder seekPosition)
      throws IOException {
    if (seekUs != C.TIME_UNSET) {
      long at = recording.byteAt(seekUs);
      // Only once it is found: a read that failed is tried again from here.
      seekUs = C.TIME_UNSET;
      if (at != input.getPosition()) {
        seekPosition.position = at;
        return RESULT_SEEK;
      }
    }
    int result = ts.read(input, seekPosition);
    if (result == RESULT_END_OF_INPUT && seekable) {
      // The recording is over and this is all of it: now it has a length. Never before a sample
      // the player already has, or it would load the end again.
      recording.endsAt(lastSampleUs + LAST_SAMPLE_US);
      output.seekMap(new Places(recording, recording.availableUs()));
      Log.i(GrowingRecording.TAG, "read to the end: " + recording.availableMs() / 1000 + " s");
    }
    return result;
  }

  @Override
  public void seek(long position, long timeUs) {
    ts.seek(position, timeUs);
    // [position] was a guess ({@link Places}): the place is looked up before the next read.
    seekUs = timeUs;
  }

  @Override
  public void release() {
    ts.release();
  }

  // ------------------------------------------------------------------ what the TS reader says

  @NonNull
  @Override
  public TrackOutput track(int id, int type) {
    return new Track(output.track(id, type));
  }

  @Override
  public void endTracks() {
    output.endTracks();
  }

  /** The TS reader found its streams; without a length it says "no skipping". Ours says more. */
  @Override
  public void seekMap(@NonNull SeekMap unseekable) {
    try {
      recording.measure();
    } catch (IOException e) {
      // The length comes with the next measure.
      Log.w(GrowingRecording.TAG, "length not read at the start: " + e.getClass().getSimpleName());
    }
    seekable = true;
    output.seekMap(new Places(recording, OPEN_END_US));
  }

  private static final class Places implements SeekMap {
    private final GrowingRecording recording;
    private final long durationUs;

    Places(GrowingRecording recording, long durationUs) {
      this.recording = recording;
      this.durationUs = durationUs;
    }

    @Override
    public boolean isSeekable() {
      return true;
    }

    @Override
    public long getDurationUs() {
      return durationUs;
    }

    @NonNull
    @Override
    public SeekPoints getSeekPoints(long timeUs) {
      return new SeekPoints(new SeekPoint(timeUs, recording.estimate(timeUs)));
    }
  }

  /** Passes everything on, and notes the newest time. */
  private final class Track implements TrackOutput {
    private final TrackOutput to;

    Track(TrackOutput to) {
      this.to = to;
    }

    @Override
    public void durationUs(long durationUs) {
      to.durationUs(durationUs);
    }

    @Override
    public void format(@NonNull Format format) {
      to.format(format);
    }

    @Override
    public int sampleData(
        @NonNull DataReader input, int length, boolean allowEndOfInput, int sampleDataPart)
        throws IOException {
      return to.sampleData(input, length, allowEndOfInput, sampleDataPart);
    }

    @Override
    public void sampleData(@NonNull ParsableByteArray data, int length, int sampleDataPart) {
      to.sampleData(data, length, sampleDataPart);
    }

    @Override
    public void sampleMetadata(
        long timeUs, int flags, int size, int offset, @Nullable CryptoData cryptoData) {
      if (timeUs > lastSampleUs) lastSampleUs = timeUs;
      to.sampleMetadata(timeUs, flags, size, offset, cryptoData);
    }
  }

  private static final class Factory implements ExtractorsFactory {
    private final ExtractorsFactory delegate;
    private final GrowingRecording recording;

    Factory(ExtractorsFactory delegate, GrowingRecording recording) {
      this.delegate = delegate;
      this.recording = recording;
    }

    @NonNull
    @Override
    public Extractor[] createExtractors() {
      for (Extractor e : delegate.createExtractors()) {
        if (e.getUnderlyingImplementation() instanceof TsExtractor) {
          return new Extractor[] {new GrowingTsExtractor(e, recording)};
        }
      }
      return new Extractor[] {new GrowingTsExtractor(new TsExtractor(), recording)};
    }

    @NonNull
    @Override
    public Extractor[] createExtractors(
        @NonNull Uri uri, @NonNull Map<String, List<String>> responseHeaders) {
      return createExtractors();
    }

    @NonNull
    @Override
    public ExtractorsFactory experimentalSetTextTrackTranscodingEnabled(boolean enabled) {
      delegate.experimentalSetTextTrackTranscodingEnabled(enabled);
      return this;
    }

    @NonNull
    @Override
    public ExtractorsFactory setSubtitleParserFactory(@NonNull SubtitleParser.Factory factory) {
      delegate.setSubtitleParserFactory(factory);
      return this;
    }

    @NonNull
    @Override
    public ExtractorsFactory experimentalSetCodecsToParseWithinGopSampleDependencies(int codecs) {
      delegate.experimentalSetCodecsToParseWithinGopSampleDependencies(codecs);
      return this;
    }
  }
}
