package com.nox.nox_iptv

import org.junit.Assert.*
import org.junit.Test

/** The player's brightness slider: Android's own curve, and phones whose setting isn't 0-255. */
class PlayerBrightnessTest {
    @Test fun theEnds() {
        assertEquals(PlayerBrightness.DARKEST, PlayerBrightness.toWindow(0.0).toDouble(), 1e-6)
        assertEquals(1.0, PlayerBrightness.toWindow(1.0).toDouble(), 1e-3)
        assertTrue(PlayerBrightness.toWindow(-1.0) > 0f)
        assertTrue(PlayerBrightness.toWindow(2.0) <= 1f)
    }

    @Test fun halfWayIsAndroidsHalfWay() {
        // 1/12 of the light, not half of it.
        assertEquals(1.0 / 12, PlayerBrightness.toWindow(0.5).toDouble(), 0.005)
    }

    @Test fun risesAllTheWayAndComesBack() {
        var last = 0f
        for (i in 0..100) {
            val window = PlayerBrightness.toWindow(i / 100.0)
            assertTrue("$i", window > last)
            last = window
            assertEquals(i / 100.0, PlayerBrightness.toSlider(window.toDouble()), 0.002)
        }
    }

    @Test fun xiaomiStartsWhereItsScreenIs() {
        // The owner's 17 Pro Max: 50 of 255 while its screen was at 0.0718.
        val start = PlayerBrightness.share(50, 255) * PlayerBrightness.topOfSetting("Xiaomi", 36)
        assertEquals(0.0718, start, 0.002)
        assertEquals(1.0, PlayerBrightness.topOfSetting("samsung", 36), 1e-9)
        assertEquals(1.0, PlayerBrightness.topOfSetting("Google", 36), 1e-9)
    }

    @Test fun phonesWithABiggerRange() {
        assertEquals(0.5, PlayerBrightness.share(128, 255), 0.01)
        assertEquals(1.0, PlayerBrightness.share(255, 0), 1e-9)
        assertEquals(1024 / 2047.0, PlayerBrightness.share(1024, 2047), 1e-9)
        // Says 255, stores 0-2047.
        assertEquals(1500 / 2047.0, PlayerBrightness.share(1500, 255), 1e-9)
        assertEquals(1.0, PlayerBrightness.share(Int.MAX_VALUE, 255), 1e-9)
    }
}
