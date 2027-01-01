// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

/// An mpv log line that says nothing is wrong and must not reach
/// `stream.log` / `stream.error`: with `ad-lavc-o=target_level=-31`
/// (VesperTV's DesktopAudio.dolbyLevelOption) every audio decoder without
/// that option (all but AC-3 / E-AC-3) logs "AVOption 'target_level' not
/// found." as an error and plays on.
bool isIgnoredMpvLog(String prefix, String text) =>
    prefix == 'ad' && text.contains("'target_level' not found");
