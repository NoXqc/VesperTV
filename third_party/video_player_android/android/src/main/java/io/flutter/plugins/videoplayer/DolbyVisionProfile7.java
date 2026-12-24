// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only
// VesperTV's own file: GNU GPL v3 with the App Store exception, not BSD (see
// LICENSE-VESPERTV.md in the video_player_android folder).
package io.flutter.plugins.videoplayer;

import android.content.Context;
import android.hardware.display.DisplayManager;
import android.net.Uri;
import android.os.Build;
import android.util.Log;
import android.view.Display;
import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import androidx.annotation.OptIn;
import androidx.media3.common.C;
import androidx.media3.common.DataReader;
import androidx.media3.common.Format;
import androidx.media3.common.MimeTypes;
import androidx.media3.common.PlaybackException;
import androidx.media3.common.util.ParsableByteArray;
import androidx.media3.common.util.UnstableApi;
import androidx.media3.exoplayer.ExoPlaybackException;
import androidx.media3.exoplayer.mediacodec.MediaCodecInfo;
import androidx.media3.exoplayer.mediacodec.MediaCodecUtil;
import androidx.media3.extractor.Extractor;
import androidx.media3.extractor.ExtractorInput;
import androidx.media3.extractor.ExtractorOutput;
import androidx.media3.extractor.ExtractorsFactory;
import androidx.media3.extractor.PositionHolder;
import androidx.media3.extractor.SeekMap;
import androidx.media3.extractor.SniffFailure;
import androidx.media3.extractor.TrackOutput;
import androidx.media3.extractor.mkv.MatroskaExtractor;
import androidx.media3.extractor.mp4.FragmentedMp4Extractor;
import androidx.media3.extractor.mp4.Mp4Extractor;
import androidx.media3.extractor.text.SubtitleParser;
import java.io.EOFException;
import java.io.IOException;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.Map;
import java.util.function.Supplier;

/**
 * VesperTV: Blu-ray films in Dolby Vision on boxes that only know the streaming kind.
 *
 * <p>A 4K Blu-ray copy is Dolby Vision profile 7: an HDR10 picture, a second picture layer (NAL
 * unit type 63) and the Dolby Vision data per frame (the RPU, type 62), in one track. TV boxes
 * have decoders for profiles 5 and 8 (streaming) but rarely 7, so the film plays as plain HDR10
 * (the owner's Homatics lists 4, 5 and 8). Profile 8.1 is the same HDR10 picture with the same
 * kind of data and no second layer: this drops the second layer, rewrites every frame's data
 * ({@link DolbyVisionRpu}) and calls the track {@code dvhe.08.xx}. All three are needed: with the
 * second layer left in, or the data left as it was, the same box shows HDR10 (Wholphin issue 244,
 * measured on a Homatics Box R 4K Plus).
 *
 * <p>Only when the viewer switched it on (off by default: then none of this is even in the way),
 * for a movie or episode ({@link #HEADER}, from Dart) on the main player, from a file with a known
 * length and no DRM, in an MKV or MP4 whose track says profile 7, on a box whose decoders list
 * profile 8 and not 7, on a TV that takes Dolby Vision.
 *
 * <p>Never worse than before. The first picture is held until its data has been converted; when it
 * can't be, the track goes on exactly as media3 made it. A later frame whose data can't be read
 * shows with the frame before's; two seconds of those, and from the next keyframe on the film is
 * what it was: HDR10. A decoder that refuses the converted film ({@link Status#refuse}) gets the
 * original one.
 *
 * <p>The film's own bytes are never copied: they go from the source straight to the player's
 * buffer, only their NAL units' first byte is looked at. Log tag {@value #TAG}; {@link Status} for
 * the Data pool and Send log.
 */
@OptIn(markerClass = UnstableApi.class)
final class DolbyVisionProfile7 {
  static final String TAG = "VesperDolby";

  /**
   * Dart's word that the switch is on and this is a movie or episode; HttpVideoAsset takes it out
   * before any request.
   */
  static final String HEADER = "X-VesperTV-Dolby7";

