// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

package com.nox.nox_iptv

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File

/** Recordings > the videos on a USB drive: what is taken from the drive's own folders. */
class UsbVideoWalkTest {
    @get:Rule
    val dir = TemporaryFolder()

    private fun file(path: String, bytes: Int = 10) {
        val f = File(dir.root, path)
        f.parentFile!!.mkdirs()
        f.writeBytes(ByteArray(bytes))
    }

    @Test
    fun takesVideosInFoldersOnly() {
        file("Movies/The.Batman.2022.MKV")
        file("Movies/The.Batman.2022.srt")
        file("Shows/Dark/Season 1/S01E01.mp4", 20)
        file("empty.mkv", 0)
        file(".hidden/x.mkv")
        file(".half.mkv")
        file("Android/data/com.nox.nox_iptv/files/Recordings/game.ts")
        file("\$RECYCLE.BIN/old.avi")
        val found = LinkedHashMap<String, UsbVideoFile>()
        UsbVideoWalk.walk(dir.root, found)
        assertEquals(setOf("The.Batman.2022.MKV", "S01E01.mp4"),
            found.keys.map { File(it).name }.toSet())
        assertEquals(setOf(10L, 20L), found.values.map { it.size }.toSet())
    }

    @Test
    fun leavesOutTheSameWhenAndroidListsThem() {
        assertTrue(UsbVideoWalk.skipped("/Android/data/app/files/game.ts"))
        assertTrue(UsbVideoWalk.skipped("/.trash/a.mkv"))
        assertTrue(UsbVideoWalk.skipped("/Films/.a.mkv"))
        assertFalse(UsbVideoWalk.skipped("/Films/Android.mkv"))
        assertFalse(UsbVideoWalk.skipped("/Android 2/a.mkv"))
    }

    @Test
    fun aDriveThatCantBeReadIsEmpty() {
        val found = LinkedHashMap<String, UsbVideoFile>()
        UsbVideoWalk.walk(File(dir.root, "gone"), found)
        assertTrue(found.isEmpty())
    }
}
