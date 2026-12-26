// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

#include "mouse_pace.h"

#include <gtk/gtk.h>

namespace {

// Shorter than a frame of a 165 Hz screen, longer than the task runner's 1 ms.
constexpr gint64 kGapMicros = 5000;

// The newest movement not handed on yet, and the timer that will.
GdkEvent* held = nullptr;
guint timer = 0;
gint64 last_sent = 0;

void send_held() {
  if (timer != 0) {
    g_source_remove(timer);
    timer = 0;
  }
  if (held == nullptr) return;
  GdkEvent* event = held;
  held = nullptr;
  last_sent = g_get_monotonic_time();
  gtk_main_do_event(event);
  gdk_event_free(event);
}

gboolean on_timer(gpointer) {
  timer = 0;
  send_held();
  return G_SOURCE_REMOVE;
}

void on_event(GdkEvent* event, gpointer) {
  if (event->type != GDK_MOTION_NOTIFY) {
    // A click, a key or leaving the window comes after the movement before it.
    send_held();
    gtk_main_do_event(event);
    return;
  }
  if (held != nullptr &&
      (held->motion.window != event->motion.window ||
       held->motion.device != event->motion.device ||
       held->motion.state != event->motion.state)) {
    send_held();
  }
  gint64 since = g_get_monotonic_time() - last_sent;
  if (held == nullptr && since >= kGapMicros) {
    last_sent = g_get_monotonic_time();
    gtk_main_do_event(event);
    return;
  }
  if (held != nullptr) gdk_event_free(held);
  held = gdk_event_copy(event);
  if (timer == 0) {
    gint64 wait = CLAMP(kGapMicros - since, 1000, kGapMicros);
    timer = g_timeout_add(static_cast<guint>(wait / 1000), on_timer, nullptr);
  }
}

}  // namespace

void mouse_pace_install() {
  // GTK's own handler is gtk_main_do_event, set in gtk_init.
  gdk_event_handler_set(on_event, nullptr, nullptr);
}