  /** Frames in a row without readable data before the film goes back to HDR10 (2 s). */
  static final int GIVE_UP_FRAMES = 48;

  /** Samples of other tracks before a video track without a first picture is let go. */
  static final int GIVE_UP_SAMPLES = 500;

  /** The first picture is held whole: a 4K disc's are 1-4 MB. */
  static final int MAX_FIRST_BYTES = 16 << 20;

  private static final int NAL_RPU = 62;
  private static final int NAL_SECOND_LAYER = 63;

  private DolbyVisionProfile7() {}

  /** What became of one film: written by the loader, read by StatsBridge and the player. */
  static final class Status {
    private static final int UNDECIDED = 0;
    private static final int CONVERTING = 1;
    private static final int LEFT = 2;

    private volatile int state = UNDECIDED;
    private volatile boolean refused;
    @Nullable private volatile String why;
    @Nullable private volatile String layer;
    private volatile int frames;
    private volatile int repeated;

    /** The film plays as profile 8.1 now. */
    boolean isConverting() {
      return state == CONVERTING;
    }

    /** A profile 7 film was seen, converted or not. */
    boolean isProfile7() {
      return state != UNDECIDED;
    }

    /** Why the film is left as it was; null while it is converted. */
    @Nullable
    String why() {
      return why;
    }

    /** "FEL" (a second layer with picture data) or "MEL" (an empty one); null when not known. */
    @Nullable
    String layer() {
      return layer;
    }

    /** Frames converted, and frames that got the frame before's data. */
    int frames() {
      return frames;
    }

    int repeated() {
      return repeated;
    }

    /**
     * The decoder won't play the converted film: from the next prepare on it is the original one.
     * True the first time.
     */
    boolean refuse(@NonNull String reason) {
      if (state != CONVERTING || refused) return false;
      refused = true;
      leave(reason);
      return true;
    }

    /** {@link #refuse} when [error] is the video decoder's. */
    boolean refuseAfter(@NonNull PlaybackException error) {
      if (state != CONVERTING || !(error instanceof ExoPlaybackException)) return false;
      ExoPlaybackException e = (ExoPlaybackException) error;
      if (e.type != ExoPlaybackException.TYPE_RENDERER
          || e.errorCode == PlaybackException.ERROR_CODE_DECODING_RESOURCES_RECLAIMED) {
        return false;
      }
      Format format = e.rendererFormat;
      if (format != null && !MimeTypes.isVideo(format.sampleMimeType)) return false;
      return refuse("the decoder refused it: " + e.getErrorCodeName());
    }

    private void convert(@Nullable String kind) {
      layer = kind;
      why = null;
      state = CONVERTING;
      Log.i(TAG, "profile 7" + (kind == null ? "" : " (" + kind + ")") + " converted to 8.1");
    }

    private void leave(String reason) {
      why = reason;
      state = LEFT;
      Log.i(TAG, "profile 7 left as it is: " + reason);
    }
  }

  /** Why this box and TV can't show a converted film; null when they can. */
  @Nullable
  static String cannotShow(@NonNull Context context) {
    boolean profile8 = false;
    try {
      for (MediaCodecInfo decoder :
          MediaCodecUtil.getDecoderInfos(MimeTypes.VIDEO_DOLBY_VISION, false, false)) {
        for (android.media.MediaCodecInfo.CodecProfileLevel p : decoder.getProfileLevels()) {
          if (p.profile
              == android.media.MediaCodecInfo.CodecProfileLevel.DolbyVisionProfileDvheDtb) {
            return "this device plays profile 7 itself";
          }
          if (p.profile
              == android.media.MediaCodecInfo.CodecProfileLevel.DolbyVisionProfileDvheSt) {
            profile8 = true;
          }
        }
      }
    } catch (MediaCodecUtil.DecoderQueryException e) {
      return "this device's decoders can't be listed";
    }
    if (!profile8) return "this device has no profile 8 decoder";
    return tvTakesDolbyVision(context) ? null : "the TV takes no Dolby Vision";
  }

