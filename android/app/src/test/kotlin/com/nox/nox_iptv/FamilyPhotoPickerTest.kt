// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only
package com.nox.nox_iptv

import java.io.ByteArrayInputStream
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class FamilyPhotoPickerTest {
    @get:Rule
    val folder = TemporaryFolder()

    @Test
    fun aPhotoIsCopiedWhole() {
        val photo = ByteArray(200_000) { (it % 251).toByte() }
        val target = folder.newFile()
        assertTrue(FamilyPhotoPicker.copy(ByteArrayInputStream(photo), target))
        assertArrayEquals(photo, target.readBytes())
    }

    @Test
    fun tooLargeOrEmptyLeavesNoFile() {
        val target = folder.newFile()
        assertFalse(FamilyPhotoPicker.copy(ByteArrayInputStream(ByteArray(101)), target, max = 100))
        assertFalse(target.exists())
        val empty = folder.newFile()
        assertFalse(FamilyPhotoPicker.copy(ByteArrayInputStream(ByteArray(0)), empty))
        assertFalse(empty.exists())
    }
}
