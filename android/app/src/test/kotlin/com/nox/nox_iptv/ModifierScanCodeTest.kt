package com.nox.nox_iptv

import android.view.KeyEvent
import org.junit.Assert.*
import org.junit.Test

/** A remote's button wearing Ctrl's scan code (A95X MAX, LOG-AE4QF6). */
class ModifierScanCodeTest {
    @Test fun anOkWithRightCtrlsCodeIsWrong() {
        assertTrue(ModifierScanCode.isWrong(97, KeyEvent.KEYCODE_DPAD_CENTER))
        assertTrue(ModifierScanCode.isWrong(97, KeyEvent.KEYCODE_ENTER))
        assertTrue(ModifierScanCode.isWrong(56, KeyEvent.KEYCODE_BACK))
    }

    @Test fun aRealCtrlShiftOrAltIsLeftAlone() {
        assertFalse(ModifierScanCode.isWrong(97, KeyEvent.KEYCODE_CTRL_RIGHT))
        assertFalse(ModifierScanCode.isWrong(29, KeyEvent.KEYCODE_CTRL_LEFT))
        assertFalse(ModifierScanCode.isWrong(42, KeyEvent.KEYCODE_SHIFT_LEFT))
        assertFalse(ModifierScanCode.isWrong(100, KeyEvent.KEYCODE_ALT_RIGHT))
        // A keyboard with its Ctrl and Alt swapped: still modifiers.
        assertFalse(ModifierScanCode.isWrong(29, KeyEvent.KEYCODE_ALT_LEFT))
    }

    @Test fun otherRemotesAreLeftAlone() {
        // OK on usual remotes: KEY_OK, KEY_SELECT, KEY_ENTER, and none (adb, Vesper Remote).
        for (scan in listOf(352, 353, 28, 232, 0)) {
            assertFalse(ModifierScanCode.isWrong(scan, KeyEvent.KEYCODE_DPAD_CENTER))
        }
        assertFalse(ModifierScanCode.isWrong(103, KeyEvent.KEYCODE_DPAD_UP))
        assertFalse(ModifierScanCode.isWrong(97, KeyEvent.KEYCODE_UNKNOWN))
    }
}