  /** The check media3 makes before it picks a Dolby Vision decoder (MediaCodecVideoRenderer). */
  private static boolean tvTakesDolbyVision(Context context) {
    if (Build.VERSION.SDK_INT < 26) return true;
    DisplayManager displays = (DisplayManager) context.getSystemService(Context.DISPLAY_SERVICE);
    Display display = displays == null ? null : displays.getDisplay(Display.DEFAULT_DISPLAY);
    if (display == null || !display.isHdr() || display.getHdrCapabilities() == null) return false;
    for (int type : display.getHdrCapabilities().getSupportedHdrTypes()) {
      if (type == Display.HdrCapabilities.HDR_TYPE_DOLBY_VISION) return true;
    }
    return false;
  }

  static boolean isProfile7(@NonNull Format format) {
    String codecs = format.codecs;
    return MimeTypes.VIDEO_DOLBY_VISION.equals(format.sampleMimeType)
        && codecs != null
        && (codecs.startsWith("dvhe.07.") || codecs.startsWith("dvh1.07."));
  }

  /** The track as a profile 8 file's: {@code dvhe.07.06 -> dvhe.08.06}, nothing else. */
  static Format asProfile8(@NonNull Format format) {
    String codecs = format.codecs;
    if (codecs == null) return format;
    return format.buildUpon().setCodecs(codecs.substring(0, 5) + "08" + codecs.substring(7)).build();
  }

  /** [cannotShow]: asked once a profile 7 track is there, on the loader's thread. */
  static ExtractorsFactory wrap(
      @NonNull ExtractorsFactory factory,
      @NonNull Status status,
      @NonNull Supplier<String> cannotShow) {
    return new Factory(factory, status, cannotShow);
  }

  private static final class Factory implements ExtractorsFactory {
    private final ExtractorsFactory delegate;
    private final Status status;
    private final Supplier<String> cannotShow;

    Factory(ExtractorsFactory delegate, Status status, Supplier<String> cannotShow) {
      this.delegate = delegate;
      this.status = status;
      this.cannotShow = cannotShow;
    }

    @NonNull
    @Override
    public Extractor[] createExtractors() {
      return wrapFiles(delegate.createExtractors());
    }

    @NonNull
    @Override
    public Extractor[] createExtractors(
        @NonNull Uri uri, @NonNull Map<String, List<String>> responseHeaders) {
      return wrapFiles(delegate.createExtractors(uri, responseHeaders));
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

    private Extractor[] wrapFiles(Extractor[] extractors) {
      for (int i = 0; i < extractors.length; i++) {
        Extractor real = extractors[i].getUnderlyingImplementation();
        if (real instanceof MatroskaExtractor
            || real instanceof Mp4Extractor
            || real instanceof FragmentedMp4Extractor) {
          extractors[i] = new WrappedExtractor(extractors[i], status, cannotShow);
        }
      }
      return extractors;
    }
  }

  private static final class WrappedExtractor implements Extractor {
    private final Extractor delegate;
    private final Status status;
    private final Supplier<String> cannotShow;
    @Nullable private Output output;

    WrappedExtractor(Extractor delegate, Status status, Supplier<String> cannotShow) {
      this.delegate = delegate;
      this.status = status;
      this.cannotShow = cannotShow;
    }

    @Override
    public boolean sniff(@NonNull ExtractorInput input) throws IOException {
      return delegate.sniff(input);
    }

    @NonNull
    @Override
    public List<SniffFailure> getSniffFailureDetails() {
      return delegate.getSniffFailureDetails();
    }

    @Override
    public void init(@NonNull ExtractorOutput out) {
      output = new Output(out, status, cannotShow);
      delegate.init(output);
    }

    @Override
    public int read(@NonNull ExtractorInput input, @NonNull PositionHolder seekPosition)
        throws IOException {
      if (output != null) output.isFile = input.getLength() != C.LENGTH_UNSET;
      return delegate.read(input, seekPosition);
    }

