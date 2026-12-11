// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only
package com.nox.nox_iptv

import org.junit.Assert.*
import org.junit.Test

/** On screen, an hourly check that found the box in use isn't kept in the run list. */
class ContentUpdateWorkTest {
    @Test fun busyOnScreenIsNotRecorded() {
        assertFalse(ContentUpdateWork.shouldRecord(mapOf("result" to "busy(in_use)")))
    }

    @Test fun realRunsAreRecorded() {
        assertTrue(ContentUpdateWork.shouldRecord(mapOf("result" to "ok")))
        assertTrue(ContentUpdateWork.shouldRecord(mapOf("result" to "stopped(in_use)")))
        assertTrue(ContentUpdateWork.shouldRecord(mapOf("result" to "nothing_due")))
        assertTrue(ContentUpdateWork.shouldRecord(null))
    }
}
