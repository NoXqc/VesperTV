// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only
package com.nox.nox_iptv

import android.app.UiModeManager
import android.content.Context
import android.content.pm.PackageManager
import android.content.res.Configuration

/**
 * Is this a television? Android's word for it, or the viewer's: cheap boxes run a tablet's Android and
 * say they are no TV (A95X MAX, Android 8.1, LOG-AE4QF6), so they got the phone's version of everything.
 * Settings > Appearance > Size, language & clock > Layout > TV makes such a box a TV from the next
 * launch on.
 */
internal object TvDevice {
    /** Dart's AppConstants.keyTvBox. */
    private const val CHOICE = "flutter.vesper_tv_box"

    /** TV UI mode, or the leanback / television feature (Fire TV reports its UI mode unevenly). */
    fun androidSays(context: Context): Boolean {
        val uiMode = context.getSystemService(Context.UI_MODE_SERVICE) as? UiModeManager
        // Leanback is what a TV launcher requires of an app, and is present on Fire TV even
        // where the UI mode is reported inconsistently, so either signal is enough.
        return uiMode?.currentModeType == Configuration.UI_MODE_TYPE_TELEVISION ||
            context.packageManager.hasSystemFeature(PackageManager.FEATURE_LEANBACK) ||
            context.packageManager.hasSystemFeature(PackageManager.FEATURE_TELEVISION)
    }

    /** What the app goes by. Rows on the TV's own home screen ask Android's features instead. */
    fun isTv(context: Context): Boolean = androidSays(context) || try {
        context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            .getBoolean(CHOICE, false)
    } catch (_: ClassCastException) {
        false
    }
}