    @Override
    public void seek(long position, long timeUs) {
      // The sample queues drop a half-written sample on seek; so do we.
      if (output != null) output.dropPartialSamples();
      delegate.seek(position, timeUs);
    }

    @Override
    public void release() {
      delegate.release();
    }

    @NonNull
    @Override
    public Extractor getUnderlyingImplementation() {
      return delegate.getUnderlyingImplementation();
    }
  }

  /** Visible for tests: wraps the player's output for one file. */
  static final class Output implements ExtractorOutput {
    private final ExtractorOutput delegate;
    private final Status status;
    private final Supplier<String> cannotShow;
    private final List<Track> tracks = new ArrayList<>();
    private int samplesWhileHeld;

    /** A stream without a length is a live one. */
    boolean isFile;

    Output(ExtractorOutput delegate, Status status, Supplier<String> cannotShow) {
      this.delegate = delegate;
      this.status = status;
      this.cannotShow = cannotShow;
    }

    @NonNull
    @Override
    public TrackOutput track(int id, int type) {
      Track track = new Track(this, delegate.track(id, type));
      tracks.add(track);
      return track;
    }

    @Override
    public void endTracks() {
      delegate.endTracks();
    }

    @Override
    public void seekMap(@NonNull SeekMap seekMap) {
      delegate.seekMap(seekMap);
    }

    void dropPartialSamples() {
      samplesWhileHeld = 0;
      for (Track track : tracks) track.dropPartialSample();
    }

    /** A video track whose first picture doesn't come would keep the film from starting. */
    void sampleWritten() {
      boolean held = false;
      for (int i = 0; i < tracks.size(); i++) held |= tracks.get(i).isHeld();
      if (!held) {
        samplesWhileHeld = 0;
        return;
      }
      if (++samplesWhileHeld < GIVE_UP_SAMPLES) return;
      for (int i = 0; i < tracks.size(); i++) {
        Track track = tracks.get(i);
        if (track.isHeld()) track.leave("its first picture didn't come");
      }
    }

    /** Null = convert this track. */
    @Nullable
    private String whyNot(Format format) {
      if (status.refused) return status.why;
      if (!isFile) return "not a file with a known length";
      if (format.drmInitData != null) return "protected";
      return cannotShow.get();
    }
  }

  /**
   * One track. MKV and MP4 readers write a sample as a start code (4 bytes, a call of its own) and
   * the NAL unit's bytes in as many calls as they take, for each NAL unit; then the sample's time
   * and size. Everything but a profile 7 track goes straight through.
   *
   * An MKV whose header says a picture may come with extra data (MaxBlockAdditionID, in real
   * Blu-ray copies) has the picture's size in front of each one, 4 bytes in a part of their own,
   * and the extra data after it. media3 only ever fills that in for VP9, so a converted film goes
   * on without it: that size would be wrong once the picture is shorter.
   */
  private static final class Track implements TrackOutput {
    /** Straight through. */
    private static final int THROUGH = 0;

    /** A profile 7 format and its first picture, held until that one is converted. */
    private static final int FIRST = 1;

    private static final int CONVERT = 2;

    // The NAL unit being written: none yet, its start code only, then what happens to its bytes.
    private static final int NONE = 0;
    private static final int STARTED = 1;
    private static final int PASS = 2;
    private static final int DROP = 3;
    private static final int RPU = 4;

    private final Output owner;
    private final TrackOutput delegate;
    private int mode = THROUGH;

    /** Decided to leave it as it is: for as long as this file is read. */
    private boolean settled;

    @Nullable private Format original;

    // The first picture as it came, and where its start codes are.
    @Nullable private byte[] held;
    private int heldBytes;

    /** How many of them come before the picture: its size, where extra data may follow it. */
    private int heldLead;
    private int[] heldStarts = new int[0];
    private int heldStartCount;

