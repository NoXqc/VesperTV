# media_kit_video 2.0.1, patched for GPU video on Linux

A copy of media_kit_video **2.0.1** (pub.dev; `example/` left out) used through
`dependency_overrides` in the app's pubspec.yaml. Only `linux/` differs from
pub.dev; Windows, macOS, iOS, Android and the Dart code are upstream's.
`VESPERTV-linux.patch` is the whole change (`git apply --directory=third_party/media_kit_video`
on a fresh copy of the pub.dev package).

**Why (GitHub #30, 2026-12-02):** on Flutter 3.38+ every Linux video output fell
back to CPU drawing ("EGL display or context is invalid" then "S/W rendering"),
even with Software video off: 4K dropped about a third of its frames.

- 2.0.1 creates mpv's OpenGL ES context from whatever EGL display / context is
  current on the GTK main thread. Flutter's own contexts are only current on
  its raster thread, so nothing is.
- On X11 GDK leaves its GLX context current on that thread, and libglvnd then
  refuses any EGL `eglMakeCurrent` there (EGL_BAD_ACCESS 0x3002).
- Turning Impeller off doesn't change this: Skia runs on the same threads and
  contexts (checked with a build).

**What the patch does:**
- Opens the EGL display the way Flutter does (`eglGetPlatformDisplayEXT` on GDK's
  native display; the same display, so EGLImages pass between the two) and gives
  mpv its own OpenGL ES context on it.
- Sets GDK's context aside around every `eglMakeCurrent`, including dispose, and
  puts it back. The Moonfin fork (RadicalMuffinMan/media-kit PR #1) skipped dispose:
  the whole window stopped drawing after the first player closed on X11.
- Tests a 1x1 EGLImage first, so a driver that can't share falls back to CPU
  drawing instead of a black picture.
- Includes upstream main f702a643 (not on pub.dev): `BLOCK_FOR_TARGET_TIME=0`, so
  mpv no longer holds Flutter's raster thread until each frame's display time.
- mpv draws into a private texture, copied each frame into the one Flutter
  samples (media-kit #1463, black picture on Mesa).
- An EGL fence (`eglWaitSyncKHR`) so Flutter waits for mpv's frame on the GPU.
- One lock, so the raster thread never draws while the GTK thread frees an output.
- Logs say which path was taken:
  `media_kit: VideoOutput: H/W rendering with isolated EGL context (X11, <GPU>, OpenGL ES ...)`,
  or why it fell back to S/W rendering.

Based on media-kit/media-kit PR #1466 (freeKC, MIT), which fixes
media-kit/media-kit#1404.

**Tested:**
- A Flutter 3.47.9 test app in Docker (Ubuntu 24.04, Mesa llvmpipe) on X11 (Xvfb)
  and Wayland (headless Weston): two players in a row, two at once with one closed
  mid-play, and Software video on.
- Stock 2.0.1 fell back to S/W on X11 every time; the patch drew on the GPU and the
  window kept painting.
- On real graphics cards since 2026-12-23 / 25 (GitHub #30, test Flatpak 1347): AMD RX 9070 XT, UHD 4K50 full
  screen, Wayland and X11: 0 frames dropped; Intel Iris Xe: "noticeably smoother" than CPU drawing. What still
  dropped frames there was the mouse: Flutter's task runner, fixed in linux/runner/mouse_pace.cc.

**Known limit:** on X11 Flutter itself copies every window frame through the CPU
(sharing is only enabled on Wayland: `fl_view_renderer.cc`,
`fl_compositor_opengl.cc`). That cost grows with the window size, not the video's.
Notes: dev-notes/linux.md "GitHub #30".

If media_kit_video is bumped: re-copy it here and re-apply the patch, unless
upstream has released #1466 (then drop this copy).
