// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only
package com.nox.nox_iptv

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class AssistPointerMapTest {
    @Test
    fun fractionsLandInTheViewWhereverItSits() {
        assertEquals(Pair(960f, 540f), AssistPointerMap.toWindow(0.5, 0.5, 0, 0, 1920, 1080))
        // A view that doesn't start at the window's corner (a phone's bars).
        assertEquals(Pair(270f, 640f), AssistPointerMap.toWindow(0.25, 0.25, 0, 80, 1080, 2240))
        assertEquals(Pair(0f, 0f), AssistPointerMap.toWindow(0.0, 0.0, 0, 0, 1920, 1080))
    }

    @Test
    fun theFarEdgeStaysInsideTheView() {
        assertEquals(Pair(1919f, 1079f), AssistPointerMap.toWindow(1.0, 1.0, 0, 0, 1920, 1080))
    }

    @Test
    fun outsideThePictureOrNoViewIsRefused() {
        assertNull(AssistPointerMap.toWindow(-0.01, 0.5, 0, 0, 1920, 1080))
        assertNull(AssistPointerMap.toWindow(0.5, 1.2, 0, 0, 1920, 1080))
        assertNull(AssistPointerMap.toWindow(Double.NaN, 0.5, 0, 0, 1920, 1080))
        assertNull(AssistPointerMap.toWindow(0.5, 0.5, 0, 0, 0, 1080))
    }

    @Test
    fun aTapIsShortAndALongPressLongEnoughForFlutter() {
        assertEquals(40L, AssistPointerMap.pressMs(0))
        assertEquals(600L, AssistPointerMap.pressMs(550))
        assertEquals(1500L, AssistPointerMap.pressMs(1500))
        assertEquals(5000L, AssistPointerMap.pressMs(60000))
    }

    @Test
    fun wheelUpIsPositiveForAndroid() {
        assertEquals(2f, AssistPointerMap.vscroll(-2))
        assertEquals(-3f, AssistPointerMap.vscroll(3))
        assertEquals(-10f, AssistPointerMap.vscroll(500))
    }
}