    // Converting. Made when the first profile 7 track is.
    @Nullable private DolbyVisionRpu converter;
    private byte[] rpu = new byte[0];
    private int rpuBytes;
    private byte[] lastRpu = new byte[0];
    private int lastRpuBytes;
    private byte[] skipped = new byte[0];
    private final ParsableByteArray view = new ParsableByteArray();
    private final ParsableByteArray lead = new ParsableByteArray(new byte[] {0, 0, 0, 1, 0});
    private int nal = NONE;
    private long nalStart;
    private boolean sampleHasRpu;
    private int unreadable;

    /** Given up: HDR10 from the next keyframe on, and from there everything passes. */
    private boolean givingUp;

    private boolean gaveUp;

    // Bytes the reader wrote (samples are sized and placed by those), and where what went on to
    // the player got shorter (or longer) by how much.
    private long written;
    private long shorter;
    private long[] cutAt = new long[32];
    private int[] cutBy = new int[32];
    private int cuts;

    Track(Output owner, TrackOutput delegate) {
      this.owner = owner;
      this.delegate = delegate;
    }

    boolean isHeld() {
      return mode == FIRST;
    }

    @Override
    public void durationUs(long durationUs) {
      delegate.durationUs(durationUs);
    }

    @Override
    public void format(@NonNull Format format) {
      // The MKV reader sends it with the track list and again once it has read the index.
      if (mode == FIRST && heldBytes > 0) leave("its format changed");
      if (!isProfile7(format)) {
        mode = THROUGH;
        settled = true;
        delegate.format(format);
        return;
      }
      if (mode == CONVERT && !gaveUp) {
        original = format;
        delegate.format(asProfile8(format));
        return;
      }
      if (!settled && mode == THROUGH) {
        String whyNot = owner.whyNot(format);
        if (whyNot == null) {
          mode = FIRST;
        } else {
          owner.status.leave(whyNot);
          settled = true;
        }
      }
      if (mode == FIRST) {
        original = format;
      } else {
        delegate.format(format);
      }
    }

    @Override
    public int sampleData(
        @NonNull DataReader input, int length, boolean allowEndOfInput, int sampleDataPart)
        throws IOException {
      if (mode == THROUGH) {
        return delegate.sampleData(input, length, allowEndOfInput, sampleDataPart);
      }
      if (sampleDataPart != SAMPLE_DATA_PART_MAIN) {
        // No reader does this for the size or the extra data: those come as bytes it has.
        notOnlyPicture();
        int n = delegate.sampleData(input, length, allowEndOfInput, sampleDataPart);
        if (n > 0) written += n;
        return n;
      }
      if (length == 0) return 0;
      if (mode == FIRST) {
        if (!room(length)) {
          leave("its first picture is too big");
          return delegate.sampleData(input, length, allowEndOfInput, sampleDataPart);
        }
        int n = read(input, held, heldBytes, length, allowEndOfInput);
        if (n > 0) heldBytes += n;
        return n;
      }
      int n;
      switch (nal) {
        case STARTED:
          // The NAL unit's first byte says what it is.
          n = read(input, lead.getData(), 4, 1, allowEndOfInput);
          if (n <= 0) return n;
          written += n;
          begin(lead.getData()[4]);
          if (nal == PASS) {
            lead.setPosition(0);
            delegate.sampleData(lead, 5, SAMPLE_DATA_PART_MAIN);
          } else if (nal == RPU) {
            rpu[rpuBytes++] = lead.getData()[4];
          }
          return n;
        case DROP:
          n = read(input, skipped, 0, Math.min(length, skipped.length), allowEndOfInput);
          break;
        case RPU:
          if (rpuBytes == rpu.length) {
            // Longer than any RPU: convert() refuses it for its length, the rest is let go.
            n = read(input, skipped, 0, Math.min(length, skipped.length), allowEndOfInput);
            break;
          }
          n = read(input, rpu, rpuBytes, Math.min(length, rpu.length - rpuBytes), allowEndOfInput);
          if (n > 0) rpuBytes += n;
          break;
        default:
          n = delegate.sampleData(input, length, allowEndOfInput, sampleDataPart);
      }
      if (n > 0) written += n;
      return n;
    }

