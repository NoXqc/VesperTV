// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

#ifndef RUNNER_MOUSE_PACE_H_
#define RUNNER_MOUSE_PACE_H_

// Hands Flutter at most ~200 mouse movements a second, always the newest.
//
// Flutter's Linux task runner (engine, fl_task_runner.cc) restarts its 1 ms
// timer on every task posted to it, and every mouse movement posts one. A
// mouse that reports 1000 times a second or more keeps restarting it: nothing
// of the app runs (timers, frames, the video's texture) until the mouse rests.
// GitHub #30: 0 frames dropped with the mouse still, 64-89 % and freezes of up
// to 6.6 s while it moved.
//
// Call once, after GTK is initialized.
void mouse_pace_install();

#endif  // RUNNER_MOUSE_PACE_H_
