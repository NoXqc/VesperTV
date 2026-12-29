// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only
// VesperTV's own file: GNU GPL v3 with the App Store exception, not BSD (see
// LICENSE-VESPERTV.md in the video_player_android folder).
package io.flutter.plugins.videoplayer;

import static org.junit.Assert.assertArrayEquals;
import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertThrows;
import static org.junit.Assert.assertTrue;

import android.net.Uri;
import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import androidx.media3.common.C;
import androidx.media3.common.PlaybackException;
import androidx.media3.datasource.DataSource;
import androidx.media3.datasource.DataSpec;
import androidx.media3.datasource.HttpDataSource;
import androidx.media3.datasource.TransferListener;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.List;
import java.util.Map;
import org.junit.After;
import org.junit.Before;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;

/**
 * A live channel cut by its provider, whose reconnect the provider refuses: Tuliprox answers with
 * its "This Channel is Currently Unavailable" video (HTTP 200, X-Tuliprox-Fallback). The app took
 * it for the channel and stayed on it until the viewer changed channel (owner's server,
 * 2026-12-29: TSN cut every 4-20 min, stuck three times in an hour).
 */
@RunWith(RobolectricTestRunner.class)
public final class LiveReconnectClipTest {
  private static final Uri LIVE = Uri.parse("http://example.com/live/u/p/1.ts");
  private static final String CHANNEL = null;
  private long[] delays;

  @Before
  public void setUp() {
    delays = LiveReconnectDataSource.attemptDelaysMs;
    LiveReconnectDataSource.attemptDelaysMs = new long[] {0, 1, 1, 1, 1, 1};
  }

  @After
  public void tearDown() {
    LiveReconnectDataSource.attemptDelaysMs = delays;
  }

  /** A Tuliprox server: each connection is the channel (null) or the video for that reason. */
  private static final class Server implements DataSource {
    private final String[] answers;
    int opened = 0;
    boolean open;
    final List<Integer> read = new ArrayList<>();
    private int left;

    Server(String... answers) {
      this.answers = answers;
    }

    @Nullable
    private String answer() {
      return answers[Math.min(opened, answers.length) - 1];
    }

    @Override
    public long open(@NonNull DataSpec spec) {
      assertFalse("the refused connection is closed first", open);
      open = true;
      opened++;
      left = 4;
      return C.LENGTH_UNSET;
    }

    @Override
    public int read(@NonNull byte[] buffer, int offset, int length) {
      if (left == 0) return C.RESULT_END_OF_INPUT;
      left--;
      if (!read.contains(opened)) read.add(opened);
      buffer[offset] = (byte) opened;
      return 1;
    }

    @NonNull
    @Override
    public Map<String, List<String>> getResponseHeaders() {
      String a = answer();
      return a == null
          ? Collections.emptyMap()
          : Collections.singletonMap("x-tuliprox-fallback", Collections.singletonList(a));
    }

    @Nullable
    @Override
    public Uri getUri() {
      return LIVE;
    }

    @Override
    public void addTransferListener(@NonNull TransferListener l) {}

    @Override
    public void close() {
      open = false;
    }
  }

  private final StreamStats stats = new StreamStats(null);

  /** One connection as the player (or the pause copy) opens it, read to its end. */
  private byte[] play(DataSource server) throws IOException {
    LiveReconnectDataSource source = new LiveReconnectDataSource(server, stats);
    source.open(new DataSpec.Builder().setUri(LIVE).build());
    ByteArrayOutputStream got = new ByteArrayOutputStream();
    byte[] buf = new byte[8];
    int n;
    while ((n = source.read(buf, 0, buf.length)) != C.RESULT_END_OF_INPUT) {
      got.write(buf, 0, n);
      stats.bytes.addAndGet(n);
    }
    source.close();
    return got.toByteArray();
  }

  private static byte[] from(int connection) {
    byte[] b = new byte[4];
    Arrays.fill(b, (byte) connection);
    return b;
  }

  @Test
  public void aRefusedReconnect_triesAgain_theVideoIsNeverRead() throws IOException {
    stats.allowReconnect = true;
    Server server = new Server(CHANNEL, "channel_unavailable", "channel_unavailable", CHANNEL);
    assertArrayEquals(from(1), play(server));
    assertArrayEquals("the channel, not the video", from(4), play(server));
    assertEquals(Arrays.asList(1, 4), server.read);
    assertTrue(stats.lastReconnect, stats.lastReconnect.contains("server closed"));
  }

  @Test
  public void theProvidersPlacesFull_onAReconnect_triesAgainToo() throws IOException {
    stats.allowReconnect = true;
    Server server = new Server(CHANNEL, "provider_connections_exhausted", CHANNEL);
    play(server);
    assertArrayEquals(from(3), play(server));
  }

  @Test
  public void aSecondCut_afterAReconnect_triesAgain() throws IOException {
    stats.allowReconnect = true;
    Server server =
        new Server(CHANNEL, "channel_unavailable", CHANNEL, "channel_unavailable", CHANNEL);
    play(server);
    assertArrayEquals(from(3), play(server));
    assertArrayEquals(from(5), play(server));
  }

  @Test
  public void refusedEveryTime_failsLikeARefusalWithTheReason() throws IOException {
    stats.allowReconnect = true;
    Server server = new Server(CHANNEL, "channel_unavailable");
    play(server);
    HttpDataSource.InvalidResponseCodeException e =
        assertThrows(
            HttpDataSource.InvalidResponseCodeException.class, () -> play(server));
    assertEquals(503, e.responseCode);
    assertEquals("each try is one connection", 1 + 6, server.opened);
    assertFalse(server.open);
    assertEquals(Collections.singletonList(1), server.read);
    // The error screen's words: the same as for a server that answers with the status itself.
    String told =
        ExoPlayerEventListener.describeCause(
            new PlaybackException("x", e, PlaybackException.ERROR_CODE_IO_BAD_HTTP_STATUS));
    assertTrue(told, told.contains("[HTTP 503] [Tuliprox channel_unavailable]"));
  }

  @Test
  public void aChannelThatNeverPlayed_showsTheVideo_asBefore() throws IOException {
    stats.allowReconnect = true;
    Server server = new Server("channel_unavailable", "channel_unavailable", CHANNEL);
    assertArrayEquals(from(1), play(server));
    // The server ends its video after a few seconds: the next one shows too, then the channel.
    assertArrayEquals(from(2), play(server));
    assertArrayEquals(from(3), play(server));
  }

  @Test
  public void reasonsThatWaitingDoesNotChange_showTheVideo_asBefore() throws IOException {
    for (String reason :
        new String[] {
          "user_account_expired", "user_connections_exhausted", "low_priority_preempted",
          "maintenance", "panel_api_provisioning"
        }) {
      StreamStats one = new StreamStats(null);
      one.allowReconnect = true;
      Server server = new Server(CHANNEL, reason);
      LiveReconnectDataSource source = new LiveReconnectDataSource(server, one);
      source.open(new DataSpec.Builder().setUri(LIVE).build());
      one.bytes.set(4);
      source.close();
      source.open(new DataSpec.Builder().setUri(LIVE).build());
      assertEquals(reason, 2, server.opened);
      assertTrue(reason, server.open);
    }
  }

  @Test
  public void notTheMainPlayersLiveStream_asBefore() throws IOException {
    // A Multiview screen, a film: allowReconnect is off.
    Server server = new Server(CHANNEL, "channel_unavailable");
    play(server);
    assertArrayEquals(from(2), play(server));
  }
}