    @Override
    public void sampleData(@NonNull ParsableByteArray data, int length, int sampleDataPart) {
      if (sampleDataPart == SAMPLE_DATA_PART_SUPPLEMENTAL && besidePicture(data, length)) return;
      if (mode != THROUGH && sampleDataPart != SAMPLE_DATA_PART_MAIN) notOnlyPicture();
      if (mode == THROUGH || sampleDataPart != SAMPLE_DATA_PART_MAIN) {
        delegate.sampleData(data, length, sampleDataPart);
        written += length;
        return;
      }
      if (length == 0) return;
      boolean start = isStartCode(data, length);
      if (mode == FIRST) {
        if (!room(length)) {
          leave("its first picture is too big");
          delegate.sampleData(data, length, sampleDataPart);
          return;
        }
        if (start) {
          if (heldStartCount == heldStarts.length) {
            heldStarts = Arrays.copyOf(heldStarts, Math.max(32, heldStartCount * 2));
          }
          heldStarts[heldStartCount++] = heldBytes;
        }
        data.readBytes(held, heldBytes, length);
        heldBytes += length;
        return;
      }
      if (start) {
        data.skipBytes(length);
        startNal();
      } else {
        nalBytes(data, length);
      }
    }

    @Override
    public void sampleMetadata(
        long timeUs, int flags, int size, int offset, @Nullable CryptoData cryptoData) {
      if (mode == FIRST) {
        String whyNot =
            cryptoData != null || offset != 0 || size != heldBytes
                ? "its samples aren't plain pictures"
                : whyNotFirstPicture();
        if (whyNot != null) {
          leave(whyNot);
        } else {
          convertFirstPicture();
        }
      }
      if (mode == THROUGH) {
        delegate.sampleMetadata(timeUs, flags, size, offset, cryptoData);
        owner.sampleWritten();
        return;
      }
      endNal();
      if (!sampleHasRpu && !gaveUp && offset == 0) repeatRpu(0);
      sampleHasRpu = false;
      long sampleEnd = written - offset;
      long outEnd = sampleEnd - shorterUntil(sampleEnd);
      long outStart = sampleEnd - size - shorterUntil(sampleEnd - size);
      long outWritten = written - shorterUntil(written);
      delegate.sampleMetadata(
          timeUs,
          flags & ~C.BUFFER_FLAG_HAS_SUPPLEMENTAL_DATA,
          (int) (outEnd - outStart),
          (int) (outWritten - outEnd),
          cryptoData);
      forgetCuts(sampleEnd);
      if (gaveUp && offset == 0) {
        mode = THROUGH;
        settled = true;
      }
    }

    void dropPartialSample() {
      heldBytes = 0;
      heldLead = 0;
      heldStartCount = 0;
      nal = NONE;
      rpuBytes = 0;
      // Another scene: its data isn't this one's.
      lastRpuBytes = 0;
      sampleHasRpu = false;
      unreadable = 0;
      written = 0;
      shorter = 0;
      cuts = 0;
    }

    // The first picture.

    private boolean room(int length) {
      int needed = heldBytes + length;
      if (needed > MAX_FIRST_BYTES) return false;
      if (held == null || held.length < needed) {
        int size = Math.max(needed, held == null ? 1 << 20 : held.length * 2);
        byte[] bigger = new byte[size];
        if (held != null) System.arraycopy(held, 0, bigger, 0, heldBytes);
        held = bigger;
      }
      return true;
    }

    /** Null when the held picture's data converts. */
    @Nullable
    private String whyNotFirstPicture() {
      byte[] bytes = held;
      if (bytes == null || heldStartCount == 0 || heldStarts[0] != heldLead) {
        return "its samples aren't plain pictures";
      }
      DolbyVisionRpu c = converter;
      if (c == null) {
        converter = c = new DolbyVisionRpu();
        rpu = new byte[2 + DolbyVisionRpu.MAX_BYTES + 1];
        lastRpu = new byte[c.out.length];
        skipped = new byte[32 * 1024];
      }
      boolean found = false;
      for (int i = 0; i < heldStartCount; i++) {
        int from = heldStarts[i] + 4;
        int to = heldEnd(i);
        if (from >= to || nalType(bytes[from]) != NAL_RPU) continue;
        if (c.convert(bytes, from, to - from) == DolbyVisionRpu.UNREADABLE) {
          return "its Dolby Vision data can't be read";
        }
        found = true;
      }
      return found ? null : "its first picture has no Dolby Vision data";
    }

