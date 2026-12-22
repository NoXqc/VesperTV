// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only
package com.nox.nox_iptv

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The launcher's "Today's games": when a card goes without the app ([LauncherLiveExpiry]). */
class LauncherTodayExpiryTest {
    private val min = 60_000L
    private val now = 1_798_000_000_000L

    @Test
    fun aGameToCome_staysUntilAWhileAfterItsStart() {
        val start = now + 5 * 60 * min
        assertEquals(start + 20 * min, LauncherLiveExpiry.until("pre", start, now))
        // Yesterday's: over already.
        assertTrue(LauncherLiveExpiry.until("pre", now - 24 * 60 * min, now) < now)
    }

    @Test
    fun aGameOnOrOver_needsTheAppToSaySoAgain() {
        assertEquals(now + 20 * min, LauncherLiveExpiry.until("live", now - min, now))
        assertEquals(now + 60 * min, LauncherLiveExpiry.until("final", now - min, now))
        assertEquals(now + 20 * min, LauncherLiveExpiry.until(null, null, now))
    }

    @Test
    fun readsDartsTime() {
        assertEquals(1_798_070_400_000L, LauncherLiveExpiry.startMs("2026-12-24T00:00:00.000Z"))
        assertNull(LauncherLiveExpiry.startMs("2026-12-24 00:00"))
        assertNull(LauncherLiveExpiry.startMs(null))
        // No time known: until the end of that day, wherever the TV is.
        val day = LauncherLiveExpiry.startMs("2027-03-06")!!
        val noon = java.util.Calendar.getInstance().apply { clear(); set(2027, 2, 6, 12, 0) }.timeInMillis
        assertEquals(12 * 60 * min, day - noon)
    }
}
