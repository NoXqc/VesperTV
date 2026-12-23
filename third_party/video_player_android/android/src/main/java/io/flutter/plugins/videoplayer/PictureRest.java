// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only
// VesperTV's own file: GNU GPL v3 with the App Store exception, not BSD (see
// LICENSE-VESPERTV.md in the video_player_android folder).
// VesperTV patch: the main player's picture rests (see RestingVideoRenderer).
package io.flutter.plugins.videoplayer;

/**
 * Switch + readings shared by Dart (StatsBridge {@code setPictureRest}, main thread) and one
 * player's {@link RestingVideoRenderer} (playback thread).
 */
public final class PictureRest {
  private volatile boolean wanted;
  private volatile boolean resting;
  private volatile long releaseMs = -1;
  private volatile long startMs = -1;

  /** On: the decoder is let go at the next turn. Off: it starts again there. */
  public void setWanted(boolean value) {
    wanted = value;
  }

  public boolean isWanted() {
    return wanted;
  }

  /** The picture really rests now: no decoder runs, no new frame will be counted. */
  public boolean isResting() {
    return resting;
  }

  /** How long letting the decoder go took, -1 = never. */
  public long releaseMs() {
    return releaseMs;
  }

  /** How long the last decoder start took, -1 = never. */
  public long startMs() {
    return startMs;
  }

  void noteResting(boolean value) {
    resting = value;
  }

  void noteReleased(long ms) {
    releaseMs = ms;
  }

  void noteStarted(long ms) {
    startMs = ms;
  }
}
