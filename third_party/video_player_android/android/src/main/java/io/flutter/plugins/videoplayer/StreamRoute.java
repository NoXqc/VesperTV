// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only
// VesperTV's own file: GNU GPL v3 with the App Store exception, not BSD (see
// LICENSE-VESPERTV.md in the video_player_android folder).

package io.flutter.plugins.videoplayer;

import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.util.HashMap;
import java.util.Map;
import okhttp3.Call;
import okhttp3.OkHttpClient;
import okhttp3.Request;
import okhttp3.Response;
import okhttp3.ResponseBody;

/**
 * One request the way a playlist's streams go: with its DNS ({@link StreamDns}) or through its
 * WireGuard tunnel ({@link StreamTunnel}). For the app's own copies of a stream (a programme saved
 * from catch-up: CatchupSave.kt), which must ask as the replay itself does. Redirects are the
 * caller's: it decides what each host may see.
 */
public final class StreamRoute {
  private StreamRoute() {}

  /** One answer; {@link #close()} may be called from any thread. */
  public static final class Reply {
    private final Call call;
    private final Response response;

    private Reply(Call call, Response response) {
      this.call = call;
      this.response = response;
    }

    public int code() {
      return response.code();
    }

    @Nullable
    public String header(@NonNull String name) {
      return response.header(name);
    }

    @NonNull
    public InputStream body() {
      ResponseBody body = response.body();
      return body == null ? new ByteArrayInputStream(new byte[0]) : body.byteStream();
    }

    public void close() {
      // Cancelled first: closing alone would read the rest of the answer to keep the connection.
      call.cancel();
      response.close();
    }
  }

  /**
   * GET {@code url} through the tunnel at {@code control} / {@code token} ({@code control} below 0 =
   * no tunnel), else with the DNS {@code dns} ("cloudflare", "google", "auto").
   */
  @NonNull
  public static Reply get(
      @NonNull String url,
      @NonNull Map<String, String> headers,
      @Nullable String dns,
      int control,
      @Nullable String token)
      throws IOException {
    OkHttpClient client;
    if (control >= 0) {
      client = StreamTunnel.client(control, token == null ? "" : token);
    } else {
      Map<String, String> choice = new HashMap<>();
      if (dns != null) choice.put(StreamDns.HEADER, dns);
      StreamDns found = StreamDns.take(choice);
      if (found == null) throw new IOException("no route");
      client = StreamDns.client(found.kind);
    }
    Request.Builder request;
    try {
      request = new Request.Builder().url(url);
    } catch (IllegalArgumentException e) {
      // Its message holds the link.
      throw new IOException("not a web link");
    }
    for (Map.Entry<String, String> h : headers.entrySet()) {
      request.header(h.getKey(), h.getValue());
    }
    // The same connections, without following redirects.
    Call call =
        client
            .newBuilder()
            .followRedirects(false)
            .followSslRedirects(false)
            .build()
            .newCall(request.build());
    return new Reply(call, call.execute());
  }
}
