// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only
// VesperTV's own file: GNU GPL v3 with the App Store exception, not BSD (see
// LICENSE-VESPERTV.md in the video_player_android folder).
package io.flutter.plugins.videoplayer;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertNotNull;
import static org.junit.Assert.assertNull;
import static org.junit.Assert.assertTrue;
import static org.mockito.Mockito.mock;

import android.content.Context;
import android.util.LongSparseArray;
import android.view.SurfaceHolder;
import android.view.SurfaceView;
import androidx.media3.exoplayer.ExoPlayer;
import androidx.media3.exoplayer.video.MediaCodecVideoRenderer;
import androidx.test.core.app.ApplicationProvider;
import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import io.flutter.plugins.videoplayer.platformview.PlatformViewVideoPlayer;
import java.util.HashMap;
import java.util.Map;
import org.junit.After;
import org.junit.Before;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;

/** Dart's switch for {@link RestingVideoRenderer}, on real players. */
@RunWith(RobolectricTestRunner.class)
public class PictureRestBridgeTest {
  private final LongSparseArray<VideoPlayer> players = new LongSparseArray<>();
  private Context context;
  private StatsBridge bridge;

  @Before
  public void setUp() {
    context = ApplicationProvider.getApplicationContext();
    bridge = new StatsBridge(mock(BinaryMessenger.class), players);
  }

  @After
  public void tearDown() {
    for (int i = 0; i < players.size(); i++) players.valueAt(i).dispose();
  }

  private VideoPlayer player(long id, SurfaceHolder holder) {
    return player(id, holder, holder != null);
  }

  private VideoPlayer player(long id, SurfaceHolder holder, boolean canRest) {
    VideoPlayerOptions options = new VideoPlayerOptions();
    options.pictureCanRest = canRest;
    options.nativeSurfaceHolder = holder;
    VideoPlayer player =
        PlatformViewVideoPlayer.create(
            context,
            mock(VideoPlayerCallbacks.class),
            new FakeVideoAsset("https://example.com/live.ts"),
            options);
    players.put(id, player);
    return player;
  }

  private Object call(String method, long id, Object on) {
    Map<String, Object> args = new HashMap<>();
    args.put("playerId", id);
    if (on != null) args.put("on", on);
    Object[] answer = new Object[1];
    MethodChannel.Result result =
        new MethodChannel.Result() {
          @Override
          public void success(Object value) {
            answer[0] = value;
          }

          @Override
          public void error(String code, String message, Object details) {
            answer[0] = code;
          }

          @Override
          public void notImplemented() {
            answer[0] = "notImplemented";
          }
        };
    bridge.onMethodCall(new MethodCall(method, args), result);
    return answer[0];
  }

  private static int renderers(ExoPlayer exo, Class<?> kind) {
    int n = 0;
    for (int i = 0; i < exo.getRendererCount(); i++) {
      if (exo.getRenderer(i).getClass() == kind) n++;
    }
    return n;
  }

  @Test
  public void theMainPlayerOnTheNativeSurfaceCanRest() {
    VideoPlayer player = player(1, new SurfaceView(context).getHolder());
    assertNotNull(player.pictureRest);
    assertEquals(1, renderers(player.getExoPlayer(), RestingVideoRenderer.class));
    assertEquals("instead of the stock one, not beside it",
        0, renderers(player.getExoPlayer(), MediaCodecVideoRenderer.class));
    assertFalse(player.pictureRest.isWanted());

    assertEquals(true, call("setPictureRest", 1, true));
    assertTrue(player.pictureRest.isWanted());
    assertEquals(false, call("setPictureRest", 1, false));
    assertFalse(player.pictureRest.isWanted());
    Map<?, ?> stats = (Map<?, ?>) call("getStats", 1, null);
    assertEquals(false, stats.get("resting"));
  }

  @Test
  public void aPlayerPreparedBeforeItGetsTheSurfaceCanRestToo() {
    // A backup server's player, made while the old one still has the surface.
    assertNotNull(player(3, null, true).pictureRest);
    assertEquals(true, call("setPictureRest", 3, true));
  }

  @Test
  public void anotherChannelOnTheSamePlayerStartsWithItsPicture() {
    VideoPlayer player = player(1, new SurfaceView(context).getHolder());
    call("setPictureRest", 1, true);
    player.replaceNativeStream(context, new FakeVideoAsset("https://example.com/other.ts"));
    assertFalse(player.pictureRest.isWanted());
  }

  @Test
  public void aPlayerOffTheNativeSurfaceKeepsTheStockRenderer_andSaysNo() {
    VideoPlayer player = player(2, null);
    assertNull(player.pictureRest);
    assertEquals(0, renderers(player.getExoPlayer(), RestingVideoRenderer.class));
    assertEquals(1, renderers(player.getExoPlayer(), MediaCodecVideoRenderer.class));
    assertEquals(false, call("setPictureRest", 2, true));
    assertFalse(((Map<?, ?>) call("getStats", 2, null)).containsKey("resting"));
  }

  @Test
  public void aPlayerThatIsGoneIsAnErrorDartIgnores() {
    assertEquals("no_player", call("setPictureRest", 9, false));
  }
}
