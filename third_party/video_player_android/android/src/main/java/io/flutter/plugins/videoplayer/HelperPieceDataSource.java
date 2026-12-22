// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only
// VesperTV's own file: GNU GPL v3 with the App Store exception, not BSD (see
// LICENSE-VESPERTV.md in the video_player_android folder).
//
// V-Musik's songs and the trailers with a VPN on. The VPN helper add-on (android/sportshelper) looks
// a title up on the viewer's own line, and the pieces it lists answer only that line: fetched through
// the VPN they are HTTP 403 (owner's Homatics, VPN on, 2026-12-21; the same piece 200 at home, for
// sound and picture alike). So a piece the direct connection is refused goes through the helper
// (version 3+), and the next ones do so at once for a while. Only these pieces: every other address
// goes to the source underneath untouched.
package io.flutter.plugins.videoplayer;

import android.content.Context;
import android.content.pm.PackageInfo;
import android.net.Uri;
import android.os.Build;
import android.os.ParcelFileDescriptor;
import android.os.SystemClock;
import android.util.Log;
import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import androidx.annotation.OptIn;
import androidx.annotation.VisibleForTesting;
import androidx.media3.common.C;
import androidx.media3.common.util.UnstableApi;
import androidx.media3.datasource.BaseDataSource;
import androidx.media3.datasource.DataSource;
import androidx.media3.datasource.DataSpec;
import androidx.media3.datasource.HttpDataSource;
import androidx.media3.datasource.TransferListener;
import java.io.EOFException;
import java.io.IOException;
import java.io.InputStream;
import java.util.Collections;
import java.util.List;
import java.util.Map;

@OptIn(markerClass = UnstableApi.class)
public final class HelperPieceDataSource implements DataSource {
  private static final String TAG = "VesperVpnHelper";
  private static final String HELPER = "com.nox.nox_iptv.sportshelper";
  /** The first helper that carries pieces (its FetchProvider `/piece`). */
  @VisibleForTesting static final int PIECES_VERSION = 3;
  /** After a refusal the pieces go through the helper at once for this long. */
  @VisibleForTesting static final long STICKY_MS = 30 * 60_000;

  /** The helper's answer to one piece. */
  static final class Reply {
    final int status;
    /** The body's length, -1 when the server didn't say. */
    final long length;
    final InputStream body;

    Reply(int status, long length, InputStream body) {
      this.status = status;
      this.length = length;
      this.body = body;
    }
  }

  /** The add-on, or a test's stand-in. */
  interface Helper {
    boolean carriesPieces();

    @NonNull
    Reply open(@NonNull Uri uri, long position, long length) throws IOException;
  }

  /** Until when pieces go through the helper at once (elapsed realtime), for every player. */
  @VisibleForTesting static volatile long viaHelperUntil;

  private final DataSource direct;
  private final Helper helper;
  private final HelperSource through;
  @Nullable private DataSource opened;

  @VisibleForTesting
  HelperPieceDataSource(@NonNull DataSource direct, @NonNull Helper helper) {
    this.direct = direct;
    this.helper = helper;
    this.through = new HelperSource(helper);
  }

  /** [direct] with the helper behind it for the music service's pieces. */
  @NonNull
  public static DataSource.Factory wrap(
      @NonNull Context context, @NonNull DataSource.Factory direct) {
    final Helper helper = new AddOn(context.getApplicationContext());
    return () -> new HelperPieceDataSource(direct.createDataSource(), helper);
  }

  /** Whether [uri] belongs to the service whose pieces the helper carries (a playlist or a piece). */
  static boolean isService(@Nullable Uri uri) {
    final String host = uri == null ? null : uri.getHost();
    return host != null && host.toLowerCase(java.util.Locale.ROOT).endsWith(".googlevideo.com");
  }

  /** A sound / picture piece (the helper's HelperRules.allowedPiece: change both). */
  static boolean isPiece(@Nullable Uri uri) {
    if (!isService(uri) || !"https".equals(uri.getScheme())) return false;
    final String path = uri.getPath();
    return path != null && (path.equals("/videoplayback") || path.startsWith("/videoplayback/"));
  }

  @Override
  public void addTransferListener(@NonNull TransferListener listener) {
    direct.addTransferListener(listener);
    through.addTransferListener(listener);
  }

  @Override
  public long open(@NonNull DataSpec spec) throws IOException {
    if (!isPiece(spec.uri)) return openDirect(spec);
    if (SystemClock.elapsedRealtime() < viaHelperUntil) {
      try {
        return openThrough(spec);
      } catch (IOException e) {
        // The helper is gone, or inside the VPN now: the direct way decides again.
        viaHelperUntil = 0;
        Log.w(TAG, "piece through the helper failed (" + e.getMessage() + "), asking directly");
        closeQuietly(through);
        return openDirect(spec);
      }
    }
    try {
      return openDirect(spec);
    } catch (HttpDataSource.InvalidResponseCodeException e) {
      if (e.responseCode != 403 || !helper.carriesPieces()) throw e;
      closeQuietly(direct);
      final long length;
      try {
        length = openThrough(spec);
      } catch (IOException viaHelper) {
        Log.w(TAG, "piece refused (403), and through the helper: " + viaHelper.getMessage());
        closeQuietly(through);
        // The refusal is what the player and the log should name.
        opened = direct;
        throw e;
      }
      viaHelperUntil = SystemClock.elapsedRealtime() + STICKY_MS;
      Log.i(TAG, "piece refused (403) here, fine through the helper: the next ones go there");
      return length;
    }
  }

