// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only
package io.flutter.plugins.videoplayer;

import static org.junit.Assert.assertArrayEquals;
import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertThrows;
import static org.junit.Assert.assertTrue;

import android.net.Uri;
import android.os.SystemClock;
import androidx.annotation.NonNull;
import androidx.media3.common.C;
import androidx.media3.datasource.DataSource;
import androidx.media3.datasource.DataSourceUtil;
import androidx.media3.datasource.DataSpec;
import androidx.media3.datasource.HttpDataSource;
import androidx.media3.datasource.TransferListener;
import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.List;
import org.junit.After;
import org.junit.Before;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;

/** A song's / trailer's pieces with a VPN on: refused there, carried by the VPN helper. */
@RunWith(RobolectricTestRunner.class)
public class HelperPieceDataSourceTest {
  private static final Uri PIECE =
      Uri.parse("https://rr2---sn-abc.googlevideo.com/videoplayback/id/x/itag/234/file/seg.ts");
  private static final byte[] BYTES = new byte[1000];

  static {
    for (int i = 0; i < BYTES.length; i++) BYTES[i] = (byte) (i * 7);
  }

  private final List<String> asked = new ArrayList<>();
  private int directStatus = 403;
  private boolean installed = true;
  private int helperStatus = 200;
  private int cutAt = -1;

  /** The VPN's side: [directStatus]. */
  private final class Direct implements DataSource {
    private ByteArrayInputStream body;

    @Override
    public void addTransferListener(@NonNull TransferListener listener) {}

    @Override
    public long open(@NonNull DataSpec spec) throws IOException {
      asked.add("direct " + spec.uri.getHost());
      if (directStatus != 200) {
        throw new HttpDataSource.InvalidResponseCodeException(
            directStatus, null, null, Collections.emptyMap(), spec, new byte[0]);
      }
      body = new ByteArrayInputStream(BYTES);
      return BYTES.length;
    }

    @Override
    public int read(@NonNull byte[] buffer, int offset, int length) {
      final int n = body.read(buffer, offset, length);
      return n < 0 ? C.RESULT_END_OF_INPUT : n;
    }

    @Override
    public Uri getUri() {
      return null;
    }

    @Override
    public void close() {}
  }

  private final class Helper implements HelperPieceDataSource.Helper {
    @Override
    public boolean carriesPieces() {
      return installed;
    }

    @NonNull
    @Override
    public HelperPieceDataSource.Reply open(@NonNull Uri uri, long position, long length)
        throws IOException {
      asked.add("helper " + position + " " + length);
      if (!installed) throw new IOException("gone");
      if (helperStatus != 200 && helperStatus != 206) {
        return new HelperPieceDataSource.Reply(
            helperStatus, 0, new ByteArrayInputStream(new byte[0]));
      }
      final int from = helperStatus == 206 ? (int) position : 0;
      final byte[] rest = Arrays.copyOfRange(BYTES, from, BYTES.length);
      return new HelperPieceDataSource.Reply(
          helperStatus,
          rest.length,
          new ByteArrayInputStream(cutAt < 0 ? rest : Arrays.copyOf(rest, cutAt)));
    }
  }

  private byte[] read(DataSpec spec) throws IOException {
    final DataSource source = new HelperPieceDataSource(new Direct(), new Helper());
    try {
      source.open(spec);
      return DataSourceUtil.readToEnd(source);
    } finally {
      source.close();
    }
  }

  @Before
  @After
  public void reset() {
    HelperPieceDataSource.viaHelperUntil = 0;
  }

  @Test
  public void refusedHere_goesThroughTheHelper_andTheNextOnesAtOnce() throws IOException {
    assertArrayEquals(BYTES, read(new DataSpec(PIECE)));
    assertArrayEquals(BYTES, read(new DataSpec(PIECE)));
    assertEquals(
        Arrays.asList("direct rr2---sn-abc.googlevideo.com", "helper 0 -1", "helper 0 -1"), asked);
    // After a while the direct way is tried again (the VPN may be off).
    HelperPieceDataSource.viaHelperUntil = SystemClock.elapsedRealtime();
    directStatus = 200;
    asked.clear();
    assertArrayEquals(BYTES, read(new DataSpec(PIECE)));
    assertEquals(Collections.singletonList("direct rr2---sn-abc.googlevideo.com"), asked);
  }

  @Test
  public void noVpn_theHelperIsNeverAsked() throws IOException {
    directStatus = 200;
    assertArrayEquals(BYTES, read(new DataSpec(PIECE)));
    assertEquals(1, asked.size());
  }

  @Test
  public void aRetryFromTheMiddle_whetherTheServerTakesRangesOrNot() throws IOException {
    final DataSpec rest = new DataSpec.Builder().setUri(PIECE).setPosition(400).build();
    helperStatus = 206;
    assertArrayEquals(Arrays.copyOfRange(BYTES, 400, 1000), read(rest));
    helperStatus = 200;
    assertArrayEquals(Arrays.copyOfRange(BYTES, 400, 1000), read(rest));
    final DataSpec part =
        new DataSpec.Builder().setUri(PIECE).setPosition(400).setLength(100).build();
    assertArrayEquals(Arrays.copyOfRange(BYTES, 400, 500), read(part));
  }

  @Test
  public void anOldHelperOrNone_andTheHelperRefusedToo_keepTheRefusal() {
    installed = false;
    HttpDataSource.InvalidResponseCodeException e =
        assertThrows(
            HttpDataSource.InvalidResponseCodeException.class, () -> read(new DataSpec(PIECE)));
    assertEquals(403, e.responseCode);
    assertEquals(1, asked.size());
    installed = true;
    helperStatus = 403;
    e =
        assertThrows(
            HttpDataSource.InvalidResponseCodeException.class, () -> read(new DataSpec(PIECE)));
    assertEquals(403, e.responseCode);
    assertEquals(0, HelperPieceDataSource.viaHelperUntil);
  }

  @Test
  public void theHelperGoneMidway_backToTheDirectWay() throws IOException {
    read(new DataSpec(PIECE));
    installed = false;
    directStatus = 200;
    assertArrayEquals(BYTES, read(new DataSpec(PIECE)));
    assertEquals(0, HelperPieceDataSource.viaHelperUntil);
  }

  @Test
  public void aPieceCutShort_isAnError_notAnEnd() {
    cutAt = 300;
    assertThrows(IOException.class, () -> read(new DataSpec(PIECE)));
  }

  @Test
  public void otherAddressesAndOtherErrors_neverGoThere() {
    assertFalse(HelperPieceDataSource.isPiece(Uri.parse("https://provider.example/videoplayback")));
    assertFalse(
        HelperPieceDataSource.isPiece(Uri.parse("https://googlevideo.com.evil.test/videoplayback")));
    assertFalse(
        HelperPieceDataSource.isPiece(
            Uri.parse("https://manifest.googlevideo.com/api/manifest/hls_playlist/x")));
    assertTrue(HelperPieceDataSource.isPiece(PIECE));
    assertThrows(
        HttpDataSource.InvalidResponseCodeException.class,
        () -> read(new DataSpec(Uri.parse("http://provider.example/live/1.ts"))));
    directStatus = 404;
    assertThrows(
        HttpDataSource.InvalidResponseCodeException.class, () -> read(new DataSpec(PIECE)));
    assertEquals(2, asked.size());
  }
}
