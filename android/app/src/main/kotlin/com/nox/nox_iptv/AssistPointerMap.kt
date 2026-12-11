// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only
package com.nox.nox_iptv

/**
 * Where a remote helper's click lands (dev-notes/remote-assist.md). The frame the helper clicks on is
 * VesperTV's whole Flutter view scaled down, so a click arrives as fractions of that view.
 * No Android types here: unit tested on the JVM.
 */
object AssistPointerMap {
    /** A tap's finger stays down this long. */
    const val TAP_MS = 40L

    /** A long press is never shorter than this (Flutter's long press fires at 500 ms). */
    const val LONG_PRESS_MIN_MS = 600L
    const val LONG_PRESS_MAX_MS = 5000L

    /**
     * [fx], [fy] (0..1 of the view) as window pixels for a view at [left], [top], [width] x [height],
     * always inside it; null for a click outside the picture or a view with no size.
     */
    fun toWindow(fx: Double, fy: Double, left: Int, top: Int, width: Int, height: Int): Pair<Float, Float>? {
        if (width <= 0 || height <= 0) return null
        // Written this way round so NaN is refused too.
        if (!(fx >= 0.0 && fx <= 1.0 && fy >= 0.0 && fy <= 1.0)) return null
        val x = (fx * width).toFloat().coerceAtMost(width - 1f)
        val y = (fy * height).toFloat().coerceAtMost(height - 1f)
        return Pair(left + x, top + y)
    }

    /** How long the finger stays down for a message's `hold` (0 = a tap). */
    fun pressMs(hold: Long): Long =
        if (hold <= 0) TAP_MS else hold.coerceIn(LONG_PRESS_MIN_MS, LONG_PRESS_MAX_MS)

    /** The helper's wheel notches (up negative) as Android's AXIS_VSCROLL (up positive). */
    fun vscroll(dy: Int): Float = (-dy.coerceIn(-10, 10)).toFloat()
}