  private long openDirect(DataSpec spec) throws IOException {
    opened = direct;
    return direct.open(spec);
  }

  private long openThrough(DataSpec spec) throws IOException {
    opened = through;
    return through.open(spec);
  }

  private static void closeQuietly(DataSource source) {
    try {
      source.close();
    } catch (IOException ignored) {
      // Its open failed already.
    }
  }

  @Override
  public int read(@NonNull byte[] buffer, int offset, int length) throws IOException {
    final DataSource source = opened;
    if (source == null) throw new IOException("not open");
    return source.read(buffer, offset, length);
  }

  @Nullable
  @Override
  public Uri getUri() {
    return opened == null ? null : opened.getUri();
  }

  @NonNull
  @Override
  public Map<String, List<String>> getResponseHeaders() {
    return opened == null ? Collections.emptyMap() : opened.getResponseHeaders();
  }

  @Override
  public void close() throws IOException {
    final DataSource source = opened;
    opened = null;
    if (source != null) source.close();
  }

  /** One piece read from the helper's pipe. */
  private static final class HelperSource extends BaseDataSource {
    private final Helper helper;
    @Nullable private InputStream body;
    @Nullable private Uri uri;
    private long left = C.LENGTH_UNSET;
    private boolean started;

    HelperSource(Helper helper) {
      super(/* isNetwork= */ true);
      this.helper = helper;
    }

    @Override
    public long open(@NonNull DataSpec spec) throws IOException {
      transferInitializing(spec);
      final Reply reply = helper.open(spec.uri, spec.position, spec.length);
      body = reply.body;
      uri = spec.uri;
      if (reply.status != 200 && reply.status != 206) throw new IOException("HTTP " + reply.status);
      left = reply.length < 0 ? C.LENGTH_UNSET : reply.length;
      if (reply.status == 200 && spec.position > 0) {
        // The server sent the whole piece: up to the place asked for.
        skip(spec.position);
        if (left != C.LENGTH_UNSET) left -= spec.position;
      }
      if (spec.length != C.LENGTH_UNSET) {
        left = left == C.LENGTH_UNSET ? spec.length : Math.min(left, spec.length);
      }
      started = true;
      transferStarted(spec);
      return left;
    }

    private void skip(long bytes) throws IOException {
      final byte[] sink = new byte[16 * 1024];
      while (bytes > 0) {
        final int n = body.read(sink, 0, (int) Math.min(sink.length, bytes));
        if (n < 0) throw new EOFException("piece shorter than its place");
        bytes -= n;
      }
    }

    @Override
    public int read(@NonNull byte[] buffer, int offset, int length) throws IOException {
      if (length == 0) return 0;
      if (left == 0 || body == null) return C.RESULT_END_OF_INPUT;
      final int want = left == C.LENGTH_UNSET ? length : (int) Math.min(left, length);
      final int n = body.read(buffer, offset, want);
      if (n < 0) {
        // The helper (or its connection) ended early: a load error, retried from here.
        if (left != C.LENGTH_UNSET) throw new EOFException("piece cut short");
        return C.RESULT_END_OF_INPUT;
      }
      if (left != C.LENGTH_UNSET) left -= n;
      bytesTransferred(n);
      return n;
    }

    @Nullable
    @Override
    public Uri getUri() {
      return uri;
    }

    @Override
    public void close() throws IOException {
      final InputStream stream = body;
      body = null;
      uri = null;
      try {
        if (stream != null) stream.close();
      } finally {
        if (started) {
          started = false;
          transferEnded();
        }
      }
    }
  }

  /** The installed VPN helper: a pipe whose first line is `<HTTP status> <length or -1>`. */
  private static final class AddOn implements Helper {
    private final Context context;

    AddOn(Context context) {
      this.context = context;
    }

    @Override
    public boolean carriesPieces() {
      try {
        final PackageInfo info = context.getPackageManager().getPackageInfo(HELPER, 0);
        final long version =
            Build.VERSION.SDK_INT >= 28 ? info.getLongVersionCode() : info.versionCode;
        return version >= PIECES_VERSION;
      } catch (Exception e) {
        return false;
      }
    }

    @NonNull
    @Override
    public Reply open(@NonNull Uri uri, long position, long length) throws IOException {
      final Uri ask =
          new Uri.Builder()
              .scheme("content")
              .authority(HELPER + ".fetch")
              .appendPath("piece")
              .appendQueryParameter("u", uri.toString())
              .appendQueryParameter("from", Long.toString(position))
              .appendQueryParameter("length", Long.toString(length))
              .build();
      final ParcelFileDescriptor pipe;
      try {
        pipe = context.getContentResolver().openFileDescriptor(ask, "r");
      } catch (RuntimeException e) {
        throw new IOException("helper: " + e.getClass().getSimpleName());
      }
      if (pipe == null) throw new IOException("helper: no pipe");
      final InputStream body = new ParcelFileDescriptor.AutoCloseInputStream(pipe);
      try {
        final StringBuilder head = new StringBuilder();
        while (true) {
          final int b = body.read();
          if (b < 0) throw new EOFException("helper: no answer");
          if (b == '\n') break;
          head.append((char) b);
          if (head.length() > 40) throw new IOException("helper: bad answer");
        }
        final String[] parts = head.toString().trim().split(" ");
        return new Reply(Integer.parseInt(parts[0]), Long.parseLong(parts[1]), body);
      } catch (IOException | RuntimeException e) {
        body.close();
        throw e instanceof IOException ? (IOException) e : new IOException("helper: bad answer");
      }
    }
  }
}