    private int heldEnd(int i) {
      return i + 1 < heldStartCount ? heldStarts[i + 1] : heldBytes;
    }

    private void convertFirstPicture() {
      Format format = original;
      byte[] bytes = held;
      if (format == null || bytes == null) return;
      mode = CONVERT;
      delegate.format(asProfile8(format));
      written += heldLead;
      cut(heldLead);
      ParsableByteArray picture = new ParsableByteArray(bytes, heldBytes);
      for (int i = 0; i < heldStartCount; i++) {
        startNal();
        int from = heldStarts[i] + 4;
        picture.setPosition(from);
        nalBytes(picture, heldEnd(i) - from);
      }
      forgetHeld();
      DolbyVisionRpu c = converter;
      owner.status.convert(
          c == null || !c.isLayerKnown() ? null : c.isFullLayer() ? "FEL" : "MEL");
    }

    /** The held picture goes on as it came, and so does everything after it. */
    void leave(String reason) {
      Format format = original;
      mode = THROUGH;
      settled = true;
      owner.status.leave(reason);
      if (format != null) delegate.format(format);
      if (heldBytes > 0) {
        ParsableByteArray picture = new ParsableByteArray(held, heldBytes);
        if (heldLead > 0) {
          delegate.sampleData(picture, heldLead, SAMPLE_DATA_PART_SUPPLEMENTAL);
        }
        if (heldBytes > heldLead) {
          delegate.sampleData(picture, heldBytes - heldLead, SAMPLE_DATA_PART_MAIN);
        }
      }
      forgetHeld();
    }

    private void forgetHeld() {
      held = null;
      heldBytes = 0;
      heldLead = 0;
      heldStarts = new int[0];
      heldStartCount = 0;
    }

    /**
     * The picture's size in front of it, or extra data after it: true = dealt with. Held with the
     * first picture, dropped from a converted one.
     */
    private boolean besidePicture(ParsableByteArray data, int length) {
      if (mode == THROUGH) return false;
      if (length == 0) return true;
      if (mode == FIRST) {
        if (heldBytes != heldLead || !room(length)) return false;
        data.readBytes(held, heldBytes, length);
        heldBytes += length;
        heldLead += length;
        return true;
      }
      // The picture before it is whole.
      endNal();
      data.skipBytes(length);
      written += length;
      cut(length);
      return true;
    }

    /** Encryption, or extra data after the first picture: not something we know. */
    private void notOnlyPicture() {
      if (mode == FIRST) leave("its samples aren't plain pictures");
    }

    // Converting.

    private static boolean isStartCode(ParsableByteArray data, int length) {
      if (length != 4) return false;
      byte[] b = data.getData();
      int p = data.getPosition();
      return b[p] == 0 && b[p + 1] == 0 && b[p + 2] == 0 && b[p + 3] == 1;
    }

    private static int nalType(byte first) {
      return (first >> 1) & 0x3F;
    }

    private void startNal() {
      endNal();
      nal = STARTED;
      nalStart = written;
      written += 4;
    }

    /** The NAL unit's first byte: whether it passes, goes, or is this frame's data. */
    private void begin(byte first) {
      int type = nalType(first);
      if (givingUp && !gaveUp && type >= 16 && type <= 21) {
        // A keyframe: the decoder can start over from here. What came before it in this sample
        // (parameter sets) is the same either way.
        gaveUp = true;
        Format format = original;
        if (format != null) delegate.format(format);
        owner.status.leave(unreadable + " frames in a row without readable Dolby Vision data");
      }
      if (gaveUp) {
        nal = PASS;
      } else if (type == NAL_SECOND_LAYER) {
        nal = DROP;
      } else if (type == NAL_RPU) {
        nal = RPU;
        rpuBytes = 0;
      } else {
        nal = PASS;
      }
    }

