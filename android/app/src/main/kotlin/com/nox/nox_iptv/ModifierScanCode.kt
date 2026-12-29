// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only
package com.nox.nox_iptv

import android.view.KeyEvent

/**
 * Some boxes' remotes send a button with the scan code of a keyboard's Ctrl, Shift or Alt: the A95X
 * MAX's OK is scan code 97, right Ctrl (Madmatoster, LOG-AE4QF6, 2026-12-28).
 *
 * Android's key code says OK, but Flutter tells the physical key by its scan code
 * (KeyEmbedderResponder): before each event it checks Ctrl, Shift and Alt against the event's meta
 * state, finds "right Ctrl" down while Ctrl isn't, makes up a Ctrl release and then drops the real
 * release of OK. Everything that acts on the release did nothing (each row with a hold menu:
 * HoldToActivate), and a held OK came as new presses instead of repeats.
 *
 * Without its scan code the same event is a plain OK: Flutter then goes by the key code.
 */
internal object ModifierScanCode {
    /** Linux's left / right Ctrl, Shift, Alt: the scan codes Flutter checks as modifiers. */
    private val SCAN_CODES = setOf(29, 97, 42, 54, 56, 100)

    private val KEY_CODES = setOf(
        KeyEvent.KEYCODE_CTRL_LEFT, KeyEvent.KEYCODE_CTRL_RIGHT,
        KeyEvent.KEYCODE_SHIFT_LEFT, KeyEvent.KEYCODE_SHIFT_RIGHT,
        KeyEvent.KEYCODE_ALT_LEFT, KeyEvent.KEYCODE_ALT_RIGHT
    )

    /** A modifier's scan code on a button that is none. A real Ctrl / Shift / Alt isn't. */
    fun isWrong(scanCode: Int, keyCode: Int): Boolean =
        scanCode in SCAN_CODES && keyCode !in KEY_CODES && keyCode != KeyEvent.KEYCODE_UNKNOWN

    /** [event] itself, or the same one without its scan code when that [isWrong]. */
    fun without(event: KeyEvent): KeyEvent =
        if (!isWrong(event.scanCode, event.keyCode)) event
        else KeyEvent(
            event.downTime, event.eventTime, event.action, event.keyCode, event.repeatCount,
            event.metaState, event.deviceId, 0, event.flags, event.source
        )
}