    private void nalBytes(ParsableByteArray data, int length) {
      if (length == 0) return;
      if (nal == STARTED) {
        begin(data.getData()[data.getPosition()]);
        if (nal == PASS) writeStartCode();
      }
      written += length;
      switch (nal) {
        case DROP:
          data.skipBytes(length);
          break;
        case RPU:
          int n = Math.min(length, rpu.length - rpuBytes);
          data.readBytes(rpu, rpuBytes, n);
          rpuBytes += n;
          data.skipBytes(length - n);
          break;
        default:
          delegate.sampleData(data, length, SAMPLE_DATA_PART_MAIN);
      }
    }

    private void endNal() {
      switch (nal) {
        case STARTED:
          // Empty: its start code, as it came.
          writeStartCode();
          break;
        case DROP:
          cut((int) (written - nalStart));
          break;
        case RPU:
          endRpu((int) (written - nalStart));
          break;
        default:
          break;
      }
      nal = NONE;
    }

    /** This frame's data, [bytes] long with its start code, converted. */
    private void endRpu(int bytes) {
      DolbyVisionRpu c = converter;
      int n = c == null ? DolbyVisionRpu.UNREADABLE : c.convert(rpu, 0, rpuBytes);
      if (c == null || n == DolbyVisionRpu.UNREADABLE) {
        repeatRpu(bytes);
        return;
      }
      sampleHasRpu = true;
      unreadable = 0;
      System.arraycopy(c.out, 0, lastRpu, 0, n);
      lastRpuBytes = n;
      writeRpu(c.out, n);
      cut(bytes - 4 - n);
      owner.status.frames++;
    }

    /** No data, or none we can read: the frame before's in place of [bytes]. */
    private void repeatRpu(int bytes) {
      sampleHasRpu = true;
      owner.status.repeated++;
      if (++unreadable >= GIVE_UP_FRAMES) givingUp = true;
      if (lastRpuBytes == 0) {
        cut(bytes);
        return;
      }
      writeRpu(lastRpu, lastRpuBytes);
      cut(bytes - 4 - lastRpuBytes);
    }

    private void writeRpu(byte[] bytes, int length) {
      writeStartCode();
      view.reset(bytes, length);
      delegate.sampleData(view, length, SAMPLE_DATA_PART_MAIN);
    }

    private void writeStartCode() {
      lead.setPosition(0);
      delegate.sampleData(lead, 4, SAMPLE_DATA_PART_MAIN);
    }

    /** What went on is [bytes] shorter than what was written, from here on. */
    private void cut(int bytes) {
      if (bytes == 0) return;
      if (cuts == cutAt.length) {
        cutAt = Arrays.copyOf(cutAt, cuts * 2);
        cutBy = Arrays.copyOf(cutBy, cuts * 2);
      }
      cutAt[cuts] = written;
      cutBy[cuts++] = bytes;
    }

    private long shorterUntil(long position) {
      long by = shorter;
      for (int i = 0; i < cuts && cutAt[i] <= position; i++) by += cutBy[i];
      return by;
    }

    /** Samples only move forward: the cuts up to [position] become one number. */
    private void forgetCuts(long position) {
      int n = 0;
      while (n < cuts && cutAt[n] <= position) shorter += cutBy[n++];
      if (n == 0) return;
      cuts -= n;
      System.arraycopy(cutAt, n, cutAt, 0, cuts);
      System.arraycopy(cutBy, n, cutBy, 0, cuts);
    }

    private static int read(
        DataReader input, byte[] target, int offset, int length, boolean allowEndOfInput)
        throws IOException {
      int n = input.read(target, offset, length);
      if (n == C.RESULT_END_OF_INPUT && !allowEndOfInput) throw new EOFException();
      return n;
    }
  }
}
